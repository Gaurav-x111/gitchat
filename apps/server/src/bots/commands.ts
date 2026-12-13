// User -> GitHub Bot command execution (Phase 4).
// Commands run as the authenticated GitHub user (user-to-server token from
// bot_tokens, AES-256-GCM at rest; legacy users.github_access_token fallback).
// Dependabot merge/close are NATIVE PR API calls — the deprecated
// `@dependabot merge/close` PR comments (removed by GitHub in Jan 2026) are
// never posted. Every dispatched outcome lands in-thread as a status card.

import { decryptToken, encryptToken } from '../lib/crypto';
import { sanitizeMarkdown } from './sanitize';
import {
  getBotTokenRow, insertStatusMessage, updateBotToken,
  type BotThreadRow, type StoredBotMessage,
} from './store';

export interface CommandBody {
  command?: string;
  target_number?: number | null;
  run_id?: number | null;
  args?: Record<string, unknown> | null;
}

export interface CommandOutcome {
  httpStatus: number;
  body: { ok: boolean; code: string; message: string; card?: unknown };
  ok: boolean;
  code: string;
  message: string;
  card: StoredBotMessage | null;
}

type FetchFn = (input: string, init?: RequestInit) => Promise<Response>;

export interface CommandEnv {
  GITHUB_APP_ID?: string;
  GITHUB_APP_PRIVATE_KEY?: string;
  GITHUB_APP_CLIENT_SECRET?: string;
  BOT_TOKEN_ENC_KEY?: string;
}

const COMMAND_ALIASES: Record<string, string> = {
  follow_up_comment: 'ask_copilot',
  show_ignore_conditions: 'show_ignore',
  rerun: 'rerun_failed_jobs',
};

const MUTATING = new Set([
  'merge', 'squash_merge', 'close', 'reopen',
  'approve', 'request_changes', 'rerun_failed_jobs', 'assign_copilot',
]);
const COMMENT_TIER = new Set([
  'rebase', 'recreate', 'ignore_major', 'ignore_minor',
  'ignore_dependency', 'show_ignore', 'ask_copilot', 'comment',
]);

const DEPENDABOT_COMMENTS: Record<string, string> = {
  rebase: '@dependabot rebase',
  recreate: '@dependabot recreate',
  ignore_major: '@dependabot ignore this major version',
  ignore_minor: '@dependabot ignore this minor version',
  ignore_dependency: '@dependabot ignore this dependency',
  show_ignore: '@dependabot show ignore conditions',
};

function allowedForBot(botLogin: string, command: string): boolean {
  const prNative = new Set(['merge', 'squash_merge', 'close', 'reopen', 'comment']);
  switch (botLogin) {
    case 'dependabot[bot]':
      return command in DEPENDABOT_COMMENTS || prNative.has(command);
    case 'copilot-swe-agent[bot]':
      return ['assign_copilot', 'ask_copilot', 'approve'].includes(command) || prNative.has(command);
    case 'renovate[bot]':
      return command === 'rebase' || ['approve'].includes(command) || prNative.has(command);
    case 'github-actions[bot]':
      return ['rerun_failed_jobs', 'approve', 'request_changes'].includes(command) || prNative.has(command);
    default:
      return MUTATING.has(command) || COMMENT_TIER.has(command);
  }
}

const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));

interface GithubRepoPerms { admin?: boolean; push?: boolean; triage?: boolean; maintain?: boolean }

export class CommandExecutor {
  constructor(
    private db: D1Database,
    private env: CommandEnv,
    private thread: BotThreadRow,
    private userId: string,
    private subHint: string,
    private fetchFn: FetchFn = (input, init) => fetch(input, init),
  ) {}

  private async outcome(
    httpStatus: number, code: string, message: string,
    opts: { card?: boolean; meta?: Record<string, unknown> } = {},
  ): Promise<CommandOutcome> {
    let card: StoredBotMessage | null = null;
    if (opts.card) {
      card = await insertStatusMessage(this.db, this.thread, {
        title: message,
        state: httpStatus < 300 ? 'success' : 'error',
        meta: { code, http_status: httpStatus, ...(opts.meta ?? {}) },
      });
    }
    return {
      httpStatus, ok: httpStatus < 300, code, message, card,
      body: { ok: httpStatus < 300, code, message, ...(card ? { card } : {}) },
    };
  }

