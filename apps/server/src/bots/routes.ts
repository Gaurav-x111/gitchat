// GitHub Bots routes: webhook ingestion + JWT-authenticated read/link/ws.
// Registered from src/index.ts via registerBotRoutes(app, jwtAuthMiddleware).
// Bot threads are server-bridged GitHub activity — never E2EE P2P chats and
// never routed through the iroh transport or the offline ciphertext inbox.

import { decryptToken, encryptToken, verifyGitHubSignature } from '../lib/crypto';
import { CommandExecutor, serializeStatusCard } from './commands';
import { checkRateLimit, RATE_LIMITS } from './rate_limit';
import { normalizeEvent } from './normalize';
import {
  backfillRepoActivity, claimDelivery, decodeCursor, encodeCursor, ensureBot,
  ensureUserRepoLinksActiveColumn, findLinkedUserIds,
  insertBotMessageForUser, markDeliveryProcessed, parseRepoLinkBody,
  resolveDbUserId, upsertInstallation,
  getBotTokenRow, resolvePlaintextGitHubToken, type StoredBotMessage,
} from './store';

export const MAX_WEBHOOK_BODY_BYTES = 1_048_576; // 1 MiB cap (spec §2)
// Per-installation webhook guard lives in rate_limit.ts (300/min):
// legitimate 50-PR Dependabot bursts pass; abusive floods get 429.

function serializeStored(m: StoredBotMessage): Record<string, unknown> {
  return {
    id: m.id,
    thread_id: m.threadId,
    repo_id: m.repoId,
    bot_login: m.botLogin,
    repo_full_name: m.repoFullName,
    kind: m.kind,
    title: m.title,
    url: m.url,
    number: m.number,
    state: m.state,
    body_md: m.bodyMd,
    meta_json: JSON.stringify(m.meta),
    meta: m.meta,
    actions: m.actions,
    github_event_id: m.githubEventId,
    created_at: m.createdAt,
  };
}

function pushToUserHub(c: any, userId: string, threadId: string, message: unknown): void {
  try {
    const stub = c.env.USER_HUB.get(c.env.USER_HUB.idFromName(userId));
    const push = stub.fetch('https://userhub/notify', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ type: 'bot_message', thread_id: threadId, message }),
    });
    c.executionCtx.waitUntil(
      Promise.resolve(push).catch((err) => {
        console.error('[bots] UserHub push failed:', String(err));
      }),
    );
  } catch (err) {
    console.error('[bots] UserHub push failed:', String(err));
  }
}

// ── GitHub App OAuth state (HMAC-signed {userId, exp}) ──────────────
// The App authorize redirect lands on /bots/auth/callback in a browser
// (no JWT header), so the user identity travels in signed state.
function b64urlEncode(bytes: Uint8Array): string {
  let bin = '';
  for (const b of bytes) bin += String.fromCharCode(b);
  return btoa(bin).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}
function b64urlDecode(s: string): Uint8Array {
  const b64 = s.replace(/-/g, '+').replace(/_/g, '/');
  const padded = b64 + '='.repeat((4 - (b64.length % 4)) % 4);
  const bin = atob(padded);
  return Uint8Array.from(bin, (ch) => ch.charCodeAt(0));
}
async function signAppAuthState(secret: string, userId: string): Promise<string> {
  const payload = b64urlEncode(new TextEncoder().encode(
    JSON.stringify({ sub: userId, purpose: 'bot_auth', exp: Date.now() + 10 * 60_000 }),
  ));
  const key = await crypto.subtle.importKey(
    'raw', new TextEncoder().encode(secret), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign'],
  );
  const sig = new Uint8Array(
    await crypto.subtle.sign('HMAC', key, new TextEncoder().encode(payload)),
  );
  return `${payload}.${b64urlEncode(sig)}`;
}
async function verifyAppAuthState(secret: string, state: string | null): Promise<string | null> {
  if (!state) return null;
  const [payload, sigB64, ...rest] = state.split('.');
  if (!payload || !sigB64 || rest.length > 0) return null;
  try {
    const key = await crypto.subtle.importKey(
      'raw', new TextEncoder().encode(secret), { name: 'HMAC', hash: 'SHA-256' }, false, ['verify'],
    );
    const ok = await crypto.subtle.verify(
      'HMAC', key, b64urlDecode(sigB64) as ArrayBuffer, new TextEncoder().encode(payload),
    );
    if (!ok) return null;
    const parsed = JSON.parse(new TextDecoder().decode(b64urlDecode(payload)));
    if (parsed?.purpose !== 'bot_auth' || typeof parsed?.sub !== 'string' || Number(parsed.exp) < Date.now()) return null;
    return parsed.sub;
  } catch {
    return null;
  }
}

const BOT_AUTH_HTML = `<!doctype html><html lang="en"><head><meta charset="utf-8"><title>GitChat</title></head>
<body style="font-family:system-ui;background:#0d1117;color:#e6edf3;display:flex;align-items:center;justify-content:center;min-height:100vh;margin:0">
<main style="text-align:center;padding:24px"><h1>GitHub App authorized</h1><p>Return to GitChat — your bot repositories are now linked.</p></main>
<script>setTimeout(function(){window.close()},1500)</script></body></html>`;

