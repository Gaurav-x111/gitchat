// D1 persistence for GitHub Bots: deliveries, installations, routing,
// threads/messages, plus JWT->users.id resolution and cursor helpers.
// Timestamps are epoch milliseconds. All SQL is static strings with binds.

import { decryptToken } from '../lib/crypto';
import type { NormalizedBotMessage } from './normalize';

export interface StoredBotMessage extends NormalizedBotMessage {
  id: string;
  threadId: string;
  createdAt: number;
  githubEventId: string;
}

const now = () => Date.now();
const newId = () => crypto.randomUUID();

/** True when the delivery was newly claimed; false on replay (dedup hit). */
export async function claimDelivery(
  db: D1Database,
  deliveryId: string,
  eventType: string,
  installationId: number | null,
  repoId: number | null,
): Promise<boolean> {
  const res = await db
    .prepare(
      `INSERT OR IGNORE INTO webhook_deliveries
         (delivery_id, event_type, installation_id, repo_id, received_at, processed)
       VALUES (?, ?, ?, ?, ?, 0)`,
    )
    .bind(deliveryId, eventType, installationId, repoId, now())
    .run();
  return ((res as any)?.meta?.changes ?? 0) > 0;
}

export async function markDeliveryProcessed(db: D1Database, deliveryId: string): Promise<void> {
  await db
    .prepare('UPDATE webhook_deliveries SET processed = 1 WHERE delivery_id = ?')
    .bind(deliveryId)
    .run();
}

export async function upsertInstallation(
  db: D1Database,
  inst: { id: number; accountLogin: string | null; accountId: number | null; suspended: boolean },
): Promise<void> {
  const ts = now();
  await db
    .prepare(
      `INSERT INTO installations (id, account_login, account_id, suspended_at, updated_at, created_at)
       VALUES (?, ?, ?, ?, ?, ?)
       ON CONFLICT(id) DO UPDATE SET
         account_login = excluded.account_login,
         account_id = excluded.account_id,
         suspended_at = excluded.suspended_at,
         updated_at = excluded.updated_at`,
    )
    .bind(inst.id, inst.accountLogin, inst.accountId, inst.suspended ? ts : null, ts, ts)
    .run();
}

/** Backfill avatar for registry bots; register previously unknown bots. */
export async function ensureBot(
  db: D1Database,
  login: string,
  avatarUrl: string | null,
): Promise<void> {
  await db
    .prepare(
      `INSERT OR IGNORE INTO bots (login, display_name, avatar_url, supported_commands, created_at)
       VALUES (?, ?, ?, '[]', ?)`,
    )
    .bind(login, login, avatarUrl, now())
    .run();
  if (avatarUrl) {
    await db
      .prepare('UPDATE bots SET avatar_url = ? WHERE login = ? AND (avatar_url IS NULL OR avatar_url = ?)')
      .bind(avatarUrl, login, avatarUrl)
      .run();
  }
}

/** Idempotent 0004 migration for DBs that predate it (local/test). */
export async function ensureUserRepoLinksActiveColumn(db: D1Database): Promise<void> {
  try {
    await db.prepare('ALTER TABLE user_repo_links ADD COLUMN active INTEGER NOT NULL DEFAULT 1').run();
  } catch { /* already exists */ }
}

/**
 * Subscribed users for a repo, matched by repo_full_name (case-insensitive)
 * among active links. installation_id is intentionally NOT part of the
 * match: links created via the OAuth fallback carry NULL/0 there, and the
 * webhook only knows the App installation id — requiring it made those
 * subscribers invisible. Numeric repo_id is the legacy fallback.
 */
export async function findLinkedUserIds(
  db: D1Database,
  repoFullName: string,
  repoId: number,
): Promise<string[]> {
  await ensureUserRepoLinksActiveColumn(db);
  const byName = await db
    .prepare(
      'SELECT DISTINCT user_id FROM user_repo_links WHERE LOWER(repo_full_name) = LOWER(?) AND active = 1',
    )
    .bind(repoFullName)
    .all<{ user_id: string }>();
  const byNameIds = (byName.results ?? []).map((r) => String(r.user_id));
  if (byNameIds.length > 0) return byNameIds;
  const fallback = await db
    .prepare('SELECT DISTINCT user_id FROM user_repo_links WHERE repo_id = ? AND active = 1')
    .bind(repoId)
    .all<{ user_id: string }>();
  return (fallback.results ?? []).map((r) => String(r.user_id));
}