  // ── Token resolution / refresh ─────────────────────────────────────
  private async refreshAccessToken(
    tokenRowId: string,
    refreshEncrypted: Uint8Array,
  ): Promise<string | null> {
    const key = this.env.BOT_TOKEN_ENC_KEY;
    const clientId = this.env.GITHUB_APP_ID;
    const clientSecret =
      this.env.GITHUB_APP_CLIENT_SECRET ?? this.env.GITHUB_APP_PRIVATE_KEY;
    if (!key || !clientId || !clientSecret) return null;
    try {
      const refreshToken = await decryptToken(key, refreshEncrypted);
      const res = await this.fetchFn('https://github.com/login/oauth/access_token', {
        method: 'POST',
        headers: { Accept: 'application/json', 'Content-Type': 'application/json' },
        body: JSON.stringify({
          client_id: clientId,
          client_secret: clientSecret,
          grant_type: 'refresh_token',
          refresh_token: refreshToken,
        }),
      });
      if (!res.ok) return null;
      const data = (await res.json().catch(() => ({}))) as any;
      if (!data?.access_token) return null;
      const newAccess = String(data.access_token);
      const newRefresh = data.refresh_token ? String(data.refresh_token) : null;
      const expiresAt = data.expires_in
        ? Date.now() + Number(data.expires_in) * 1000
        : null;
      const encAccess = await encryptToken(key, newAccess);
      const encRefresh = newRefresh ? await encryptToken(key, newRefresh) : null;
      await updateBotToken(this.db, tokenRowId, encAccess, encRefresh, expiresAt);
      return newAccess;
    } catch {
      return null; // never log token material
    }
  }

  /** Returns { token, tokenRowId, refreshEncrypted } or null when unconnected. */
  private async resolveToken(): Promise<{
    token: string;
    tokenRowId: string | null;
    refreshEncrypted: Uint8Array | null;
  } | null> {
    const key = this.env.BOT_TOKEN_ENC_KEY;
    const row = await getBotTokenRow(this.db, this.userId).catch(() => null);
    if (row && key && row.encrypted_token) {
      let refreshEncrypted = row.refresh_token_encrypted as Uint8Array | null;
      const expired = row.expires_at != null && row.expires_at <= Date.now();
      if (expired && refreshEncrypted) {
        const refreshed = await this.refreshAccessToken(row.id, refreshEncrypted);
        if (refreshed) {
          return { token: refreshed, tokenRowId: row.id, refreshEncrypted };
        }
        return null; // expired + refresh failed: surface as 401, never use stale
      }
      try {
        const token = await decryptToken(key, row.encrypted_token as Uint8Array);
        return { token, tokenRowId: row.id, refreshEncrypted };
      } catch {
        return null;
      }
    }
    // Legacy fallback: OAuth token stored on users at sign-in.
    try {
      const user = await this.db
        .prepare(
          'SELECT github_access_token FROM users WHERE id = ? OR username = ? OR CAST(github_id AS TEXT) = ? LIMIT 1',
        )
        .bind(this.userId, this.subHint, this.subHint)
        .first<any>();
      const legacy = user?.github_access_token;
      if (legacy) return { token: String(legacy), tokenRowId: null, refreshEncrypted: null };
    } catch { /* column absent in some dev DBs */ }
    return null;
  }

  // ── GitHub call with bounded 5xx retry + one-shot 401 refresh ──────
  private async githubCall(
    resolved: { token: string; tokenRowId: string | null; refreshEncrypted: Uint8Array | null },
    method: string,
    path: string,
    body?: unknown,
  ): Promise<{ status: number; data: any }> {
    let refreshed = false;
    for (let attempt = 0; attempt < 3; attempt++) {
      const res = await this.fetchFn(`https://api.github.com${path}`, {
        method,
        headers: {
          Authorization: `Bearer ${resolved.token}`,
          Accept: 'application/vnd.github+json',
          'User-Agent': 'GitChat-Server',
          ...(body !== undefined ? { 'Content-Type': 'application/json' } : {}),
        },
        ...(body !== undefined ? { body: JSON.stringify(body) } : {}),
      });
      const data = await res.json().catch(() => null);
      if (res.status === 401 && !refreshed && resolved.tokenRowId && resolved.refreshEncrypted) {
        refreshed = true;
        const fresh = await this.refreshAccessToken(
          resolved.tokenRowId, resolved.refreshEncrypted,
        );
        if (fresh) {
          resolved.token = fresh;
          continue; // retry once with the new token (attempt counts toward cap)
        }
      }
      if ([502, 503, 504].includes(res.status) && attempt < 2) {
        const backoff = 100 * 2 ** attempt;
        await sleep(backoff * (0.75 + Math.random() * 0.5)); // ±25% jitter
        continue;
      }
      return { status: res.status, data };
    }
    return { status: 503, data: null };
  }