/**
 * Shared GitHub App OAuth callback handling. The App only whitelists
 * `/auth/github/callback`, so bot_auth state lands there (index.ts calls
 * this first); `/bots/auth/callback` delegates here as a fallback.
 * Returns null when `state` is not a valid bot_auth state (caller falls
 * through to the legacy loopback relay).
 */
export async function tryHandleBotAuthCallback(c: any): Promise<Response | null> {
  const stateSecret = (c.env.BOT_TOKEN_ENC_KEY ?? c.env.JWT_SECRET) as string | undefined;
  if (!stateSecret) return null;
  const userId = await verifyAppAuthState(stateSecret, c.req.query('state'));
  if (!userId) return null;
  const clientId = c.env.GITHUB_APP_CLIENT_ID as string | undefined;
  const clientSecret = c.env.GITHUB_APP_CLIENT_SECRET as string | undefined;
  if (!clientId || !clientSecret) {
    return c.json({ error: 'GitHub App OAuth is not configured' }, 503);
  }
  const code = c.req.query('code');
  if (!code) return c.json({ error: 'Missing code from GitHub' }, 400);
  const tokenRes = await fetch('https://github.com/login/oauth/access_token', {
    method: 'POST',
    headers: { Accept: 'application/json', 'Content-Type': 'application/json' },
    body: JSON.stringify({ client_id: clientId, client_secret: clientSecret, code }),
  }).catch(() => null);
  if (!tokenRes?.ok) return c.json({ error: 'Failed to exchange code with GitHub' }, 502);
  const data = (await tokenRes.json().catch(() => ({}))) as any;
  const accessToken = typeof data?.access_token === 'string' ? data.access_token : null;
  if (!accessToken) return c.json({ error: 'Failed to exchange code with GitHub' }, 502);
  const refreshToken = typeof data?.refresh_token === 'string' ? data.refresh_token : null;
  const db = c.env.GITCHAT_D1 as D1Database;
  const encKey = c.env.BOT_TOKEN_ENC_KEY as string | undefined;
  if (encKey) {
    try {
      const encrypted = await encryptToken(encKey, accessToken);
      const encryptedRefresh = refreshToken ? await encryptToken(encKey, refreshToken) : null;
      const ts = Date.now();
      await db
        .prepare(
          `INSERT INTO bot_tokens (id, user_id, token_key, encrypted_token, refresh_token_encrypted, scopes, created_at)
           VALUES (?, ?, 'github_user', ?, ?, '', ?)
           ON CONFLICT(user_id, token_key) DO UPDATE SET
             encrypted_token = excluded.encrypted_token,
             refresh_token_encrypted = COALESCE(excluded.refresh_token_encrypted, bot_tokens.refresh_token_encrypted),
             revoked_at = NULL, refreshed_at = ?`,
        )
        .bind(crypto.randomUUID(), userId, encrypted, encryptedRefresh, ts, ts)
        .run();
    } catch { /* legacy fallback below */ }
  }
  try {
    await db
      .prepare('UPDATE users SET github_access_token = ? WHERE id = ?')
      .bind(accessToken, userId)
      .run();
  } catch { /* column may be absent on some DB shapes */ }
  // Sync App installations visible to the fresh App token into D1.
  try {
    const instRes = await fetch('https://api.github.com/user/installations?per_page=100', {
      headers: {
        Authorization: `Bearer ${accessToken}`,
        Accept: 'application/vnd.github+json',
        'User-Agent': 'GitChat-Server',
      },
    });
    if (instRes.ok) {
      const instData = (await instRes.json().catch(() => ({}))) as any;
      const installations: any[] = Array.isArray(instData?.installations) ? instData.installations : [];
      for (const inst of installations) {
        if (inst?.id == null) continue;
        await upsertInstallation(db, {
          id: Number(inst.id),
          accountLogin: inst.account?.login ?? null,
          accountId: inst.account?.id != null ? Number(inst.account.id) : null,
          suspended: inst.suspended_at != null,
        });
      }
    }
  } catch { /* sync is best-effort */ }
  return c.html(BOT_AUTH_HTML);
}

function parseJsonSafe(text: string | null | undefined, fallback: unknown): unknown {
  if (!text) return fallback;
  try { return JSON.parse(text); } catch { return fallback; }
}

async function authUserId(c: any): Promise<string | null> {
  return resolveDbUserId(c.env.GITCHAT_D1, c.get('jwtUser'));
}

/**
 * Backfill a bot thread for every active linked repo that has none yet
 * (repo-only links with installation_id NULL — client placeholder 0 —
 * included; no JOIN on installations). Errors are logged, never swallowed.
 */