/**
 * True when THIS user already has a message with this synthetic GitHub
 * event id. Scoped by user via the thread row: deterministic backfill ids
 * (backfill:run:{repoId}:{runId} …) are shared across users linking the
 * same repo, so a global check made user A's backfill suppress user B's
 * threads entirely (the "linked but Bots is empty" bug).
 */
export async function botMessageExists(
  db: D1Database,
  githubEventId: string,
  userId?: string,
): Promise<boolean> {
  let row: { id: string } | null = null;
  try {
    row = userId
      ? await db
          .prepare(
            `SELECT m.id FROM bot_messages m
               JOIN bot_threads t ON t.id = m.thread_id
              WHERE m.github_event_id = ? AND t.user_id = ? LIMIT 1`,
          )
          .bind(githubEventId, userId)
          .first<{ id: string }>()
      : await db
          .prepare('SELECT id FROM bot_messages WHERE github_event_id = ? LIMIT 1')
          .bind(githubEventId)
          .first<{ id: string }>();
  } catch (err) {
    console.error('[bots] botMessageExists failed', { githubEventId, userId, err });
    return false;
  }
  return row != null;
}

/**
 * Insert a backfilled message unless its deterministic event id was already
 * stored (link + sync can race/repeat safely). Ensures the bot registry row.
 */
export async function insertBackfillMessage(
  db: D1Database,
  userId: string,
  msg: NormalizedBotMessage,
  eventId: string,
): Promise<boolean> {
  if (await botMessageExists(db, eventId, userId)) return false;
  await ensureBot(db, msg.botLogin, null);
  await insertBotMessageForUser(db, userId, msg, eventId);
  return true;
}