  private mapGithubError(status: number, data: any, command: string, targetLabel: string) {
    const ghMessage = typeof data?.message === 'string' ? data.message : '';
    switch (status) {
      case 401:
        return { code: 'unauthorized', message: 'GitHub authorization expired or revoked. Reconnect GitHub and try again.' };
      case 403:
        if (/rate limit/i.test(ghMessage)) {
          return { code: 'rate_limited', message: 'GitHub rate limit reached. Try again shortly.' };
        }
        return { code: 'forbidden', message: `GitHub denied that action on ${targetLabel} (403). You may not have permission.` };
      case 404:
        return { code: 'not_found', message: `That item was not found on GitHub (404) for ${command} on ${targetLabel}. It may have been deleted.` };
      case 422:
        return { code: 'unprocessable', message: `GitHub could not apply that action on ${targetLabel} (422) — likely a merge conflict or invalid state.` };
      case 429:
        return { code: 'rate_limited', message: 'GitHub rate limit reached. Try again shortly.' };
      default:
        return { code: 'github_error', message: `GitHub returned an unexpected error (${status}) for ${command} on ${targetLabel}.` };
    }
  }

  // ── Main entry ─────────────────────────────────────────────────────
  async execute(rawBody: CommandBody): Promise<CommandOutcome> {
    const command = COMMAND_ALIASES[String(rawBody.command ?? '').trim()] ??
      String(rawBody.command ?? '').trim();
    const args = (rawBody.args ?? {}) as Record<string, unknown>;
    const targetNumber =
      rawBody.target_number != null ? Number(rawBody.target_number) : null;
    const runId = rawBody.run_id != null ? Number(rawBody.run_id) : Number(args.run_id ?? 0) || null;
    const botLogin = this.thread.bot_login;
    const [owner, repoName] = String(this.thread.repo_full_name).split('/');
    const targetLabel = targetNumber
      ? `${this.thread.repo_full_name} #${targetNumber}`
      : this.thread.repo_full_name;
    const metaCtx = { command, target_number: targetNumber, run_id: runId, bot_login: botLogin };

    if (!command || (!MUTATING.has(command) && !COMMENT_TIER.has(command))) {
      return this.outcome(400, 'unknown_command', `Unknown command “${command}”.`, { meta: metaCtx });
    }
    if (!allowedForBot(botLogin, command)) {
      return this.outcome(400, 'command_not_supported',
        `Command “${command}” is not supported for ${botLogin}.`, { meta: metaCtx });
    }
    if (!owner || !repoName) {
      return this.outcome(400, 'bad_thread', 'Thread is missing its repository.', { meta: metaCtx });
    }

    // Argument validation (before any GitHub call).
    const sanitizeText = (v: unknown): string =>
      sanitizeMarkdown(typeof v === 'string' ? v : '')?.trim() ?? '';
    let instruction = '';
    let commentBody = '';
    let reviewBody = '';
    if (command === 'ask_copilot') {
      instruction = sanitizeText(args.instruction ?? args.body ?? args.text ?? '');
      if (!instruction) {
        return this.outcome(400, 'missing_instruction', 'Type an instruction for Copilot first.', { meta: metaCtx });
      }
    }
    if (command === 'comment') {
      commentBody = sanitizeText(args.body ?? args.text ?? '');
      if (!commentBody) {
        return this.outcome(400, 'missing_body', 'Comment text is required.', { meta: metaCtx });
      }
    }
    if (command === 'request_changes') {
      reviewBody = sanitizeText(args.body ?? '');
      if (!reviewBody) {
        return this.outcome(400, 'missing_body', 'Feedback is required when requesting changes.', { meta: metaCtx });
      }
    }
    if (command === 'rerun_failed_jobs' && !runId) {
      return this.outcome(400, 'missing_run_id', 'No workflow run to re-run.', { meta: metaCtx });
    }
    if (command !== 'rerun_failed_jobs' && !targetNumber) {
      return this.outcome(400, 'missing_target', 'No pull request or issue selected for this command.', { meta: metaCtx });
    }

    const resolved = await this.resolveToken();
    if (!resolved) {
      return this.outcome(401, 'no_token',
        'GitHub is not connected for this account. Reconnect GitHub and try again.',
        { card: true, meta: metaCtx });
    }

    // Repo permission check.
    const repoRes = await this.githubCall(resolved, 'GET', `/repos/${owner}/${repoName}`);
    if (repoRes.status < 200 || repoRes.status >= 300) {
      const mapped = this.mapGithubError(repoRes.status, repoRes.data, command, this.thread.repo_full_name);
      return this.outcome(repoRes.status, mapped.code, mapped.message, { card: true, meta: metaCtx });
    }
    const perms: GithubRepoPerms = repoRes.data?.permissions ?? {};
    const isMutating = MUTATING.has(command);
    const allowed = isMutating
      ? Boolean(perms.push || perms.maintain || perms.admin)
      : Boolean(perms.triage || perms.push || perms.maintain || perms.admin);
    if (!allowed) {
      return this.outcome(403, 'forbidden',
        `You don't have permission to run “${command}” on ${this.thread.repo_full_name}.`,
        { card: true, meta: metaCtx });
    }

    // Dispatch plan.
    const base = `/repos/${owner}/${repoName}`;
    let method = 'POST';
    let path = '';
    let body: unknown;
    let successMessage = '';
    if (command === 'merge' || command === 'squash_merge') {
      method = 'PUT';
      path = `${base}/pulls/${targetNumber}/merge`;
      body = { merge_method: command === 'merge' ? 'merge' : 'squash' };
      successMessage = command === 'merge' ? `Merged PR #${targetNumber}` : `Squash-merged PR #${targetNumber}`;
    } else if (command === 'close' || command === 'reopen') {
      method = 'PATCH';
      path = `${base}/pulls/${targetNumber}`;
      body = { state: command === 'close' ? 'closed' : 'open' };
      successMessage = command === 'close' ? `Closed #${targetNumber}` : `Reopened #${targetNumber}`;
    } else if (command === 'approve' || command === 'request_changes') {
      path = `${base}/pulls/${targetNumber}/reviews`;
      body = command === 'approve'
        ? { event: 'APPROVE', body: sanitizeText(args.body) || 'Approved via GitChat' }
        : { event: 'REQUEST_CHANGES', body: reviewBody };
      successMessage = command === 'approve' ? `Approved PR #${targetNumber}` : `Requested changes on PR #${targetNumber}`;
    } else if (command === 'rerun_failed_jobs') {
      path = `${base}/actions/runs/${runId}/rerun-failed-jobs`;
      body = {};
      successMessage = `Re-run requested for failed jobs in run ${runId}`;
    } else if (command === 'assign_copilot') {
      path = `${base}/issues/${targetNumber}/assignees`;
      body = {
        assignees: ['copilot-swe-agent[bot]'],
        ...(args.agent_assignment ? { agent_assignment: args.agent_assignment } : {}),
      };
      successMessage = `Assigned Copilot to #${targetNumber}`;
    } else if (command === 'ask_copilot') {
      path = `${base}/issues/${targetNumber}/comments`;
      body = { body: `@copilot ${instruction}` };
      successMessage = `Sent instruction to Copilot on #${targetNumber}`;
    } else if (command === 'comment') {
      path = `${base}/issues/${targetNumber}/comments`;
      body = { body: commentBody };
      successMessage = `Comment posted on #${targetNumber}`;
    } else if (botLogin === 'renovate[bot]' && command === 'rebase') {
      path = `${base}/issues/${targetNumber}/comments`;
      body = { body: '@renovate rebase' };
      successMessage = `Dispatched @renovate rebase on #${targetNumber}`;
    } else if (command in DEPENDABOT_COMMENTS) {
      path = `${base}/issues/${targetNumber}/comments`;
      body = { body: DEPENDABOT_COMMENTS[command] };
      successMessage = `Dispatched ${DEPENDABOT_COMMENTS[command]} on #${targetNumber}`;
    } else {
      return this.outcome(400, 'command_not_supported', `Command “${command}” is not supported for ${botLogin}.`, { meta: metaCtx });
    }

    const res = await this.githubCall(resolved, method, path, body);
    if (res.status < 200 || res.status >= 300) {
      const mapped = this.mapGithubError(res.status, res.data, command, targetLabel);
      return this.outcome(res.status, mapped.code, mapped.message, { card: true, meta: metaCtx });
    }
    return this.outcome(200, 'ok', successMessage, { card: true, meta: metaCtx });
  }
}

export function serializeStatusCard(card: StoredBotMessage): Record<string, unknown> {
  return {
    id: card.id,
    thread_id: card.threadId,
    repo_id: card.repoId,
    bot_login: card.botLogin,
    repo_full_name: card.repoFullName,
    kind: card.kind,
    title: card.title,
    url: card.url,
    number: card.number,
    state: card.state,
    body_md: card.bodyMd,
    meta_json: JSON.stringify(card.meta),
    meta: card.meta,
    actions: card.actions,
    github_event_id: card.githubEventId || null,
    created_at: card.createdAt,
  };
}