async function ensureThreadsForLinkedRepos(c: any, db: D1Database, userId: string): Promise<void> {
  await ensureUserRepoLinksActiveColumn(db);
  const links = await db
    .prepare('SELECT repo_id, repo_full_name FROM user_repo_links WHERE user_id = ? AND active = 1')
    .bind(userId)
    .all();
  const missing: { repoId: number; repoFullName: string }[] = [];
  for (const link of (links.results ?? []) as Record<string, unknown>[]) {
    const repoId = Number(link.repo_id);
    const thread = await db
      .prepare('SELECT id FROM bot_threads WHERE user_id = ? AND repo_id = ? LIMIT 1')
      .bind(userId, repoId)
      .first();
    if (!thread && repoId > 0) {
      missing.push({ repoId, repoFullName: String(link.repo_full_name) });
    }
  }
  if (missing.length === 0) return;
  const subHint = String((c.get('jwtUser') as any)?.sub ?? userId);
  for (const m of missing) {
    try {
      await backfillRepoActivity(db, c.env.BOT_TOKEN_ENC_KEY, userId, subHint, m.repoId, m.repoFullName);
    } catch (err) {
      console.error('[bots] ensureThreadsForLinkedRepos backfill failed', {
        userId, repoFullName: m.repoFullName, err,
      });
    }
  }
}


function userRateLimited(c: any, bucket: string, userId: string, limit: number) {
  const result = checkRateLimit(bucket, userId, limit);
  if (result.allowed) return null;
  return c.json(
    { ok: false, code: 'rate_limited', message: 'Too many requests. Please retry shortly.' },
    429,
    { 'Retry-After': String(result.retryAfterSec) },
  );
}