/** Upsert the (user, repo, bot) thread, store the message, bump unread. */
export async function insertBotMessageForUser(
  db: D1Database,
  userId: string,
  msg: NormalizedBotMessage,
  deliveryId: string,
): Promise<StoredBotMessage> {
  const ts = now();
  const threadId = newId();
  await db
    .prepare(
      `INSERT INTO bot_threads (id, user_id, repo_id, repo_full_name, bot_login, created_at, last_message_at)
       VALUES (?, ?, ?, ?, ?, ?, ?)
       ON CONFLICT(user_id, repo_id, bot_login) DO UPDATE SET
         repo_full_name = excluded.repo_full_name,
         last_message_at = excluded.last_message_at`,
    )
    .bind(threadId, userId, msg.repoId, msg.repoFullName, msg.botLogin, ts, ts)
    .run();
  const thread = await db
    .prepare('SELECT id FROM bot_threads WHERE user_id = ? AND repo_id = ? AND bot_login = ?')
    .bind(userId, msg.repoId, msg.botLogin)
    .first<{ id: string }>();
  const resolvedThreadId = String(thread?.id ?? threadId);

  const messageId = newId();
  await db
    .prepare(
      `INSERT INTO bot_messages
         (id, thread_id, bot_login, repo_full_name, kind, title, url, number, state,
          body_md, meta_json, actions, github_event_id, created_at)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
    )
    .bind(
      messageId, resolvedThreadId, msg.botLogin, msg.repoFullName, msg.kind,
      msg.title, msg.url, msg.number, msg.state, msg.bodyMd,
      JSON.stringify(msg.meta), JSON.stringify(msg.actions), deliveryId, ts,
    )
    .run();
  await db
    .prepare('UPDATE bot_threads SET unread_count = unread_count + 1, last_message_at = ? WHERE id = ?')
    .bind(ts, resolvedThreadId)
    .run();
  return { ...msg, id: messageId, threadId: resolvedThreadId, createdAt: ts, githubEventId: deliveryId };
}

// ── JWT subject -> users.id ──────────────────────────────────────────
// JWTs are minted with sub=username (see /auth/github). Resolve to the
// canonical users.id (TEXT per 0001_init) so ownership checks are exact.
export async function resolveDbUserId(
  db: D1Database | undefined,
  jwtUser: Record<string, unknown> | null,
): Promise<string | null> {
  if (!jwtUser) return null;
  const sub = (jwtUser.sub ?? jwtUser.userId ?? jwtUser.user_id) as string | undefined;
  const githubId = jwtUser.github_id as number | string | undefined;
  if (db && sub) {
    try {
      const row = await db
        .prepare('SELECT id FROM users WHERE id = ? OR LOWER(username) = LOWER(?) OR CAST(github_id AS TEXT) = ? LIMIT 1')
        .bind(String(sub), String(sub), String(githubId ?? sub))
        .first<{ id: unknown }>();
      if (row?.id !== undefined && row?.id !== null) return String(row.id);
    } catch {
      // users table shape differs in some dev DBs; fall through to sub.
    }
  }
  return sub ? String(sub) : null;
}

// ── Cursor pagination ({created_at, id} base64url JSON) ─────────────
export interface MessageCursor { created_at: number; id: string }

export function encodeCursor(cursor: MessageCursor): string {
  return btoa(JSON.stringify(cursor)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

export function decodeCursor(raw: string | null | undefined): MessageCursor | null {
  if (!raw) return null;
  try {
    const b64 = raw.replace(/-/g, '+').replace(/_/g, '/');
    const padded = b64 + '='.repeat((4 - (b64.length % 4)) % 4);
    const parsed = JSON.parse(atob(padded));
    if (typeof parsed?.created_at !== 'number' || typeof parsed?.id !== 'string') return null;
    return parsed as MessageCursor;
  } catch {
    return null;
  }
}

export const REPO_FULL_NAME_RE = /^[A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+$/;

export function parseRepoLinkBody(body: any): {
  installationId: number | null; repoId: number; repoFullName: string;
} | null {
  const repoFullName = String(body?.repo_full_name ?? '');
  if (!REPO_FULL_NAME_RE.test(repoFullName)) return null;
  // repo_id may be omitted/0 when only repo_full_name is known; the route
  // resolves the numeric id via GitHub (/repos/{owner}/{repo}) in that case.
  const rawRepoId = body?.repo_id;
  const repoId =
    rawRepoId === undefined || rawRepoId === null || rawRepoId === '' ? 0 : Number(rawRepoId);
  if (!Number.isInteger(repoId) || repoId < 0) return null;
  // installation_id omitted or 0 means "resolve from D1 by owner login"
  // (the login OAuth token is not issued by the GitHub App, so
  // /user/installations may legitimately return [] for it).
  const rawInst = body?.installation_id;
  const installationId =
    rawInst === undefined || rawInst === null || rawInst === '' || Number(rawInst) === 0
      ? null
      : Number(rawInst);
  if (installationId !== null && (!Number.isInteger(installationId) || installationId <= 0)) {
    return null;
  }
  return { installationId, repoId, repoFullName };
}

// ── Bot tokens + status cards (Phase 4 command execution) ────────────
export interface BotTokenRow {
  id: string;
  encrypted_token: Uint8Array | ArrayBuffer | null;
  refresh_token_encrypted: Uint8Array | ArrayBuffer | null;
  expires_at: number | null;
}

export async function getBotTokenRow(
  db: D1Database,
  userId: string,
): Promise<BotTokenRow | null> {
  const row = await db
    .prepare(
      `SELECT id, encrypted_token, refresh_token_encrypted, expires_at
         FROM bot_tokens
        WHERE user_id = ? AND token_key = 'github_user' AND revoked_at IS NULL
        ORDER BY created_at DESC LIMIT 1`,
    )
    .bind(userId)
    .first<any>();
  if (!row) return null;
  const toBytes = (v: unknown): Uint8Array | null => {
    if (v == null) return null;
    if (v instanceof ArrayBuffer) return new Uint8Array(v);
    if (ArrayBuffer.isView(v)) return new Uint8Array(v.buffer, v.byteOffset, v.byteLength);
    if (Array.isArray(v)) return Uint8Array.from(v as number[]);
    return null;
  };
  return {
    id: String(row.id),
    encrypted_token: toBytes(row.encrypted_token),
    refresh_token_encrypted: toBytes(row.refresh_token_encrypted),
    expires_at: row.expires_at != null ? Number(row.expires_at) : null,
  };
}

export async function updateBotToken(
  db: D1Database,
  tokenRowId: string,
  encrypted: Uint8Array,
  refreshEncrypted: Uint8Array | null,
  expiresAt: number | null,
): Promise<void> {
  await db
    .prepare(
      `UPDATE bot_tokens
          SET encrypted_token = ?,
              refresh_token_encrypted = COALESCE(?, refresh_token_encrypted),
              expires_at = ?, refreshed_at = ?
        WHERE id = ?`,
    )
    .bind(encrypted, refreshEncrypted, expiresAt, Date.now(), tokenRowId)
    .run();
}

export interface BotThreadRow {
  id: string;
  user_id: string;
  repo_id: number;
  repo_full_name: string;
  bot_login: string;
}

/** Inserts a system status card without bumping unread_count. */
export async function insertStatusMessage(
  db: D1Database,
  thread: BotThreadRow,
  fields: { title: string; state: string; meta: Record<string, unknown> },
): Promise<StoredBotMessage> {
  const ts = Date.now();
  const id = newId();
  await db
    .prepare(
      `INSERT INTO bot_messages
         (id, thread_id, bot_login, repo_full_name, kind, title, url, number, state,
          body_md, meta_json, actions, github_event_id, created_at)
       VALUES (?, ?, ?, ?, 'status', ?, NULL, NULL, ?, NULL, ?, '[]', NULL, ?)`,
    )
    .bind(
      id, thread.id, thread.bot_login, thread.repo_full_name,
      fields.title, fields.state, JSON.stringify(fields.meta), ts,
    )
    .run();
  await db
    .prepare('UPDATE bot_threads SET last_message_at = ? WHERE id = ?')
    .bind(ts, thread.id)
    .run();
  return {
    id,
    threadId: thread.id,
    botLogin: thread.bot_login,
    repoId: thread.repo_id,
    repoFullName: thread.repo_full_name,
    kind: 'status',
    title: fields.title,
    url: null,
    number: null,
    state: fields.state,
    bodyMd: null,
    meta: fields.meta,
    actions: [],
    githubEventId: '',
    createdAt: ts,
  };
}

/**
 * Best-effort plaintext GitHub token for read-only sync calls:
 * vault token (bot_tokens) first, legacy users.github_access_token fallback.
 * Returns null when neither exists. Never logs.
 */
export async function resolvePlaintextGitHubToken(
  db: D1Database,
  encKey: string | undefined,
  userId: string,
  subHint: string,
): Promise<string | null> {
  if (encKey) {
    try {
      const row = await getBotTokenRow(db, userId);
      if (row?.encrypted_token) {
        return await decryptToken(encKey, row.encrypted_token as Uint8Array);
      }
    } catch { /* fall through to legacy */ }
  }
  try {
    const user = await db
      .prepare('SELECT github_access_token FROM users WHERE id = ? OR username = ? OR CAST(github_id AS TEXT) = ? LIMIT 1')
      .bind(userId, subHint, subHint)
      .first<any>();
    return user?.github_access_token ? String(user.github_access_token) : null;
  } catch {
    return null;
  }
}

// ── Recent-activity backfill (on link + POST /bots/sync) ─────────────

export interface RepoBackfillResult {
  runs: number;
  pulls: number;
  created: number;
  welcome: boolean;
}

const BACKFILL_BOT_PR_AUTHORS = new Set([
  'dependabot[bot]',
  'renovate[bot]',
  'copilot-swe-agent[bot]',
]);

function isBackfillBotPrAuthor(user: any): boolean {
  const login = String(user?.login ?? '');
  if (!login) return false;
  if (BACKFILL_BOT_PR_AUTHORS.has(login)) return true;
  return user?.type === 'Bot' || login.endsWith('[bot]');
}

async function ghList(
  token: string,
  path: string,
): Promise<any[] | null> {
  try {
    const res = await fetch(`https://api.github.com${path}`, {
      headers: {
        Authorization: `Bearer ${token}`,
        Accept: 'application/vnd.github+json',
        'User-Agent': 'GitChat-Server',
      },
    });
    if (!res.ok) {
      console.error('[bots] GitHub backfill fetch failed', { path, status: res.status });
      return null;
    }
    const data: any = await res.json().catch(() => null);
    if (Array.isArray(data)) return data;
    // Actions runs list wraps results: { total_count, workflow_runs: [...] }.
    if (Array.isArray(data?.workflow_runs)) return data.workflow_runs;
    console.error('[bots] GitHub backfill fetch unexpected shape', { path });
    return null;
  } catch (err) {
    console.error('[bots] GitHub backfill fetch threw', { path, err });
    return null;
  }
}

/**
 * Seed bot threads for a freshly linked repo from recent GitHub activity:
 * latest Actions runs (github-actions[bot]) and open bot-authored PRs.
 * Deterministic event ids make repeat link/sync calls idempotent. When
 * nothing recent exists, creates one welcome status thread so Messages ->
 * Bots is never empty for a linked repo.
 */
export async function backfillRepoActivity(
  db: D1Database,
  encKey: string | undefined,
  userId: string,
  subHint: string,
  repoId: number,
  repoFullName: string,
): Promise<RepoBackfillResult> {
  const result: RepoBackfillResult = { runs: 0, pulls: 0, created: 0, welcome: false };
  const token = await resolvePlaintextGitHubToken(db, encKey, userId, subHint)
    .catch(() => null);
  const [owner, repo] = repoFullName.split('/');
  if (token && owner && repo) {
    const runs = await ghList(token, `/repos/${owner}/${repo}/actions/runs?per_page=5`);
    for (const run of runs ?? []) {
      result.runs += 1;
      const conclusion = run?.conclusion ? String(run.conclusion) : null;
      const status = run?.status ? String(run.status) : null;
      const state = conclusion ?? status;
      const failed =
        conclusion === 'failure' || conclusion === 'timed_out' || conclusion === 'cancelled';
      const kind = failed ? 'check_failed' : conclusion === 'success' ? 'check_passed' : 'status';
      const title = String(run?.name || run?.display_title || `Workflow run #${run?.run_number ?? run?.id}`);
      const created = await insertBackfillMessage(db, userId, {
        botLogin: 'github-actions[bot]',
        repoId,
        repoFullName,
        kind,
        title,
        url: run?.html_url ?? null,
        number: run?.run_number != null ? Number(run.run_number) : null,
        state,
        bodyMd: null,
        meta: {
          run_id: run?.id ?? null,
          branch: run?.head_branch ?? null,
          commit: run?.head_sha ? String(run.head_sha).slice(0, 7) : null,
          workflow: run?.name ?? null,
          conclusion,
          status,
          source: 'backfill',
        },
        actions: failed
          ? [{ id: 'rerun_failed_jobs', label: 'Re-run Failed', command: 'rerun_failed_jobs', destructive: false }]
          : [],
      }, `backfill:run:${repoId}:${run?.id}`);
      if (created) result.created += 1;
    }

    const pulls = await ghList(token, `/repos/${owner}/${repo}/pulls?state=open&per_page=10`);
    for (const pr of pulls ?? []) {
      if (!isBackfillBotPrAuthor(pr?.user)) continue;
      result.pulls += 1;
      const login = String(pr.user.login);
      await ensureBot(db, login, pr.user.avatar_url ?? null);
      const created = await insertBackfillMessage(db, userId, {
        botLogin: login,
        repoId,
        repoFullName,
        kind: 'pr_opened',
        title: pr?.title != null ? String(pr.title) : null,
        url: pr?.html_url ?? null,
        number: pr?.number != null ? Number(pr.number) : null,
        state: pr?.draft ? 'draft' : 'open',
        bodyMd: null,
        meta: { author: login, source: 'backfill' },
        actions: [],
      }, `backfill:pr:${repoId}:${pr?.id}`);
      if (created) result.created += 1;
    }
  }

  // Welcome only when the repo has no recent activity at all — not when
  // this call merely deduped already-backfilled messages.
  if (result.runs === 0 && result.pulls === 0) {
    const created = await insertBackfillMessage(db, userId, {
      botLogin: 'github-actions[bot]',
      repoId,
      repoFullName,
      kind: 'status',
      title: 'Connected',
      url: `https://github.com/${repoFullName}`,
      number: null,
      state: 'connected',
      bodyMd: `Connected to ${repoFullName} — listening for GitHub Actions, Dependabot, Copilot & Renovate events. Type /status or /workflows to interact.`,
      meta: { source: 'backfill-welcome' },
      actions: [
        { id: 'comment', label: 'Comment', command: 'comment', destructive: false },
      ],
    }, `backfill:welcome:${repoFullName.toLowerCase()}`);
    if (created) {
      result.created += 1;
      result.welcome = true;
    }
  }
  return result;
}