export function registerBotRoutes(app: any, jwtAuthMiddleware: any): void {
  // ── GitHub App webhook (HMAC-authenticated, no JWT) ───────────────
  app.post('/webhooks/github', async (c: any) => {
    const declared = Number(c.req.header('Content-Length') ?? '');
    if (Number.isFinite(declared) && declared > MAX_WEBHOOK_BODY_BYTES) {
      return c.json({ error: 'Payload too large' }, 413);
    }
    const rawBody = await c.req.raw.clone().arrayBuffer();
    if (rawBody.byteLength > MAX_WEBHOOK_BODY_BYTES) {
      return c.json({ error: 'Payload too large' }, 413);
    }
    const secret = c.env.GITHUB_APP_WEBHOOK_SECRET as string | undefined;
    if (!secret) return c.json({ error: 'Unauthorized' }, 401);
    const valid = await verifyGitHubSignature(
      rawBody,
      c.req.header('X-Hub-Signature-256'),
      secret,
    );
    if (!valid) return c.json({ error: 'Unauthorized' }, 401);

    const deliveryId = c.req.header('X-GitHub-Delivery');
    const event = c.req.header('X-GitHub-Event');
    if (!deliveryId || !event) {
      return c.json({ error: 'Missing X-GitHub-Delivery or X-GitHub-Event' }, 400);
    }

    let payload: any;
    try {
      payload = JSON.parse(new TextDecoder().decode(rawBody));
    } catch {
      return c.json({ error: 'Invalid JSON' }, 400);
    }

    const db = c.env.GITCHAT_D1 as D1Database;
    const installationId: number | null =
      payload?.installation?.id != null ? Number(payload.installation.id) : null;
    const repoId: number | null =
      payload?.repository?.id != null ? Number(payload.repository.id) : null;

    const isNew = await claimDelivery(db, deliveryId, event, installationId, repoId);
    if (!isNew) return c.json({ ok: true, deduplicated: true });

    const burstKey = String(installationId ?? repoId ?? 'global');
    const webhookLimit = checkRateLimit('webhook', burstKey, RATE_LIMITS.webhookPerMin);
    if (!webhookLimit.allowed) {
      return c.json(
        { error: 'Rate limited' },
        429,
        { 'Retry-After': String(webhookLimit.retryAfterSec) },
      );
    }

    // Installation lifecycle: upsert only (links/threads are user-scoped).
    if (event === 'installation' || event === 'installation_repositories') {
      const inst = payload?.installation;
      if (inst?.id != null) {
        const action = String(payload.action ?? '');
        await upsertInstallation(db, {
          id: Number(inst.id),
          accountLogin: inst.account?.login ?? null,
          accountId: inst.account?.id != null ? Number(inst.account.id) : null,
          suspended: action === 'suspend' || action === 'deleted',
        });
      }
      await markDeliveryProcessed(db, deliveryId);
      return c.json({ ok: true, handled: 'installation', event });
    }

    const normalized = normalizeEvent(event, payload);
    if (!normalized) {
      await markDeliveryProcessed(db, deliveryId);
      return c.json({ ok: true, ignored: true, event });
    }

    const senderAvatar =
      typeof payload?.sender?.avatar_url === 'string' ? payload.sender.avatar_url : null;
    await ensureBot(db, normalized.botLogin, senderAvatar);

    const userIds = await findLinkedUserIds(db, normalized.repoFullName, normalized.repoId);
    let delivered = 0;
    for (const userId of userIds) {
      const stored = await insertBotMessageForUser(db, userId, normalized, deliveryId);
      delivered++;
      const message = serializeStored(stored as StoredBotMessage);
      pushToUserHub(c, userId, stored.threadId, message);
    }
    await markDeliveryProcessed(db, deliveryId);
    return c.json({ ok: true, delivered, event });
  });

  // ── GitHub App authorize callback (browser redirect, NO JWT) ──────
  // Registered before the JWT middleware (like the webhook): GitHub 302s
  // the user's browser here with ?code&state, and `state` is HMAC-signed
  // above so only a state this Worker minted for that user verifies.
  app.get('/bots/auth/callback', async (c: any) => {
    const handled = await tryHandleBotAuthCallback(c);
    if (handled) return handled;
    return c.json({ error: 'Invalid or expired state' }, 400);
  });

  // ── JWT-authenticated bot routes (never trust X-User-Id) ──────────
  app.use('/bots', jwtAuthMiddleware);
  app.use('/bots/*', jwtAuthMiddleware);
  app.use('/ws/bots', jwtAuthMiddleware);

  app.get('/bots/threads', async (c: any) => {
    const userId = await authUserId(c);
    if (!userId) return c.json({ error: 'Unauthorized' }, 401);
    const limited = userRateLimited(c, 'read', userId, RATE_LIMITS.readsPerMin);
    if (limited) return limited;
    const db = c.env.GITCHAT_D1 as D1Database;
    // Guarantee: every active linked repo (including installation_id NULL/0
    // repo-only links) has at least one thread. Legacy links created before
    // backfill existed get their welcome/backfill thread lazily here.
    await ensureThreadsForLinkedRepos(c, db, userId).catch((err) => {
      console.error('[bots] ensureThreadsForLinkedRepos failed', { userId, err });
    });
    const rows = await db
      .prepare(
        `SELECT t.id, t.repo_id, t.repo_full_name, t.bot_login, t.is_muted,
                t.unread_count, t.last_message_at, t.created_at,
                b.display_name, b.avatar_url, b.supported_commands,
                (SELECT m.kind FROM bot_messages m WHERE m.thread_id = t.id
                   ORDER BY m.created_at DESC, m.id DESC LIMIT 1) AS latest_kind,
                (SELECT m.title FROM bot_messages m WHERE m.thread_id = t.id
                   ORDER BY m.created_at DESC, m.id DESC LIMIT 1) AS latest_title,
                (SELECT m.url FROM bot_messages m WHERE m.thread_id = t.id
                   ORDER BY m.created_at DESC, m.id DESC LIMIT 1) AS latest_url,
                (SELECT m.number FROM bot_messages m WHERE m.thread_id = t.id
                   ORDER BY m.created_at DESC, m.id DESC LIMIT 1) AS latest_number,
                (SELECT m.state FROM bot_messages m WHERE m.thread_id = t.id
                   ORDER BY m.created_at DESC, m.id DESC LIMIT 1) AS latest_state,
                (SELECT m.created_at FROM bot_messages m WHERE m.thread_id = t.id
                   ORDER BY m.created_at DESC, m.id DESC LIMIT 1) AS latest_created_at
           FROM bot_threads t
           LEFT JOIN bots b ON b.login = t.bot_login
           WHERE t.user_id = ?
           ORDER BY COALESCE(t.last_message_at, t.created_at) DESC, t.created_at DESC`,
      )
      .bind(userId)
      .all();
    const threads = (rows.results ?? []).map((r: any) => ({
      id: r.id,
      repo_id: r.repo_id,
      repo_full_name: r.repo_full_name,
      bot_login: r.bot_login,
      display_name: r.display_name ?? r.bot_login,
      avatar_url: r.avatar_url ?? null,
      supported_commands: parseJsonSafe(r.supported_commands, []),
      is_muted: Boolean(r.is_muted),
      unread_count: r.unread_count ?? 0,
      last_message_at: r.last_message_at ?? null,
      created_at: r.created_at,
      latest_message: r.latest_created_at == null ? null : {
        kind: r.latest_kind, title: r.latest_title, url: r.latest_url,
        number: r.latest_number, state: r.latest_state, created_at: r.latest_created_at,
      },
    }));
    return c.json({ ok: true, threads, items: threads });
  });

  app.get('/bots/threads/:id/messages', async (c: any) => {
    const userId = await authUserId(c);
    if (!userId) return c.json({ error: 'Unauthorized' }, 401);
    const db = c.env.GITCHAT_D1 as D1Database;
    const threadId = c.req.param('id');
    const owner = await db
      .prepare('SELECT user_id FROM bot_threads WHERE id = ?')
      .bind(threadId)
      .first<{ user_id: string }>();
    if (!owner || String(owner.user_id) !== userId) {
      return c.json({ error: 'Thread not found' }, 404);
    }
    let limit = Number(c.req.query('limit') ?? 50);
    if (!Number.isFinite(limit) || limit <= 0) limit = 50;
    limit = Math.min(100, Math.floor(limit));
    const rawCursor = c.req.query('cursor');
    const cursor = decodeCursor(rawCursor);
    if (rawCursor && !cursor) return c.json({ error: 'Invalid cursor' }, 400);

    const base = `SELECT id, thread_id, bot_login, repo_full_name, kind, title, url,
                         number, state, body_md, meta_json, actions, github_event_id, created_at
                    FROM bot_messages WHERE thread_id = ?`;
    const rows = cursor
      ? await db
          .prepare(`${base} AND (created_at > ? OR (created_at = ? AND id > ?))
                     ORDER BY created_at ASC, id ASC LIMIT ?`)
          .bind(threadId, cursor.created_at, cursor.created_at, cursor.id, limit + 1)
          .all()
      : await db
          .prepare(`${base} ORDER BY created_at ASC, id ASC LIMIT ?`)
          .bind(threadId, limit + 1)
          .all();
    const all = rows.results ?? [];
    const page = all.slice(0, limit);
    const messages = page.map((m: any) => ({
      ...m,
      meta: parseJsonSafe(m.meta_json, {}),
      actions: parseJsonSafe(m.actions, []),
    }));
    const last = page[page.length - 1] as any;
    const next_cursor =
      all.length > limit && last
        ? encodeCursor({ created_at: Number(last.created_at), id: String(last.id) })
        : null;
    return c.json({ messages, next_cursor });
  });

  app.post('/bots/threads/:id/command', async (c: any) => {
    const userId = await authUserId(c);
    if (!userId) return c.json({ error: 'Unauthorized' }, 401);
    const limited = userRateLimited(c, 'command', userId, RATE_LIMITS.commandsPerMin);
    if (limited) return limited;
    const db = c.env.GITCHAT_D1 as D1Database;
    const threadId = c.req.param('id');
    const thread = await db
      .prepare('SELECT id, user_id, repo_id, repo_full_name, bot_login FROM bot_threads WHERE id = ?')
      .bind(threadId)
      .first<any>();
    if (!thread || String(thread.user_id) !== userId) {
      return c.json({ ok: false, code: 'not_found', message: 'Thread not found' }, 404);
    }
    const link = await db
      .prepare('SELECT id FROM user_repo_links WHERE user_id = ? AND repo_id = ? LIMIT 1')
      .bind(userId, thread.repo_id)
      .first();
    if (!link) {
      return c.json({ ok: false, code: 'not_linked', message: 'This repository is not linked to your account.' }, 403);
    }
    const body = await c.req.json().catch(() => ({}));
    const subHint = String((c.get('jwtUser') as any)?.sub ?? userId);
    const executor = new CommandExecutor(
      db,
      c.env,
      {
        id: String(thread.id),
        user_id: String(thread.user_id),
        repo_id: Number(thread.repo_id),
        repo_full_name: String(thread.repo_full_name),
        bot_login: String(thread.bot_login),
      },
      userId,
      subHint,
    );
    const outcome = await executor.execute(body ?? {});
    const serializedCard = outcome.card ? serializeStatusCard(outcome.card) : null;
    if (outcome.card) {
      pushToUserHub(c, userId, String(thread.id), serializedCard);
    }
    return c.json(
      { ...outcome.body, card: serializedCard },
      outcome.httpStatus as any,
    );
  });

  app.post('/bots/threads/:id/read', async (c: any) => {
    const userId = await authUserId(c);
    if (!userId) return c.json({ error: 'Unauthorized' }, 401);
    const db = c.env.GITCHAT_D1 as D1Database;
    const threadId = c.req.param('id');
    const owner = await db
      .prepare('SELECT user_id FROM bot_threads WHERE id = ?')
      .bind(threadId)
      .first<{ user_id: string }>();
    if (!owner || String(owner.user_id) !== userId) {
      return c.json({ error: 'Thread not found' }, 404);
    }
    await db
      .prepare('UPDATE bot_threads SET unread_count = 0, last_read_at = ? WHERE id = ?')
      .bind(Date.now(), threadId)
      .run();
    return c.json({ ok: true, thread_id: threadId, unread_count: 0 });
  });

  app.get('/bots/auth/url', async (c: any) => {
    const userId = await authUserId(c);
    if (!userId) return c.json({ error: 'Unauthorized' }, 401);
    const clientId = c.env.GITHUB_APP_CLIENT_ID as string | undefined;
    const stateSecret = (c.env.BOT_TOKEN_ENC_KEY ?? c.env.JWT_SECRET) as string | undefined;
    if (!clientId || !stateSecret) {
      return c.json({ error: 'GitHub App OAuth is not configured' }, 503);
    }
    const state = await signAppAuthState(stateSecret, userId);
    // The GitHub App only whitelists /auth/github/callback — bot_auth
    // state is routed there (see tryHandleBotAuthCallback in index.ts).
    const redirectUri = new URL('/auth/github/callback', c.req.url).toString();
    const url = new URL('https://github.com/login/oauth/authorize');
    url.searchParams.set('client_id', clientId);
    url.searchParams.set('redirect_uri', redirectUri);
    url.searchParams.set('state', state);
    return c.json({ url: url.toString(), authUrl: url.toString() });
  });

  app.get('/bots/repos', async (c: any) => {
    const userId = await authUserId(c);
    if (!userId) return c.json({ error: 'Unauthorized' }, 401);
    const db = c.env.GITCHAT_D1 as D1Database;

    // Live sync fallback: if the GitHub App was installed before
    // 0002_bots was migrated (or webhooks were missed), installations/
    // repos may not exist in D1 yet. Pull them from GitHub with the
    // user's token, upsert, then serve the merged local list.
    const subHint = String((c.get('jwtUser') as any)?.sub ?? userId);
    const token = await resolvePlaintextGitHubToken(
      db, c.env.BOT_TOKEN_ENC_KEY, userId, subHint,
    ).catch(() => null);
    let installationCount = 0;
    let installationRepoCount = 0;
    const discoveredRepoIds = new Set<number>();
    const installedOwnerLogins = new Set<string>();
    const linkable: Record<string, unknown>[] = [];
    if (token) {
      try {
        const gh = (path: string) =>
          fetch(`https://api.github.com${path}`, {
            headers: {
              Authorization: `Bearer ${token}`,
              Accept: 'application/vnd.github+json',
              'User-Agent': 'GitChat-Server',
            },
          });
        const instRes = await gh('/user/installations?per_page=100');
        if (instRes.ok) {
          const instData = (await instRes.json().catch(() => ({}))) as any;
          const installations: any[] = Array.isArray(instData?.installations)
            ? instData.installations : [];
          installationCount = installations.length;
          for (const inst of installations) {
            const installationId = Number(inst.id);
            if (!Number.isFinite(installationId)) continue;
            if (inst.account?.login) installedOwnerLogins.add(String(inst.account.login).toLowerCase());
            await upsertInstallation(db, {
              id: installationId,
              accountLogin: inst.account?.login ?? null,
              accountId: inst.account?.id != null ? Number(inst.account.id) : null,
              suspended: inst.suspended_at != null,
            });
            const reposRes = await gh(
              `/user/installations/${installationId}/repositories?per_page=100`,
            );
            if (!reposRes.ok) continue;
            const reposData = (await reposRes.json().catch(() => ({}))) as any;
            const repos: any[] = Array.isArray(reposData?.repositories)
              ? reposData.repositories : [];
            for (const repo of repos) {
              if (repo?.id == null || !repo?.full_name) continue;
              installationRepoCount += 1;
              discoveredRepoIds.add(Number(repo.id));
              await db
                .prepare(
                  `INSERT INTO user_repo_links (id, user_id, installation_id, repo_id, repo_full_name, added_at)
                   VALUES (?, ?, ?, ?, ?, ?)
                   ON CONFLICT(user_id, repo_id) DO UPDATE SET
                     installation_id = excluded.installation_id,
                     repo_full_name = excluded.repo_full_name`,
                )
                .bind(
                  crypto.randomUUID(), userId, installationId,
                  Number(repo.id), String(repo.full_name), Date.now(),
                )
                .run();
            }
          }
        }
        // Always merge the OAuth-token repo list: /user/installations only
        // returns installations for the App that issued the token, and an
        // installation may expose zero repositories (App authorized with
        // nothing selected). Every repo accessible via the user's stored
        // token is surfaced in `linkable` so "Link a repository" is never
        // empty when the user actually has repos. Installation-discovered
        // repos are already in `repos` (user_repo_links) and deduped here.
        // installationRepoCount is kept for diagnostics/future use.
        void installationRepoCount;
        {
          const reposRes = await gh(
            '/user/repos?per_page=100&sort=updated&affiliation=owner,collaborator,organization_member',
          );
          if (reposRes.ok) {
            const reposData = await reposRes.json().catch(() => [] as any);
            const repos: any[] = Array.isArray(reposData) ? reposData : [];
            for (const repo of repos) {
              if (repo?.id == null || !repo?.full_name) continue;
              if (discoveredRepoIds.has(Number(repo.id))) continue;
              const ownerLogin = String(repo.full_name).split('/')[0] ?? '';
              let resolvedInstallationId: number | null = null;
              try {
                const inst = await db
                  .prepare('SELECT id FROM installations WHERE lower(account_login) = lower(?) LIMIT 1')
                  .bind(ownerLogin)
                  .first<any>();
                if (inst?.id != null) resolvedInstallationId = Number(inst.id);
              } catch { /* installations table shape variant */ }
              linkable.push({
                id: '',
                user_id: userId,
                installation_id: resolvedInstallationId ?? 0,
                repo_id: Number(repo.id),
                repo_full_name: String(repo.full_name),
                added_at: 0,
                owner: ownerLogin,
                linked: false,
                app_installed: resolvedInstallationId != null,
              });
            }
          }
        }
      } catch { /* sync is best-effort; local rows below still served */ }
    }

    const rows = await db
      .prepare('SELECT id, user_id, installation_id, repo_id, repo_full_name, added_at FROM user_repo_links WHERE user_id = ? ORDER BY repo_full_name')
      .bind(userId)
      .all();
    const rawRows = (rows.results ?? []) as Record<string, unknown>[];
    const linkedIds = new Set(rawRows.map((r) => Number(r.repo_id)));
    const callerLogin = subHint.toLowerCase();
    const ownerOf = (fullName: unknown) => String(fullName ?? '').split('/')[0] ?? '';
    const byOwnerFirst = (a: Record<string, unknown>, b: Record<string, unknown>) => {
      const aOwn = ownerOf(a.repo_full_name).toLowerCase() === callerLogin ? 0 : 1;
      const bOwn = ownerOf(b.repo_full_name).toLowerCase() === callerLogin ? 0 : 1;
      if (aOwn !== bOwn) return aOwn - bOwn;
      return String(a.repo_full_name).toLowerCase().localeCompare(String(b.repo_full_name).toLowerCase());
    };
    const repos = rawRows
      .map((r) => {
        const owner = ownerOf(r.repo_full_name);
        const instId = r.installation_id != null ? Number(r.installation_id) : null;
        return {
          ...r,
          owner,
          linked: true,
          app_installed:
            (instId != null && instId !== 0) ||
            installedOwnerLogins.has(owner.toLowerCase()),
        };
      })
      .sort(byOwnerFirst);
    // Drop linkable entries already linked by numeric id (they are in repos).
    const unlinked = linkable.filter((e) => !linkedIds.has(Number(e.repo_id)));
    const sortedLinkable = unlinked.sort(byOwnerFirst);
    return c.json({
      ok: true,
      repos,
      linkable: sortedLinkable,
      // Alias so clients expecting the fallback shape find the OAuth list.
      repositories: sortedLinkable,
      installations: installationCount,
    });
  });

  app.post('/bots/repos/link', async (c: any) => {
    const userId = await authUserId(c);
    if (!userId) return c.json({ error: 'Unauthorized' }, 401);
    const limited = userRateLimited(c, 'link', userId, RATE_LIMITS.linksPerMin);
    if (limited) return limited;
    const body = await c.req.json().catch(() => ({}));
    const parsed = parseRepoLinkBody(body);
    if (!parsed) {
      return c.json({ error: 'repo_full_name (owner/repo) is required; repo_id must be a non-negative integer' }, 400);
    }
    const db = c.env.GITCHAT_D1 as D1Database;
    // Name-only links: resolve the numeric repo id from GitHub.
    let repoId = parsed.repoId;
    if (repoId <= 0) {
      const subHint = String((c.get('jwtUser') as any)?.sub ?? userId);
      const token = await resolvePlaintextGitHubToken(
        db, c.env.BOT_TOKEN_ENC_KEY, userId, subHint,
      ).catch(() => null);
      if (!token) {
        return c.json({ error: 'repo_id is required when no GitHub token is available to resolve repo_full_name' }, 400);
      }
      const ghRes = await fetch(`https://api.github.com/repos/${parsed.repoFullName}`, {
        headers: {
          Authorization: `Bearer ${token}`,
          Accept: 'application/vnd.github+json',
          'User-Agent': 'GitChat-Server',
        },
      }).catch(() => null);
      if (!ghRes?.ok) return c.json({ error: 'Could not resolve repo_full_name via GitHub' }, 502);
      const ghRepo = (await ghRes.json().catch(() => ({}))) as any;
      repoId = Number(ghRepo?.id);
      if (!Number.isInteger(repoId) || repoId <= 0) {
        return c.json({ error: 'Could not resolve repo_id for repo_full_name' }, 502);
      }
    }
    // installation_id omitted/0: resolve from D1 by owner login, else store
    // NULL (repo-only link; 0 would violate the installations FK).
    let installationId = parsed.installationId;
    if (installationId !== null) {
      const inst = await db
        .prepare('SELECT id FROM installations WHERE id = ?')
        .bind(installationId)
        .first();
      if (!inst) return c.json({ error: 'Installation not found' }, 404);
    } else {
      const ownerLogin = parsed.repoFullName.split('/')[0] ?? '';
      try {
        const inst = await db
          .prepare('SELECT id FROM installations WHERE lower(account_login) = lower(?) LIMIT 1')
          .bind(ownerLogin)
          .first<any>();
        if (inst?.id != null) installationId = Number(inst.id);
      } catch { /* best effort; repo-only link still persists */ }
    }
    parsed.installationId = installationId;
    parsed.repoId = repoId;
    const linkId = crypto.randomUUID();
    await ensureUserRepoLinksActiveColumn(db);
    await db
      .prepare(
        `INSERT INTO user_repo_links (id, user_id, installation_id, repo_id, repo_full_name, added_at, active)
         VALUES (?, ?, ?, ?, ?, ?, 1)
         ON CONFLICT(user_id, repo_id) DO UPDATE SET
           installation_id = COALESCE(excluded.installation_id, user_repo_links.installation_id),
           repo_full_name = excluded.repo_full_name,
           active = 1`,
      )
      .bind(linkId, userId, parsed.installationId, parsed.repoId, parsed.repoFullName, Date.now())
      .run();
    const row = await db
      .prepare('SELECT id, user_id, installation_id, repo_id, repo_full_name, added_at, active FROM user_repo_links WHERE user_id = ? AND repo_id = ?')
      .bind(userId, parsed.repoId)
      .first();
    // Seed bot threads immediately so Messages -> Bots is never empty for a
    // freshly linked repo. Best-effort: linking already succeeded.
    const subHint = String((c.get('jwtUser') as any)?.sub ?? userId);
    const backfill = await backfillRepoActivity(
      db, c.env.BOT_TOKEN_ENC_KEY, userId, subHint,
      parsed.repoId, parsed.repoFullName,
    ).catch((err) => {
      console.error('[bots] POST /bots/repos/link backfill failed', {
        userId, repoFullName: parsed.repoFullName, err,
      });
      return null;
    });
    return c.json({
      ok: true, link: row, backfill,
      ...(backfill === null ? { backfill_error: 'Backfill failed; threads will be seeded on next sync' } : {}),
    }, 201);
  });

  app.post('/bots/sync', async (c: any) => {
    const userId = await authUserId(c);
    if (!userId) return c.json({ error: 'Unauthorized' }, 401);
    const limited = userRateLimited(c, 'sync', userId, RATE_LIMITS.linksPerMin);
    if (limited) return limited;
    const db = c.env.GITCHAT_D1 as D1Database;
    await ensureUserRepoLinksActiveColumn(db);
    const subHint = String((c.get('jwtUser') as any)?.sub ?? userId);
    const rows = await db
      .prepare('SELECT repo_id, repo_full_name FROM user_repo_links WHERE user_id = ? AND active = 1 ORDER BY repo_full_name')
      .bind(userId)
      .all();
    const results: Record<string, unknown>[] = [];
    for (const link of (rows.results ?? []) as Record<string, unknown>[]) {
      let backfillError: string | null = null;
      const summary = await backfillRepoActivity(
        db, c.env.BOT_TOKEN_ENC_KEY, userId, subHint,
        Number(link.repo_id), String(link.repo_full_name),
      ).catch((err) => {
        backfillError = err instanceof Error ? err.message : String(err);
        console.error('[bots] POST /bots/sync backfill failed', {
          userId, repoFullName: link.repo_full_name, err,
        });
        return null;
      });
      results.push({
        repo_full_name: link.repo_full_name,
        repo_id: link.repo_id,
        created: summary?.created ?? 0,
        welcome: summary?.welcome ?? false,
        ...(backfillError ? { error: backfillError } : {}),
      });
    }
    return c.json({ ok: true, synced: results.length, results });
  });

  app.delete('/bots/repos/:id', async (c: any) => {
    const userId = await authUserId(c);
    if (!userId) return c.json({ error: 'Unauthorized' }, 401);
    const db = c.env.GITCHAT_D1 as D1Database;
    const res = await db
      .prepare('DELETE FROM user_repo_links WHERE user_id = ? AND (id = ? OR CAST(repo_id AS TEXT) = ?)')
      .bind(userId, c.req.param('id'), c.req.param('id'))
      .run();
    const removed = (res as any)?.meta?.changes ?? 0;
    if (!removed) return c.json({ error: 'Link not found' }, 404);
    return c.json({ ok: true, removed });
  });

  // ── Token revocation (sign-out): best-effort GitHub revoke, then delete ──
  app.post('/bots/tokens/revoke', async (c: any) => {
    const userId = await authUserId(c);
    if (!userId) return c.json({ error: 'Unauthorized' }, 401);
    const db = c.env.GITCHAT_D1 as D1Database;
    const subHint = String((c.get('jwtUser') as any)?.sub ?? userId);

    // Resolve the plaintext token BEFORE deleting the vault row (never logged).
    let plaintext: string | null = null;
    try {
      const row = await getBotTokenRow(db, userId);
      const key = c.env.BOT_TOKEN_ENC_KEY as string | undefined;
      if (row && key && row.encrypted_token) {
        plaintext = await decryptToken(key, row.encrypted_token as Uint8Array);
      }
    } catch { /* best effort */ }
    if (!plaintext) {
      try {
        const user = await db
          .prepare('SELECT github_access_token FROM users WHERE id = ? OR username = ? OR CAST(github_id AS TEXT) = ? LIMIT 1')
          .bind(userId, subHint, subHint)
          .first<any>();
        if (user?.github_access_token) plaintext = String(user.github_access_token);
      } catch { /* column may be absent */ }
    }

    const clientId = (c.env.GITHUB_APP_CLIENT_ID ?? c.env.GITHUB_APP_ID) as string | undefined;
    const clientSecret = (c.env.GITHUB_APP_CLIENT_SECRET ?? c.env.GITHUB_APP_PRIVATE_KEY) as string | undefined;
    if (plaintext && clientId && clientSecret) {
      try {
        const basic = btoa(`${clientId}:${clientSecret}`);
        await fetch('https://api.github.com/applications/' + encodeURIComponent(clientId) + '/token', {
          method: 'DELETE',
          headers: {
            Authorization: `Basic ${basic}`,
            Accept: 'application/vnd.github+json',
            'Content-Type': 'application/json',
            'User-Agent': 'GitChat-Server',
          },
          body: JSON.stringify({ access_token: plaintext }),
        });
      } catch { /* best effort: local deletion below is authoritative */ }
    }

    const res = await db
      .prepare('DELETE FROM bot_tokens WHERE user_id = ?')
      .bind(userId)
      .run();
    const revoked = (res as any)?.meta?.changes ?? 0;
    return c.json({ ok: true, revoked });
  });

  // ── Live bot pushes: JWT-verified upgrade forwarded to UserHub ────
  app.get('/ws/bots', async (c: any) => {
    const userId = await authUserId(c);
    if (!userId) return c.json({ error: 'Unauthorized' }, 401);
    if (c.req.header('Upgrade') !== 'websocket') {
      return c.json({ error: 'Expected WebSocket upgrade' }, 426);
    }
    const stub = c.env.USER_HUB.get(c.env.USER_HUB.idFromName(userId));
    const forwarded = new Request(
      `https://userhub/ws/bots?userId=${encodeURIComponent(userId)}`,
      { headers: { Upgrade: 'websocket' } },
    );
    return stub.fetch(forwarded);
  });
}
