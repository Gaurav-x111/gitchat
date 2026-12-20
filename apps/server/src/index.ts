//! Minimal GitChat Cloudflare Worker server
import { Hono } from 'hono';
import { registerBotRoutes, tryHandleBotAuthCallback } from './bots/routes';
import { checkRateLimit } from './bots/rate_limit';
import { resolveDbUserId } from './bots/store';
import { secretsEqual } from './lib/crypto';
import { isPrivateHostname } from './bots/sanitize';
import { sendPushToUser } from './push';
import { resolveIceServers } from './ice';
import { fetchGifs } from './gif';
import {
  ensureNotificationSchema, createNotification, notificationView,
  queryNotifications, unreadNotificationCount, eventPushPayload, notificationFilterClause,
  type NotificationInput,
} from './notifications';

export interface Env {
  GITCHAT_D1: D1Database;
  JWT_SECRET: string;
  GITHUB_CLIENT_ID: string;
  GITHUB_CLIENT_SECRET: string;
  MOCK_MODE: string;
  CALL_ROOM: DurableObjectNamespace;
  USER_HUB: DurableObjectNamespace;
  GITHUB_APP_WEBHOOK_SECRET?: string;
  BOT_TOKEN_ENC_KEY?: string;
  GITHUB_APP_ID?: string;
  GITHUB_APP_PRIVATE_KEY?: string;
  GITHUB_APP_CLIENT_SECRET?: string;
  GITHUB_APP_CLIENT_ID?: string;
  TURN_PROVIDER?: string;
  TURN_URLS?: string;
  TURN_USERNAME?: string;
  TURN_CREDENTIAL?: string;
  METERED_DOMAIN?: string;
  METERED_API_KEY?: string;
  TURN_KEY_ID?: string;
  TURN_KEY_API_TOKEN?: string;
  GIF_PROVIDER?: string;
  GIF_API_KEY?: string;
  FIREBASE_SERVICE_ACCOUNT_JSON?: string;
}

const app = new Hono<{Bindings: Env}>();

//! ---------- Base64url helpers (no btoa/atob dependency) ----------
const BASE64URL_CHARS = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_';
const STD_CHARS = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
const CHAR_MAP: Record<string, number> = {};
for (let i = 0; i < STD_CHARS.length; i++) CHAR_MAP[STD_CHARS[i]] = i;

function base64urlEncode(bytes: Uint8Array): string {
  let out = '';
  for (let i = 0; i < bytes.length; i += 3) {
    const b0 = bytes[i];
    const b1 = bytes[i + 1] ?? 0;
    const b2 = bytes[i + 2] ?? 0;
    const triple = (b0 << 16) | (b1 << 8) | b2;
    out += BASE64URL_CHARS[(triple >> 18) & 0x3f];
    out += BASE64URL_CHARS[(triple >> 12) & 0x3f];
    out += BASE64URL_CHARS[(triple >> 6) & 0x3f];
    out += BASE64URL_CHARS[triple & 0x3f];
  }
  const pad = bytes.length % 3;
  if (pad === 1) out = out.slice(0, -2);
  else if (pad === 2) out = out.slice(0, -1);
  return out;
}

function base64urlDecode(str: string): Uint8Array {
  const s = str.replace(/-/g, '+').replace(/_/g, '/');
  const padded = s + '='.repeat((4 - s.length % 4) % 4);
  const bytes: number[] = [];
  for (let i = 0; i < padded.length; i += 4) {
    const c0 = CHAR_MAP[padded[i]];
    const c1 = CHAR_MAP[padded[i + 1]];
    const c2 = CHAR_MAP[padded[i + 2]];
    const c3 = CHAR_MAP[padded[i + 3]];
    const triple = (c0 << 18) | (c1 << 12) | (c2 << 6) | c3;
    bytes.push((triple >> 16) & 0xff);
    if (padded[i + 2] !== '=') bytes.push((triple >> 8) & 0xff);
    if (padded[i + 3] !== '=') bytes.push(triple & 0xff);
  }
  return new Uint8Array(bytes);
}

//! ---------- HS256 JWT (Web Crypto) ----------
async function importHmacKey(secret: string, ops: string[]): Promise<CryptoKey> {
  return crypto.subtle.importKey('raw', new TextEncoder().encode(secret), { name: 'HMAC', hash: 'SHA-256' }, false, ops);
}

async function signJwt(payload: Record<string, unknown>, secret: string): Promise<string> {
  const enc = (o: unknown) => base64urlEncode(new Uint8Array(new TextEncoder().encode(JSON.stringify(o)).buffer));
  const signingInput = `${enc({ alg: 'HS256', typ: 'JWT' })}.${enc(payload)}`;
  const key = await importHmacKey(secret, ['sign']);
  const sig = await crypto.subtle.sign('HMAC', key, new TextEncoder().encode(signingInput));
  return `${signingInput}.${base64urlEncode(new Uint8Array(sig as ArrayBuffer))}`;
}

async function verifyJwt(token: string, secret: string): Promise<Record<string, unknown> | null> {
  try {
    const parts = token.split('.');
    if (parts.length !== 3) return null;
    const [h64, p64, s64] = parts;
    const signingInput = `${h64}.${p64}`;
    const key = await importHmacKey(secret, ['verify']);
    const ok = await crypto.subtle.verify('HMAC', key, base64urlDecode(s64), new TextEncoder().encode(signingInput));
    if (!ok) return null;
    // Defense in depth: recomputed signature must also match under the
    // constant-time comparator (guards any non-constant-time verify path).
    const signKey = await importHmacKey(secret, ['sign']);
    const expected = base64urlEncode(new Uint8Array(
      await crypto.subtle.sign('HMAC', signKey, new TextEncoder().encode(signingInput)) as ArrayBuffer,
    ));
    if (!secretsEqual(expected, s64)) return null;
    const payload = JSON.parse(new TextDecoder().decode(base64urlDecode(p64)));
    if (typeof payload.exp === 'number' && Date.now() >= payload.exp * 1000) return null;
    return payload;
  } catch {
    return null;
  }
}

function extractToken(c: any): string | null {
  const auth = c.req.header('Authorization');
  if (auth && auth.startsWith('Bearer ')) return auth.slice(7);
  const t = new URL(c.req.url).searchParams.get('token');
  if (t) return t;
  return null;
}

function getJwtUser(c: any): Record<string, unknown> | null {
  return c.get('jwtUser');
}

//! ---------- Middleware (security headers FIRST, applies to every response) ----------
app.use('*', async (c, next) => {
  c.header('X-Content-Type-Options', 'nosniff');
  c.header('X-Frame-Options', 'DENY');
  c.header('Referrer-Policy', 'no-referrer');
  c.header('Strict-Transport-Security', 'max-age=31536000; includeSubDomains');
  c.header('Content-Security-Policy', "default-src 'self'");
  c.header('Access-Control-Allow-Origin', '*');
  c.header('Access-Control-Allow-Methods', 'GET,POST,PUT,DELETE,OPTIONS');
  c.header('Access-Control-Allow-Headers', 'Content-Type,Authorization,X-User-Id,X-Hub-Signature-256');
  if (c.req.method === 'OPTIONS') return new Response(null, { status: 204 });
  await next();
});

//! ---------- Sliding-window rate limiting (per-isolate burst guard) ----------
// Reuses the bots limiter (bots/rate_limit.ts): 429 + Retry-After when a
// bucket exceeds its per-minute budget. Keys prefer the authenticated
// JWT subject, then the caller IP, so one abuser cannot exhaust a
// shared NAT bucket for everyone behind it.
function rateLimitKey(c: any): string {
  const jwtUser = getJwtUser(c);
  const sub = jwtUser?.sub != null ? String(jwtUser.sub) : '';
  if (sub) return `u:${sub.toLowerCase()}`;
  const ip = c.req.header('CF-Connecting-IP')
    ?? c.req.header('X-Forwarded-For')?.split(',')[0]?.trim()
    ?? 'unknown';
  return `ip:${ip}`;
}

function makeRateLimitMiddleware(bucket: string, limit: number) {
  return async (c: any, next: any) => {
    const result = checkRateLimit(bucket, rateLimitKey(c), limit, 60_000);
    if (!result.allowed) {
      c.header('Retry-After', String(result.retryAfterSec));
      return c.json({ error: 'Too many requests. Please retry shortly.' }, 429);
    }
    await next();
  };
}

app.use('/auth/*', makeRateLimitMiddleware('auth', 60));
app.use('/messages', makeRateLimitMiddleware('messages', 300));
app.use('/messages/*', makeRateLimitMiddleware('messages', 300));
app.use('/inbox', makeRateLimitMiddleware('messages', 300));
app.use('/inbox/*', makeRateLimitMiddleware('messages', 300));
app.use('/media/upload', makeRateLimitMiddleware('media-upload', 60));
app.use('/calls/*', makeRateLimitMiddleware('calls', 300));
app.use('/posts/*', makeRateLimitMiddleware('posts', 300));
app.use('/explore/posts', makeRateLimitMiddleware('posts', 300));
/** Persist a notification (guards in createNotification) then fan out to the
 * recipient's live hub + best-effort FCM push. Never throws into callers. */
async function emitNotification(c: any, db: D1Database | undefined, input: NotificationInput): Promise<string | null> {
  try {
    const created = await createNotification(db, input);
    if (!created?.id || created.deduped) return created?.id ? String(created.id) : null;
    const recipient = String(input.recipientId);
    // Resolve the view for live unread counters/cards (actor avatar included).
    let view: Record<string, unknown> | null = null;
    try {
      const row = await db!.prepare(
        `SELECT n.*, u.username AS actor_username, u.avatar_url AS actor_avatar
           FROM notifications n LEFT JOIN users u ON u.id = n.actor_id
          WHERE n.id = ? LIMIT 1`,
      ).bind(String(created.id)).first<any>();
      if (row) view = notificationView(row);
    } catch { /* fall through to minimal frame */ }
    if (c?.env?.USER_HUB) {
      const frame = { type: 'notification.new', notification: view ?? { id: created.id, ...eventPushPayload(input, String(created.id)) } };
      try {
        const pending = notifyHub(c.env, recipient, frame);
        try { c.executionCtx?.waitUntil(pending); } catch { void pending; }
      } catch { /* hub offline */ }
    }
    const pushData = eventPushPayload(input, String(created.id));
    const actorAvatar = String((view?.actor_avatar as string | undefined) ?? '');
    if (actorAvatar) pushData.actorAvatar = actorAvatar;
    try {
      const pending = sendPushToUser(c.env, db, recipient, pushData, { ttl: '2419200s' }).catch(() => undefined);
      try { c.executionCtx?.waitUntil(pending); } catch { void pending; }
    } catch { /* push is best-effort */ }
    return String(created.id);
  } catch (err) {
    console.error('[notifications] emit failed', err);
    return null;
  }
}

app.use('/explore/posts/*', makeRateLimitMiddleware('posts', 300));
app.use('/link-preview', makeRateLimitMiddleware('link-preview', 60));
app.use('/links/*', makeRateLimitMiddleware('link-preview', 60));
app.use('/gifs/*', makeRateLimitMiddleware('gifs', 60));

//! ---------- Strict JWT auth middleware ----------
const jwtAuthMiddleware = async (c: any, next: any) => {
  const mock = c.env.MOCK_MODE === 'true';
  if (!mock) {
    const token = extractToken(c);
    if (!token) return c.json({ error: 'Unauthorized' }, 401);
    const payload = await verifyJwt(token, c.env.JWT_SECRET);
    if (!payload) return c.json({ error: 'Unauthorized' }, 401);
    c.set('jwtUser', payload);
  } else {
    c.set('jwtUser', { sub: c.req.header('X-User-Id') || 'devuser' });
  }
  await next();
};

//! ---------- Optional auth middleware (sets jwtUser if valid token present, otherwise allows access) ----------
const optionalAuthMiddleware = async (c: any, next: any) => {
  const mock = c.env.MOCK_MODE === 'true';
  if (!mock) {
    const token = extractToken(c);
    if (token) {
      const payload = await verifyJwt(token, c.env.JWT_SECRET);
      if (payload) {
        c.set('jwtUser', payload);
      }
    }
  } else {
    c.set('jwtUser', { sub: c.req.header('X-User-Id') || 'devuser' });
  }
  await next();
};

//! ---------- Health (public, no auth) ----------
app.get('/health', async (c) => {
  return c.json({ ok: true });
});

//! ---------- GitHub OAuth callback relay ----------
app.get('/auth/github/callback', async (c) => {
  // GitHub App bot_auth flow lands here (the App's only whitelisted
  // redirect URI); signed bot state is handled before the loopback relay.
  const botHandled = await tryHandleBotAuthCallback(c);
  if (botHandled) return botHandled;
  const { searchParams } = new URL(c.req.url);
  const code = searchParams.get('code');
  const state = searchParams.get('state');
  if (!code) return c.json({ error: 'Missing code from GitHub' }, 400);

  // Parse state in the form <port>::<nonce> (Linux) or <port>:<nonce>.
  const match = /^(\d{4,5})::?([0-9a-fA-F]{16,128})$/.exec(state ?? '');
  if (!match) return c.json({ error: 'Invalid OAuth state (possible CSRF).' }, 400);

  const port = parseInt(match[1], 10);
  if (port < 1024 || port > 65535) {
    return c.json({ error: 'Invalid OAuth state (port out of range).' }, 400);
  }

  const redirectTarget =
    'http://127.0.0.1:' +
    port +
    '/callback?code=' +
    encodeURIComponent(code) +
    '&state=' +
    encodeURIComponent(state ?? '');
  return c.redirect(redirectTarget, 302);
});

//! ---------- GitHub OAuth dev login (disabled in production) ----------
app.post('/auth/dev', async (c) => {
  if (c.env.MOCK_MODE !== 'true') return c.json({ error: 'Forbidden' }, 403);
  const body = await c.req.json().catch(() => ({}));
  const username = body?.username || 'devuser';
  const token = await signJwt({ sub: username }, c.env.JWT_SECRET);
  return c.json({ token, user: { username } });
});

//! ---------- GitHub OAuth token exchange (real in production) ----------
app.post('/auth/github', async (c) => {
  try {
    const body = await c.req.json().catch(() => ({}));
    const { code, redirect_uri } = body;
    const db = c.env.GITCHAT_D1;

    if (c.env.MOCK_MODE === 'true') {
      return c.json({ success: !!code, user: { username: body?.username || 'mockuser' } });
    }

    const clientId = c.env.GITHUB_CLIENT_ID;
    const clientSecret = c.env.GITHUB_CLIENT_SECRET;
    const tokenRes = await fetch('https://github.com/login/oauth/access_token', {
      method: 'POST',
      headers: { Accept: 'application/json', 'Content-Type': 'application/json' },
      body: JSON.stringify({ client_id: clientId, client_secret: clientSecret, code, redirect_uri }),
})
    const data = (await tokenRes.json()) as Record<string, unknown>;
    if (data.error || !data.access_token) {
      return c.json({ error: data.error_description || 'Failed to exchange code with GitHub' }, 400);
    }
    const accessToken = String(data.access_token);

    const userRes = await fetch('https://api.github.com/user', {
      headers: {
        Authorization: `Bearer ${accessToken}`,
        'User-Agent': 'GitChat-Server',
        Accept: 'application/vnd.github+json',
      },
})
    const user = (await userRes.json()) as Record<string, unknown>;
    if (!user || !user.login) {
      return c.json({ error: 'Failed to fetch GitHub user profile' }, 400);
    }

    // Upsert user in D1 with idempotent schema migration + persist GitHub token
    try {
      if (db) {
        await db.prepare(
          'CREATE TABLE IF NOT EXISTS users (id INTEGER PRIMARY KEY AUTOINCREMENT, github_id INTEGER NOT NULL UNIQUE, username TEXT UNIQUE, avatar_url TEXT)'
        ).run();
        const migrations = [
          'ALTER TABLE users ADD COLUMN display_name TEXT',
          'ALTER TABLE users ADD COLUMN iroh_node_id TEXT',
          'ALTER TABLE users ADD COLUMN public_key TEXT',
          'ALTER TABLE users ADD COLUMN mlkem768_public_key_b64 TEXT',
          'ALTER TABLE users ADD COLUMN created_at INTEGER',
          'ALTER TABLE users ADD COLUMN github_access_token TEXT',
          'ALTER TABLE users ADD COLUMN last_seen INTEGER',
        ];
        for (const sql of migrations) {
          try {
            await db.prepare(sql).run();
          } catch {
            // Column already exists; ignore duplicate column errors
          }
        }
        // id + created_at are NOT NULL in the 0001 schema; omitting them made
        // this upsert fail silently (caught above) so no D1 user row existed
        // and every JWT-owner route (Explore mutations, /github/*) then 401'd
        // or reported "GitHub token not stored". On re-auth the existing id
        // is preserved (not overwritten by the fresh uuid).
        await db.prepare(
          'INSERT INTO users (id, github_id, username, avatar_url, github_access_token, created_at, last_seen) VALUES (?, ?, ?, ?, ?, ?, ?) ' +
          'ON CONFLICT(github_id) DO UPDATE SET username=excluded.username, avatar_url=excluded.avatar_url, github_access_token=excluded.github_access_token, last_seen=excluded.last_seen'
        ).bind(crypto.randomUUID(), user.id, user.login, user.avatar_url ?? null, accessToken, Date.now(), Date.now()).run();
      }
    } catch (dbErr) {
      console.error('[auth/github] D1 upsert failed:', dbErr);
    }

    const token = await signJwt({ sub: user.login, github_id: user.id }, c.env.JWT_SECRET);
    return c.json({
      token,
      user: {
        username: user.login,
        github_id: user.id,
        avatar_url: user.avatar_url,
        display_name: user.name ?? null,
      },
    });
  } catch (err) {
    return c.json(
      { error: 'GitHub sign-in failed: ' + (err as Error).message },
      500,
    );
  }
});

//! ---------- Current-user info incl. stored GitHub token (JWT owner only) ----------
//! Lets the signed-in client hydrate its direct api.github.com calls with
//! the user's own OAuth token (stored server-side at sign-in) instead of
//! burning the unauthenticated per-IP rate limit. Never exposed unauthenticated.
app.get('/auth/me', jwtAuthMiddleware, async (c) => {
  const jwtUser = getJwtUser(c);
  const sub = String(jwtUser?.sub ?? '');
  const githubId = jwtUser?.github_id != null ? String(jwtUser.github_id) : sub;
  const db = c.env.GITCHAT_D1 as D1Database | undefined;
  if (!db) return c.json({ user: { username: sub }, github_access_token: null });
  // Canonical lookup (id / github_id / LOWER(login)); a signed-in user
  // with no row yet gets one upserted here so keys/presence/messaging
  // never report them missing.
  let row: any = await findUserByIdentifier(db, sub) ?? await findUserByIdentifier(db, githubId);
  if (!row) row = await ensureUserRow(db, { githubId, username: sub });
  await touchLastSeen(db, row?.id);
  let token: string | null = null;
  if (row) {
    try {
      const withToken = await db
        .prepare('SELECT github_access_token FROM users WHERE id = ? LIMIT 1')
        .bind(String(row.id))
        .first<any>();
      token = withToken?.github_access_token ? String(withToken.github_access_token) : null;
    } catch { token = null; }
  }
  let chatStatus: unknown = null;
  if (row) {
    try {
      const withStatus = await db
        .prepare('SELECT chat_status FROM users WHERE id = ? LIMIT 1')
        .bind(String(row.id))
        .first<any>();
      chatStatus = parseChatStatus(withStatus?.chat_status);
    } catch { chatStatus = null; }
  }
  return c.json({
    user: row
      ? { username: row.username, github_id: row.github_id, avatar_url: row.avatar_url ?? null }
      : { username: sub },
    github_access_token: token,
    chat_status: chatStatus,
  });
});

//! ---------- Chat status (presence inside GitChat; distinct from GitHub profile status) ----------
function parseChatStatus(raw: unknown): Record<string, unknown> | null {
  if (raw == null || raw === '') return null;
  if (typeof raw === 'object') return raw as Record<string, unknown>;
  try {
    const parsed = JSON.parse(String(raw));
    return parsed && typeof parsed === 'object' ? parsed : null;
  } catch { return null; }
}

async function ensureChatStatusColumn(db: D1Database): Promise<void> {
  try {
    await db.prepare('ALTER TABLE users ADD COLUMN chat_status TEXT').run();
  } catch { /* already exists (0003 migration / runtime ALTER) */ }
}

app.post('/auth/chat-status', jwtAuthMiddleware, async (c) => {
  const jwtUser = getJwtUser(c);
  const sub = String(jwtUser?.sub ?? '');
  const githubId = jwtUser?.github_id != null ? String(jwtUser.github_id) : sub;
  const body = await c.req.json().catch(() => ({}));
  const incoming = (body?.chat_status && typeof body.chat_status === 'object')
    ? body.chat_status
    : body;
  const chatStatus = incoming == null || (typeof incoming === 'object' && !incoming.preset && !incoming.emoji && !incoming.text)
    ? null
    : {
        preset: String(incoming.preset ?? 'custom').slice(0, 40),
        emoji: String(incoming.emoji ?? '').slice(0, 16),
        text: String(incoming.text ?? '').slice(0, 80),
      };
  const db = c.env.GITCHAT_D1 as D1Database | undefined;
  if (!db) return c.json({ ok: true, chat_status: chatStatus });
  await ensureChatStatusColumn(db);
  await db.prepare(
    'UPDATE users SET chat_status = ? WHERE username = ? OR CAST(github_id AS TEXT) = ? OR id = ?',
  ).bind(chatStatus ? JSON.stringify(chatStatus) : null, sub, githubId, sub).run();
  return c.json({ ok: true, chat_status: chatStatus });
});

app.get('/auth/chat-status/:username', jwtAuthMiddleware, async (c) => {
  const username = String(c.req.param('username') ?? '');
  const db = c.env.GITCHAT_D1 as D1Database | undefined;
  if (!db || !username) return c.json({ username, chat_status: null });
  await ensureChatStatusColumn(db);
  let row: any = null;
  try {
    row = await db.prepare(
      'SELECT username, chat_status FROM users WHERE username = ? OR id = ? LIMIT 1',
    ).bind(username, username).first<any>();
  } catch { /* table shape variant */ }
  return c.json({
    username: row?.username ?? username,
    chat_status: parseChatStatus(row?.chat_status),
  });
});

//! ---------- Canonical user resolution + real-time messaging/calls ----------
//! One lookup everywhere: `id = ? OR CAST(github_id AS TEXT) = ? OR
//! LOWER(username) = LOWER(?)`. The DB column is `username` (GitHub login);
//! responses alias it as `login` for clients that speak in logins.
const CANONICAL_USER_SQL =
  'SELECT id, github_id, username, avatar_url, iroh_node_id, public_key, mlkem768_public_key_b64, last_seen, created_at FROM users ' +
  'WHERE id = ? OR CAST(github_id AS TEXT) = ? OR LOWER(username) = LOWER(?) LIMIT 1';

async function findUserByIdentifier(db: D1Database | undefined, identifier: unknown): Promise<any | null> {
  const key = String(identifier ?? '').trim();
  if (!db || !key) return null;
  try {
    return await db.prepare(CANONICAL_USER_SQL).bind(key, key, key).first<any>();
  } catch {
    try {
      const row = await db.prepare('SELECT id, github_id, username, avatar_url FROM users WHERE id = ? OR CAST(github_id AS TEXT) = ? OR LOWER(username) = LOWER(?) LIMIT 1').bind(key, key, key).first<any>();
      return row ?? null;
    } catch { return null; }
  }
}

/// Canonical resolution of any user alias (users.id, github_id, or
/// case-insensitive username). `allIds` lists every alias a legacy row may
/// carry in sender_id/recipient_id (canonical uuid, github_id as text, and
/// the username in either case) so message queries can match with
/// `sender_id IN (...) AND recipient_id IN (...)` regardless of which alias
/// the row was written under. Returns null when no row matches.
async function resolveCanonicalUser(
  db: D1Database | undefined,
  identifier: unknown,
): Promise<{ id: string; username: string; githubId: string | null; allIds: string[]; row: any } | null> {
  const row = await findUserByIdentifier(db, identifier);
  if (!row || row.id == null) return null;
  const id = String(row.id);
  const username = String(row.username ?? '');
  const githubId = row.github_id != null ? String(row.github_id) : null;
  const allIds = Array.from(new Set(
    [id, githubId, username, username.toLowerCase(), username.toUpperCase(), String(identifier ?? '').trim()]
      .filter((v): v is string => !!v),
  ));
  return { id, username, githubId, allIds, row };
}

/// SQL fragment + bind args matching `column IN (all aliases...)`.
function aliasIn(column: string, aliases: string[]): { sql: string; args: string[] } {
  const clean = Array.from(new Set(aliases.filter(Boolean)));
  if (clean.length === 0) return { sql: '1 = 0', args: [] };
  return { sql: `${column} IN (${clean.map(() => '?').join(', ')})`, args: clean };
}

async function resolveCaller(db: D1Database | undefined, c: any): Promise<any | null> {
  const jwtUser = getJwtUser(c);
  const sub = String(jwtUser?.sub ?? '');
  const bySub = await findUserByIdentifier(db, sub);
  if (bySub) return bySub;
  const gh = jwtUser?.github_id != null ? await findUserByIdentifier(db, jwtUser.github_id) : null;
  return gh;
}

async function touchLastSeen(db: D1Database | undefined, userId: unknown): Promise<void> {
  if (!db || userId == null) return;
  try { await db.prepare('UPDATE users SET last_seen = ? WHERE id = ?').bind(Date.now(), String(userId)).run(); } catch { /* column/table variant */ }
}

async function ensureUserRow(db: D1Database | undefined, opts: { githubId?: unknown; username: string; avatarUrl?: unknown }): Promise<any | null> {
  if (!db || !opts.username) return null;
  const existing = await findUserByIdentifier(db, opts.username);
  if (existing) return existing;
  const gh = Number(opts.githubId);
  if (!Number.isFinite(gh) || gh <= 0) return null;
  const now = Date.now();
  const id = crypto.randomUUID();
  try {
    await db.prepare('INSERT OR IGNORE INTO users (id, github_id, username, avatar_url, last_seen, created_at) VALUES (?, ?, ?, ?, ?, ?)')
      .bind(id, gh, opts.username, opts.avatarUrl ?? null, now, now).run();
    return await findUserByIdentifier(db, opts.username);
  } catch { return null; }
}

async function hubPresence(env: Env, userId: string): Promise<{ online: boolean; last_seen: number | null }> {
  try {
    const stub = env.USER_HUB.get(env.USER_HUB.idFromName(userId));
    const res = await stub.fetch('https://userhub/presence');
    const body = (await res.json().catch(() => null)) as any;
    if (body && typeof body.online === 'boolean') {
      return { online: body.online, last_seen: typeof body.last_seen === 'number' ? body.last_seen : null };
    }
  } catch { /* fake hub / DO unavailable: fall back to last_seen */ }
  return { online: false, last_seen: null };
}

async function userView(env: Env, db: D1Database | undefined, row: any): Promise<Record<string, unknown>> {
  const presence = row?.id ? await hubPresence(env, String(row.id)) : { online: false, last_seen: null };
  const lastSeenRaw = presence.last_seen ?? (row?.last_seen != null ? Number(row.last_seen) : null);
  const recent = lastSeenRaw != null && Date.now() - lastSeenRaw < 60_000;
  return {
    id: row.id,
    github_id: row.github_id,
    username: row.username,
    login: row.username,
    avatar_url: row.avatar_url ?? null,
    iroh_node_id: row.iroh_node_id ?? '',
    public_key: row.public_key ?? '',
    x25519_public_key_b64: row.public_key ?? '',
    mlkem768_public_key_b64: row.mlkem768_public_key_b64 ?? '',
    pq_ready: Boolean(row.mlkem768_public_key_b64),
    has_e2e_key: Boolean(row.public_key),
    online: presence.online || recent,
    last_seen: lastSeenRaw,
  };
}

async function notifyHub(env: Env, userId: unknown, payload: Record<string, unknown>): Promise<number> {
  if (!env?.USER_HUB || userId == null || userId === '') return 0;
  try {
    const stub = env.USER_HUB.get(env.USER_HUB.idFromName(String(userId)));
    const res = await stub.fetch('https://userhub/notify', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(payload),
    });
    const body = (await res.json().catch(() => null)) as any;
    return typeof body?.delivered === 'number' ? body.delivered : 0;
  } catch { return 0; }
}

/// Fire-and-forget HIGH-priority data push; never fails the parent request.
function pushToUserDevices(
  c: any,
  userId: unknown,
  data: Record<string, unknown>,
  ttl: string,
): void {
  try {
    const db = c.env.GITCHAT_D1 as D1Database | undefined;
    const pending = sendPushToUser(c.env, db, userId, data, { ttl }).catch((err) => {
      console.warn('[push] send failed:', String(err));
    });
    try {
      c.executionCtx.waitUntil(pending);
    } catch {
      void pending;
    }
  } catch {
    // Push is strictly best-effort.
  }
}

const realtimeSchemaReady = new WeakSet<object>();
async function ensureRealtimeSchema(db: D1Database | undefined): Promise<void> {
  if (!db || realtimeSchemaReady.has(db as unknown as object)) return;
  try {
    await db.prepare(`CREATE TABLE IF NOT EXISTS messages (
      id TEXT PRIMARY KEY, client_message_id TEXT, sender_id TEXT,
      sender_username TEXT NOT NULL DEFAULT '', recipient_id TEXT,
      recipient_username TEXT NOT NULL DEFAULT '', group_id TEXT,
      ciphertext TEXT NOT NULL DEFAULT '', nonce TEXT NOT NULL DEFAULT '',
      kind TEXT NOT NULL DEFAULT 'msg', status TEXT NOT NULL DEFAULT 'sent',
      created_at INTEGER NOT NULL, delivered_at INTEGER)`).run();
    await db.prepare(`CREATE TABLE IF NOT EXISTS pending_calls (
      id TEXT PRIMARY KEY, caller_id TEXT, caller_username TEXT NOT NULL DEFAULT '',
      callee_id TEXT, callee_username TEXT NOT NULL DEFAULT '',
      room_id TEXT NOT NULL DEFAULT '', is_video INTEGER NOT NULL DEFAULT 0,
      invite_payload TEXT NOT NULL DEFAULT '{}', offer_sdp TEXT,
      created_at INTEGER NOT NULL, expires_at INTEGER NOT NULL)`).run();
    await db.prepare(`CREATE TABLE IF NOT EXISTS device_tokens (user_id TEXT NOT NULL, token TEXT NOT NULL, platform TEXT NOT NULL DEFAULT 'android', updated_at TEXT NOT NULL DEFAULT (datetime('now')), PRIMARY KEY (user_id, token))`).run();
    await db.prepare('CREATE INDEX IF NOT EXISTS idx_device_tokens_user ON device_tokens(user_id)').run();
    // Timeline replies (0010), post media + mention notifications (0011) and
    // durable call sessions (0012): tolerate pre-migration DBs by adding
    // columns/tables idempotently; each failure just means it already exists.
    for (const ddl of [
      'ALTER TABLE messages ADD COLUMN reply_to_id TEXT',
      'ALTER TABLE messages ADD COLUMN reply_to_sender TEXT',
      'ALTER TABLE messages ADD COLUMN reply_to_preview TEXT',
      "ALTER TABLE pending_calls ADD COLUMN state TEXT NOT NULL DEFAULT 'ringing'",
      'ALTER TABLE pending_calls ADD COLUMN answer_sdp TEXT',
      "ALTER TABLE pending_calls ADD COLUMN caller_ice TEXT NOT NULL DEFAULT '[]'",
      "ALTER TABLE pending_calls ADD COLUMN callee_ice TEXT NOT NULL DEFAULT '[]'",
      'ALTER TABLE pending_calls ADD COLUMN end_reason TEXT',
      'ALTER TABLE pending_calls ADD COLUMN accepted_at TEXT',
      'ALTER TABLE pending_calls ADD COLUMN ended_at TEXT',
      'ALTER TABLE pending_calls ADD COLUMN updated_at TEXT',
    ]) {
      try { await db.prepare(ddl).run(); } catch { /* column already exists */ }
    }
    try {
      await db.prepare(`CREATE TABLE IF NOT EXISTS post_media (
        id TEXT PRIMARY KEY, post_id TEXT NOT NULL, media_url TEXT NOT NULL,
        media_type TEXT NOT NULL, position INTEGER NOT NULL DEFAULT 0,
        width INTEGER, height INTEGER, created_at TEXT NOT NULL)`).run();
      await db.prepare('CREATE INDEX IF NOT EXISTS idx_post_media_post ON post_media(post_id, position)').run();
      await db.prepare(`CREATE TABLE IF NOT EXISTS notifications (
        id TEXT PRIMARY KEY, recipient_id TEXT NOT NULL, actor_id TEXT,
        type TEXT NOT NULL DEFAULT 'mention', post_id TEXT, comment_id TEXT,
        excerpt TEXT, read_at TEXT, created_at TEXT NOT NULL)`).run();
      await db.prepare('CREATE INDEX IF NOT EXISTS idx_notif_recipient ON notifications(recipient_id, created_at DESC)').run();
      await db.prepare(`CREATE TABLE IF NOT EXISTS call_ice_candidates (
        id INTEGER PRIMARY KEY AUTOINCREMENT, call_id TEXT NOT NULL,
        role TEXT NOT NULL CHECK (role IN ('caller', 'callee')),
        candidate_json TEXT NOT NULL, created_at TEXT NOT NULL)`).run();
      await db.prepare('CREATE INDEX IF NOT EXISTS idx_call_ice_lookup ON call_ice_candidates(call_id, role, id)').run();
    } catch { /* migrations 0011/0012 cover prod */ }
    realtimeSchemaReady.add(db as unknown as object);
  } catch { /* dev DB without DDL rights: migration 0006 covers prod */ }
}

function messageView(row: any): Record<string, unknown> {
  return {
    id: row.id,
    client_message_id: row.client_message_id ?? null,
    sender_id: row.sender_id ?? null,
    sender_username: row.sender_username ?? '',
    sender_login: row.sender_username ?? '',
    recipient_id: row.recipient_id ?? null,
    recipient_username: row.recipient_username ?? '',
    group_id: row.group_id ?? null,
    ciphertext: row.ciphertext ?? '',
    nonce: row.nonce ?? '',
    kind: row.kind ?? 'msg',
    status: row.status ?? 'sent',
    reply_to_id: row.reply_to_id ?? null,
    reply_to_sender: row.reply_to_sender ?? null,
    reply_to_preview: row.reply_to_preview ?? null,
    replyToId: row.reply_to_id ?? null,
    replyToSender: row.reply_to_sender ?? null,
    replyToPreview: row.reply_to_preview ?? null,
    created_at: row.created_at,
    delivered_at: row.delivered_at ?? null,
    // Rich group fields (migration 0014); nulls on legacy/DM rows.
    group_seq: row.group_seq ?? null,
    groupSeq: row.group_seq ?? null,
    client_temp_id: row.client_temp_id ?? null,
    clientTempId: row.client_temp_id ?? null,
    msg_type: row.msg_type ?? 'text',
    msgType: row.msg_type ?? 'text',
    attachment: parseJsonSafe(row.attachment_json),
    attachment_json: row.attachment_json ?? null,
    edited_at: row.edited_at ?? null,
    editedAt: row.edited_at ?? null,
    deleted_at: row.deleted_at ?? null,
    deletedAt: row.deleted_at ?? null,
  };
}

function parseJsonSafe(raw: unknown): unknown {
  if (raw == null) return null;
  if (typeof raw !== 'string') return raw;
  try { return JSON.parse(raw); } catch { return null; }
}

/// Flush queued mail for [me]: queued rows addressed by username (recipient
/// signed in after they were sent) and any still-'sent' rows become
/// 'delivered'; each sender's hub gets a message.status delivered frame.
async function flushQueuedForUser(env: Env, db: D1Database, me: any): Promise<number> {
  await ensureRealtimeSchema(db);
  const now = Date.now();
  const canonical = await resolveCanonicalUser(db, me?.id ?? me?.username);
  const aliases = canonical?.allIds ?? [String(me.id ?? ''), String(me.username ?? '')];
  const recip = aliasIn('recipient_id', aliases);
  let rows: any[] = [];
  try {
    const res = await db.prepare(
      `SELECT * FROM messages WHERE status IN ('sent', 'queued')
       AND (${recip.sql} OR LOWER(recipient_username) = LOWER(?))
       ORDER BY REPLACE(created_at, ' ', 'T') ASC, rowid ASC LIMIT 200`,
    ).bind(...recip.args, String(me.username)).all<any>();
    rows = (res as any).results ?? [];
  } catch { return 0; }
  let flushed = 0;
  for (const row of rows) {
    try {
      await db.prepare('UPDATE messages SET status = ?, recipient_id = ?, delivered_at = ? WHERE id = ?')
        .bind('delivered', String(me.id), now, row.id).run();
      flushed++;
      if (row.sender_id) {
        // Notify the sender on their canonical hub even when the stored
        // sender_id is a legacy alias (github_id / username).
        const sender = await resolveCanonicalUser(db, row.sender_id).catch(() => null);
        await notifyHub(env, sender?.id ?? row.sender_id, {
          type: 'message.status', message_id: row.id,
          client_message_id: row.client_message_id ?? null,
          status: 'delivered', from: me.username, to: row.sender_username,
        });
      }
    } catch { /* keep flushing the rest */ }
  }
  return flushed;
}

async function fanPresence(env: Env, db: D1Database, me: any, online: boolean): Promise<void> {
  try {
    await ensureRealtimeSchema(db);
    const res = await db.prepare(
      `SELECT DISTINCT CASE WHEN sender_id = ? THEN recipient_id ELSE sender_id END AS peer_id
       FROM messages WHERE sender_id = ? OR recipient_id = ? LIMIT 100`,
    ).bind(String(me.id), String(me.id), String(me.id)).all<any>();
    const peers = ((res as any).results ?? []).map((r: any) => r.peer_id).filter(Boolean);
    for (const pid of peers) {
      await notifyHub(env, pid, {
        type: 'presence', user_id: String(me.id), login: me.username,
        username: me.username, online, last_seen: Date.now(),
      });
    }
  } catch { /* presence fan-out is best-effort */ }
}

//! ---------- Protected routes (JWT required in production; X-User-Id fallback in mock) ----------
app.use('/inbox', jwtAuthMiddleware);
app.use('/inbox/*', jwtAuthMiddleware);
app.use('/users', jwtAuthMiddleware);
app.use('/users/*', jwtAuthMiddleware);
app.use('/groups', jwtAuthMiddleware);
app.use('/groups/*', jwtAuthMiddleware);
app.use('/ws/call', jwtAuthMiddleware);
app.use('/ws/call/*', jwtAuthMiddleware);

//! ---------- Explore posts (D1-backed) ----------
const EXPLORE_POST_SELECT = `
  SELECT p.id, p.author_id, p.body, p.media_type, p.media_url, p.link_json,
         p.created_at,
         u.username AS author_username,
         (SELECT COUNT(*) FROM likes l WHERE l.post_id = p.id) AS like_count,
         (SELECT COUNT(*) FROM comments c WHERE c.post_id = p.id) AS comment_count,
         (SELECT COUNT(*) FROM likes l WHERE l.post_id = p.id AND l.user_id = ?) AS liked_flag,
         (EXISTS (SELECT 1 FROM saved_posts sp WHERE sp.post_id = p.id AND sp.user_id = ?)) AS saved_flag
    FROM posts p JOIN users u ON u.id = p.author_id`;

function explorePostView(row: any): Record<string, unknown> {
  const createdIso = new Date(Number(row.created_at)).toISOString();
  const mediaUrl = row.media_url ?? null;
  const linkMeta = (() => {
    if (!row.link_json) return null;
    try { return JSON.parse(String(row.link_json)); } catch { return null; }
  })();
  return {
    id: row.id,
    author_id: row.author_id,
    author_username: row.author_username,
    authorUsername: row.author_username,
    author_login: row.author_username,
    authorLogin: row.author_username,
    username: row.author_username,
    body: row.body,
    content: row.body,
    media_type: row.media_type,
    media_url: mediaUrl,
    // Ordered multi-media (migration 0011). Legacy single-image rows have
    // no post_media rows: synthesize a one-element list for compatibility.
    media: Array.isArray(row._media) && row._media.length > 0
      ? row._media
      : (mediaUrl ? [{
          url: mediaUrl,
          type: row.media_type === 'gif' ? 'gif' : 'image',
          width: null, height: null,
        }] : []),
    image_url: row.media_type === 'photo' ? mediaUrl : null,
    gif_url: row.media_type === 'gif' ? mediaUrl : null,
    link_meta: linkMeta,
    link_json: linkMeta,
    link_url: linkMeta?.url ?? null,
    like_count: Number(row.like_count ?? 0),
    likes_count: Number(row.like_count ?? 0),
    likesCount: Number(row.like_count ?? 0),
    comment_count: Number(row.comment_count ?? 0),
    comments_count: Number(row.comment_count ?? 0),
    commentsCount: Number(row.comment_count ?? 0),
    is_liked: Number(row.liked_flag ?? 0) > 0,
    liked_by_me: Number(row.liked_flag ?? 0) > 0,
    likedByMe: Number(row.liked_flag ?? 0) > 0,
    saved_by_me: Number(row.saved_flag ?? 0) > 0,
    savedByMe: Number(row.saved_flag ?? 0) > 0,
    created_at: createdIso,
    createdAt: createdIso,
  };
}

/** Extract unique @handles, ignoring emails (`a@b.com`) via a boundary
 *  lookbehind: the char before `@` must not be alnum/underscore/`@`/`-`. */
export function extractMentionLogins(text: string): string[] {
  const out = new Set<string>();
  for (const match of String(text ?? '').matchAll(/(?<![A-Za-z0-9_@-])@([A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?)/g)) {
    out.add(match[1].toLowerCase());
  }
  return [...out];
}

/** Attach ordered post_media rows (migration 0011) as `_media` on each post
 *  row for explorePostView. Best-effort: pre-0011 DBs keep legacy media_url. */
async function attachPostMedia(db: D1Database, rows: any[]): Promise<void> {
  if (!rows?.length) return;
  try {
    for (const row of rows) {
      try {
        const res = await db.prepare(
          'SELECT media_url, media_type, width, height FROM post_media WHERE post_id = ? ORDER BY position ASC, rowid ASC',
        ).bind(String(row.id)).all<any>();
        row._media = ((res as any).results ?? []).map((m: any) => ({
          url: m.media_url, type: m.media_type ?? 'image',
          width: m.width ?? null, height: m.height ?? null,
        }));
      } catch { row._media = []; }
    }
  } catch { /* legacy shape */ }
}

/** Register @mentions found in text (skips self + unknown users + dupes +
 *  bidirectionally blocked users), insert a `notifications` row per mention
 *  and dispatch a best-effort FCM mention push. */
async function registerMentions(
  db: D1Database,
  opts: {
    authorId: string; authorUsername?: string; postId: string;
    commentId?: string | null; text: string; createdAt: number;
    env?: Env; c?: any;
  },
): Promise<number> {
  await ensureNotificationSchema(db);
  const mentioned = extractMentionLogins(opts.text);
  let registered = 0;
  const excerpt = String(opts.text ?? '').replace(/\s+/g, ' ').trim().slice(0, 280);
  for (const login of mentioned) {
    let user: any = null;
    try {
      user = await db
        .prepare("SELECT id, username FROM users WHERE lower(replace(username, '@', '')) = ? LIMIT 1")
        .bind(login)
        .first<any>();
    } catch { /* unknown user / table variant */ }
    const mentionedUserId = user?.id != null ? String(user.id) : '';
    if (!mentionedUserId || mentionedUserId === opts.authorId) continue;
    // Bidirectional block filter: never notify across a block.
    try {
      const blocked = await db.prepare(
        'SELECT 1 AS x FROM user_blocks WHERE (blocker_id = ? AND blocked_id = ?) OR (blocker_id = ? AND blocked_id = ?) LIMIT 1',
      ).bind(opts.authorId, mentionedUserId, mentionedUserId, opts.authorId).first();
      if (blocked) continue;
    } catch { /* pre-0009 DB: no blocks to enforce */ }
    let existing: any = null;
    if (opts.commentId) {
      try {
        existing = await db
          .prepare('SELECT id FROM mentions WHERE mentioned_user_id = ? AND comment_id = ? LIMIT 1')
          .bind(mentionedUserId, opts.commentId)
          .first();
      } catch { /* fall through to insert */ }
    }
    if (existing) continue;
    await db
      .prepare(
        'INSERT INTO mentions (id, mentioned_user_id, post_id, comment_id, author_id, created_at) VALUES (?, ?, ?, ?, ?, ?)',
      )
      .bind(crypto.randomUUID(), mentionedUserId, opts.postId, opts.commentId ?? null, opts.authorId, opts.createdAt)
      .run();
    // First-class notification row (migration 0011/0015) + mention push.
    try {
      const eventType = opts.commentId ? 'comment_mention' : 'post_mention';
      const input: NotificationInput = {
        recipientId: mentionedUserId,
        actorId: opts.authorId,
        actorUsername: opts.authorUsername ?? '',
        eventType,
        legacyType: 'mention',
        postId: opts.postId,
        commentId: opts.commentId ?? null,
        targetType: opts.commentId ? 'comment' : 'post',
        targetId: opts.commentId ?? opts.postId,
        snippet: excerpt,
        dedupeKey: `mention:${mentionedUserId}:${opts.postId}:${opts.commentId ?? 'post'}`,
        groupKey: `post:${opts.postId}`,
        metadata: { mentioned: true, following: false },
        createdAt: opts.createdAt,
      };
      if (opts.c) {
        await emitNotification(opts.c, db, input);
      } else {
        const created = await createNotification(db, input);
        if (created && !created.deduped && opts.env) {
          const pushData = eventPushPayload(input, String(created.id));
          await sendPushToUser(opts.env, db, mentionedUserId, pushData, { ttl: '2419200s' }).catch(() => undefined);
        }
      }
    } catch { /* pre-0011 DB: mentions row above is the fallback */ }
    registered += 1;
  }
  return registered;
}

/** Mention registration must never delay the HTTP response: run it via
 * waitUntil with a 3s ceiling so downstream slowness can't time out the
 * client (comment POST previously blocked on this + profile lookups). */
function scheduleMentionRegistration(c: any, db: D1Database, opts: Parameters<typeof registerMentions>[1]): void {
  const enriched = { ...opts, env: (opts.env ?? c?.env) as Env | undefined, c };
  const work = (async () => {
    try {
      await Promise.race([
        registerMentions(db, enriched),
        new Promise((resolve) => setTimeout(resolve, 3000)),
      ]);
    } catch (err) {
      console.error('[explore] registerMentions failed', err);
    }
  })();
  try {
    c.executionCtx?.waitUntil(work);
  } catch { /* no execution ctx (some runtimes): work continues fire-and-forget */ }
}

function exploreCommentView(row: any): Record<string, unknown> {
  const createdIso = new Date(Number(row.created_at)).toISOString();
  const mediaUrl = row.media_url ?? null;
  const mediaType = row.media_type ?? null;
  return {
    id: row.id,
    post_id: row.post_id,
    parent_comment_id: row.parent_comment_id ?? null,
    parentCommentId: row.parent_comment_id ?? null,
    author_id: row.author_id,
    author_username: row.author_username,
    authorUsername: row.author_username,
    body: row.body,
    content: row.body,
    media_url: mediaUrl,
    mediaUrl,
    media_type: mediaType,
    mediaType,
    media_name: row.media_name ?? null,
    mediaName: row.media_name ?? null,
    created_at: createdIso,
    createdAt: createdIso,
  };
}

/// Idempotent runtime schema for post interactions (migration 0008):
/// creates post_likes/post_comments/media_uploads if missing and adds
/// media columns to the legacy comments table. Safe to call repeatedly;
/// each ALTER failure (column exists) is swallowed.
const postInteractionsSchemaReady = new WeakSet<object>();
async function ensurePostInteractionSchema(db: D1Database | undefined): Promise<void> {
  if (!db || postInteractionsSchemaReady.has(db as unknown as object)) return;
  try {
    await db.prepare(`CREATE TABLE IF NOT EXISTS post_likes (
      post_id TEXT NOT NULL, user_id TEXT NOT NULL,
      created_at TEXT NOT NULL DEFAULT (datetime('now')), PRIMARY KEY (post_id, user_id))`).run();
    await db.prepare('CREATE INDEX IF NOT EXISTS idx_post_likes_post ON post_likes(post_id)').run();
    await db.prepare(`CREATE TABLE IF NOT EXISTS post_comments (
      id TEXT PRIMARY KEY, post_id TEXT NOT NULL, author_id TEXT NOT NULL,
      body TEXT NOT NULL DEFAULT '', media_url TEXT, media_type TEXT, media_name TEXT,
      created_at INTEGER NOT NULL DEFAULT 0)`).run();
    await db.prepare('CREATE INDEX IF NOT EXISTS idx_post_comments_post ON post_comments(post_id)').run();
    await db.prepare(`CREATE TABLE IF NOT EXISTS media_uploads (
      id TEXT PRIMARY KEY, user_id TEXT NOT NULL, content_type TEXT NOT NULL,
      file_name TEXT, data_base64 TEXT NOT NULL, created_at TEXT NOT NULL DEFAULT (datetime('now')))`).run();
  } catch { /* dev DB without DDL rights: migration 0008 covers prod */ }
  for (const col of ['media_url TEXT', 'media_type TEXT', 'media_name TEXT']) {
    try { await db.prepare(`ALTER TABLE comments ADD COLUMN ${col}`).run(); } catch { /* exists */ }
  }
  postInteractionsSchemaReady.add(db as unknown as object);
}

async function exploreViewer(c: any): Promise<{ userId: string | null; username: string }> {
  const jwtUser = getJwtUser(c);
  const username = (jwtUser?.sub as string) || '';
  const db = c.env.GITCHAT_D1 as D1Database | undefined;
  if (!db || !username) return { userId: null, username };
  const userId = await resolveDbUserId(db, jwtUser);
  return { userId, username };
}

async function exploreAuthedUser(c: any) {
  const { userId, username } = await exploreViewer(c);
  const db = c.env.GITCHAT_D1 as D1Database | undefined;
  if (!db || !userId) return null;
  const jwtUser = getJwtUser(c);
  const githubId = jwtUser?.github_id != null ? String(jwtUser.github_id) : String(userId);
  // Resolve by id OR username OR github_id: resolveDbUserId falls back to the
  // raw JWT sub (the GitHub login) when no row matches, and legacy rows may
  // carry that login (or a NULL id) instead of a uuid. Matching only on id
  // made those users 401 "User not found" on every Explore mutation.
  let row: any = null;
  try {
    row = await db.prepare(
      'SELECT id, username, github_id FROM users WHERE id = ? OR LOWER(username) = LOWER(?) OR CAST(github_id AS TEXT) = ? LIMIT 1',
    ).bind(String(userId), String(username ?? userId), githubId).first<any>();
  } catch { /* table shape variant */ }
  if (!row) return null;
  let canonicalId = row.id != null && String(row.id) !== '' ? String(row.id) : '';
  if (!canonicalId) {
    // Legacy row with a NULL id (pre-fix upsert): backfill it with the login
    // so posts.author_id (FK -> users.id) can reference this user.
    canonicalId = String(row.username ?? username ?? userId);
    try {
      await db.prepare('UPDATE users SET id = ? WHERE github_id = ?').bind(canonicalId, row.github_id).run();
    } catch { /* best effort */ }
  }
  // Prefer the canonical D1 username; the JWT `sub` may be an id whose
  // format changed across token issuers.
  return { db, userId: canonicalId, username: String(row.username ?? username ?? '') };
}

/** Max accepted media_url payload (~330 KB decoded) — keeps base64 data
 *  URIs safely under D1's SQL statement size limit. The client compresses
 *  to JPEG q75 / ≤1080px / <300 KB before upload; anything far larger is
 *  rejected here instead of failing obscurely inside D1. */
const EXPLORE_MAX_MEDIA_URL_CHARS = 450_000;

function exploreIsAuthor(post: { author_id: unknown; author_username?: unknown }, auth: { userId: string; username: string }): boolean {
  if (String(post.author_id) === String(auth.userId)) return true;
  const login = String(auth.username ?? '').toLowerCase();
  if (!login) return false;
  const byUsername = String(post.author_username ?? '').toLowerCase();
  if (byUsername && byUsername === login) return true;
  // Legacy rows stored the GitHub login in author_id instead of users.id.
  return String(post.author_id ?? '').toLowerCase() === login;
}

async function handleCreatePost(c: any) {
  const auth = await exploreAuthedUser(c);
  if (!auth) return c.json({ error: 'User not found' }, 401);
  const body = await c.req.json().catch(() => ({}));
  const content = String(body?.body ?? body?.content ?? '').trim();
  if (!content) return c.json({ error: 'Post body is required' }, 400);
  if (content.length > 500) return c.json({ error: 'Post body must be 500 characters or fewer' }, 400);
  const mediaType = String(body?.media_type ?? 'none');
  if (!['none', 'photo', 'gif', 'link'].includes(mediaType)) {
    return c.json({ error: 'Invalid media_type' }, 400);
  }
  const mediaUrl =
    mediaType === 'photo' || mediaType === 'gif'
      ? (body?.media_url ?? body?.image_url ?? body?.gif_url ?? null)
      : null;
  if ((mediaType === 'photo' || mediaType === 'gif') && !mediaUrl) {
    return c.json({ error: 'media_url is required for photo/gif posts' }, 400);
  }
  if (typeof mediaUrl === 'string' && mediaUrl.length > EXPLORE_MAX_MEDIA_URL_CHARS) {
    return c.json({ error: 'Image is too large. Please choose a smaller image (under 300 KB after compression).' }, 413);
  }
  const linkJson =
    mediaType === 'link' && body?.link_json
      ? JSON.stringify(body.link_json)
      : mediaType === 'link' && (body?.link_meta || body?.link)
        ? JSON.stringify(body.link_meta ?? body.link)
        : mediaType === 'link' && typeof body?.link_url === 'string' && body.link_url
          ? JSON.stringify({ url: String(body.link_url), title: String(body.link_url) })
          : null;
  const id = crypto.randomUUID();
  const createdAt = Date.now();
  await auth.db
    .prepare(
      'INSERT INTO posts (id, author_id, body, media_type, media_url, link_json, like_count, comment_count, created_at) VALUES (?, ?, ?, ?, ?, ?, 0, 0, ?)',
    )
    .bind(id, auth.userId, content, mediaType, mediaUrl, linkJson, createdAt)
    .run();
  // Multi-photo media (migration 0011): up to 10 items, ordered.
  const mediaInput = Array.isArray(body?.media) ? body.media.slice(0, 10) : [];
  if (mediaInput.length > 0) {
    try {
      await ensureRealtimeSchema(auth.db);
      const nowIso = new Date(createdAt).toISOString();
      for (let i = 0; i < mediaInput.length; i++) {
        const item = mediaInput[i] ?? {};
        const url = String(item.url ?? item.media_url ?? '').trim();
        if (!url || url.length > EXPLORE_MAX_MEDIA_URL_CHARS) continue;
        await auth.db.prepare(
          'INSERT INTO post_media (id, post_id, media_url, media_type, position, width, height, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
        ).bind(crypto.randomUUID(), id, url, String(item.type ?? item.media_type ?? 'image'), i,
          item.width != null ? Number(item.width) : null,
          item.height != null ? Number(item.height) : null, nowIso).run();
      }
    } catch { /* pre-0011 DB: legacy media_url only */ }
  }
  scheduleMentionRegistration(c, auth.db, {
    authorId: auth.userId, authorUsername: auth.username, postId: id, text: content, createdAt,
  });
  const row = await auth.db
    .prepare(`${EXPLORE_POST_SELECT} WHERE p.id = ?`)
    .bind(auth.userId, auth.userId, id)
    .first<any>();
  if (row) await attachPostMedia(auth.db, [row]);
  return c.json({ success: true, post: explorePostView(row) }, 201);
}
app.post('/explore/posts', jwtAuthMiddleware, handleCreatePost);
app.post('/posts', jwtAuthMiddleware, handleCreatePost);

app.patch('/explore/posts/:id', jwtAuthMiddleware, async (c) => {
  const auth = await exploreAuthedUser(c);
  if (!auth) return c.json({ error: 'User not found' }, 401);
  const postId = c.req.param('id');
  const existing = await auth.db
    .prepare(`${EXPLORE_POST_SELECT} WHERE p.id = ?`)
    .bind(auth.userId, auth.userId, postId)
    .first<any>();
  if (!existing) return c.json({ error: 'Post not found' }, 404);
  if (!exploreIsAuthor(existing, auth)) return c.json({ error: 'Only the author can edit this post' }, 403);
  const body = await c.req.json().catch(() => ({}));
  const content = String(body?.body ?? body?.content ?? '').trim();
  if (!content) return c.json({ error: 'Post body is required' }, 400);
  if (content.length > 500) return c.json({ error: 'Post body must be 500 characters or fewer' }, 400);
  await auth.db.prepare('UPDATE posts SET body = ? WHERE id = ?').bind(content, postId).run();
  const row = await auth.db
    .prepare(`${EXPLORE_POST_SELECT} WHERE p.id = ?`)
    .bind(auth.userId, auth.userId, postId)
    .first<any>();
  if (row) await attachPostMedia(auth.db, [row]);
  return c.json({ success: true, post: explorePostView(row) });
});

async function handlePostLike(c: any, forced?: boolean) {
  const auth = await exploreAuthedUser(c);
  if (!auth) return c.json({ error: 'User not found' }, 401);
  await ensurePostInteractionSchema(auth.db);
  const postId = c.req.param('id');
  const post = await auth.db.prepare('SELECT id, author_id, body FROM posts WHERE id = ?').bind(postId).first<any>();
  if (!post) return c.json({ error: 'Post not found' }, 404);
  const body = await c.req.json().catch(() => ({}));
  const existing = await auth.db
    .prepare('SELECT post_id FROM likes WHERE post_id = ? AND user_id = ?')
    .bind(postId, auth.userId)
    .first();
  const desired = forced ?? (typeof body?.liked === 'boolean' ? body.liked : !existing);
  if (desired && !existing) {
    await auth.db.prepare('INSERT OR IGNORE INTO likes (post_id, user_id, created_at) VALUES (?, ?, ?)')
      .bind(postId, auth.userId, Date.now()).run();
    // Dual-write the canonical post_likes table (migration 0008).
    try {
      await auth.db.prepare('INSERT OR IGNORE INTO post_likes (post_id, user_id) VALUES (?, ?)')
        .bind(postId, auth.userId).run();
    } catch { /* pre-0008 DB: legacy table remains authoritative */ }
  } else if (!desired && existing) {
    await auth.db.prepare('DELETE FROM likes WHERE post_id = ? AND user_id = ?')
      .bind(postId, auth.userId).run();
    try {
      await auth.db.prepare('DELETE FROM post_likes WHERE post_id = ? AND user_id = ?')
        .bind(postId, auth.userId).run();
    } catch { /* pre-0008 DB */ }
  }
  const countRow = await auth.db
    .prepare('SELECT COUNT(*) AS n FROM likes WHERE post_id = ?')
    .bind(postId).first<any>();
  const likeCount = Number(countRow?.n ?? 0);
  await auth.db.prepare('UPDATE posts SET like_count = ? WHERE id = ?').bind(likeCount, postId).run();
  if (desired && !existing && post?.author_id) {
    await emitNotification(c, auth.db, {
      recipientId: String(post.author_id),
      actorId: auth.userId,
      actorUsername: auth.username,
      eventType: 'post_like',
      postId,
      targetType: 'post',
      targetId: postId,
      snippet: String(post.body ?? '').slice(0, 280),
      dedupeKey: `post_like:${postId}:${auth.userId}`,
      groupKey: `post:${postId}`,
      metadata: { following: false },
    });
  }
  return c.json({
    ok: true, liked: desired, likedByMe: desired,
    like_count: likeCount, likes_count: likeCount, likesCount: likeCount,
  });
}

app.post('/explore/posts/:id/like', jwtAuthMiddleware, (c) => handlePostLike(c));
app.post('/posts/:id/like', jwtAuthMiddleware, (c) => handlePostLike(c));
app.delete('/explore/posts/:id/like', jwtAuthMiddleware, (c) => handlePostLike(c, false));
app.delete('/posts/:id/like', jwtAuthMiddleware, (c) => handlePostLike(c, false));

async function handleCreateComment(c: any) {
  const auth = await exploreAuthedUser(c);
  if (!auth) return c.json({ error: 'User not found' }, 401);
  await ensurePostInteractionSchema(auth.db);
  const postId = c.req.param('id');
  await ensureNotificationSchema(auth.db);
  const post = await auth.db.prepare('SELECT id, author_id, body FROM posts WHERE id = ?').bind(postId).first<any>();
  if (!post) return c.json({ error: 'Post not found' }, 404);
  const body = await c.req.json().catch(() => ({}));
  const content = String(body?.body ?? body?.content ?? '').trim();
  const rawMediaType = String(body?.media_type ?? body?.mediaType ?? '').trim().toLowerCase();
  const mediaType = rawMediaType === 'photo' ? 'image' : rawMediaType;
  const mediaUrlRaw = body?.media_url ?? body?.mediaUrl ?? null;
  const mediaUrl = mediaUrlRaw != null && String(mediaUrlRaw).trim() ? String(mediaUrlRaw).trim() : null;
  const mediaNameRaw = body?.media_name ?? body?.mediaName ?? null;
  const mediaName = mediaNameRaw != null && String(mediaNameRaw).trim() ? String(mediaNameRaw).trim().slice(0, 200) : null;
  if (mediaType && !['image', 'gif', 'file'].includes(mediaType)) {
    return c.json({ error: 'Invalid media_type' }, 400);
  }
  if (!content && !mediaUrl) return c.json({ error: 'Comment body is required' }, 400);
  if (content.length > 500) return c.json({ error: 'Comment must be 500 characters or fewer' }, 400);
  if (mediaUrl && mediaUrl.length > 2000) return c.json({ error: 'media_url is too long' }, 413);
  const parentRaw = body?.parent_comment_id ?? body?.parentCommentId ?? body?.reply_to_comment_id ?? body?.replyToCommentId ?? null;
  const parentCommentId = parentRaw != null && String(parentRaw).trim() ? String(parentRaw).trim() : null;
  let parentComment: any = null;
  if (parentCommentId) {
    parentComment = await auth.db.prepare(
      'SELECT id, post_id, author_id, body FROM comments WHERE id = ? LIMIT 1',
    ).bind(parentCommentId).first<any>();
    if (!parentComment || String(parentComment.post_id) !== String(postId)) {
      return c.json({ error: 'Parent comment not found' }, 400);
    }
  }
  const id = crypto.randomUUID();
  const createdAt = Date.now();
  const effectiveMediaType = mediaUrl
    ? (['image', 'gif', 'file'].includes(mediaType) ? mediaType : 'image')
    : null;
  try {
    await auth.db
      .prepare('INSERT INTO comments (id, post_id, author_id, body, media_url, media_type, media_name, created_at, parent_comment_id) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)')
      .bind(id, postId, auth.userId, content, mediaUrl, effectiveMediaType, mediaName, createdAt, parentCommentId)
      .run();
  } catch {
    await auth.db
      .prepare('INSERT INTO comments (id, post_id, author_id, body, media_url, media_type, media_name, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)')
      .bind(id, postId, auth.userId, content, mediaUrl, effectiveMediaType, mediaName, createdAt)
      .run();
  }
  try {
    await auth.db.prepare('INSERT OR IGNORE INTO post_comments (id, post_id, author_id, body, media_url, media_type, media_name, created_at, parent_comment_id) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)')
      .bind(id, postId, auth.userId, content, mediaUrl, effectiveMediaType, mediaName, createdAt, parentCommentId)
      .run();
  } catch {
    try {
      await auth.db.prepare('INSERT OR IGNORE INTO post_comments (id, post_id, author_id, body, media_url, media_type, media_name, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)')
        .bind(id, postId, auth.userId, content, mediaUrl, effectiveMediaType, mediaName, createdAt)
        .run();
    } catch { /* pre-0008 DB */ }
  }
  const countRow = await auth.db
    .prepare('SELECT COUNT(*) AS n FROM comments WHERE post_id = ?')
    .bind(postId).first<any>();
  const commentCount = Number(countRow?.n ?? 0);
  await auth.db.prepare('UPDATE posts SET comment_count = ? WHERE id = ?').bind(commentCount, postId).run();
  const snippet = (content || mediaName || (mediaUrl ? 'attachment' : '')).replace(/\s+/g, ' ').trim().slice(0, 280);
  let repliedRecipient: string | null = null;
  if (parentComment && parentComment.author_id && String(parentComment.author_id) !== String(auth.userId)) {
    repliedRecipient = String(parentComment.author_id);
    await emitNotification(c, auth.db, {
      recipientId: repliedRecipient,
      actorId: auth.userId,
      actorUsername: auth.username,
      eventType: 'comment_reply',
      postId,
      commentId: id,
      parentCommentId: parentCommentId,
      targetType: 'comment',
      targetId: id,
      snippet,
      dedupeKey: `comment_reply:${id}:${repliedRecipient}`,
      groupKey: `post:${postId}:comment:${parentCommentId}`,
      metadata: { following: false, parent_author: String(parentComment.author_id) },
      createdAt,
    });
  }
  if (post?.author_id && String(post.author_id) !== String(auth.userId) && String(post.author_id) !== repliedRecipient) {
    await emitNotification(c, auth.db, {
      recipientId: String(post.author_id),
      actorId: auth.userId,
      actorUsername: auth.username,
      eventType: 'post_comment',
      postId,
      commentId: id,
      parentCommentId: parentCommentId,
      targetType: 'comment',
      targetId: id,
      snippet,
      dedupeKey: `post_comment:${id}:${post.author_id}`,
      groupKey: `post:${postId}`,
      metadata: { following: false },
      createdAt,
    });
  }
  scheduleMentionRegistration(c, auth.db, {
    authorId: auth.userId, authorUsername: auth.username, postId, commentId: id, text: content, createdAt,
  });
  const createdIso = new Date(createdAt).toISOString();
  return c.json({
    ok: true,
    success: true,
    comment_count: commentCount,
    comments_count: commentCount,
    commentsCount: commentCount,
    comment: {
      id, post_id: postId, author_id: auth.userId, author_username: auth.username,
      authorUsername: auth.username, body: content, content,
      media_url: mediaUrl, mediaUrl, media_type: effectiveMediaType, mediaType: effectiveMediaType,
      media_name: mediaName, mediaName,
      parent_comment_id: parentCommentId, parentCommentId,
      created_at: createdIso, createdAt: createdIso,
    },
  }, 201);
}

app.post('/explore/posts/:id/comments', jwtAuthMiddleware, handleCreateComment);
app.post('/posts/:id/comments', jwtAuthMiddleware, handleCreateComment);

app.patch('/explore/posts/:id/comments/:commentId', jwtAuthMiddleware, async (c) => {
  const auth = await exploreAuthedUser(c);
  if (!auth) return c.json({ error: 'User not found' }, 401);
  const postId = c.req.param('id');
  const commentId = c.req.param('commentId');
  await ensurePostInteractionSchema(auth.db);
  const selectComment = `
    SELECT c.id, c.post_id, c.author_id, c.body, c.media_url, c.media_type, c.media_name, c.parent_comment_id, c.created_at, u.username AS author_username
       FROM comments c JOIN users u ON u.id = c.author_id
      WHERE c.id = ? AND c.post_id = ?`;
  const existing = await auth.db.prepare(selectComment).bind(commentId, postId).first<any>();
  if (!existing) return c.json({ error: 'Comment not found' }, 404);
  if (!exploreIsAuthor(existing, auth)) return c.json({ error: 'Only the author can edit this comment' }, 403);
  const body = await c.req.json().catch(() => ({}));
  const content = String(body?.body ?? body?.content ?? '').trim();
  if (!content) return c.json({ error: 'Comment body is required' }, 400);
  if (content.length > 500) return c.json({ error: 'Comment must be 500 characters or fewer' }, 400);
  await auth.db.prepare('UPDATE comments SET body = ? WHERE id = ?').bind(content, commentId).run();
  scheduleMentionRegistration(c, auth.db, {
    authorId: auth.userId, authorUsername: auth.username, postId, commentId, text: content, createdAt: Date.now(),
  });
  const row = await auth.db.prepare(selectComment).bind(commentId, postId).first<any>();
  return c.json({ success: true, comment: exploreCommentView(row) });
});

app.delete('/explore/posts/:id/comments/:commentId', jwtAuthMiddleware, async (c) => {
  const auth = await exploreAuthedUser(c);
  if (!auth) return c.json({ error: 'User not found' }, 401);
  const postId = c.req.param('id');
  const commentId = c.req.param('commentId');
  const existing = await auth.db
    .prepare(
      `SELECT c.id, c.author_id, u.username AS author_username
         FROM comments c JOIN users u ON u.id = c.author_id
        WHERE c.id = ? AND c.post_id = ?`,
    )
    .bind(commentId, postId)
    .first<any>();
  if (!existing) return c.json({ error: 'Comment not found' }, 404);
  if (!exploreIsAuthor(existing, auth)) return c.json({ error: 'Only the author can delete this comment' }, 403);
  await auth.db.prepare('DELETE FROM comments WHERE id = ?').bind(commentId).run();
  try {
    await auth.db.prepare('DELETE FROM post_comments WHERE id = ?').bind(commentId).run();
  } catch { /* pre-0008 DB */ }
  const countRow = await auth.db
    .prepare('SELECT COUNT(*) AS n FROM comments WHERE post_id = ?')
    .bind(postId)
    .first<any>();
  const commentCount = Number(countRow?.n ?? 0);
  await auth.db.prepare('UPDATE posts SET comment_count = ? WHERE id = ?').bind(commentCount, postId).run();
  return c.json({ ok: true, success: true, comments_count: commentCount, commentsCount: commentCount, comment_count: commentCount });
});

app.post('/explore/posts/:id/save', jwtAuthMiddleware, async (c) => {
  const auth = await exploreAuthedUser(c);
  if (!auth) return c.json({ error: 'User not found' }, 401);
  const postId = c.req.param('id');
  const post = await auth.db.prepare('SELECT id FROM posts WHERE id = ?').bind(postId).first();
  if (!post) return c.json({ error: 'Post not found' }, 404);
  await auth.db
    .prepare('INSERT OR IGNORE INTO saved_posts (user_id, post_id) VALUES (?, ?)')
    .bind(auth.userId, postId)
    .run();
  return c.json({ ok: true, saved: true });
});

app.delete('/explore/posts/:id/save', jwtAuthMiddleware, async (c) => {
  const auth = await exploreAuthedUser(c);
  if (!auth) return c.json({ error: 'User not found' }, 401);
  const postId = c.req.param('id');
  await auth.db
    .prepare('DELETE FROM saved_posts WHERE user_id = ? AND post_id = ?')
    .bind(auth.userId, postId)
    .run();
  return c.json({ ok: true, saved: false });
});

app.delete('/explore/posts/:id', jwtAuthMiddleware, async (c) => {
  const auth = await exploreAuthedUser(c);
  if (!auth) return c.json({ error: 'User not found' }, 401);
  const postId = c.req.param('id');
  const post = await auth.db
    .prepare(
      `SELECT p.id, p.author_id, u.username AS author_username
         FROM posts p LEFT JOIN users u ON u.id = p.author_id
        WHERE p.id = ?`,
    )
    .bind(postId).first<any>();
  if (!post) return c.json({ error: 'Post not found' }, 404);
  // Ownership matches by users.id OR GitHub login (case-insensitive), so
  // posts created before/after token+ID format changes stay deletable.
  if (!exploreIsAuthor(post, auth)) {
    return c.json({ error: 'Only the author can delete this post' }, 403);
  }
  // Explicit child cleanup (do not rely solely on FK cascade in D1).
  await auth.db.prepare('DELETE FROM likes WHERE post_id = ?').bind(postId).run();
  await auth.db.prepare('DELETE FROM comments WHERE post_id = ?').bind(postId).run();
  try {
    await auth.db.prepare('DELETE FROM post_likes WHERE post_id = ?').bind(postId).run();
    await auth.db.prepare('DELETE FROM post_comments WHERE post_id = ?').bind(postId).run();
  } catch { /* pre-0008 DB */ }
  await auth.db.prepare('DELETE FROM posts WHERE id = ?').bind(postId).run();
  return c.json({ ok: true, deleted_id: postId, deleted: postId });
});

//! ---------- Public-read Explore routes (optional auth) ----------
app.use('/explore', optionalAuthMiddleware);
app.use('/explore/*', optionalAuthMiddleware);

async function handleListPosts(c: any) {
  const db = c.env.GITCHAT_D1 as D1Database | undefined;
  if (!db) return c.json({ posts: [], total: 0 });
  const { userId } = await exploreViewer(c);
  let limit = Number(c.req.query('limit') ?? 20);
  if (!Number.isFinite(limit) || limit <= 0) limit = 20;
  limit = Math.min(50, Math.floor(limit));
  const before = c.req.query('before');
  await ensureSafetySchema(db);
  const viewer = userId ?? '';
  const mentionsOnly = String(c.req.query('filter') ?? '') === 'mentions';
  const rows = await db
    .prepare(`${EXPLORE_POST_SELECT}
       WHERE NOT EXISTS (SELECT 1 FROM user_blocks b
         WHERE (b.blocker_id = ? AND b.blocked_id = p.author_id)
            OR (b.blocker_id = p.author_id AND b.blocked_id = ?))
       ${mentionsOnly ? `AND EXISTS (SELECT 1 FROM mentions m WHERE m.post_id = p.id AND m.mentioned_user_id = ?) ` : ''}
       ORDER BY p.created_at DESC, p.id DESC LIMIT ?`)
    .bind(...(mentionsOnly ? [viewer, viewer, viewer, viewer, viewer, limit] : [viewer, viewer, viewer, viewer, limit]))
    .all<any>();
  let all = rows.results ?? [];
  if (before) {
    const idx = all.findIndex((r: any) => String(r.id) === before);
    if (idx >= 0) all = all.slice(idx + 1);
  }
  const page = all.slice(0, limit);
  await attachPostMedia(db, page);
  return c.json({ posts: page.map(explorePostView), total: all.length });
}
app.get('/explore/posts', handleListPosts);
app.get('/posts', optionalAuthMiddleware, handleListPosts);

async function handlePostDetail(c: any) {
  const db = c.env.GITCHAT_D1 as D1Database | undefined;
  if (!db) return c.json({ error: 'Post not found' }, 404);
  const { userId } = await exploreViewer(c);
  const postId = c.req.param('id');
  const row = await db
    .prepare(`${EXPLORE_POST_SELECT} WHERE p.id = ?`)
    .bind(userId ?? '', userId ?? '', postId)
    .first<any>();
  if (!row) return c.json({ error: 'Post not found' }, 404);
  await ensurePostInteractionSchema(db);
  const commentRows = await db
    .prepare(
      `SELECT c.id, c.post_id, c.author_id, c.body, c.media_url, c.media_type, c.media_name, c.parent_comment_id, c.created_at, u.username AS author_username
         FROM comments c JOIN users u ON u.id = c.author_id
        WHERE c.post_id = ? ORDER BY c.created_at ASC, c.id ASC`,
    )
    .bind(postId)
    .all<any>();
  const comments = (commentRows.results ?? []).map(exploreCommentView);
  await attachPostMedia(db, [row]);
  const post = explorePostView(row);
  post.comments_count = comments.length;
  post.comment_count = comments.length;
  post.commentsCount = comments.length;
  return c.json({ post, comments, total: comments.length });
}
app.get('/explore/posts/:id', handlePostDetail);
app.get('/posts/:id', optionalAuthMiddleware, handlePostDetail);

/** Deep-link context for a post/comment notification: returns the post and
 * the focused comment (+ its parent/replies), or explicit deleted/missing
 * markers so the client can show an honest fallback instead of dead-ending. */
async function handlePostContext(c: any) {
  const db = c.env.GITCHAT_D1 as D1Database | undefined;
  if (!db) return c.json({ error: 'Post not found' }, 404);
  const { userId } = await exploreViewer(c);
  const postId = c.req.param('id');
  const viewer = userId ?? '';
  await ensureNotificationSchema(db);
  await ensurePostInteractionSchema(db);
  const row = await db.prepare(`${EXPLORE_POST_SELECT} WHERE p.id = ?`)
    .bind(viewer, viewer, postId).first<any>();
  if (!row) {
    return c.json({ ok: false, error: 'Post not found', deleted: true, post: null, comment: null }, 404);
  }
  await attachPostMedia(db, [row]);
  const post = explorePostView(row);
  const commentId = String(c.req.query('comment_id') ?? c.req.query('commentId') ?? '').trim();
  let comment: Record<string, unknown> | null = null;
  let parent: Record<string, unknown> | null = null;
  let commentFound = true;
  let deleted = false;
  let replies: Record<string, unknown>[] = [];
  if (commentId) {
    try {
      const crowd = await db.prepare(
        `SELECT c.id, c.post_id, c.author_id, c.body, c.media_url, c.media_type, c.media_name, c.parent_comment_id, c.created_at, u.username AS author_username
           FROM comments c JOIN users u ON u.id = c.author_id
          WHERE c.id = ? AND c.post_id = ? LIMIT 1`,
      ).bind(commentId, postId).first<any>();
      if (!crowd) {
        commentFound = false;
        deleted = true;
      } else {
        comment = exploreCommentView(crowd);
        if (crowd.parent_comment_id) {
          const prow = await db.prepare(
            `SELECT c.id, c.post_id, c.author_id, c.body, c.media_url, c.media_type, c.media_name, c.parent_comment_id, c.created_at, u.username AS author_username
               FROM comments c JOIN users u ON u.id = c.author_id
              WHERE c.id = ? AND c.post_id = ? LIMIT 1`,
          ).bind(String(crowd.parent_comment_id), postId).first<any>();
          if (prow) parent = exploreCommentView(prow);
        }
        const rrows = await db.prepare(
          `SELECT c.id, c.post_id, c.author_id, c.body, c.media_url, c.media_type, c.media_name, c.parent_comment_id, c.created_at, u.username AS author_username
             FROM comments c JOIN users u ON u.id = c.author_id
            WHERE c.post_id = ? AND c.parent_comment_id = ? ORDER BY c.created_at ASC, c.id ASC`,
        ).bind(postId, commentId).all<any>();
        replies = ((rrows as any).results ?? []).map(exploreCommentView);
      }
    } catch {
      commentFound = false;
    }
  }
  return c.json({
    ok: true,
    post,
    comment,
    parent,
    replies,
    comment_found: commentFound,
    commentFound,
    deleted: !commentFound && !!commentId ? deleted : false,
    target: {
      type: commentId ? 'comment' : 'post',
      id: commentId || postId,
      post_id: postId,
      comment_id: commentId || null,
      parent_comment_id: parent ? parent.id : null,
    },
  });
}
app.get('/explore/posts/:id/context', handlePostContext);
app.get('/posts/:id/context', optionalAuthMiddleware, handlePostContext);
app.get('/explore/posts/:id/comments/:commentId/context', handlePostContext);

async function handleListComments(c: any) {
  const db = c.env.GITCHAT_D1 as D1Database | undefined;
  if (!db) return c.json({ comments: [], total: 0 });
  const postId = c.req.param('id');
  await ensurePostInteractionSchema(db);
  const commentRows = await db
    .prepare(
      `SELECT c.id, c.post_id, c.author_id, c.body, c.media_url, c.media_type, c.media_name, c.parent_comment_id, c.created_at, u.username AS author_username
         FROM comments c JOIN users u ON u.id = c.author_id
        WHERE c.post_id = ? ORDER BY c.created_at ASC, c.id ASC`,
    )
    .bind(postId)
    .all<any>();
  const comments = (commentRows.results ?? []).map(exploreCommentView);
  return c.json({ comments, total: comments.length });
}
app.get('/explore/posts/:id/comments', handleListComments);
app.get('/posts/:id/comments', optionalAuthMiddleware, handleListComments);

app.get('/explore/mentions', async (c) => {
  const db = c.env.GITCHAT_D1 as D1Database | undefined;
  const { userId } = await exploreViewer(c);
  if (!db || !userId) return c.json({ mentions: [], total: 0 });
  const rows = await db
    .prepare('SELECT * FROM mentions WHERE mentioned_user_id = ? ORDER BY created_at DESC LIMIT 50')
    .bind(userId)
    .all<any>();
  const mentions = (rows.results ?? []).map((m: any) => ({
    ...m,
    created_at: m.created_at != null ? new Date(Number(m.created_at)).toISOString() : m.created_at,
  }));
  return c.json({ mentions, total: mentions.length });
});

//! ---------- Unified Notifications (migration 0015; legacy 0011 compatible) ----------
async function notificationCaller(c: any): Promise<{ db: D1Database | undefined; me: any | null }> {
  const db = c.env.GITCHAT_D1 as D1Database | undefined;
  await ensureRealtimeSchema(db);
  await ensureNotificationSchema(db);
  const me = await resolveCaller(db, c)
    ?? await findUserByIdentifier(db, getJwtUser(c)?.sub ?? '');
  return { db, me };
}

app.get('/notifications', jwtAuthMiddleware, async (c) => {
  const { db, me } = await notificationCaller(c);
  if (!db || !me) {
    return c.json({ notifications: [], items: [], unreadCount: 0, unread_count: 0, total: 0, next_cursor: null, nextCursor: null, has_more: false });
  }
  const filter = String(c.req.query('filter') ?? c.req.query('type') ?? 'all');
  const limitRaw = Number(c.req.query('limit') ?? 100);
  const limit = Number.isFinite(limitRaw) ? Math.floor(limitRaw) : 100;
  const before = c.req.query('before') ?? c.req.query('cursor') ?? null;
  const beforeId = c.req.query('before_id') ?? c.req.query('beforeId') ?? null;
  const offset = Number(c.req.query('offset') ?? 0);
  let result;
  try {
    result = await queryNotifications(db, String(me.id), { filter, limit, before, beforeId, offset });
  } catch (err) {
    console.error('[notifications] list failed', err);
    result = { notifications: [], total: 0, unreadCount: 0, nextCursor: null };
  }
  const unreadCount = result.unreadCount;
  return c.json({
    notifications: result.notifications,
    items: result.notifications,
    unreadCount,
    unread_count: unreadCount,
    total: result.total,
    next_cursor: result.nextCursor,
    nextCursor: result.nextCursor,
    has_more: !!result.nextCursor,
    filter,
  });
});

app.get('/notifications/unread-count', jwtAuthMiddleware, async (c) => {
  const { db, me } = await notificationCaller(c);
  if (!db || !me) return c.json({ unreadCount: 0, unread_count: 0, count: 0 });
  const count = await unreadNotificationCount(db, String(me.id));
  return c.json({ unreadCount: count, unread_count: count, count });
});

app.get('/notifications/summary', jwtAuthMiddleware, async (c) => {
  const { db, me } = await notificationCaller(c);
  if (!db || !me) return c.json({ unreadCount: 0, unread_count: 0, counts: {} });
  const unread = await unreadNotificationCount(db, String(me.id));
  const counts: Record<string, number> = {};
  for (const [key, filter] of [
    ['mentions', 'mentions'], ['comments', 'comments'], ['likes', 'likes'],
    ['follows', 'follows'], ['github', 'github'], ['groups', 'groups'],
    ['following', 'following'],
  ] as const) {
    try {
      const r = await queryNotifications(db, String(me.id), { filter, limit: 1 });
      counts[key] = r.total;
    } catch { counts[key] = 0; }
  }
  return c.json({ unreadCount: unread, unread_count: unread, counts });
});

app.post('/notifications/:id/read', jwtAuthMiddleware, async (c) => {
  const { db, me } = await notificationCaller(c);
  if (!db || !me) return c.json({ error: 'User not found' }, 404);
  // Owner-scoped (IDOR): only the recipient can mark their notification read.
  const id = c.req.param('id');
  const existing = await db.prepare('SELECT id FROM notifications WHERE id = ? AND recipient_id = ? LIMIT 1')
    .bind(id, String(me.id)).first();
  if (!existing) return c.json({ error: 'Notification not found' }, 404);
  await db.prepare('UPDATE notifications SET read_at = COALESCE(read_at, ?), updated_at = ? WHERE id = ? AND recipient_id = ?')
    .bind(new Date().toISOString(), new Date().toISOString(), id, String(me.id)).run();
  const unread = await unreadNotificationCount(db, String(me.id));
  return c.json({ ok: true, unreadCount: unread, unread_count: unread });
});

app.patch('/notifications/:id/read', jwtAuthMiddleware, async (c) => {
  const { db, me } = await notificationCaller(c);
  if (!db || !me) return c.json({ error: 'User not found' }, 404);
  const id = c.req.param('id');
  const existing = await db.prepare('SELECT id FROM notifications WHERE id = ? AND recipient_id = ? LIMIT 1')
    .bind(id, String(me.id)).first();
  if (!existing) return c.json({ error: 'Notification not found' }, 404);
  const now = new Date().toISOString();
  await db.prepare('UPDATE notifications SET read_at = COALESCE(read_at, ?), updated_at = ? WHERE id = ? AND recipient_id = ?')
    .bind(now, now, id, String(me.id)).run();
  const unread = await unreadNotificationCount(db, String(me.id));
  return c.json({ ok: true, unreadCount: unread, unread_count: unread });
});

app.post('/notifications/:id/unread', jwtAuthMiddleware, async (c) => {
  const { db, me } = await notificationCaller(c);
  if (!db || !me) return c.json({ error: 'User not found' }, 404);
  const id = c.req.param('id');
  const existing = await db.prepare('SELECT id FROM notifications WHERE id = ? AND recipient_id = ? LIMIT 1')
    .bind(id, String(me.id)).first();
  if (!existing) return c.json({ error: 'Notification not found' }, 404);
  await db.prepare('UPDATE notifications SET read_at = NULL, updated_at = ? WHERE id = ? AND recipient_id = ?')
    .bind(new Date().toISOString(), id, String(me.id)).run();
  const unread = await unreadNotificationCount(db, String(me.id));
  return c.json({ ok: true, unreadCount: unread, unread_count: unread });
});

app.post('/notifications/read-all', jwtAuthMiddleware, async (c) => {
  const { db, me } = await notificationCaller(c);
  if (!db || !me) return c.json({ error: 'User not found' }, 404);
  const now = new Date().toISOString();
  const filterRaw = c.req.query('filter');
  let filter = filterRaw;
  try {
    const body = await c.req.json().catch(() => ({}));
    filter = filter ?? body?.filter;
  } catch { /* empty body */ }
  if (filter && String(filter).toLowerCase() !== 'all') {
    const clause = notificationFilterClause(String(filter), String(me.id));
    await db.prepare(`UPDATE notifications AS n SET read_at = ?, updated_at = ? WHERE n.recipient_id = ? AND n.read_at IS NULL ${clause.sql}`)
      .bind(now, now, String(me.id), ...clause.args).run();
  } else {
    await db.prepare('UPDATE notifications SET read_at = ?, updated_at = ? WHERE recipient_id = ? AND read_at IS NULL')
      .bind(now, now, String(me.id)).run();
  }
  return c.json({ ok: true, unreadCount: 0, unread_count: 0 });
});

app.post('/notifications/mark-read', jwtAuthMiddleware, async (c) => {
  const { db, me } = await notificationCaller(c);
  if (!db || !me) return c.json({ error: 'User not found' }, 404);
  const body = await c.req.json().catch(() => ({}));
  const ids = Array.isArray(body?.ids) ? body.ids.map((x: unknown) => String(x)) : [];
  if (ids.length === 0) return c.json({ ok: true, updated: 0 });
  const now = new Date().toISOString();
  let updated = 0;
  for (const id of ids.slice(0, 100)) {
    const res = await db.prepare('UPDATE notifications SET read_at = COALESCE(read_at, ?), updated_at = ? WHERE id = ? AND recipient_id = ?')
      .bind(now, now, id, String(me.id)).run();
    updated += Number((res as any)?.meta?.changes ?? 0);
  }
  return c.json({ ok: true, updated });
});

function muteInputFrom(c: any, body: any = {}): { targetType: string; targetId: string } | null {
  const q = (name: string) => c.req.query(name) ?? c.req.query(name.replace(/_([a-z])/g, (_, ch: string) => ch.toUpperCase()));
  let targetType = String(body?.target_type ?? body?.targetType ?? body?.scope ?? body?.type ?? q('target_type') ?? q('scope') ?? '').trim().toLowerCase();
  const actorId = body?.actor_id ?? body?.actorId ?? body?.muted_actor_id ?? body?.mutedActorId ?? body?.muted_user_id ?? body?.mutedUserId;
  const postId = body?.post_id ?? body?.postId;
  const groupId = body?.group_id ?? body?.groupId;
  const repo = body?.repo ?? body?.repo_full_name ?? body?.repoFullName;
  const eventType = body?.event_type ?? body?.eventType ?? body?.event;
  if (!targetType) {
    if (actorId != null) targetType = 'actor';
    else if (postId != null) targetType = 'post';
    else if (groupId != null) targetType = 'group';
    else if (repo != null) targetType = 'repo';
    else if (eventType != null) targetType = 'event';
  }
  let targetId = String(
    body?.target_id ?? body?.targetId ?? actorId ?? postId ?? groupId ?? repo ?? eventType
    ?? body?.value ?? body?.id ?? q('target_id') ?? q('id') ?? '',
  ).trim();
  const allowed = new Set(['all', 'actor', 'post', 'group', 'repo', 'event', 'thread']);
  if (!allowed.has(targetType)) return null;
  if (targetType === 'all') targetId = '*';
  if (!targetId) return null;
  return { targetType, targetId: targetId.slice(0, 200) };
}

app.get('/notifications/mutes', jwtAuthMiddleware, async (c) => {
  const { db, me } = await notificationCaller(c);
  if (!db || !me) return c.json({ mutes: [] });
  const rows = await db.prepare('SELECT target_type, target_id, muted_until, created_at FROM notification_mutes WHERE user_id = ? ORDER BY created_at DESC')
    .bind(String(me.id)).all<any>();
  const mutes = ((rows as any).results ?? []).map((m: any) => ({
    target_type: m.target_type, targetType: m.target_type,
    target_id: m.target_id, targetId: m.target_id,
    muted_until: m.muted_until ?? null, created_at: m.created_at,
  }));
  return c.json({ mutes, total: mutes.length });
});

async function handleMute(c: any) {
  const { db, me } = await notificationCaller(c);
  if (!db || !me) return c.json({ error: 'User not found' }, 404);
  const body = await c.req.json().catch(() => ({}));
  const input = muteInputFrom(c, body);
  if (!input) return c.json({ error: 'Invalid mute target' }, 400);
  const until = body?.muted_until ?? body?.mutedUntil ?? body?.until ?? null;
  const now = new Date().toISOString();
  const mutedUntil = until == null || until === '' ? null
    : (() => { const p = Date.parse(String(until)); return Number.isFinite(p) ? new Date(p).toISOString() : null; })();
  await db.prepare(
    `INSERT INTO notification_mutes (user_id, target_type, target_id, muted_until, created_at)
     VALUES (?, ?, ?, ?, ?)
     ON CONFLICT(user_id, target_type, target_id) DO UPDATE SET muted_until = excluded.muted_until`,
  ).bind(String(me.id), input.targetType, input.targetId, mutedUntil, now).run();
  return c.json({ ok: true, muted: true, mute: { target_type: input.targetType, targetType: input.targetType, target_id: input.targetId, targetId: input.targetId, muted_until: mutedUntil } });
}
app.post('/notifications/mute', jwtAuthMiddleware, handleMute);
app.post('/notifications/mutes', jwtAuthMiddleware, handleMute);

async function handleUnmute(c: any) {
  const { db, me } = await notificationCaller(c);
  if (!db || !me) return c.json({ error: 'User not found' }, 404);
  let body: any = {};
  try { body = await c.req.json().catch(() => ({})); } catch { body = {}; }
  const input = muteInputFrom(c, body);
  if (!input) return c.json({ error: 'Invalid mute target' }, 400);
  await db.prepare('DELETE FROM notification_mutes WHERE user_id = ? AND target_type = ? AND target_id = ?')
    .bind(String(me.id), input.targetType, input.targetId).run();
  return c.json({ ok: true, muted: false });
}
app.delete('/notifications/mute', jwtAuthMiddleware, handleUnmute);
app.post('/notifications/unmute', jwtAuthMiddleware, handleUnmute);
app.delete('/notifications/mutes', jwtAuthMiddleware, handleUnmute);
app.delete('/notifications/mute/:targetType/:targetId', jwtAuthMiddleware, async (c) => {
  const { db, me } = await notificationCaller(c);
  if (!db || !me) return c.json({ error: 'User not found' }, 404);
  const targetType = String(c.req.param('targetType') ?? '').toLowerCase();
  const targetId = String(c.req.param('targetId') ?? '');
  if (!targetType || !targetId) return c.json({ error: 'Invalid mute target' }, 400);
  await db.prepare('DELETE FROM notification_mutes WHERE user_id = ? AND target_type = ? AND target_id = ?')
    .bind(String(me.id), targetType, targetId).run();
  return c.json({ ok: true, muted: false });
});

app.get('/explore/saved', async (c) => {
  const db = c.env.GITCHAT_D1 as D1Database | undefined;
  if (!db) return c.json({ posts: [], total: 0 });
  const { userId } = await exploreViewer(c);
  if (!userId) return c.json({ ok: false, posts: [], total: 0, error: 'Sign in to see saved posts' }, 401);
  const rows = await db
    .prepare(
      `SELECT p.id, p.author_id, p.body, p.media_type, p.media_url, p.link_json,
              p.created_at,
              u.username AS author_username,
              (SELECT COUNT(*) FROM likes l WHERE l.post_id = p.id) AS like_count,
              (SELECT COUNT(*) FROM comments cm WHERE cm.post_id = p.id) AS comment_count,
              (SELECT COUNT(*) FROM likes l WHERE l.post_id = p.id AND l.user_id = ?) AS liked_flag,
              1 AS saved_flag
         FROM saved_posts sp
         JOIN posts p ON p.id = sp.post_id
         JOIN users u ON u.id = p.author_id
        WHERE sp.user_id = ?
        ORDER BY sp.created_at DESC, p.created_at DESC`,
    )
    .bind(userId, userId)
    .all<any>();
  const savedRows = rows.results ?? [];
  await attachPostMedia(db, savedRows);
  const posts = savedRows.map(explorePostView);
  return c.json({ ok: true, posts, total: posts.length });
});

app.get('/explore/posts/:id/likes', async (c) => {
  const db = c.env.GITCHAT_D1 as D1Database | undefined;
  if (!db) return c.json({ ok: true, likes: [] });
  const postId = c.req.param('id');
  const rows = await db
    .prepare(
      `SELECT l.user_id, l.created_at, u.username AS login, u.avatar_url
         FROM likes l JOIN users u ON u.id = l.user_id
        WHERE l.post_id = ?
        ORDER BY l.created_at DESC`,
    )
    .bind(postId)
    .all<any>();
  const likes = (rows.results ?? []).map((r: any) => ({
    user_id: r.user_id,
    login: r.login,
    name: r.login,
    avatar_url:
      r.avatar_url && String(r.avatar_url).length > 0
        ? r.avatar_url
        : `https://github.com/${encodeURIComponent(String(r.login ?? ''))}.png?size=120`,
    created_at: r.created_at != null ? new Date(Number(r.created_at)).toISOString() : null,
  }));
  return c.json({ ok: true, likes, total: likes.length });
});

app.post('/explore/unfurl', async (c) => {
  const body = await c.req.json();
  const url = body?.url ?? c.req.query('url') ?? '';
  try {
    const parsed = new URL(url);
    const scheme = parsed.protocol.toLowerCase();
    if (scheme !== 'http:' && scheme !== 'https:') {
      return c.json({ error: 'Invalid URL scheme: only http: and https: allowed' }, 400);
    }
    const blockedHostnames = ['localhost', '127.0.0.1', '0.0.0.0', '::1'];
    const hostname = parsed.hostname.toLowerCase();
    const isPrivate =
      hostname === '10.0.0.0' ||
      (hostname.startsWith('172.') && hostname !== '127.0.0.1') ||
      hostname.startsWith('192.168.') ||
      hostname === '169.254.0.0';
    const isLoopback = blockedHostnames.includes(hostname) || isPrivate;
    if (isLoopback) {
      return c.json({ error: 'URL blocked: private or local IP address' }, 400);
    }
    const controller = new AbortController();
    const timeoutId = setTimeout(() => controller.abort(), 5000);
    const initResp = await fetch(url, { method: 'GET', signal: controller.signal, redirect: 'manual' });
    clearTimeout(timeoutId);
    if (!initResp.ok) {
      return c.json({ error: 'URL fetch failed: ' + initResp.statusText }, 502);
    }
    const text = await initResp.text();
    return c.json({ title: text.substring(0, 200), url });
  } catch (err) {
    return c.json({ error: 'URL processing failed: ' + (err as Error).message }, 500);
  }
});


//! ---------- Media uploads (comment/post attachments, no external hosting) ----------
const MEDIA_UPLOAD_MAX_BYTES = 4 * 1024 * 1024;

function mediaTypeFor(contentType: string, fileName: string): string {
  const ct = String(contentType || '').toLowerCase();
  const name = String(fileName || '').toLowerCase();
  if (ct === 'image/gif' || name.endsWith('.gif')) return 'gif';
  if (ct.startsWith('image/')) return 'image';
  return 'file';
}

const ALLOWED_MEDIA_CONTENT_TYPES = new Set([
  'image/jpeg', 'image/png', 'image/webp', 'image/gif', 'application/pdf',
]);

function normalizeContentType(raw: string): string {
  const ct = String(raw || '').toLowerCase().split(';')[0].trim();
  return ct === 'image/jpg' ? 'image/jpeg' : ct;
}

/** Magic-byte sniff: declared Content-Type must match the file header. */
function matchesMediaMagic(bytes: Uint8Array, contentType: string): boolean {
  const startsWith = (sig: number[], offset = 0) =>
    sig.every((b, i) => bytes[offset + i] === b);
  switch (contentType) {
    case 'image/png':
      return startsWith([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);
    case 'image/jpeg':
      return startsWith([0xff, 0xd8, 0xff]);
    case 'image/gif':
      return startsWith([0x47, 0x49, 0x46, 0x38]); // GIF8
    case 'image/webp':
      return startsWith([0x52, 0x49, 0x46, 0x46]) && startsWith([0x57, 0x45, 0x42, 0x50], 8);
    case 'application/pdf':
      return startsWith([0x25, 0x50, 0x44, 0x46, 0x2d]); // %PDF-
    default:
      return false;
  }
}

function decodeBase64Bytes(dataBase64: string): Uint8Array | null {
  try {
    const bin = atob(dataBase64);
    const bytes = new Uint8Array(bin.length);
    for (let i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
    return bytes;
  } catch {
    return null;
  }
}

function encodeBase64Bytes(bytes: Uint8Array): string {
  let binary = '';
  const CHUNK = 0x8000;
  for (let i = 0; i < bytes.length; i += CHUNK) {
    binary += String.fromCharCode(...bytes.subarray(i, i + CHUNK));
  }
  return btoa(binary);
}

app.post('/media/upload', jwtAuthMiddleware, async (c) => {
  const db = c.env.GITCHAT_D1 as D1Database | undefined;
  if (!db) return c.json({ error: 'Media storage unavailable' }, 503);
  const auth = await exploreAuthedUser(c);
  if (!auth) return c.json({ error: 'User not found' }, 401);
  const body = await c.req.json().catch(() => ({}));
  let dataBase64 = String(body?.dataBase64 ?? body?.data_base64 ?? body?.data ?? '');
  const contentType = normalizeContentType(
    String(body?.contentType ?? body?.content_type ?? ''),
  );
  const fileName = String(body?.fileName ?? body?.file_name ?? '').slice(0, 200) || null;
  // Stored-XSS guard: only raster images + PDF, never SVG/HTML/script types.
  if (contentType === 'image/svg+xml' || contentType === 'text/html' || !ALLOWED_MEDIA_CONTENT_TYPES.has(contentType)) {
    return c.json({ error: 'Unsupported media type' }, 400);
  }
  const dataUriMatch = dataBase64.match(/^data:[^;,]*;base64,(.*)$/s);
  if (dataUriMatch) dataBase64 = dataUriMatch[1];
  dataBase64 = dataBase64.replace(/\s/g, '');
  if (!dataBase64) return c.json({ error: 'dataBase64 is required' }, 400);
  // Reject before decoding: base64 expands ~4/3 over the raw bytes.
  const approxBytes = Math.floor((dataBase64.length * 3) / 4);
  if (approxBytes > MEDIA_UPLOAD_MAX_BYTES) {
    return c.json({ error: 'File is too large (max 4 MB)' }, 413);
  }
  const bytes = decodeBase64Bytes(dataBase64);
  if (!bytes) return c.json({ error: 'dataBase64 is not valid base64' }, 400);
  if (bytes.length > MEDIA_UPLOAD_MAX_BYTES) {
    return c.json({ error: 'File is too large (max 4 MB)' }, 413);
  }
  if (!matchesMediaMagic(bytes, contentType)) {
    return c.json({ error: 'File content does not match declared Content-Type' }, 400);
  }
  await ensurePostInteractionSchema(db);
  const id = crypto.randomUUID();
  await db.prepare(
    'INSERT INTO media_uploads (id, user_id, content_type, file_name, data_base64) VALUES (?, ?, ?, ?, ?)',
  ).bind(id, auth.userId, contentType, fileName, encodeBase64Bytes(bytes)).run();
  const mediaType = mediaTypeFor(contentType, fileName ?? '');
  return c.json({ ok: true, id, url: `/media/${id}`, mediaType, media_type: mediaType }, 201);
});

app.get('/media/:id', async (c) => {
  const db = c.env.GITCHAT_D1 as D1Database | undefined;
  if (!db) return c.json({ error: 'Media not found' }, 404);
  await ensurePostInteractionSchema(db);
  const id = String(c.req.param('id') ?? '');
  if (!id || id.length > 80) return c.json({ error: 'Media not found' }, 404);
  const row = await db.prepare('SELECT content_type, data_base64, file_name FROM media_uploads WHERE id = ? LIMIT 1')
    .bind(id).first<any>();
  if (!row) return c.json({ error: 'Media not found' }, 404);
  let bytes: Uint8Array;
  try {
    const bin = atob(String(row.data_base64));
    bytes = new Uint8Array(bin.length);
    for (let i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
  } catch {
    return c.json({ error: 'Media corrupt' }, 500);
  }
  c.header('Content-Type', String(row.content_type || 'application/octet-stream'));
  c.header('Content-Security-Policy', "default-src 'none'; sandbox");
  c.header('X-Content-Type-Options', 'nosniff');
  c.header('Cache-Control', 'public, max-age=31536000, immutable');
  c.header('Content-Length', String(bytes.length));
  if (String(row.content_type || '') === 'application/pdf') {
    const safeName = sanitizeFilename(row.file_name ?? 'document.pdf') || 'document.pdf';
    c.header('Content-Disposition', `attachment; filename="${safeName.replace(/"/g, '')}"`);
  } else {
    c.header('Content-Disposition', 'inline');
  }
  return c.body(bytes.buffer as ArrayBuffer);
});

//! ---------- GitHub Following ----------
app.get('/github/following', jwtAuthMiddleware, async (c) => {
  const jwtUser = getJwtUser(c);
  const username = (jwtUser?.sub as string) || c.req.query('username') || '';
  if (!username) return c.json({ following: [], error: 'Missing username' }, 400);

  const db = c.env.GITCHAT_D1;
  const token = await getGitHubToken(db, username);
  const path = token
    ? '/user/following?per_page=100'
    : '/users/' + encodeURIComponent(username) + '/following?per_page=100';
  const res = token
    ? await githubFetch(token, path)
    : await fetch('https://api.github.com' + path, {
        headers: {
          'User-Agent': 'GitChat-Server',
          Accept: 'application/vnd.github+json',
        },
      });
  if (!res.ok) {
    return c.json({ following: [], error: 'Failed to fetch following' }, res.status as any);
  }
  const following = (await res.json()) as Record<string, unknown>[];

  const keys: Record<string, { e2e: boolean; pq: boolean }> = {};
  if (following.length && db) {
    try {
      const names = following.map((f) => String(f.login ?? '').toLowerCase());
      const placeholders = names.map(() => '?').join(',');
      const rows = await db.prepare(
        'SELECT lower(username) AS username, public_key, mlkem768_public_key_b64 FROM users WHERE lower(username) IN (' + placeholders + ')'
      ).bind(...names).all();
      for (const row of (rows.results ?? []) as Record<string, unknown>[]) {
        const key = String(row.username ?? '').toLowerCase();
        keys[key] = {
          e2e: !!row.public_key || !!row.mlkem768_public_key_b64,
          pq: !!row.mlkem768_public_key_b64,
        };
      }
    } catch (err) {
      console.error('[github] E2E lookup failed:', err);
    }
  }

  return c.json({
    following: following.flatMap((f) => {
      const login = String(f.login ?? '');
      if (!login) return [];
      const key = keys[login.toLowerCase()] ?? { e2e: false, pq: false };
      return [{
        username: login,
        display_name: f.name || login,
        avatar_url: f.avatar_url ?? null,
        html_url: f.html_url,
        has_e2e_key: key.e2e,
        pq_ready: key.pq,
      }];
    }),
  });
});
//! ---------- Node Registration (real: persist iroh node + E2EE keys) ----------
app.put('/users/node', jwtAuthMiddleware, async (c) => {
  const db = c.env.GITCHAT_D1 as D1Database | undefined;
  const body = await c.req.json().catch(() => ({}));
  const me = await resolveCaller(db, c);
  if (!db || !me) return c.json({ success: true });
  const nodeId = body?.iroh_node_id != null ? String(body.iroh_node_id) : null;
  const pub = body?.x25519_public_key_b64 ?? body?.public_key ?? null;
  const pq = body?.mlkem768_public_key_b64 ?? null;
  try {
    await db.prepare(
      'UPDATE users SET iroh_node_id = COALESCE(?, iroh_node_id), public_key = COALESCE(?, public_key), mlkem768_public_key_b64 = COALESCE(?, mlkem768_public_key_b64), last_seen = ? WHERE id = ?',
    ).bind(nodeId, pub != null ? String(pub) : null, pq != null ? String(pq) : null, Date.now(), String(me.id)).run();
  } catch { /* table shape variant */ }
  return c.json({ success: true, user: await userView(c.env, db, { ...me, iroh_node_id: nodeId ?? me.iroh_node_id, public_key: pub ?? me.public_key, mlkem768_public_key_b64: pq ?? me.mlkem768_public_key_b64 }) });
});

//! ---------- Canonical user lookup: id | github_id | LOWER(login) ----------
async function handleBlockedList(c: any) {
  const db = c.env.GITCHAT_D1 as D1Database | undefined;
  if (!db) return c.json({ blocked: [] });
  await ensureSafetySchema(db);
  const me = await resolveCaller(db, c);
  if (!me) return c.json({ blocked: [] });
  let rows: any[] = [];
  try {
    const res = await db.prepare(
      `SELECT b.blocked_id, u.username, u.avatar_url, b.created_at
         FROM user_blocks b JOIN users u ON u.id = b.blocked_id
        WHERE b.blocker_id = ? ORDER BY b.created_at DESC`,
    ).bind(String(me.id)).all<any>();
    rows = (res as any).results ?? [];
  } catch { rows = []; }
  return c.json({
    ok: true,
    blocked: rows.map((r: any) => ({
      user_id: r.blocked_id, blocked_id: r.blocked_id,
      username: r.username, login: r.username, avatar_url: r.avatar_url ?? null,
    })),
  });
}
app.get('/users/blocked', jwtAuthMiddleware, handleBlockedList);

app.get('/users/:identifier', jwtAuthMiddleware, async (c) => {
  const db = c.env.GITCHAT_D1 as D1Database | undefined;
  const row = await findUserByIdentifier(db, c.req.param('identifier'));
  if (!row) return c.json({ error: 'User not found' }, 404);
  return c.json({ user: await userView(c.env, db, row) });
});

//! ---------- App follows (strict following filter + follow fan-out) ----------
async function followCounts(db: D1Database, userId: string): Promise<{ followers: number; following: number }> {
  try {
    const followers = await db.prepare('SELECT COUNT(*) AS n FROM follows WHERE followee_id = ?').bind(userId).first<any>();
    const following = await db.prepare('SELECT COUNT(*) AS n FROM follows WHERE follower_id = ?').bind(userId).first<any>();
    return { followers: Number(followers?.n ?? 0), following: Number(following?.n ?? 0) };
  } catch { return { followers: 0, following: 0 }; }
}

app.get('/users/:identifier/follow', jwtAuthMiddleware, async (c) => {
  const db = c.env.GITCHAT_D1 as D1Database | undefined;
  if (!db) return c.json({ following: false });
  const me = await resolveCaller(db, c);
  const target = await resolveCanonicalUser(db, c.req.param('identifier'));
  if (!me || !target) return c.json({ error: 'User not found' }, 404);
  const row = await db.prepare('SELECT 1 AS x FROM follows WHERE follower_id = ? AND followee_id = ? LIMIT 1')
    .bind(String(me.id), target.id).first();
  const counts = await followCounts(db, target.id);
  return c.json({
    ok: true, following: !!row, is_following: !!row, isFollowing: !!row,
    follower_count: counts.followers, followers_count: counts.followers,
    following_count: counts.following, target: { id: target.id, username: target.username },
  });
});

app.post('/users/:identifier/follow', jwtAuthMiddleware, async (c) => {
  const db = c.env.GITCHAT_D1 as D1Database | undefined;
  if (!db) return c.json({ error: 'Unavailable' }, 503);
  const me = await resolveCaller(db, c);
  if (!me) return c.json({ error: 'User not found' }, 404);
  const target = await resolveCanonicalUser(db, c.req.param('identifier'));
  if (!target) return c.json({ error: 'User not found' }, 404);
  if (String(target.id) === String(me.id)) return c.json({ error: 'You cannot follow yourself' }, 400);
  const before = await db.prepare('SELECT 1 AS x FROM follows WHERE follower_id = ? AND followee_id = ? LIMIT 1')
    .bind(String(me.id), target.id).first();
  if (!before) {
    await db.prepare('INSERT OR IGNORE INTO follows (follower_id, followee_id, created_at) VALUES (?, ?, ?)')
      .bind(String(me.id), target.id, Date.now()).run();
    const dedupeKey = `follow:${String(me.id)}:${String(target.id)}`;
    // Re-follow refreshes the notification timestamp.
    try { await db.prepare('DELETE FROM notifications WHERE dedupe_key = ?').bind(dedupeKey).run(); } catch { /* pre-0015 */ }
    await emitNotification(c, db, {
      recipientId: target.id,
      actorId: String(me.id),
      actorUsername: String(me.username ?? ''),
      eventType: 'follow',
      targetType: 'profile',
      targetId: String(me.id),
      userLogin: String(me.username ?? ''),
      snippet: `@${String(me.username ?? '')} followed you`,
      dedupeKey,
      groupKey: `profile:${target.id}`,
      metadata: { following: true, follower_login: String(me.username ?? '') },
    });
  }
  const counts = await followCounts(db, target.id);
  return c.json({
    ok: true, following: true, is_following: true, isFollowing: true,
    follower_count: counts.followers, followers_count: counts.followers,
    following_count: counts.following,
  });
});

async function handleUnfollow(c: any) {
  const db = c.env.GITCHAT_D1 as D1Database | undefined;
  if (!db) return c.json({ ok: true, following: false });
  const me = await resolveCaller(db, c);
  if (!me) return c.json({ error: 'User not found' }, 404);
  const target = await resolveCanonicalUser(db, c.req.param('identifier'));
  if (!target) return c.json({ error: 'User not found' }, 404);
  await db.prepare('DELETE FROM follows WHERE follower_id = ? AND followee_id = ?')
    .bind(String(me.id), target.id).run();
  try {
    await db.prepare('DELETE FROM notifications WHERE recipient_id = ? AND dedupe_key = ?')
      .bind(target.id, `follow:${String(me.id)}:${String(target.id)}`).run();
  } catch { /* pre-0015 */ }
  const counts = await followCounts(db, target.id);
  return c.json({
    ok: true, following: false, is_following: false, isFollowing: false,
    follower_count: counts.followers, followers_count: counts.followers,
    following_count: counts.following,
  });
}
app.delete('/users/:identifier/follow', jwtAuthMiddleware, handleUnfollow);
app.post('/users/:identifier/unfollow', jwtAuthMiddleware, handleUnfollow);

app.get('/keys/:identifier', jwtAuthMiddleware, async (c) => {
  const db = c.env.GITCHAT_D1 as D1Database | undefined;
  const row = await findUserByIdentifier(db, c.req.param('identifier'));
  if (!row) return c.json({ error: 'User not found' }, 404);
  const v = await userView(c.env, db, row);
  return c.json({
    username: v.username, login: v.login, github_id: v.github_id,
    public_key: v.public_key, x25519_public_key_b64: v.x25519_public_key_b64,
    mlkem768_public_key_b64: v.mlkem768_public_key_b64,
    iroh_node_id: v.iroh_node_id, pq_ready: v.pq_ready, has_e2e_key: v.has_e2e_key,
  });
});

//! ---------- FCM device tokens (background push registration) ----------
app.post('/devices/token', jwtAuthMiddleware, async (c) => {
  const db = c.env.GITCHAT_D1 as D1Database | undefined;
  const body = await c.req.json().catch(() => ({}));
  const token = String(body?.token ?? '').trim();
  if (!token) return c.json({ error: 'Missing token' }, 400);
  const platform = String(body?.platform ?? 'android').slice(0, 32);
  const jwtUser = getJwtUser(c);
  const me = (await resolveCaller(db, c))
    ?? await ensureUserRow(db, { githubId: jwtUser?.github_id, username: String(jwtUser?.sub ?? '') });
  if (!db || !me) return c.json({ error: 'User not found' }, 404);
  await ensureRealtimeSchema(db);
  await db.prepare(
    'INSERT INTO device_tokens (user_id, token, platform, updated_at) VALUES (?, ?, ?, datetime(\'now\')) ' +
    'ON CONFLICT(user_id, token) DO UPDATE SET platform = excluded.platform, updated_at = excluded.updated_at',
  ).bind(String(me.id), token, platform).run();
  return c.json({ ok: true });
});

app.delete('/devices/token', jwtAuthMiddleware, async (c) => {
  const db = c.env.GITCHAT_D1 as D1Database | undefined;
  const body = await c.req.json().catch(() => ({}));
  const token = String(body?.token ?? '').trim();
  if (!token) return c.json({ error: 'Missing token' }, 400);
  const me = await resolveCaller(db, c) ?? await findUserByIdentifier(db, getJwtUser(c)?.sub);
  if (!db || !me) return c.json({ ok: true });
  await ensureRealtimeSchema(db);
  await db.prepare('DELETE FROM device_tokens WHERE user_id = ? AND token = ?')
    .bind(String(me.id), token).run();
  return c.json({ ok: true });
});

//! ---------- Messages: stored 'sent' (or 'queued' pre-sign-in), pushed now ----------
async function storeMessage(c: any, body: any): Promise<any> {
  const db = c.env.GITCHAT_D1 as D1Database | undefined;
  await ensureRealtimeSchema(db);
  const recipientKey = body?.recipient_username ?? body?.recipient_id ?? body?.to ?? body?.recipient;
  // Resolve BOTH sides canonically (id | github_id | LOWER(username)) so a
  // message addressed to 'ANDSNAP', a github_id, or a stale casing is stored
  // under the recipient's canonical users.id and pushed to that user's hub.
  // created_at is stamped server-side as UTC ISO-8601 (see below); legacy
  // epoch-ms rows remain readable via REPLACE/CAST normalization in queries.
  const caller = await resolveCaller(db, c);
  const sender = caller ? await resolveCanonicalUser(db, caller.id) : null;
  const me = sender?.row ?? caller;
  const senderUsername = String(sender?.username ?? me?.username ?? body?.sender_username ?? body?.sender_login ?? getJwtUser(c)?.sub ?? '');
  const recipientCanon = recipientKey != null ? await resolveCanonicalUser(db, recipientKey) : null;
  const recipient = recipientCanon?.row ?? null;
  // Canonical server timestamp: UTC ISO-8601. Never trust client clocks for
  // ordering; legacy epoch-ms rows are normalized by REPLACE(...) ordering.
  const createdAtIso = new Date().toISOString();
  const id = crypto.randomUUID();
  const status = recipient ? 'sent' : 'queued';
  const replyToId = body?.replyToId ?? body?.reply_to_id ?? null;
  const replyToSender = body?.replyToSender ?? body?.reply_to_sender ?? null;
  const replyToPreview = body?.replyToPreview ?? body?.reply_to_preview ?? null;
  const ciphertext = String(body?.ciphertext ?? body?.text ?? body?.body ?? '');
  const row = {
    id, client_message_id: body?.client_message_id ?? null,
    sender_id: me?.id ?? null, sender_username: senderUsername,
    recipient_id: recipient?.id ?? null,
    recipient_username: String(recipient?.username ?? recipientKey ?? ''),
    group_id: body?.group_id ?? null, ciphertext,
    nonce: String(body?.nonce ?? ''), kind: String(body?.kind ?? 'msg'),
    status, created_at: createdAtIso, delivered_at: null,
    reply_to_id: replyToId != null ? String(replyToId).slice(0, 200) : null,
    reply_to_sender: replyToSender != null ? String(replyToSender).slice(0, 128) : null,
    reply_to_preview: replyToPreview != null ? String(replyToPreview).slice(0, 280) : null,
  };
  if (db) {
    try {
      await db.prepare(
        'INSERT INTO messages (id, client_message_id, sender_id, sender_username, recipient_id, recipient_username, group_id, ciphertext, nonce, kind, status, created_at, delivered_at, reply_to_id, reply_to_sender, reply_to_preview) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
      ).bind(row.id, row.client_message_id, row.sender_id, row.sender_username, row.recipient_id, row.recipient_username, row.group_id, row.ciphertext, row.nonce, row.kind, row.status, row.created_at, row.delivered_at, row.reply_to_id, row.reply_to_sender, row.reply_to_preview).run();
    } catch {
      // Pre-0010 DB (reply columns missing despite ensure): legacy insert.
      await db.prepare(
        'INSERT INTO messages (id, client_message_id, sender_id, sender_username, recipient_id, recipient_username, group_id, ciphertext, nonce, kind, status, created_at, delivered_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
      ).bind(row.id, row.client_message_id, row.sender_id, row.sender_username, row.recipient_id, row.recipient_username, row.group_id, row.ciphertext, row.nonce, row.kind, row.status, row.created_at, row.delivered_at).run();
    }
  }
  let recipientOnline = false;
  if (recipient) {
    const delivered = await notifyHub(c.env, recipient.id, { type: 'message.new', message: messageView(row) });
    recipientOnline = delivered > 0;
  }
  // Wake the recipient's devices (data-only, HIGH priority, 4-week TTL):
  // the client renders a heads-up notification with inline reply from
  // this payload even while backgrounded/killed.
  if (recipient) {
    pushToUserDevices(c, recipient.id, {
      type: 'message.new',
      messageId: row.id,
      senderId: me?.id != null ? String(me.id) : senderUsername,
      senderLogin: senderUsername,
      senderAvatar: me?.avatar_url ?? '',
      preview: String(body?.preview ?? ''),
      createdAt: createdAtIso,
      ...(row.reply_to_id != null ? {
        replyToId: String(row.reply_to_id),
        replyToSender: String(row.reply_to_sender ?? ''),
        replyToPreview: String(row.reply_to_preview ?? ''),
      } : {}),
    }, '2419200s');
  }
  return { row, recipient, recipientOnline };
}

//! ---------- Safety & privacy: blocks, reports, account wipe ----------
const safetySchemaReady = new WeakSet<object>();
async function ensureSafetySchema(db: D1Database | undefined): Promise<void> {
  if (!db || safetySchemaReady.has(db as unknown as object)) return;
  try {
    await db.prepare(`CREATE TABLE IF NOT EXISTS user_blocks (
      blocker_id TEXT NOT NULL, blocked_id TEXT NOT NULL,
      created_at TEXT NOT NULL DEFAULT (datetime('now')), PRIMARY KEY (blocker_id, blocked_id))`).run();
    await db.prepare('CREATE INDEX IF NOT EXISTS idx_user_blocks_blocker ON user_blocks(blocker_id)').run();
    await db.prepare('CREATE INDEX IF NOT EXISTS idx_user_blocks_blocked ON user_blocks(blocked_id)').run();
    await db.prepare(`CREATE TABLE IF NOT EXISTS user_reports (
      id TEXT PRIMARY KEY, reporter_id TEXT NOT NULL, target_user_id TEXT NOT NULL,
      reason TEXT NOT NULL, details TEXT, created_at TEXT NOT NULL DEFAULT (datetime('now')))`).run();
    await db.prepare('CREATE INDEX IF NOT EXISTS idx_user_reports_target ON user_reports(target_user_id)').run();
  } catch { /* migration 0009 covers prod */ }
  safetySchemaReady.add(db as unknown as object);
}

async function isBlockedBetween(db: D1Database | undefined, aId: string, bId: string): Promise<boolean> {
  if (!db || !aId || !bId || aId === bId) return false;
  await ensureSafetySchema(db);
  try {
    const row = await db.prepare(
      'SELECT 1 AS x FROM user_blocks WHERE (blocker_id = ? AND blocked_id = ?) OR (blocker_id = ? AND blocked_id = ?) LIMIT 1',
    ).bind(aId, bId, bId, aId).first<any>();
    return !!row;
  } catch { return false; }
}

async function callerBlockedWith(c: any, recipientKey: unknown): Promise<boolean> {
  const db = c.env.GITCHAT_D1 as D1Database | undefined;
  if (!db || recipientKey == null) return false;
  const me = await resolveCaller(db, c);
  const target = await resolveCanonicalUser(db, recipientKey);
  if (!me || !target) return false;
  return isBlockedBetween(db, String(me.id), target.id);
}

app.post('/users/:identifier/block', jwtAuthMiddleware, async (c) => {
  const db = c.env.GITCHAT_D1 as D1Database | undefined;
  if (!db) return c.json({ error: 'Unavailable' }, 503);
  await ensureSafetySchema(db);
  const me = await resolveCaller(db, c);
  if (!me) return c.json({ error: 'User not found' }, 404);
  const target = await resolveCanonicalUser(db, c.req.param('identifier'));
  if (!target) return c.json({ error: 'User not found' }, 404);
  if (target.id === String(me.id)) return c.json({ error: 'You cannot block yourself' }, 400);
  await db.prepare('INSERT OR IGNORE INTO user_blocks (blocker_id, blocked_id) VALUES (?, ?)')
    .bind(String(me.id), target.id).run();
  return c.json({ ok: true, blocked: true, blocked_id: target.id, username: target.username });
});

app.delete('/users/:identifier/block', jwtAuthMiddleware, async (c) => {
  const db = c.env.GITCHAT_D1 as D1Database | undefined;
  if (!db) return c.json({ ok: true, blocked: false });
  await ensureSafetySchema(db);
  const me = await resolveCaller(db, c);
  const target = me ? await resolveCanonicalUser(db, c.req.param('identifier')) : null;
  if (me && target) {
    await db.prepare('DELETE FROM user_blocks WHERE blocker_id = ? AND blocked_id = ?')
      .bind(String(me.id), target.id).run();
  }
  return c.json({ ok: true, blocked: false });
});

app.post('/reports', jwtAuthMiddleware, async (c) => {
  const db = c.env.GITCHAT_D1 as D1Database | undefined;
  if (!db) return c.json({ error: 'Unavailable' }, 503);
  await ensureSafetySchema(db);
  const me = await resolveCaller(db, c);
  if (!me) return c.json({ error: 'User not found' }, 404);
  const body = await c.req.json().catch(() => ({}));
  const targetKey = body?.target_user_id ?? body?.targetUserId ?? body?.target ?? body?.target_username ?? body?.username;
  const reason = String(body?.reason ?? '').trim().slice(0, 500);
  if (!reason) return c.json({ error: 'Report reason is required' }, 400);
  const target = targetKey != null ? await resolveCanonicalUser(db, targetKey) : null;
  if (!target) return c.json({ error: 'User not found' }, 404);
  const details = body?.details != null ? String(body.details).slice(0, 2000) : null;
  const id = crypto.randomUUID();
  await db.prepare('INSERT INTO user_reports (id, reporter_id, target_user_id, reason, details) VALUES (?, ?, ?, ?, ?)')
    .bind(id, String(me.id), target.id, reason, details).run();
  return c.json({
    ok: true,
    report: { id, reporter_id: String(me.id), target_user_id: target.id, reason, details },
  }, 201);
});

app.delete('/account', jwtAuthMiddleware, async (c) => {
  const db = c.env.GITCHAT_D1 as D1Database | undefined;
  if (!db) return c.json({ error: 'Unavailable' }, 503);
  await ensureSafetySchema(db);
  await ensurePostInteractionSchema(db);
  await ensureRealtimeSchema(db);
  const meRow = await resolveCaller(db, c);
  const me = meRow ? await resolveCanonicalUser(db, meRow.id) : null;
  if (!me) return c.json({ error: 'User not found' }, 404);
  const uid = me.id;
  const run = async (sql: string, ...args: unknown[]) => {
    try { await db.prepare(sql).bind(...args).run(); } catch { /* optional table */ }
  };
  await run('DELETE FROM media_uploads WHERE user_id = ?', uid);
  await run('DELETE FROM post_comments WHERE post_id IN (SELECT id FROM posts WHERE author_id = ?)', uid);
  await run('DELETE FROM comments WHERE post_id IN (SELECT id FROM posts WHERE author_id = ?)', uid);
  await run('DELETE FROM post_comments WHERE author_id = ?', uid);
  await run('DELETE FROM comments WHERE author_id = ?', uid);
  await run('DELETE FROM post_likes WHERE user_id = ? OR post_id IN (SELECT id FROM posts WHERE author_id = ?)', uid, uid);
  await run('DELETE FROM likes WHERE user_id = ? OR post_id IN (SELECT id FROM posts WHERE author_id = ?)', uid, uid);
  await run('DELETE FROM saved_posts WHERE user_id = ? OR post_id IN (SELECT id FROM posts WHERE author_id = ?)', uid, uid);
  await run('DELETE FROM mentions WHERE mentioned_user_id = ? OR author_id = ?', uid, uid);
  await run('DELETE FROM posts WHERE author_id = ?', uid);
  const senderIn = aliasIn('sender_id', me.allIds);
  const recipIn = aliasIn('recipient_id', me.allIds);
  await run(`DELETE FROM messages WHERE ${senderIn.sql} OR ${recipIn.sql}`, ...senderIn.args, ...recipIn.args);
  await run('DELETE FROM pending_calls WHERE caller_id = ? OR callee_id = ?', uid, uid);
  await run('DELETE FROM device_tokens WHERE user_id = ?', uid);
  await run('DELETE FROM user_blocks WHERE blocker_id = ? OR blocked_id = ?', uid, uid);
  await run('DELETE FROM user_reports WHERE reporter_id = ? OR target_user_id = ?', uid, uid);
  await run('DELETE FROM follows WHERE follower_id = ? OR followee_id = ?', uid, uid);
  await run('DELETE FROM user_repo_links WHERE user_id = ?', uid);
  await run('DELETE FROM installations WHERE account_login = ?', me.username);
  await run('DELETE FROM users WHERE id = ?', uid);
  return c.json({ ok: true, deleted: true });
});

app.post('/messages', jwtAuthMiddleware, async (c) => {
  const body = await c.req.json().catch(() => ({}));
  const recipientKey = body?.recipient_username ?? body?.recipient_id ?? body?.to ?? body?.recipient;
  if (await callerBlockedWith(c, recipientKey)) {
    return c.json({ error: 'You cannot message this user' }, 403);
  }
  const { row, recipientOnline } = await storeMessage(c, body);
  return c.json({ ok: true, message: messageView(row), recipient_online: recipientOnline }, 201);
});

app.get('/messages/:peer', jwtAuthMiddleware, async (c) => {
  const db = c.env.GITCHAT_D1 as D1Database | undefined;
  await ensureRealtimeSchema(db);
  const meRow = await resolveCaller(db, c);
  const me = meRow ? (await resolveCanonicalUser(db, meRow.id)) : null;
  const peerCanon = await resolveCanonicalUser(db, c.req.param('peer'));
  const peer = peerCanon?.row ?? null;
  const meId = me?.id ?? '';
  const peerId = peerCanon?.id ?? '';
  if (me && peerCanon && (await isBlockedBetween(db, me.id, peerCanon.id))) {
    return c.json({ messages: [], peer: peer ? await userView(c.env, db, peer) : null });
  }
  if (me?.row) await flushQueuedForUser(c.env, db as D1Database, me.row);
  const after = String(c.req.query('after') ?? '');
  let rows: any[] = [];
  if (db && (meId || peerId || c.req.param('peer'))) {
    try {
      // Match across ALL aliases: legacy rows may carry github_id or a
      // username (any case) in sender_id/recipient_id instead of the
      // canonical uuid.
      const meAliases = me?.allIds ?? [meId, String(meRow?.username ?? '')].filter(Boolean);
      const peerParam = String(c.req.param('peer') ?? '');
      const peerAliases = peerCanon?.allIds ?? [peerParam].filter(Boolean);
      const sMe = aliasIn('sender_id', meAliases);
      const rPeer = aliasIn('recipient_id', peerAliases);
      const sPeer = aliasIn('sender_id', peerAliases);
      const rMe = aliasIn('recipient_id', meAliases);
      let sql = `SELECT * FROM messages WHERE (
        (${sMe.sql} AND ${rPeer.sql}) OR (${sPeer.sql} AND ${rMe.sql})
        OR (LOWER(sender_username) = LOWER(?) AND LOWER(recipient_username) = LOWER(?))
        OR (LOWER(sender_username) = LOWER(?) AND LOWER(recipient_username) = LOWER(?)))`;
      const args: unknown[] = [
        ...sMe.args, ...rPeer.args, ...sPeer.args, ...rMe.args,
        me?.username ?? meRow?.username ?? '', peer?.username ?? peerParam,
        peer?.username ?? peerParam, me?.username ?? meRow?.username ?? '',
      ];
      if (after) {
        // Primary cursor: a message id (rowid is monotonic with insertion
        // order; created_at ties would skip/dup rows). Fallback: a
        // timestamp cursor (epoch-ms number or ISO-8601 text, normalized
        // with REPLACE(created_at, ' ', 'T')) for legacy clients.
        const cursor = await db.prepare('SELECT rowid AS rid FROM messages WHERE id = ? LIMIT 1').bind(after).first<any>();
        if (cursor) {
          sql += ' AND rowid > ?';
          args.push(cursor.rid);
        } else if (/^\d{10,}$/.test(after)) {
          sql += " AND REPLACE(created_at, ' ', 'T') > ?";
          args.push(new Date(Number(after)).toISOString());
        } else if (/^\d{4}-\d{2}-\d{2}/.test(after)) {
          sql += " AND REPLACE(CAST(created_at AS TEXT), ' ', 'T') > ?";
          args.push(after);
        } else {
          sql += ' AND id != ?';
          args.push(after);
        }
      }
      sql += " ORDER BY REPLACE(created_at, ' ', 'T') ASC, rowid ASC LIMIT 200";
      const res = await db.prepare(sql).bind(...args).all<any>();
      rows = (res as any).results ?? [];
    } catch { rows = []; }
  }
  // Mark any returned 'sent' messages addressed to me as delivered and
  // notify each sender's canonical hub (flush above covers the common
  // path; this covers alias rows fetched after the flush snapshot).
  if (db && me) {
    for (const row of rows) {
      const addressedToMe = me.allIds.includes(String(row.recipient_id ?? ''))
        || String(row.recipient_username ?? '').toLowerCase() === me.username.toLowerCase();
      if (!addressedToMe || row.status !== 'sent') continue;
      try {
        await db.prepare('UPDATE messages SET status = ?, recipient_id = ?, delivered_at = ? WHERE id = ?')
          .bind('delivered', me.id, Date.now(), row.id).run();
        row.status = 'delivered';
        row.recipient_id = me.id;
        const sender = row.sender_id ? await resolveCanonicalUser(db, row.sender_id).catch(() => null) : null;
        await notifyHub(c.env, sender?.id ?? row.sender_id, {
          type: 'message.status', message_id: row.id,
          client_message_id: row.client_message_id ?? null,
          status: 'delivered', from: me.username, to: row.sender_username,
        });
      } catch { /* best-effort */ }
    }
  }
  return c.json({ messages: rows.map(messageView), peer: peer ? await userView(c.env, db, peer) : null });
});

app.get('/conversations', jwtAuthMiddleware, async (c) => {
  const db = c.env.GITCHAT_D1 as D1Database | undefined;
  await ensureRealtimeSchema(db);
  const me = await resolveCaller(db, c) ?? await findUserByIdentifier(db, c.req.query('username') ?? '');
  if (!db || !me) return c.json({ conversations: [] });
  await flushQueuedForUser(c.env, db, me);
  const meAliases = (await resolveCanonicalUser(db, me.id))?.allIds ?? [String(me.id)];
  const mineIn = aliasIn('sender_id', meAliases);
  const recipIn = aliasIn('recipient_id', meAliases);
  let rows: any[] = [];
  try {
    const res = await db.prepare(
      `SELECT * FROM messages WHERE ${mineIn.sql} OR ${recipIn.sql}
       OR LOWER(sender_username) = LOWER(?) OR LOWER(recipient_username) = LOWER(?)
       ORDER BY created_at DESC, id DESC LIMIT 500`,
    ).bind(...mineIn.args, ...recipIn.args, String(me.username ?? ''), String(me.username ?? '')).all<any>();
    rows = (res as any).results ?? [];
  } catch { rows = []; }
  const byPeer = new Map<string, any>();
  for (const row of rows) {
    const isMine = meAliases.includes(String(row.sender_id))
      || String(row.sender_username ?? '').toLowerCase() === String(me.username ?? '').toLowerCase();
    const peerId = isMine ? row.recipient_id : row.sender_id;
    const peerName = isMine ? row.recipient_username : row.sender_username;
    const key = String(peerId ?? peerName ?? '').toLowerCase();
    if (!key) continue;
    const entry = byPeer.get(key) ?? { peerId, peerName, last: row, lines: [] as any[], unread: 0 };
    if (entry.lines.length < 3) entry.lines.push(row);
    if (!isMine && row.status === 'delivered') entry.unread += 0; // read-state is client-owned; kept for API shape
    byPeer.set(key, entry);
  }
  const conversations: any[] = [];
  for (const entry of byPeer.values()) {
    const peerRow = entry.peerId ? await findUserByIdentifier(db, entry.peerId) : null;
    conversations.push({
      username: entry.peerName, login: entry.peerName,
      peer_id: entry.peerId ?? null,
      last_message: String(entry.last.ciphertext ?? ''),
      last_message_at: entry.last.created_at,
      updated_at: new Date(entry.last.created_at).toISOString(),
      unread_count: entry.unread,
      recent_messages: entry.lines.map(messageView),
      online: peerRow ? (await userView(c.env, db, peerRow)).online : false,
      last_seen: peerRow?.last_seen ?? null,
    });
  }
  conversations.sort((a, b) => Number(b.last_message_at) - Number(a.last_message_at));
  return c.json({ conversations });
});

//! ---------- Inbox Operations (legacy encrypted-inbox compat over /messages) ----------
app.post('/inbox', jwtAuthMiddleware, async (c) => {
  const body = await c.req.json().catch(() => ({}));
  const recipientKey = body?.recipient_username ?? body?.recipient_id ?? body?.to ?? body?.recipient;
  if (await callerBlockedWith(c, recipientKey)) {
    return c.json({ error: 'You cannot message this user' }, 403);
  }
  const { row, recipientOnline } = await storeMessage(c, body);
  return c.json({ success: true, ok: true, id: row.id, message_id: row.id, message: messageView(row), recipient_online: recipientOnline }, 201);
});

app.get('/inbox', jwtAuthMiddleware, async (c) => {
  const db = c.env.GITCHAT_D1 as D1Database | undefined;
  await ensureRealtimeSchema(db);
  const me = await resolveCaller(db, c) ?? await findUserByIdentifier(db, c.req.query('username') ?? '');
  if (!db || !me) return c.json({ records: [], messages: [] });
  await flushQueuedForUser(c.env, db, me);
  const meAliases = (await resolveCanonicalUser(db, me.id))?.allIds ?? [String(me.id)];
  const recipIn = aliasIn('recipient_id', meAliases);
  let rows: any[] = [];
  try {
    const res = await db.prepare(
      `SELECT * FROM messages WHERE ${recipIn.sql} OR LOWER(recipient_username) = LOWER(?) ORDER BY REPLACE(created_at, ' ', 'T') ASC, rowid ASC LIMIT 200`,
    ).bind(...recipIn.args, String(me.username ?? '')).all<any>();
    rows = (res as any).results ?? [];
  } catch { rows = []; }
  return c.json({ records: rows.map(messageView), messages: rows.map(messageView) });
});

app.delete('/inbox/ack', jwtAuthMiddleware, async (c) => {
  const db = c.env.GITCHAT_D1 as D1Database | undefined;
  await ensureRealtimeSchema(db);
  const body = await c.req.json().catch(() => ({}));
  const ids: string[] = Array.isArray(body?.ids) ? body.ids.map(String) : [];
  let removed = 0;
  if (db) {
    for (const id of ids) {
      try {
        const r = await db.prepare('DELETE FROM messages WHERE id = ?').bind(id).run();
        removed += Number((r as any)?.meta?.changes ?? 0);
      } catch { /* ignore */ }
    }
  }
  return c.json({ success: true, removed });
});

//! ---------- Calls: ICE config, pending invites (45s), canonical signaling ----------
//! ---------- Calls: ICE config, durable sessions, atomic signaling ----------
//! State machine (monotonic): ringing -> calling -> accepted -> connecting
//! -> connected -> ended. An ended call can never be resurrected by late
//! offer/answer/accept frames. ICE candidates are append-only rows in
//! call_ice_candidates (pure INSERTs — no JSON read-modify-write races).

const CALL_STATE_RANK: Record<string, number> = {
  ringing: 0,
  calling: 1,
  accepted: 2,
  connecting: 3,
  connected: 4,
  ended: 5,
};

const CALL_END_REASONS = new Set([
  'hangup', 'rejected', 'cancelled', 'timeout', 'busy',
  'permission_denied', 'media_error', 'ice_failed', 'client_error',
]);

function callEndReasonFor(type: string, body: any): string {
  const claimed = String(body?.end_reason ?? body?.endReason ?? '');
  if (CALL_END_REASONS.has(claimed)) return claimed;
  switch (type) {
    case 'call.reject': return 'rejected';
    case 'call.cancel': return 'cancelled';
    case 'call.busy': return 'busy';
    case 'call.error': return 'client_error';
    case 'call.hangup':
    case 'call.end':
    default: return 'hangup';
  }
}

function validSdp(value: unknown): string | null {
  if (typeof value !== 'string') return null;
  const sdp = value.trim();
  if (sdp.length === 0 || sdp.length > 100_000) return null;
  if (!sdp.startsWith('v=')) return null;
  return sdp;
}

app.get('/calls/ice-servers', jwtAuthMiddleware, async (c) => {
  const { iceServers, hasTurn, iceProvider } = resolveIceServers(c.env);
  return c.json({ ok: true, iceServers, hasTurn, iceProvider });
});

app.get('/calls/pending', jwtAuthMiddleware, async (c) => {
  const db = c.env.GITCHAT_D1 as D1Database | undefined;
  await ensureRealtimeSchema(db);
  const me = await resolveCaller(db, c);
  if (!db || !me) return c.json({ ok: true, calls: [] });
  const now = Date.now();
  let rows: any[] = [];
  try {
    await db.prepare('DELETE FROM pending_calls WHERE expires_at <= ? AND state != \'ended\'').bind(now).run();
  } catch { /* best-effort sweep */ }
  try {
    const res = await db.prepare(
      'SELECT * FROM pending_calls WHERE callee_id = ? AND expires_at > ? ORDER BY created_at DESC LIMIT 20',
    ).bind(String(me.id), now).all<any>();
    rows = (res as any).results ?? [];
  } catch { rows = []; }
  const calls = rows.filter((r: any) => r.state !== 'ended').map((r: any) => {
    let payload: any = {};
    try { payload = JSON.parse(r.invite_payload || '{}'); } catch { payload = {}; }
    return {
      id: r.id, caller: r.caller_username, caller_id: r.caller_id,
      callee: r.callee_username, room_id: r.room_id,
      video: Boolean(r.is_video), is_video: Boolean(r.is_video),
      offer_sdp: r.offer_sdp ?? payload?.sdp ?? null,
      payload, created_at: r.created_at, expires_at: r.expires_at,
    };
  });
  return c.json({ ok: true, calls });
});

app.post('/calls/signal', jwtAuthMiddleware, async (c) => {
  const db = c.env.GITCHAT_D1 as D1Database | undefined;
  await ensureRealtimeSchema(db);
  const body = await c.req.json().catch(() => ({}));
  const type = String(body?.type ?? '');
  const allowed = [
    'call.invite', 'call.ringing', 'call.accept', 'call.reject', 'call.offer',
    'call.answer', 'call.ice', 'call.connected', 'call.hangup', 'call.cancel',
    'call.busy', 'call.error', 'call.end', 'call.timeout',
  ];
  if (!allowed.includes(type)) return c.json({ error: 'Unknown signaling type' }, 400);
  // Group chats have no calls: any signaling frame addressed at a group
  // conversation (room/call/to identifiers) is rejected up front.
  if (db) {
    const idCandidates = [body?.room_id, body?.roomId, body?.call_id, body?.callId, body?.to, body?.callee, body?.group_id, body?.groupId]
      .filter((v: any) => typeof v === 'string' && v.length > 0)
      .map((v: any) => String(v));
    if (idCandidates.length) {
      try {
        const placeholders = idCandidates.map(() => '?').join(',');
        const grp = await db.prepare(`SELECT id FROM groups WHERE id IN (${placeholders}) LIMIT 1`)
          .bind(...idCandidates).first<any>();
        if (grp) return c.json({ error: 'group_calls_unsupported' }, 400);
      } catch { /* groups table unavailable: normal flow below */ }
    }
  }
  const me = await resolveCaller(db, c);
  let callId = body?.call_id != null ? String(body.call_id) : (body?.callId != null ? String(body.callId) : null);
  let existing: any = null;
  if (db && callId) {
    try { existing = await db.prepare('SELECT * FROM pending_calls WHERE id = ?').bind(callId).first<any>(); } catch { existing = null; }
  }
  if (existing && me) {
    const partyIds = [String(existing.caller_id ?? ''), String(existing.callee_id ?? '')];
    const partyNames = [String(existing.caller_username ?? '').toLowerCase(), String(existing.callee_username ?? '').toLowerCase()];
    const meLogin = String((me as any).username ?? getJwtUser(c)?.sub ?? '').toLowerCase();
    if (!partyIds.includes(String(me.id)) && !partyNames.includes(meLogin)) {
      return c.json({ error: 'Not a participant of this call' }, 403);
    }
  }
  const toKey = body?.to ?? body?.callee ?? body?.recipient_username;
  let peer = toKey != null ? await findUserByIdentifier(db, toKey) : null;
  if (!peer && existing && me) {
    const meIsCaller = String(existing.caller_id ?? '') === String(me.id)
      || String(existing.caller_username ?? '').toLowerCase() === String((me as any).username ?? '').toLowerCase();
    peer = {
      id: meIsCaller ? existing.callee_id : existing.caller_id,
      username: meIsCaller ? existing.callee_username : existing.caller_username,
    } as any;
  }
  if (!peer) return c.json({ error: 'Callee not found' }, 404);
  if (me && (await isBlockedBetween(db, String(me.id), String(peer.id)))) {
    return c.json({ error: 'You cannot call this user' }, 403);
  }
  // SDP sanity for offer/answer frames (bounded, must look like SDP).
  let sdp: string | null = null;
  if (type === 'call.offer' || type === 'call.answer') {
    sdp = validSdp(body?.sdp);
    if (!sdp) return c.json({ error: 'Invalid SDP payload' }, 400);
  } else if (body?.sdp != null) {
    sdp = validSdp(body.sdp);
  }
  const now = Date.now();
  const nowIso = new Date(now).toISOString();
  const roomId = String(body?.room_id ?? body?.roomId ?? existing?.room_id ?? `${me?.username ?? 'caller'}-${peer.username}`);
  const isEnd = ['call.reject', 'call.hangup', 'call.cancel', 'call.busy', 'call.error', 'call.end', 'call.timeout'].includes(type);
  const endReason = isEnd ? callEndReasonFor(type, body) : null;
  const currentState: string = existing?.state ?? 'ringing';
  const currentRank = CALL_STATE_RANK[currentState] ?? 0;
  const alreadyEnded = currentState === 'ended';

  // Monotonic guard: terminal frames win exactly once; late non-terminal
  // frames for an ended call are rejected instead of resurrecting it.
  if (alreadyEnded && !isEnd) {
    return c.json({ error: 'Call already ended', state: 'ended', end_reason: existing.end_reason ?? null }, 409);
  }

  const payload: Record<string, unknown> = {
    type, from: me?.username ?? body?.from ?? '',
    from_id: me?.id ?? null, to: peer.username, to_id: peer.id,
    room_id: roomId, roomId, video: Boolean(body?.video ?? body?.is_video ?? existing?.is_video),
    sdp: sdp ?? body?.sdp ?? null, candidate: body?.candidate ?? null,
    call_id: callId,
    ...(endReason ? { end_reason: endReason, endReason } : {}),
  };

  if (db && me) {
    try {
      if (type === 'call.invite') {
        callId = crypto.randomUUID();
        payload.call_id = callId;
        await db.prepare(
          'INSERT INTO pending_calls (id, caller_id, caller_username, callee_id, callee_username, room_id, is_video, invite_payload, offer_sdp, created_at, expires_at, state, answer_sdp, caller_ice, callee_ice, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
        ).bind(callId, String(me.id), me.username, String(peer.id), peer.username, roomId, payload.video ? 1 : 0, JSON.stringify(payload), sdp, now, now + 45_000, 'ringing', null, '[]', '[]', nowIso).run();
      } else if (callId) {
        const touch = async (sql: string, ...args: unknown[]) => {
          try { await db.prepare(sql).bind(...args).run(); } catch { /* pre-0013 DB */ }
        };
        if (type === 'call.offer' && sdp && currentRank < CALL_STATE_RANK.accepted) {
          await touch('UPDATE pending_calls SET offer_sdp = ?, state = \'calling\', updated_at = ? WHERE id = ? AND state != \'ended\'', sdp, nowIso, callId);
        } else if (type === 'call.answer' && sdp && currentRank < CALL_STATE_RANK.connected) {
          await touch('UPDATE pending_calls SET answer_sdp = ?, state = \'connecting\', accepted_at = COALESCE(accepted_at, ?), updated_at = ? WHERE id = ? AND state != \'ended\'', sdp, nowIso, nowIso, callId);
        } else if (type === 'call.accept' && currentRank < CALL_STATE_RANK.connected) {
          await touch('UPDATE pending_calls SET state = \'accepted\', accepted_at = COALESCE(accepted_at, ?), updated_at = ? WHERE id = ? AND state != \'ended\'', nowIso, nowIso, callId);
        } else if (type === 'call.connected') {
          await touch('UPDATE pending_calls SET state = \'connected\', updated_at = ? WHERE id = ? AND state != \'ended\'', nowIso, callId);
        } else if (type === 'call.ice' && body?.candidate != null) {
          // Pure append — concurrent writers can never lose candidates.
          const meIsCaller = String(existing?.caller_id ?? '') === String(me.id)
            || String(existing?.caller_username ?? '').toLowerCase() === String((me as any).username ?? '').toLowerCase();
          await touch(
            'INSERT INTO call_ice_candidates (call_id, role, candidate_json, created_at) VALUES (?, ?, ?, ?)',
            callId, meIsCaller ? 'caller' : 'callee', JSON.stringify(body.candidate), nowIso,
          );
          await touch('UPDATE pending_calls SET updated_at = ? WHERE id = ?', nowIso, callId);
        } else if (isEnd && !alreadyEnded) {
          await touch(
            'UPDATE pending_calls SET state = \'ended\', end_reason = ?, ended_at = ?, expires_at = ?, updated_at = ? WHERE id = ? AND state != \'ended\'',
            endReason, nowIso, now + 45_000, nowIso, callId,
          );
        }
      }
    } catch { /* signaling still forwards over the hub */ }
  }
  payload.call_id = callId;
  const delivered = await notifyHub(c.env, peer.id, payload);
  if (isEnd) {
    const endFrame = { ...payload, type: 'call.end', reason: endReason };
    await notifyHub(c.env, peer.id, endFrame);
    if (me && String(me.id) !== String(peer.id)) {
      await notifyHub(c.env, me.id, endFrame);
    }
  }
  if (type === 'call.invite') {
    pushToUserDevices(c, peer.id, {
      type: 'call.invite',
      callId: callId ?? '',
      callerId: me?.id != null ? String(me.id) : '',
      callerLogin: me?.username ?? '',
      callerAvatar: me?.avatar_url ?? '',
      isVideo: String(Boolean(payload.video)),
      sdpOffer: String(body?.sdp ?? ''),
    }, '30s');
  } else if (isEnd) {
    const cancelData = {
      type: 'call.ended',
      event: type,
      callId: callId ?? String(body?.call_id ?? ''),
      reason: endReason ?? type,
      endReason: endReason ?? type,
    };
    pushToUserDevices(c, peer.id, cancelData, '30s');
    if (me && String(me.id) !== String(peer.id)) {
      pushToUserDevices(c, me.id, { ...cancelData, callId: callId ?? '' }, '30s');
    }
  }
  return c.json({ ok: true, delivered, call_id: callId, room_id: roomId, state: isEnd ? 'ended' : currentState });
});

//! ---------- Durable call session recovery: GET /calls/:callId ----------
// Authenticated + IDOR-checked: only caller/callee may read SDP/ICE buffers,
// so a cold-launched callee tapping Accept gets the complete offer (and any
// buffered ICE) even if the WS frames were missed while backgrounded.
// Optional ?sinceIce=<lastId> returns only newer ICE rows for tiny polls.
app.get('/calls/:callId', jwtAuthMiddleware, async (c) => {
  const db = c.env.GITCHAT_D1 as D1Database | undefined;
  await ensureRealtimeSchema(db);
  const me = await resolveCaller(db, c);
  if (!db || !me) return c.json({ error: 'User not found' }, 404);
  let row: any = null;
  try {
    row = await db.prepare('SELECT * FROM pending_calls WHERE id = ?').bind(c.req.param('callId')).first<any>();
  } catch { row = null; }
  if (!row) return c.json({ error: 'Call not found' }, 404);
  const meLogin = String((me as any).username ?? getJwtUser(c)?.sub ?? '').toLowerCase();
  const isParty = String(row.caller_id ?? '') === String(me.id) || String(row.callee_id ?? '') === String(me.id)
    || String(row.caller_username ?? '').toLowerCase() === meLogin
    || String(row.callee_username ?? '').toLowerCase() === meLogin;
  if (!isParty) return c.json({ error: 'Not a participant of this call' }, 403);
  const sinceIce = Number.parseInt(String(c.req.query('sinceIce') ?? '0'), 10) || 0;
  let iceRows: any[] = [];
  try {
    const res = await db.prepare(
      'SELECT id, role, candidate_json FROM call_ice_candidates WHERE call_id = ? AND id > ? ORDER BY id ASC LIMIT 200',
    ).bind(String(row.id), sinceIce).all<any>();
    iceRows = (res as any).results ?? [];
  } catch { iceRows = []; }
  const iceCandidates = iceRows.map((r: any) => {
    let candidate: any = null;
    try { candidate = JSON.parse(String(r.candidate_json ?? 'null')); } catch { candidate = null; }
    return { id: Number(r.id), role: String(r.role), candidate };
  });
  const parseArr = (raw: unknown) => { try { const v = JSON.parse(String(raw ?? '[]')); return Array.isArray(v) ? v : []; } catch { return []; } };
  let invitePayload: any = {};
  try { invitePayload = JSON.parse(row.invite_payload || '{}'); } catch { invitePayload = {}; }
  const { iceServers, hasTurn, iceProvider } = resolveIceServers(c.env);
  const lastIceId = iceCandidates.length ? iceCandidates[iceCandidates.length - 1].id : sinceIce;
  return c.json({
    ok: true,
    callId: row.id, call_id: row.id, id: row.id,
    callerId: row.caller_id, caller_id: row.caller_id, caller: row.caller_username, caller_username: row.caller_username,
    calleeId: row.callee_id, callee_id: row.callee_id, callee: row.callee_username, callee_username: row.callee_username,
    room_id: row.room_id, roomId: row.room_id,
    isVideo: Boolean(row.is_video), is_video: Boolean(row.is_video), video: Boolean(row.is_video),
    state: row.state ?? 'ringing',
    endReason: row.end_reason ?? null, end_reason: row.end_reason ?? null,
    offerSdp: row.offer_sdp ?? invitePayload?.sdp ?? null,
    offer_sdp: row.offer_sdp ?? invitePayload?.sdp ?? null,
    answerSdp: row.answer_sdp ?? null, answer_sdp: row.answer_sdp ?? null,
    acceptedAt: row.accepted_at ?? null, accepted_at: row.accepted_at ?? null,
    endedAt: row.ended_at ?? null, ended_at: row.ended_at ?? null,
    updatedAt: row.updated_at ?? null, updated_at: row.updated_at ?? null,
    iceCandidates,
    lastIceId,
    // Legacy JSON-array ICE (pre-0013 sessions) kept for older readers.
    caller_ice: parseArr(row.caller_ice), callee_ice: parseArr(row.callee_ice),
    callerIce: parseArr(row.caller_ice), calleeIce: parseArr(row.callee_ice),
    iceServers, hasTurn, iceProvider,
    created_at: row.created_at, expires_at: row.expires_at,
  });
});


//! ---------- Link previews (authenticated, SSRF-hardened) ----------
//! Fetches OpenGraph metadata server-side so clients never contact external
//! sites directly (IP privacy). Only http/https, no URL credentials, no
//! private/loopback/link-local/metadata hosts — re-validated on every
//! redirect hop. Bodies capped at 256 KiB, 4s timeout.

function decodeHtmlEntities(text: string): string {
  return text
    .replace(/&#x([0-9a-fA-F]+);/g, (_, h: string) =>
      String.fromCodePoint(Number.parseInt(h, 16)))
    .replace(/&#(\d+);/g, (_, d: string) =>
      String.fromCodePoint(Number.parseInt(d, 10)))
    .replace(/&quot;/g, '"')
    .replace(/&#0?39;/g, "'")
    .replace(/&apos;/g, "'")
    .replace(/&lt;/g, '<')
    .replace(/&gt;/g, '>')
    .replace(/&nbsp;/g, ' ')
    .replace(/&amp;/g, '&');
}

function metaContent(html: string, property: string): string | null {
  const wanted = property.toLowerCase();
  // Both attribute orders: property=.. content=.. and content=.. property=..
  const patterns = [
    new RegExp(`<meta[^>]*property=["']${wanted}["'][^>]*content=["']([^"']*)["']`, 'i'),
    new RegExp(`<meta[^>]*content=["']([^"']*)["'][^>]*property=["']${wanted}["']`, 'i'),
    new RegExp(`<meta[^>]*name=["']${wanted}["'][^>]*content=["']([^"']*)["']`, 'i'),
  ];
  for (const re of patterns) {
    const m = html.match(re);
    if (m?.[1]) return decodeHtmlEntities(m[1]).replace(/\s+/g, ' ').trim();
  }
  return null;
}

function validatePreviewUrl(raw: string): URL | null {
  let url: URL;
  try {
    url = new URL(raw);
  } catch {
    return null;
  }
  if (url.protocol !== 'http:' && url.protocol !== 'https:') return null;
  if (url.username || url.password) return null;
  // Standard ports only (URL normalizes default ports to '').
  if (url.port !== '') return null;
  url.hash = '';
  const host = url.hostname.toLowerCase().replace(/^\[/, '').replace(/\]$/, '');
  if (!host || host === 'localhost' || host.endsWith('.localhost') ||
      host.endsWith('.local') || host.endsWith('.internal') ||
      host.endsWith('.lan') || host.endsWith('.home')) {
    return null;
  }
  if (isPrivateHostname(host)) return null;
  return url;
}

async function fetchPreviewHtml(startUrl: URL): Promise<string | null> {
  let current: URL | null = startUrl;
  for (let hop = 0; hop <= 3 && current; hop++) {
    let res: Response;
    try {
      res = await fetch(current.toString(), {
        redirect: 'manual',
        signal: AbortSignal.timeout(4000),
        headers: {
          'User-Agent': 'GitChat-LinkPreview/1.0',
          Accept: 'text/html,application/xhtml+xml',
        },
      });
    } catch {
      return null;
    }
    if (res.status >= 300 && res.status < 400) {
      const location = res.headers.get('location');
      if (!location) return null;
      let next: URL | null = null;
      try { next = validatePreviewUrl(new URL(location, current).toString()); } catch { return null; }
      current = next; // private redirect targets die here
      continue;
    }
    if (!res.ok || !res.body) return null;
    const reader = res.body.getReader();
    const chunks: Uint8Array[] = [];
    let total = 0;
    try {
      for (;;) {
        const { done, value } = await reader.read();
        if (done) break;
        total += value.byteLength;
        if (total > 262_144) {
          await reader.cancel().catch(() => undefined);
          break;
        }
        chunks.push(value);
      }
    } catch {
      return null;
    }
    const bytes = new Uint8Array(total);
    let offset = 0;
    for (const chunk of chunks) {
      bytes.set(chunk, offset);
      offset += chunk.byteLength;
    }
    return new TextDecoder('utf-8').decode(bytes);
  }
  return null;
}

async function handleLinkPreview(c: any) {
  const rawUrl = String(c.req.query('url') ?? '');
  const url = validatePreviewUrl(rawUrl);
  if (!url) return c.json({ error: 'Invalid or disallowed URL' }, 400);
  const html = await fetchPreviewHtml(url);
  if (html == null) return c.json({ error: 'Could not fetch link preview' }, 502);
  const titleMatch = html.match(/<title[^>]*>([^<]*)<\/title>/i);
  // Prefer the &lt;title&gt; element fallback over nothing; OG wins below.
  let image: string | null = null;
  const rawImage = metaContent(html, 'og:image');
  if (rawImage) {
    try {
      const resolved = new URL(rawImage, url);
      if (resolved.protocol === 'https:' || resolved.protocol === 'http:') {
        if (!isPrivateHostname(resolved.hostname) &&
            !resolved.username && !resolved.password) {
          image = resolved.toString().slice(0, 2000);
        }
      }
    } catch { /* ignore malformed og:image */ }
  }
  c.header('Cache-Control', 'private, max-age=3600');
  return c.json({
    url: url.toString(),
    domain: url.hostname.toLowerCase(),
    title: (metaContent(html, 'og:title') ??
      (titleMatch ? decodeHtmlEntities(titleMatch[1]).replace(/\s+/g, ' ').trim() : null) ??
      url.hostname).slice(0, 300),
    description: (metaContent(html, 'og:description') ??
      metaContent(html, 'description') ?? '').slice(0, 500),
    image,
  });
}

app.get('/link-preview', jwtAuthMiddleware, handleLinkPreview);
app.get('/links/preview', jwtAuthMiddleware, handleLinkPreview);

//! ---------- Persistent per-user realtime socket: GET /ws?token= ----------
//! Worker authenticates, flushes queued mail, marks presence, fans
//! presence to recent peers, then forwards the upgrade to USER_HUB.
app.get('/ws', jwtAuthMiddleware, async (c) => {
  if (c.req.header('Upgrade') !== 'websocket') {
    return c.json({ error: 'Expected WebSocket upgrade' }, 426);
  }
  const db = c.env.GITCHAT_D1 as D1Database | undefined;
  // Connect UserHub under the canonical users.id (never the raw JWT sub /
  // github_id alias) so POST /messages pushes land on this socket.
  const jwtUser = getJwtUser(c);
  const caller = await resolveCaller(db, c);
  const me = caller
    ?? await ensureUserRow(db, { githubId: jwtUser?.github_id, username: String(jwtUser?.sub ?? '') });
  const canonical = me ? await resolveCanonicalUser(db, me.id) : null;
  const userId = canonical?.id ?? (me ? String(me.id) : String(jwtUser?.sub ?? 'unknown'));
  const login = canonical?.username ?? me?.username ?? String(jwtUser?.sub ?? '');
  if (db && me) {
    await ensureRealtimeSchema(db);
    await touchLastSeen(db, userId);
    await flushQueuedForUser(c.env, db, me).catch(() => 0);
    void fanPresence(c.env, db, me, true);
  }
  const stub = c.env.USER_HUB.get(c.env.USER_HUB.idFromName(userId));
  const forwarded = new Request(
    `https://userhub/ws?userId=${encodeURIComponent(userId)}&login=${encodeURIComponent(login)}`,
    { headers: { Upgrade: 'websocket' } },
  );
  return stub.fetch(forwarded);
});

//! ---------- Groups: IDOR-checked list/create/messages ----------
//! Membership lives in groups/group_members (migration 0001). Message bodies
//! reuse the messages table with group_id set; ciphertext stays opaque to
//! the server exactly like DMs.

const groupChatSchemaReady = new WeakSet<object>();
/** Idempotent runtime schema for rich group chat (migration 0014). */
async function ensureGroupChatSchema(db: D1Database | undefined): Promise<void> {
  if (!db || groupChatSchemaReady.has(db as unknown as object)) return;
  const alters: string[] = [
    'ALTER TABLE groups ADD COLUMN avatar_url TEXT',
    'ALTER TABLE groups ADD COLUMN description TEXT',
    'ALTER TABLE groups ADD COLUMN status_text TEXT',
    'ALTER TABLE groups ADD COLUMN status_updated_by TEXT',
    'ALTER TABLE groups ADD COLUMN status_updated_at TEXT',
    'ALTER TABLE groups ADD COLUMN settings_json TEXT',
    'ALTER TABLE groups ADD COLUMN next_seq INTEGER NOT NULL DEFAULT 1',
    'ALTER TABLE groups ADD COLUMN pinned_message_id TEXT',
    'ALTER TABLE groups ADD COLUMN invite_code TEXT',
    'ALTER TABLE groups ADD COLUMN updated_at TEXT',
    'ALTER TABLE group_members ADD COLUMN last_read_seq INTEGER NOT NULL DEFAULT 0',
    'ALTER TABLE group_members ADD COLUMN last_read_at TEXT',
    'ALTER TABLE group_members ADD COLUMN muted_until TEXT',
    'ALTER TABLE messages ADD COLUMN group_seq INTEGER',
    'ALTER TABLE messages ADD COLUMN client_temp_id TEXT',
    "ALTER TABLE messages ADD COLUMN msg_type TEXT NOT NULL DEFAULT 'text'",
    'ALTER TABLE messages ADD COLUMN attachment_json TEXT',
    'ALTER TABLE messages ADD COLUMN edited_at TEXT',
    'ALTER TABLE messages ADD COLUMN deleted_at TEXT',
  ];
  for (const ddl of alters) {
    try { await db.prepare(ddl).run(); } catch { /* column already exists */ }
  }
  try {
    await db.prepare(`CREATE TABLE IF NOT EXISTS group_status_history (
      id TEXT PRIMARY KEY, group_id TEXT NOT NULL, text TEXT NOT NULL,
      updated_by TEXT NOT NULL, created_at TEXT NOT NULL)`).run();
    await db.prepare('CREATE INDEX IF NOT EXISTS idx_group_status_history_group ON group_status_history(group_id, created_at DESC)').run();
    await db.prepare(`CREATE TABLE IF NOT EXISTS message_reactions (
      message_id TEXT NOT NULL, user_id TEXT NOT NULL, emoji TEXT NOT NULL,
      created_at TEXT NOT NULL, PRIMARY KEY (message_id, user_id, emoji))`).run();
    await db.prepare('CREATE INDEX IF NOT EXISTS idx_message_reactions_message ON message_reactions(message_id)').run();
    await db.prepare('CREATE INDEX IF NOT EXISTS idx_group_messages_order ON messages(group_id, group_seq DESC)').run();
    await db.prepare('CREATE INDEX IF NOT EXISTS idx_group_messages_type ON messages(group_id, msg_type, group_seq DESC)').run();
  } catch { /* migration 0014 covers prod */ }
  try {
    // Unique so concurrent client_temp_id retries collapse (NULLs exempt).
    await db.prepare('CREATE UNIQUE INDEX IF NOT EXISTS idx_group_temp_id ON messages(group_id, sender_id, client_temp_id)').run();
  } catch { /* pre-existing duplicates: app-level dedupe still applies */ }
  groupChatSchemaReady.add(db as unknown as object);
}

interface GroupSettings {
  onlyAdminsEditInfo: boolean;
  onlyAdminsPost: boolean;
  onlyAdminsAddMembers: boolean;
}

function parseGroupSettings(group: any): GroupSettings {
  const raw = parseJsonSafe(group?.settings_json) as Record<string, unknown> | null;
  return {
    onlyAdminsEditInfo: raw?.onlyAdminsEditInfo === true,
    onlyAdminsPost: raw?.onlyAdminsPost === true,
    onlyAdminsAddMembers: raw?.onlyAdminsAddMembers === true,
  };
}

function isGroupAdminRole(role: unknown): boolean {
  return role === 'owner' || role === 'admin';
}

/** Atomically allocate the next per-group sequence (monotonic, gap-tolerant). */
async function allocateGroupSeq(db: D1Database, groupId: string, nowIso: string): Promise<number> {
  try {
    const row = await db.prepare(
      'UPDATE groups SET next_seq = next_seq + 1, updated_at = ? WHERE id = ? RETURNING next_seq - 1 AS seq',
    ).bind(nowIso, groupId).first<any>();
    if (row?.seq != null) return Number(row.seq);
  } catch { /* RETURNING unsupported: fall through to read-modify-write */ }
  const cur = await db.prepare('SELECT next_seq FROM groups WHERE id = ?').bind(groupId).first<any>();
  const next = Number(cur?.next_seq ?? 1);
  await db.prepare('UPDATE groups SET next_seq = ?, updated_at = ? WHERE id = ?')
    .bind(next + 1, nowIso, groupId).run();
  return next;
}

function isSafeAttachmentUrl(raw: unknown): string | null {
  if (typeof raw !== 'string') return null;
  const url = raw.trim();
  if (!url || url.length > 2000) return null;
  if (url.startsWith('/media/')) return url;
  if (/^data:image\/(jpeg|png|webp|gif);base64,[A-Za-z0-9+/=\s]+$/.test(url)) {
    return url.length <= 600_000 ? url : null;
  }
  try {
    const u = new URL(url);
    if (u.protocol !== 'https:' && u.protocol !== 'http:') return null;
    if (u.username || u.password) return null;
    if (isPrivateHostname(u.hostname)) return null;
    return u.toString();
  } catch { return null; }
}

function sanitizeFilename(raw: unknown): string {
  return String(raw ?? '')
    .replace(/[\\/:*?"<>|\u0000-\u001f]/g, '_')
    .replace(/\s+/g, ' ')
    .trim()
    .slice(0, 200);
}

/** Validate/normalize a client attachment; unknown keys are dropped. */
function sanitizeAttachment(input: unknown): { attachment: Record<string, unknown> | null; error?: string } {
  if (input == null) return { attachment: null };
  if (typeof input !== 'object' || Array.isArray(input)) return { attachment: null, error: 'Invalid attachment' };
  const a = input as Record<string, unknown>;
  const url = isSafeAttachmentUrl(a.url ?? a.media_url);
  if (!url) return { attachment: null, error: 'Invalid attachment URL' };
  const out: Record<string, unknown> = { url };
  if (typeof a.mime === 'string' && a.mime.length <= 100) out.mime = a.mime;
  if (typeof a.mimeType === 'string' && a.mimeType.length <= 100) out.mimeType = a.mimeType;
  const filename = sanitizeFilename(a.filename ?? a.name);
  if (filename) out.filename = filename;
  if (typeof a.byteSize === 'number' && Number.isFinite(a.byteSize) && a.byteSize >= 0 && a.byteSize <= 100 * 1024 * 1024) out.byteSize = Math.floor(a.byteSize);
  if (typeof a.width === 'number' && a.width > 0 && a.width <= 10000) out.width = Math.floor(a.width);
  if (typeof a.height === 'number' && a.height > 0 && a.height <= 10000) out.height = Math.floor(a.height);
  if (typeof a.caption === 'string') out.caption = a.caption.slice(0, 2000);
  if (Array.isArray(a.items)) {
    const items: Array<Record<string, unknown>> = [];
    for (const raw of a.items.slice(0, 10)) {
      if (!raw || typeof raw !== 'object') continue;
      const it = raw as Record<string, unknown>;
      const iu = isSafeAttachmentUrl(it.url ?? it.media_url);
      if (!iu) continue;
      const entry: Record<string, unknown> = { url: iu };
      if (typeof it.type === 'string') entry.type = it.type.slice(0, 20);
      if (typeof it.width === 'number') entry.width = Math.floor(it.width);
      if (typeof it.height === 'number') entry.height = Math.floor(it.height);
      items.push(entry);
    }
    if (items.length) out.items = items;
  }
  if (a.linkPreview && typeof a.linkPreview === 'object') {
    const lp = a.linkPreview as Record<string, unknown>;
    const lurl = isSafeAttachmentUrl(lp.url);
    if (lurl) {
      out.linkPreview = {
        url: lurl,
        title: String(lp.title ?? '').slice(0, 300),
        description: String(lp.description ?? '').slice(0, 500),
        image: isSafeAttachmentUrl(lp.image) ?? undefined,
      };
    }
  }
  return { attachment: out };
}

async function getGroupMembership(db: D1Database, groupId: string, user: any): Promise<{ group: any; member: any } | null> {
  const group = await db.prepare('SELECT * FROM groups WHERE id = ?').bind(groupId).first<any>();
  if (!group) return null;
  const alias = aliasIn('user_id', [
    String(user?.id ?? ''),
    String(user?.username ?? ''),
    String(user?.github_id ?? ''),
  ].filter(Boolean));
  if (!alias.args.length) return null;
  const member = await db.prepare(
    `SELECT * FROM group_members WHERE group_id = ? AND (${alias.sql}) LIMIT 1`,
  ).bind(groupId, ...alias.args).first<any>();
  return member ? { group, member } : null;
}

async function requireGroupMember(db: D1Database, groupId: string, user: any): Promise<any | null> {
  await ensureGroupChatSchema(db);
  const found = await getGroupMembership(db, groupId, user);
  return found ? found.group : null;
}

async function broadcastToGroup(
  env: Env, db: D1Database, groupId: string,
  payload: Record<string, unknown>, excludeUserId?: unknown,
): Promise<void> {
  try {
    const members = await db.prepare('SELECT user_id FROM group_members WHERE group_id = ?').bind(groupId).all<any>();
    for (const m of ((members as any).results ?? [])) {
      if (excludeUserId != null && String(m.user_id) === String(excludeUserId)) continue;
      await notifyHub(env, m.user_id, payload);
    }
  } catch { /* offline members reconcile via GET */ }
}

/** Insert a server-generated system message with the next group_seq. */
async function insertGroupSystemMessage(
  db: D1Database, groupId: string, actor: any, text: string,
): Promise<Record<string, unknown> | null> {
  const nowIso = new Date().toISOString();
  const seq = await allocateGroupSeq(db, groupId, nowIso);
  const row: Record<string, unknown> = {
    id: crypto.randomUUID(), client_message_id: null,
    sender_id: String(actor?.id ?? ''), sender_username: String(actor?.username ?? ''),
    recipient_id: null, recipient_username: '', group_id: groupId,
    ciphertext: text, nonce: '', kind: 'msg', status: 'sent',
    created_at: nowIso, delivered_at: null,
    reply_to_id: null, reply_to_sender: null, reply_to_preview: null,
    group_seq: seq, client_temp_id: null, msg_type: 'system',
    attachment_json: null, edited_at: null, deleted_at: null,
  };
  await db.prepare(
    'INSERT INTO messages (id, client_message_id, sender_id, sender_username, recipient_id, recipient_username, group_id, ciphertext, nonce, kind, status, created_at, delivered_at, reply_to_id, reply_to_sender, reply_to_preview, group_seq, client_temp_id, msg_type, attachment_json, edited_at, deleted_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
  ).bind(row.id, row.client_message_id, row.sender_id, row.sender_username, row.recipient_id, row.recipient_username, row.group_id, row.ciphertext, row.nonce, row.kind, row.status, row.created_at, row.delivered_at, row.reply_to_id, row.reply_to_sender, row.reply_to_preview, row.group_seq, row.client_temp_id, row.msg_type, row.attachment_json, row.edited_at, row.deleted_at).run();
  return messageView(row);
}

async function reactionsForMessages(db: D1Database, ids: string[], viewerId: unknown): Promise<Map<string, Array<Record<string, unknown>>>> {
  const out = new Map<string, Array<Record<string, unknown>>>();
  if (!ids.length) return out;
  try {
    const placeholders = ids.map(() => '?').join(',');
    const rows = ((await db.prepare(
      `SELECT message_id, user_id, emoji FROM message_reactions WHERE message_id IN (${placeholders}) ORDER BY created_at ASC`,
    ).bind(...ids).all<any>()) as any).results ?? [];
    const byMessage = new Map<string, Map<string, any>>();
    for (const r of rows) {
      let per = byMessage.get(r.message_id);
      if (!per) { per = new Map(); byMessage.set(r.message_id, per); }
      let agg = per.get(r.emoji);
      if (!agg) { agg = { emoji: r.emoji, count: 0, users: [] as string[], reactedByMe: false }; per.set(r.emoji, agg); }
      agg.count++;
      agg.users.push(String(r.user_id));
      if (String(r.user_id) === String(viewerId ?? '')) agg.reactedByMe = true;
    }
    for (const [mid, per] of byMessage) out.set(mid, [...per.values()]);
  } catch { /* pre-0014 DB: no reactions table */ }
  return out;
}

async function groupView(db: D1Database, group: any, member: any): Promise<Record<string, unknown>> {
  let memberCount = 0;
  try {
    const row = await db.prepare('SELECT COUNT(*) AS n FROM group_members WHERE group_id = ?').bind(String(group.id)).first<any>();
    memberCount = Number(row?.n ?? 0);
  } catch { /* ignore */ }
  const admin = isGroupAdminRole(member?.role);
  const settings = parseGroupSettings(group);
  return {
    id: group.id, group_id: group.id, name: group.name,
    avatar_url: group.avatar_url ?? null, avatarUrl: group.avatar_url ?? null,
    description: group.description ?? null,
    status_text: group.status_text ?? null, statusText: group.status_text ?? null,
    status_updated_by: group.status_updated_by ?? null,
    status_updated_at: group.status_updated_at ?? null,
    settings, settings_json: group.settings_json ?? null,
    pinned_message_id: group.pinned_message_id ?? null,
    pinnedMessageId: group.pinned_message_id ?? null,
    invite_code: admin ? (group.invite_code ?? null) : null,
    inviteCode: admin ? (group.invite_code ?? null) : null,
    owner_id: group.owner_id ?? null, created_by: group.owner_id ?? null,
    linked_repo: group.linked_repo ?? null,
    member_count: memberCount, memberCount,
    my_role: member?.role ?? null, myRole: member?.role ?? null,
    is_admin: admin, isAdmin: admin,
    last_read_seq: member?.last_read_seq ?? 0,
    created_at: group.created_at, updated_at: group.updated_at ?? null,
  };
}

app.post('/groups', jwtAuthMiddleware, async (c) => {
  const db = c.env.GITCHAT_D1 as D1Database | undefined;
  if (!db) return c.json({ error: 'Unavailable' }, 503);
  const me = await resolveCaller(db, c);
  if (!me) return c.json({ error: 'User not found' }, 404);
  const body = await c.req.json().catch(() => ({}));
  const name = String(body?.name ?? body?.title ?? '').trim().slice(0, 120);
  if (!name) return c.json({ error: 'Group name is required' }, 400);
  const rawMembers: string[] = Array.isArray(body?.members)
    ? body.members.map((m: any) => String(m?.username ?? m?.login ?? m)).filter(Boolean)
    : [];
  const groupId = crypto.randomUUID();
  const now = Date.now();
  await ensureGroupChatSchema(db);
  const defaultSettings = JSON.stringify({ onlyAdminsEditInfo: true, onlyAdminsPost: false });
  try {
    await db.prepare(
      'INSERT INTO groups (id, name, owner_id, linked_repo, created_at, settings_json, next_seq, updated_at) VALUES (?, ?, ?, ?, ?, ?, 1, ?)',
    ).bind(groupId, name, String(me.id), body?.linked_repo ?? body?.linkedRepo ?? null, now, defaultSettings, new Date(now).toISOString()).run();
  } catch {
    await db.prepare(
      'INSERT INTO groups (id, name, owner_id, linked_repo, created_at) VALUES (?, ?, ?, ?, ?)',
    ).bind(groupId, name, String(me.id), body?.linked_repo ?? body?.linkedRepo ?? null, now).run();
  }
  const memberIds = new Set<string>([String(me.id)]);
  const members: Array<Record<string, unknown>> = [{ user_id: String(me.id), username: me.username, role: 'owner' }];
  for (const login of rawMembers.slice(0, 100)) {
    const canon = await resolveCanonicalUser(db, login).catch(() => null);
    if (!canon || memberIds.has(canon.id)) continue;
    memberIds.add(canon.id);
    members.push({ user_id: canon.id, username: canon.username, role: 'member' });
  }
  for (const m of members) {
    await db.prepare('INSERT OR IGNORE INTO group_members (group_id, user_id, role, joined_at) VALUES (?, ?, ?, ?)')
      .bind(groupId, m.user_id, m.role, now).run();
  }
  return c.json({
    ok: true, success: true,
    group: { id: groupId, group_id: groupId, name, created_by: String(me.id), owner_id: String(me.id), members, created_at: now },
  }, 201);
});

app.get('/groups', jwtAuthMiddleware, async (c) => {
  const db = c.env.GITCHAT_D1 as D1Database | undefined;
  if (!db) return c.json({ groups: [] });
  const me = await resolveCaller(db, c);
  if (!me) return c.json({ groups: [] });
  await ensureGroupChatSchema(db);
  const alias = aliasIn('gm.user_id', [
    String(me.id ?? ''),
    String(me.username ?? ''),
    String(me.github_id ?? ''),
  ].filter(Boolean));
  let rows: any[] = [];
  try {
    let res: any;
    try {
      res = await db.prepare(
        `SELECT g.id, g.name, g.owner_id, g.linked_repo, g.created_at,
                g.avatar_url, g.description, g.status_text, g.status_updated_at,
                g.pinned_message_id, g.updated_at, gm.role AS my_role,
                (SELECT COUNT(*) FROM group_members gm2 WHERE gm2.group_id = g.id) AS member_count
           FROM groups g JOIN group_members gm ON gm.group_id = g.id
          WHERE ${alias.sql}
          ORDER BY g.created_at DESC`,
      ).bind(...alias.args).all<any>();
    } catch {
      res = await db.prepare(
        `SELECT g.id, g.name, g.owner_id, g.linked_repo, g.created_at,
                (SELECT COUNT(*) FROM group_members gm2 WHERE gm2.group_id = g.id) AS member_count
           FROM groups g JOIN group_members gm ON gm.group_id = g.id
          WHERE ${alias.sql}
          ORDER BY g.created_at DESC`,
      ).bind(...alias.args).all<any>();
    }
    rows = (res as any).results ?? [];
  } catch { rows = []; }
  return c.json({
    groups: rows.map((g: any) => ({
      id: g.id, group_id: g.id, name: g.name, created_by: g.owner_id, owner_id: g.owner_id,
      linked_repo: g.linked_repo ?? null, member_count: Number(g.member_count ?? 0),
      avatar_url: g.avatar_url ?? null, avatarUrl: g.avatar_url ?? null,
      description: g.description ?? null,
      status_text: g.status_text ?? null, statusText: g.status_text ?? null,
      status_updated_at: g.status_updated_at ?? null,
      pinned_message_id: g.pinned_message_id ?? null,
      my_role: g.my_role ?? null, myRole: g.my_role ?? null,
      created_at: g.created_at, updated_at: g.updated_at ?? null,
    })),
  });
});

app.post('/groups/:id/members', jwtAuthMiddleware, async (c) => {
  const db = c.env.GITCHAT_D1 as D1Database | undefined;
  if (!db) return c.json({ error: 'Unavailable' }, 503);
  const me = await resolveCaller(db, c);
  if (!me) return c.json({ error: 'User not found' }, 404);
  const groupId = c.req.param('id');
  const found = await getGroupMembership(db, groupId, me);
  if (!found) return c.json({ error: 'Group not found' }, 404);
  const settings = parseGroupSettings(found.group);
  if (settings.onlyAdminsAddMembers && !isGroupAdminRole(found.member.role)) {
    return c.json({ error: 'Only admins can add members' }, 403);
  }
  const body = await c.req.json().catch(() => ({}));
  const logins: string[] = Array.isArray(body?.members)
    ? body.members.map((m: any) => String(m?.username ?? m?.login ?? m)).filter(Boolean)
    : [String(body?.username ?? body?.login ?? body?.user_id ?? body?.userId ?? '').trim()].filter(Boolean);
  if (!logins.length) return c.json({ error: 'username is required' }, 400);
  const added: Array<Record<string, unknown>> = [];
  for (const login of logins.slice(0, 100)) {
    const target = await resolveCanonicalUser(db, login).catch(() => null);
    if (!target) continue;
    await db.prepare('INSERT OR IGNORE INTO group_members (group_id, user_id, role, joined_at) VALUES (?, ?, ?, ?)')
      .bind(groupId, target.id, 'member', Date.now()).run();
    added.push({ user_id: target.id, username: target.username, role: 'member' });
    const sys = await insertGroupSystemMessage(db, groupId, me, `${me.username} added ${target.username ?? login}`).catch(() => null);
    if (sys) await broadcastToGroup(c.env, db, groupId, { type: 'message.new', message: sys });
  }
  if (!added.length) return c.json({ error: 'User not found' }, 404);
  return c.json({ ok: true, success: true, group_id: groupId, user_id: added[0].user_id, added, members: added });
});

app.get('/groups/:id/messages', jwtAuthMiddleware, async (c) => {
  const db = c.env.GITCHAT_D1 as D1Database | undefined;
  await ensureRealtimeSchema(db);
  const me = await resolveCaller(db, c);
  if (!db || !me) return c.json({ messages: [] });
  const groupId = c.req.param('id');
  const found = await getGroupMembership(db, groupId, me);
  if (!found) return c.json({ error: 'Group not found' }, 404);
  const group = found.group;
  const after = String(c.req.query('after') ?? '');
  const beforeSeqRaw = c.req.query('beforeSeq');
  const limitRaw = c.req.query('limit');
  let rows: any[] = [];
  try {
    if (after) {
      // Legacy rowid cursor (kept for older clients).
      let sql = `SELECT * FROM messages WHERE group_id = ? ORDER BY REPLACE(created_at, ' ', 'T') ASC, rowid ASC LIMIT 200`;
      const args: unknown[] = [groupId];
      let cursor: any = null;
      try { cursor = await db.prepare('SELECT rowid AS rid FROM messages WHERE id = ? LIMIT 1').bind(after).first<any>(); } catch { cursor = null; }
      if (cursor) { sql = `SELECT * FROM messages WHERE group_id = ? AND rowid > ? ORDER BY REPLACE(created_at, ' ', 'T') ASC, rowid ASC LIMIT 200`; args.push(cursor.rid); }
      rows = ((await db.prepare(sql).bind(...args).all<any>()) as any).results ?? [];
    } else if (beforeSeqRaw != null || limitRaw != null) {
      // Deterministic cursor paging: latest `limit` rows strictly before
      // beforeSeq (or overall latest), re-sorted ASC by the total order.
      const limit = Math.min(200, Math.max(1, Number.parseInt(String(limitRaw ?? '40'), 10) || 40));
      const beforeSeq = beforeSeqRaw != null ? Number.parseInt(String(beforeSeqRaw), 10) : null;
      const sql = beforeSeq != null && Number.isFinite(beforeSeq)
        ? `SELECT * FROM messages WHERE group_id = ? AND IFNULL(group_seq, 0) < ? ORDER BY group_seq DESC, created_at DESC, id DESC LIMIT ?`
        : `SELECT * FROM messages WHERE group_id = ? ORDER BY group_seq DESC, created_at DESC, id DESC LIMIT ?`;
      const binds: unknown[] = beforeSeq != null && Number.isFinite(beforeSeq) ? [groupId, beforeSeq, limit] : [groupId, limit];
      const desc = ((await db.prepare(sql).bind(...binds).all<any>()) as any).results ?? [];
      rows = [...desc].reverse();
    } else {
      rows = ((await db.prepare(
        `SELECT * FROM messages WHERE group_id = ? ORDER BY REPLACE(created_at, ' ', 'T') ASC, rowid ASC LIMIT 200`,
      ).bind(groupId).all<any>()) as any).results ?? [];
    }
  } catch { rows = []; }
  const views = rows.map(messageView);
  const reactions = await reactionsForMessages(db, rows.map((r: any) => String(r.id)), me.id);
  for (const v of views) {
    v.reactions = reactions.get(String(v.id)) ?? [];
  }
  return c.json({ messages: views, group: await groupView(db, group, found.member) });
});

const GROUP_MSG_TYPES = new Set(['text', 'image', 'gif', 'file', 'system', 'link']);

app.post('/groups/:id/messages', jwtAuthMiddleware, async (c) => {
  const db = c.env.GITCHAT_D1 as D1Database | undefined;
  await ensureRealtimeSchema(db);
  const me = await resolveCaller(db, c);
  if (!db || !me) return c.json({ error: 'User not found' }, 404);
  const groupId = c.req.param('id');
  const found = await getGroupMembership(db, groupId, me);
  if (!found) return c.json({ error: 'Group not found' }, 404);
  const settings = parseGroupSettings(found.group);
  if (settings.onlyAdminsPost && !isGroupAdminRole(found.member.role)) {
    return c.json({ error: 'Only admins can post in this group' }, 403);
  }
  const body = await c.req.json().catch(() => ({}));
  const ciphertext = String(body?.ciphertext ?? body?.text ?? body?.body ?? '');
  const msgTypeRaw = String(body?.msg_type ?? body?.msgType ?? body?.type ?? body?.kind ?? 'text');
  const msgType = GROUP_MSG_TYPES.has(msgTypeRaw) ? msgTypeRaw : 'text';
  if (msgType === 'system') return c.json({ error: 'System messages are server-generated' }, 400);
  const { attachment, error: attError } = sanitizeAttachment(body?.attachment ?? body?.attachment_json ?? null);
  if (attError) return c.json({ error: attError }, 400);
  if (!ciphertext && !attachment) return c.json({ error: 'ciphertext is required' }, 400);
  if (ciphertext.length > 10000) return c.json({ error: 'Message is too long' }, 400);
  const clientTempId = typeof (body?.client_temp_id ?? body?.clientTempId ?? body?.client_message_id) === 'string'
    ? String(body?.client_temp_id ?? body?.clientTempId ?? body?.client_message_id).slice(0, 200) || null
    : null;
  // Idempotent retry: same (group, sender, client_temp_id) returns the
  // original row instead of allocating a second sequence number.
  if (clientTempId) {
    try {
      const existing = await db.prepare(
        'SELECT * FROM messages WHERE group_id = ? AND sender_id = ? AND client_temp_id = ? LIMIT 1',
      ).bind(groupId, String(me.id), clientTempId).first<any>();
      if (existing) {
        return c.json({ ok: true, success: true, deduped: true, message: messageView(existing) }, 200);
      }
    } catch { /* pre-0014 DB without the column: proceed */ }
  }
  const createdAtIso = new Date().toISOString();
  // Atomic per-group sequence allocation (never phone clocks).
  let seq: number | null = null;
  try { seq = await allocateGroupSeq(db, groupId, createdAtIso); } catch { seq = null; }
  const effectiveType = msgType === 'text' && attachment
    ? (attachment.mime === 'image/gif' || String(attachment.url).toLowerCase().includes('.gif') ? 'gif' : 'image')
    : msgType;
  const row: Record<string, unknown> = {
    id: crypto.randomUUID(), client_message_id: body?.client_message_id ?? clientTempId,
    sender_id: me.id, sender_username: String(me.username ?? ''),
    recipient_id: null, recipient_username: '',
    group_id: groupId, ciphertext,
    nonce: String(body?.nonce ?? ''),
    kind: String(body?.kind ?? 'msg'), status: 'sent',
    created_at: createdAtIso, delivered_at: null,
    reply_to_id: body?.replyToId ?? body?.reply_to_id ?? null,
    reply_to_sender: body?.replyToSender ?? body?.reply_to_sender ?? null,
    reply_to_preview: body?.replyToPreview ?? body?.reply_to_preview ?? null,
    group_seq: seq, client_temp_id: clientTempId, msg_type: effectiveType,
    attachment_json: attachment ? JSON.stringify(attachment) : null,
    edited_at: null, deleted_at: null,
  };
  try {
    await db.prepare(
      'INSERT INTO messages (id, client_message_id, sender_id, sender_username, recipient_id, recipient_username, group_id, ciphertext, nonce, kind, status, created_at, delivered_at, reply_to_id, reply_to_sender, reply_to_preview, group_seq, client_temp_id, msg_type, attachment_json, edited_at, deleted_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
    ).bind(row.id, row.client_message_id, row.sender_id, row.sender_username, row.recipient_id, row.recipient_username, row.group_id, row.ciphertext, row.nonce, row.kind, row.status, row.created_at, row.delivered_at, row.reply_to_id, row.reply_to_sender, row.reply_to_preview, row.group_seq, row.client_temp_id, row.msg_type, row.attachment_json, row.edited_at, row.deleted_at).run();
  } catch (e) {
    // Unique-index race on client_temp_id: return the winning row.
    if (clientTempId) {
      try {
        const existing = await db.prepare(
          'SELECT * FROM messages WHERE group_id = ? AND sender_id = ? AND client_temp_id = ? LIMIT 1',
        ).bind(groupId, String(me.id), clientTempId).first<any>();
        if (existing) return c.json({ ok: true, success: true, deduped: true, message: messageView(existing) }, 200);
      } catch { /* fall through to legacy insert */ }
    }
    await db.prepare(
      'INSERT INTO messages (id, client_message_id, sender_id, sender_username, recipient_id, recipient_username, group_id, ciphertext, nonce, kind, status, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
    ).bind(row.id, row.client_message_id, row.sender_id, row.sender_username, row.recipient_id, row.recipient_username, row.group_id, row.ciphertext, row.nonce, row.kind, row.status, row.created_at).run();
  }
  const view = messageView(row);
  // Unified notifications for group replies + @mentions (only current members,
  // never self, and never across a block).
  try {
    const plainFromBody = String(body?.text ?? body?.plaintext ?? body?.body ?? '').trim();
    const printableCipher = /^[\x20-\x7E\s]{1,5000}$/.test(ciphertext) ? ciphertext : '';
    const mentionText = plainFromBody || printableCipher;
    const snippet = mentionText.replace(/\s+/g, ' ').trim().slice(0, 280) || `[${effectiveType}]`;
    const notified = new Set<string>();
    if (row.reply_to_id) {
      const original = await db.prepare(
        'SELECT id, sender_id, sender_username, group_seq FROM messages WHERE id = ? AND group_id = ? LIMIT 1',
      ).bind(String(row.reply_to_id), groupId).first<any>();
      if (!original) return;
      const originalSender = String(original.sender_id ?? '');
      if (!originalSender || originalSender === String(me.id)) return;
      // Find the original sender as a group member (by id or username).
      let memberId: string | null = null;
      try {
        const row2 = await db.prepare(
          `SELECT user_id FROM group_members WHERE group_id = ? AND user_id = ? LIMIT 1`,
        ).bind(groupId, originalSender).first<any>();
        if (row2 && row2.user_id) memberId = String(row2.user_id);
      } catch {}
      if (!memberId) {
        try {
          const row2 = await db.prepare(
            `SELECT user_id FROM group_members gm JOIN users u ON u.id = gm.user_id
              WHERE gm.group_id = ? AND LOWER(u.username) = LOWER(?) LIMIT 1`,
          ).bind(groupId, originalSender).first<any>();
          if (row2 && row2.user_id) memberId = String(row2.user_id);
        } catch {}
      }
      if (!memberId || memberId === String(me.id)) return;
      notified.add(memberId);
      await emitNotification(c, db, {
        recipientId: memberId,
        actorId: String(me.id),
        actorUsername: String(me.username ?? ''),
        eventType: 'group_reply',
        groupId,
        groupSeq: seq,
        groupMessageId: String(row.id),
        targetType: 'group_message',
        targetId: String(row.id),
        snippet,
        dedupeKey: `group_reply:${String(row.id)}:${memberId}`,
        groupKey: `group:${groupId}`,
        metadata: {
          following: false,
          reply_to_id: String(row.reply_to_id),
          reply_to_sender: String(original.sender_username ?? ''),
          reply_to_preview: snippet,
        },
      });
    }
    const mentionedLogins = extractMentionLogins(mentionText);
    for (const login of mentionedLogins) {
      const member = await db.prepare(
        `SELECT gm.user_id, u.username FROM group_members gm JOIN users u ON u.id = gm.user_id
          WHERE gm.group_id = ? AND LOWER(REPLACE(u.username, '@', '')) = LOWER(?) LIMIT 1`,
      ).bind(groupId, login).first<any>();
      const memberId = member?.user_id != null ? String(member.user_id) : '';
      if (!memberId || memberId === String(me.id) || notified.has(memberId)) continue;
      // Recipient must still be an active member of this group (no leak after leave).
      const stillMember = await db.prepare('SELECT 1 AS x FROM group_members WHERE group_id = ? AND user_id = ? LIMIT 1')
        .bind(groupId, memberId).first();
      if (!stillMember) continue;
      notified.add(memberId);
      await emitNotification(c, db, {
        recipientId: memberId,
        actorId: String(me.id),
        actorUsername: String(me.username ?? ''),
        eventType: 'group_mention',
        legacyType: 'mention',
        groupId,
        groupSeq: seq,
        groupMessageId: String(row.id),
        targetType: 'group_message',
        targetId: String(row.id),
        snippet,
        dedupeKey: `group_mention:${String(row.id)}:${memberId}`,
        groupKey: `group:${groupId}`,
        metadata: { mentioned: true, following: false },
      });
    }
  } catch (err) {
    console.error('[groups] notification emit failed', err);
  }
  // Fan out to every other member's hub (message.new with group_id set).
  await broadcastToGroup(c.env, db, groupId, { type: 'message.new', message: view }, me.id);
  return c.json({ ok: true, success: true, message: view }, 201);
});

// Deep-link context for a group message notification. Membership is checked
// before any row is returned (404 for non-members; never leaks group content).
app.get('/groups/:id/messages/:msgId/context', jwtAuthMiddleware, async (c) => {
  const db = c.env.GITCHAT_D1 as D1Database | undefined;
  await ensureRealtimeSchema(db);
  const me = await resolveCaller(db, c);
  if (!db || !me) return c.json({ error: 'Group not found' }, 404);
  const groupId = c.req.param('id');
  const msgId = c.req.param('msgId');
  const found = await getGroupMembership(db, groupId, me);
  if (!found) return c.json({ error: 'Group not found' }, 404);
  let row: any = null;
  try {
    row = await db.prepare('SELECT * FROM messages WHERE id = ? AND group_id = ? LIMIT 1')
      .bind(msgId, groupId).first<any>();
  } catch { row = null; }
  if (!row) {
    return c.json({ ok: false, error: 'Message not found', deleted: true, message: null, target: { type: 'group_message', id: msgId, group_id: groupId } }, 404);
  }
  const seq = row.group_seq != null ? Number(row.group_seq) : null;
  let rows: any[] = [row];
  try {
    const limit = Math.min(40, Math.max(5, Number.parseInt(String(c.req.query('limit') ?? '20'), 10) || 20));
    if (seq != null) {
      const before = await db.prepare(
        'SELECT * FROM messages WHERE group_id = ? AND IFNULL(group_seq, 0) < ? ORDER BY group_seq DESC, created_at DESC, id DESC LIMIT ?',
      ).bind(groupId, seq, Math.floor(limit / 2)).all<any>();
      const after = await db.prepare(
        'SELECT * FROM messages WHERE group_id = ? AND IFNULL(group_seq, 0) > ? ORDER BY group_seq ASC, created_at ASC, id ASC LIMIT ?',
      ).bind(groupId, seq, Math.ceil(limit / 2)).all<any>();
      rows = [...((before as any).results ?? []), row, ...((after as any).results ?? [])];
    }
  } catch { rows = [row]; }
  const messages = rows.map(messageView);
  const reactions = await reactionsForMessages(db, rows.map((r: any) => String(r.id)), me.id);
  for (const v of messages) v.reactions = reactions.get(String(v.id)) ?? [];
  const message = messageView(row);
  message.reactions = reactions.get(String(row.id)) ?? [];
  return c.json({
    ok: true,
    message,
    messages,
    group: await groupView(db, found.group, found.member),
    target: {
      type: 'group_message', id: String(row.id), group_id: groupId,
      group_seq: seq, message_id: String(row.id), deleted: row.deleted_at != null,
    },
  });
});

//! ---------- Rich group endpoints: profile/status/roles/read/reactions ----------

/** Await a D1 single-row query, swallowing errors (sync fakes included). */
async function firstOrNull(p: PromiseLike<any>): Promise<any | null> {
  try { return await p; } catch { return null; }
}

async function groupActor(c: any): Promise<{ db: D1Database; me: any } | null> {
  const db = c.env.GITCHAT_D1 as D1Database | undefined;
  if (!db) return null;
  await ensureGroupChatSchema(db);
  const me = await resolveCaller(db, c);
  return me ? { db, me } : null;
}

app.get('/groups/:groupId', jwtAuthMiddleware, async (c) => {
  const auth = await groupActor(c);
  if (!auth) return c.json({ error: 'User not found' }, 404);
  const groupId = c.req.param('groupId');
  const found = await getGroupMembership(auth.db, groupId, auth.me);
  if (!found) return c.json({ error: 'Group not found' }, 404);
  let members: any[] = [];
  try {
    const aliasT = aliasIn('gm.user_id', [String(auth.me.id ?? ''), String(auth.me.username ?? '')].filter(Boolean));
    void aliasT;
    const res = await auth.db.prepare(
      `SELECT gm.user_id, gm.role, gm.joined_at, gm.last_read_seq, gm.last_read_at,
              u.username, u.avatar_url, u.last_seen
         FROM group_members gm LEFT JOIN users u ON u.id = gm.user_id
        WHERE gm.group_id = ? ORDER BY gm.joined_at ASC, gm.user_id ASC`,
    ).bind(groupId).all<any>();
    members = ((res as any).results ?? []) as any[];
  } catch { members = []; }
  return c.json({
    ok: true,
    group: await groupView(auth.db, found.group, found.member),
    members: members.map((m: any) => ({
      user_id: m.user_id, userId: m.user_id, username: m.username ?? m.user_id,
      avatar_url: m.avatar_url ?? null, avatarUrl: m.avatar_url ?? null,
      role: m.role, joined_at: m.joined_at ?? null, last_seen: m.last_seen ?? null,
      last_read_seq: m.last_read_seq ?? 0,
    })),
  });
});

app.patch('/groups/:groupId/profile', jwtAuthMiddleware, async (c) => {
  const auth = await groupActor(c);
  if (!auth) return c.json({ error: 'User not found' }, 404);
  const { db, me } = auth;
  const groupId = c.req.param('groupId');
  const found = await getGroupMembership(db, groupId, me);
  if (!found) return c.json({ error: 'Group not found' }, 404);
  const settings = parseGroupSettings(found.group);
  if (settings.onlyAdminsEditInfo && !isGroupAdminRole(found.member.role)) {
    return c.json({ error: 'Only admins can edit group info' }, 403);
  }
  const body = await c.req.json().catch(() => ({}));
  const sets: string[] = [];
  const binds: unknown[] = [];
  let avatarChanged = false;
  if (body?.name != null) {
    const name = String(body.name).trim();
    if (!name || name.length > 60) return c.json({ error: 'Group name must be 1-60 characters' }, 400);
    sets.push('name = ?'); binds.push(name);
  }
  if (body?.description != null) {
    const description = String(body.description).slice(0, 500);
    sets.push('description = ?'); binds.push(description);
  }
  const avatarRaw = body?.avatarUrl ?? body?.avatar_url;
  if (avatarRaw != null) {
    if (avatarRaw === '') { sets.push('avatar_url = NULL'); avatarChanged = true; }
    else {
      const ok = typeof avatarRaw === 'string' && avatarRaw.length <= 600_000 && (
        isSafeAttachmentUrl(avatarRaw) != null ||
        /^data:image\/(jpeg|png|webp);base64,/.test(String(avatarRaw))
      );
      if (!ok) return c.json({ error: 'Invalid avatar URL' }, 400);
      sets.push('avatar_url = ?'); binds.push(String(avatarRaw).slice(0, 600_000)); avatarChanged = true;
    }
  }
  if (body?.settings != null && typeof body.settings === 'object') {
    const merged: Record<string, unknown> = { ...settings, ...(body.settings as Record<string, unknown>) };
    const clean = {
      onlyAdminsEditInfo: merged.onlyAdminsEditInfo === true,
      onlyAdminsPost: merged.onlyAdminsPost === true,
      onlyAdminsAddMembers: merged.onlyAdminsAddMembers === true,
    };
    sets.push('settings_json = ?'); binds.push(JSON.stringify(clean));
  }
  if (!sets.length) return c.json({ error: 'Nothing to update' }, 400);
  const nowIso = new Date().toISOString();
  sets.push('updated_at = ?'); binds.push(nowIso);
  binds.push(groupId);
  await db.prepare(`UPDATE groups SET ${sets.join(', ')} WHERE id = ?`).bind(...binds).run();
  const updated = await db.prepare('SELECT * FROM groups WHERE id = ?').bind(groupId).first<any>();
  const text = avatarChanged
    ? `${me.username} changed the group photo`
    : `${me.username} updated the group profile`;
  const sys = await insertGroupSystemMessage(db, groupId, me, text).catch(() => null);
  const view = await groupView(db, updated ?? found.group, found.member);
  await broadcastToGroup(c.env, db, groupId, { type: 'group.profile', group_id: groupId, group: view, system_message: sys });
  if (sys) await broadcastToGroup(c.env, db, groupId, { type: 'message.new', message: sys });
  return c.json({ ok: true, success: true, group: view });
});

app.put('/groups/:groupId/status', jwtAuthMiddleware, async (c) => {
  const auth = await groupActor(c);
  if (!auth) return c.json({ error: 'User not found' }, 404);
  const { db, me } = auth;
  const groupId = c.req.param('groupId');
  const found = await getGroupMembership(db, groupId, me);
  if (!found) return c.json({ error: 'Group not found' }, 404);
  if (!isGroupAdminRole(found.member.role)) {
    return c.json({ error: 'Only admins can update the group status' }, 403);
  }
  const body = await c.req.json().catch(() => ({}));
  const textRaw = body?.status_text ?? body?.statusText ?? body?.text ?? '';
  const text = String(textRaw ?? '').trim();
  if (text.length > 280) return c.json({ error: 'Status must be 280 characters or fewer' }, 400);
  const nowIso = new Date().toISOString();
  await db.prepare(
    'UPDATE groups SET status_text = ?, status_updated_by = ?, status_updated_at = ?, updated_at = ? WHERE id = ?',
  ).bind(text || null, String(me.id), nowIso, nowIso, groupId).run();
  await db.prepare(
    'INSERT INTO group_status_history (id, group_id, text, updated_by, created_at) VALUES (?, ?, ?, ?, ?)',
  ).bind(crypto.randomUUID(), groupId, text, String(me.id), nowIso).run();
  const sysText = text ? `${me.username} updated the group status` : `${me.username} cleared the group status`;
  const sys = await insertGroupSystemMessage(db, groupId, me, sysText).catch(() => null);
  const payload = {
    type: 'group.status', group_id: groupId,
    status_text: text || null, statusText: text || null,
    status_updated_by: String(me.id), status_updated_at: nowIso,
    updated_by: String(me.id), updated_by_username: String(me.username ?? ''),
  };
  await broadcastToGroup(c.env, db, groupId, payload);
  if (sys) await broadcastToGroup(c.env, db, groupId, { type: 'message.new', message: sys });
  return c.json({ ok: true, success: true, status: { text: text || null, updated_by: String(me.id), updated_by_username: String(me.username ?? ''), updated_at: nowIso } });
});

app.get('/groups/:groupId/status/history', jwtAuthMiddleware, async (c) => {
  const auth = await groupActor(c);
  if (!auth) return c.json({ error: 'User not found' }, 404);
  const { db, me } = auth;
  const groupId = c.req.param('groupId');
  const found = await getGroupMembership(db, groupId, me);
  if (!found) return c.json({ error: 'Group not found' }, 404);
  let history: any[] = [];
  try {
    const res = await db.prepare(
      `SELECT h.text, h.updated_by, h.created_at, u.username AS updated_by_username, u.avatar_url AS updated_by_avatar
         FROM group_status_history h LEFT JOIN users u ON u.id = h.updated_by
        WHERE h.group_id = ? ORDER BY h.created_at DESC LIMIT 20`,
    ).bind(groupId).all<any>();
    history = ((res as any).results ?? []) as any[];
  } catch { history = []; }
  return c.json({
    ok: true,
    status: {
      text: found.group.status_text ?? null,
      updated_by: found.group.status_updated_by ?? null,
      updated_at: found.group.status_updated_at ?? null,
    },
    history: history.map((h: any) => ({
      text: h.text, updated_by: h.updated_by, updated_by_username: h.updated_by_username ?? h.updated_by,
      updated_by_avatar: h.updated_by_avatar ?? null, created_at: h.created_at,
    })),
  });
});

app.get('/groups/:groupId/media', jwtAuthMiddleware, async (c) => {
  const auth = await groupActor(c);
  if (!auth) return c.json({ error: 'User not found' }, 404);
  const { db, me } = auth;
  const groupId = c.req.param('groupId');
  const found = await getGroupMembership(db, groupId, me);
  if (!found) return c.json({ error: 'Group not found' }, 404);
  const type = String(c.req.query('type') ?? 'images').toLowerCase();
  const limit = Math.min(100, Math.max(1, Number.parseInt(String(c.req.query('limit') ?? '30'), 10) || 30));
  const beforeSeq = Number.parseInt(String(c.req.query('beforeSeq') ?? ''), 10);
  let where: string;
  const binds: unknown[] = [groupId];
  if (type === 'gifs') where = `group_id = ? AND msg_type = 'gif'`;
  else if (type === 'files') where = `group_id = ? AND msg_type = 'file'`;
  else if (type === 'links') where = `group_id = ? AND (msg_type = 'link' OR (msg_type = 'text' AND instr(ciphertext, 'http') > 0))`;
  else where = `group_id = ? AND msg_type = 'image'`;
  if (Number.isFinite(beforeSeq) && beforeSeq > 0) { where += ' AND IFNULL(group_seq, 0) < ?'; binds.push(beforeSeq); }
  binds.push(limit);
  let rows: any[] = [];
  try {
    rows = ((await db.prepare(
      `SELECT * FROM messages WHERE ${where} AND deleted_at IS NULL ORDER BY group_seq DESC, created_at DESC, id DESC LIMIT ?`,
    ).bind(...binds).all<any>()) as any).results ?? [];
  } catch { rows = []; }
  return c.json({ ok: true, type, messages: rows.map(messageView), items: rows.map(messageView) });
});

app.post('/groups/:groupId/read', jwtAuthMiddleware, async (c) => {
  const auth = await groupActor(c);
  if (!auth) return c.json({ error: 'User not found' }, 404);
  const { db, me } = auth;
  const groupId = c.req.param('groupId');
  const found = await getGroupMembership(db, groupId, me);
  if (!found) return c.json({ error: 'Group not found' }, 404);
  const body = await c.req.json().catch(() => ({}));
  const seq = Math.max(0, Number.parseInt(String(body?.seq ?? body?.last_read_seq ?? body?.lastReadSeq ?? '0'), 10) || 0);
  const nowIso = new Date().toISOString();
  await db.prepare(
    'UPDATE group_members SET last_read_seq = MAX(last_read_seq, ?), last_read_at = ? WHERE group_id = ? AND user_id = ?',
  ).bind(seq, nowIso, groupId, String(found.member.user_id)).run();
  await broadcastToGroup(c.env, db, groupId, {
    type: 'group.read', group_id: groupId, user_id: String(me.id),
    username: String(me.username ?? ''), seq, last_read_at: nowIso,
  }, me.id);
  return c.json({ ok: true, success: true, group_id: groupId, seq });
});

app.post('/groups/:groupId/messages/:msgId/reactions', jwtAuthMiddleware, async (c) => {
  const auth = await groupActor(c);
  if (!auth) return c.json({ error: 'User not found' }, 404);
  const { db, me } = auth;
  const groupId = c.req.param('groupId');
  const msgId = c.req.param('msgId');
  const found = await getGroupMembership(db, groupId, me);
  if (!found) return c.json({ error: 'Group not found' }, 404);
  const msg = await db.prepare('SELECT id FROM messages WHERE id = ? AND group_id = ? LIMIT 1').bind(msgId, groupId).first<any>();
  if (!msg) return c.json({ error: 'Message not found' }, 404);
  const body = await c.req.json().catch(() => ({}));
  const emoji = String(body?.emoji ?? '').trim();
  if (!emoji || emoji.length > 8 || /[\u0000-\u001f<>]/.test(emoji)) {
    return c.json({ error: 'Invalid emoji' }, 400);
  }
  const userId = String(found.member.user_id);
  let added = true;
  const existing = await firstOrNull(db.prepare(
    'SELECT emoji FROM message_reactions WHERE message_id = ? AND user_id = ? AND emoji = ? LIMIT 1',
  ).bind(msgId, userId, emoji).first<any>());
  if (existing) {
    await db.prepare('DELETE FROM message_reactions WHERE message_id = ? AND user_id = ? AND emoji = ?')
      .bind(msgId, userId, emoji).run();
    added = false;
  } else {
    await db.prepare('INSERT OR IGNORE INTO message_reactions (message_id, user_id, emoji, created_at) VALUES (?, ?, ?, ?)')
      .bind(msgId, userId, emoji, new Date().toISOString()).run();
  }
  const reactions = (await reactionsForMessages(db, [msgId], me.id)).get(msgId) ?? [];
  await broadcastToGroup(c.env, db, groupId, {
    type: 'group.reaction', group_id: groupId, message_id: msgId,
    user_id: userId, username: String(me.username ?? ''), emoji, added, reactions,
  });
  return c.json({ ok: true, success: true, added, reactions });
});

app.post('/groups/:groupId/messages/:msgId/pin', jwtAuthMiddleware, async (c) => {
  const auth = await groupActor(c);
  if (!auth) return c.json({ error: 'User not found' }, 404);
  const { db, me } = auth;
  const groupId = c.req.param('groupId');
  const msgId = c.req.param('msgId');
  const found = await getGroupMembership(db, groupId, me);
  if (!found) return c.json({ error: 'Group not found' }, 404);
  if (!isGroupAdminRole(found.member.role)) {
    return c.json({ error: 'Only admins can pin messages' }, 403);
  }
  const msg = await db.prepare('SELECT id FROM messages WHERE id = ? AND group_id = ? LIMIT 1').bind(msgId, groupId).first<any>();
  if (!msg) return c.json({ error: 'Message not found' }, 404);
  const body = await c.req.json().catch(() => ({}));
  const currently = found.group.pinned_message_id === msgId;
  const pinned = body?.pinned != null ? body.pinned === true : !currently;
  const nowIso = new Date().toISOString();
  await db.prepare('UPDATE groups SET pinned_message_id = ?, updated_at = ? WHERE id = ?')
    .bind(pinned ? msgId : null, nowIso, groupId).run();
  await broadcastToGroup(c.env, db, groupId, {
    type: 'group.pinned', group_id: groupId, message_id: msgId, pinned,
    pinned_message_id: pinned ? msgId : null,
  });
  return c.json({ ok: true, success: true, pinned, pinned_message_id: pinned ? msgId : null });
});

app.patch('/groups/:groupId/messages/:msgId', jwtAuthMiddleware, async (c) => {
  const auth = await groupActor(c);
  if (!auth) return c.json({ error: 'User not found' }, 404);
  const { db, me } = auth;
  const groupId = c.req.param('groupId');
  const msgId = c.req.param('msgId');
  const found = await getGroupMembership(db, groupId, me);
  if (!found) return c.json({ error: 'Group not found' }, 404);
  const msg = await db.prepare('SELECT * FROM messages WHERE id = ? AND group_id = ? LIMIT 1').bind(msgId, groupId).first<any>();
  if (!msg) return c.json({ error: 'Message not found' }, 404);
  if (String(msg.sender_id) !== String(me.id)) return c.json({ error: 'Only the author can edit' }, 403);
  const body = await c.req.json().catch(() => ({}));
  const text = String(body?.text ?? body?.ciphertext ?? '').trim();
  if (!text || text.length > 10000) return c.json({ error: 'Invalid message text' }, 400);
  const nowIso = new Date().toISOString();
  await db.prepare('UPDATE messages SET ciphertext = ?, edited_at = ? WHERE id = ?').bind(text, nowIso, msgId).run();
  const updated = { ...msg, ciphertext: text, edited_at: nowIso };
  await broadcastToGroup(c.env, db, groupId, { type: 'group.message_edited', group_id: groupId, message: messageView(updated) }, me.id);
  return c.json({ ok: true, success: true, message: messageView(updated) });
});

app.delete('/groups/:groupId/messages/:msgId', jwtAuthMiddleware, async (c) => {
  const auth = await groupActor(c);
  if (!auth) return c.json({ error: 'User not found' }, 404);
  const { db, me } = auth;
  const groupId = c.req.param('groupId');
  const msgId = c.req.param('msgId');
  const found = await getGroupMembership(db, groupId, me);
  if (!found) return c.json({ error: 'Group not found' }, 404);
  const msg = await db.prepare('SELECT * FROM messages WHERE id = ? AND group_id = ? LIMIT 1').bind(msgId, groupId).first<any>();
  if (!msg) return c.json({ error: 'Message not found' }, 404);
  const isAuthor = String(msg.sender_id) === String(me.id);
  if (!isAuthor && !isGroupAdminRole(found.member.role)) {
    return c.json({ error: 'Only the author or an admin can delete' }, 403);
  }
  const nowIso = new Date().toISOString();
  await db.prepare('UPDATE messages SET deleted_at = ?, ciphertext = ? WHERE id = ?').bind(nowIso, '', msgId).run();
  if (found.group.pinned_message_id === msgId) {
    await db.prepare('UPDATE groups SET pinned_message_id = NULL WHERE id = ?').bind(groupId).run();
  }
  const updated = { ...msg, deleted_at: nowIso, ciphertext: '' };
  await broadcastToGroup(c.env, db, groupId, { type: 'group.message_deleted', group_id: groupId, message: messageView(updated) });
  return c.json({ ok: true, success: true, message: messageView(updated) });
});

app.patch('/groups/:groupId/members/:userId', jwtAuthMiddleware, async (c) => {
  const auth = await groupActor(c);
  if (!auth) return c.json({ error: 'User not found' }, 404);
  const { db, me } = auth;
  const groupId = c.req.param('groupId');
  const targetId = c.req.param('userId');
  const found = await getGroupMembership(db, groupId, me);
  if (!found) return c.json({ error: 'Group not found' }, 404);
  if (!isGroupAdminRole(found.member.role)) return c.json({ error: 'Only admins can change roles' }, 403);
  const body = await c.req.json().catch(() => ({}));
  const role = String(body?.role ?? '');
  if (role !== 'admin' && role !== 'member') return c.json({ error: 'Invalid role' }, 400);
  const target = await db.prepare('SELECT * FROM group_members WHERE group_id = ? AND user_id = ? LIMIT 1')
    .bind(groupId, targetId).first<any>();
  if (!target) return c.json({ error: 'Member not found' }, 404);
  if (target.role === 'owner') return c.json({ error: 'The owner role cannot be changed' }, 403);
  if (role === 'member' && isGroupAdminRole(target.role)) {
    const admins = await db.prepare(
      `SELECT COUNT(*) AS n FROM group_members WHERE group_id = ? AND role IN ('owner', 'admin')`,
    ).bind(groupId).first<any>();
    if (Number(admins?.n ?? 0) <= 1) return c.json({ error: 'A group must keep at least one admin' }, 403);
  }
  await db.prepare('UPDATE group_members SET role = ? WHERE group_id = ? AND user_id = ?')
    .bind(role, groupId, targetId).run();
  const targetUser = await firstOrNull(db.prepare('SELECT username FROM users WHERE id = ?').bind(targetId).first<any>());
  const sys = await insertGroupSystemMessage(
    db, groupId, me,
    role === 'admin' ? `${me.username} made ${targetUser?.username ?? targetId} an admin` : `${me.username} removed ${targetUser?.username ?? targetId} as admin`,
  ).catch(() => null);
  await broadcastToGroup(c.env, db, groupId, { type: 'group.member_role', group_id: groupId, user_id: targetId, role, system_message: sys });
  if (sys) await broadcastToGroup(c.env, db, groupId, { type: 'message.new', message: sys });
  return c.json({ ok: true, success: true, user_id: targetId, role });
});

app.delete('/groups/:groupId/members/:userId', jwtAuthMiddleware, async (c) => {
  const auth = await groupActor(c);
  if (!auth) return c.json({ error: 'User not found' }, 404);
  const { db, me } = auth;
  const groupId = c.req.param('groupId');
  const targetId = c.req.param('userId');
  const found = await getGroupMembership(db, groupId, me);
  if (!found) return c.json({ error: 'Group not found' }, 404);
  if (!isGroupAdminRole(found.member.role)) return c.json({ error: 'Only admins can remove members' }, 403);
  const target = await db.prepare('SELECT * FROM group_members WHERE group_id = ? AND user_id = ? LIMIT 1')
    .bind(groupId, targetId).first<any>();
  if (!target) return c.json({ error: 'Member not found' }, 404);
  if (target.role === 'owner') return c.json({ error: 'The group owner cannot be removed' }, 403);
  const targetUser = await firstOrNull(db.prepare('SELECT username FROM users WHERE id = ?').bind(targetId).first<any>());
  const sys = await insertGroupSystemMessage(db, groupId, me, `${me.username} removed ${targetUser?.username ?? targetId} from the group`).catch(() => null);
  await db.prepare('DELETE FROM group_members WHERE group_id = ? AND user_id = ?').bind(groupId, targetId).run();
  await broadcastToGroup(c.env, db, groupId, { type: 'group.member_removed', group_id: groupId, user_id: targetId, system_message: sys });
  if (sys) await broadcastToGroup(c.env, db, groupId, { type: 'message.new', message: sys }, targetId);
  return c.json({ ok: true, success: true, user_id: targetId });
});

app.post('/groups/:groupId/leave', jwtAuthMiddleware, async (c) => {
  const auth = await groupActor(c);
  if (!auth) return c.json({ error: 'User not found' }, 404);
  const { db, me } = auth;
  const groupId = c.req.param('groupId');
  const found = await getGroupMembership(db, groupId, me);
  if (!found) return c.json({ error: 'Group not found' }, 404);
  const wasAdmin = isGroupAdminRole(found.member.role);
  const sys = await insertGroupSystemMessage(db, groupId, me, `${me.username} left the group`).catch(() => null);
  if (sys) await broadcastToGroup(c.env, db, groupId, { type: 'message.new', message: sys });
  await db.prepare('DELETE FROM group_members WHERE group_id = ? AND user_id = ?')
    .bind(groupId, String(found.member.user_id)).run();
  let promoted: any = null;
  let groupDeleted = false;
  let remaining: any[] = [];
  try {
    const res = await db.prepare(
      'SELECT * FROM group_members WHERE group_id = ? ORDER BY joined_at ASC, user_id ASC',
    ).bind(groupId).all<any>();
    remaining = ((res as any).results ?? []) as any[];
  } catch { remaining = []; }
  if (!remaining.length) {
    await db.prepare('DELETE FROM groups WHERE id = ?').bind(groupId).run();
    groupDeleted = true;
  } else if (wasAdmin && !remaining.some((m: any) => isGroupAdminRole(m.role))) {
    // Never orphan a group: earliest-joined remaining member becomes admin.
    promoted = remaining[0];
    await db.prepare('UPDATE group_members SET role = ? WHERE group_id = ? AND user_id = ?')
      .bind('admin', groupId, String(promoted.user_id)).run();
    if (String(found.group.owner_id ?? '') === String(found.member.user_id)) {
      await db.prepare('UPDATE groups SET owner_id = ? WHERE id = ?').bind(String(promoted.user_id), groupId).run();
    }
    const promotedUser = await firstOrNull(db.prepare('SELECT username FROM users WHERE id = ?').bind(String(promoted.user_id)).first<any>());
    const psys = await insertGroupSystemMessage(db, groupId, me, `${promotedUser?.username ?? promoted.user_id} is now an admin`).catch(() => null);
    await broadcastToGroup(c.env, db, groupId, {
      type: 'group.member_promoted', group_id: groupId,
      user_id: String(promoted.user_id), role: 'admin', system_message: psys,
    });
  }
  await broadcastToGroup(c.env, db, groupId, {
    type: 'group.member_left', group_id: groupId, user_id: String(found.member.user_id),
    promoted_user_id: promoted ? String(promoted.user_id) : null,
  });
  return c.json({
    ok: true, success: true, left: true, group_deleted: groupDeleted,
    promoted_user_id: promoted ? String(promoted.user_id) : null,
  });
});

app.post('/groups/:groupId/invite/reset', jwtAuthMiddleware, async (c) => {
  const auth = await groupActor(c);
  if (!auth) return c.json({ error: 'User not found' }, 404);
  const { db, me } = auth;
  const groupId = c.req.param('groupId');
  const found = await getGroupMembership(db, groupId, me);
  if (!found) return c.json({ error: 'Group not found' }, 404);
  if (!isGroupAdminRole(found.member.role)) return c.json({ error: 'Only admins can reset the invite link' }, 403);
  const code = crypto.randomUUID().replace(/-/g, '');
  await db.prepare('UPDATE groups SET invite_code = ?, updated_at = ? WHERE id = ?')
    .bind(code, new Date().toISOString(), groupId).run();
  return c.json({ ok: true, success: true, invite_code: code, inviteCode: code });
});

app.post('/groups/:groupId/typing', jwtAuthMiddleware, async (c) => {
  const auth = await groupActor(c);
  if (!auth) return c.json({ error: 'User not found' }, 404);
  const { db, me } = auth;
  const groupId = c.req.param('groupId');
  const found = await getGroupMembership(db, groupId, me);
  if (!found) return c.json({ error: 'Group not found' }, 404);
  const body = await c.req.json().catch(() => ({}));
  // Ephemeral only: relayed over UserHub sockets, NEVER written to D1.
  await broadcastToGroup(c.env, db, groupId, {
    type: 'group.typing', group_id: groupId, user_id: String(me.id),
    username: String(me.username ?? ''), typing: body?.typing !== false,
  }, me.id);
  return c.json({ ok: true, success: true });
});

app.get('/gifs/trending', jwtAuthMiddleware, async (c) => {
  const result = await fetchGifs(c.env);
  return c.json({ enabled: result.enabled, items: result.items });
});

app.get('/gifs/search', jwtAuthMiddleware, async (c) => {
  const q = String(c.req.query('q') ?? '');
  const result = await fetchGifs(c.env, { query: q });
  return c.json({ enabled: result.enabled, items: result.items });
});

//! ---------- GitHub OAuth token helper ----------
async function getGitHubToken(db: D1Database | undefined, username: string): Promise<string | null> {
  if (!db) return null;
  try {
    // Try looking up by username first, then by id (jwtUser.sub can be either)
    const result = await db.prepare(
      'SELECT github_access_token FROM users WHERE username = ? OR id = ?'
    ).bind(username, username).first();
    if (result && typeof result === 'object' && 'github_access_token' in result) {
      return (result as Record<string, unknown>).github_access_token as string | null;
    }
  } catch {
    // Column may not exist yet; token not stored
  }
  return null;
}

async function githubFetch(token: string, path: string, init?: RequestInit): Promise<Response> {
  return fetch('https://api.github.com' + path, {
    ...init,
    headers: {
      Authorization: `Bearer ${token}`,
      'User-Agent': 'GitChat-Server',
      Accept: 'application/vnd.github+json',
      ...(init?.headers ?? {}),
    },
  });
}

/**
 * Public GitHub fetch for proxy reads when the caller has no JWT / stored
 * token: uses the proper app User-Agent instead of failing with 401, so
 * public profiles/repos/README/contents always render (client additionally
 * falls back to direct api.github.com with its own token).
 */
async function githubFetchPublic(path: string, init?: RequestInit): Promise<Response> {
  return fetch('https://api.github.com' + path, {
    ...init,
    headers: {
      'User-Agent': 'GitChat-App',
      Accept: 'application/vnd.github+json',
      ...(init?.headers ?? {}),
    },
  });
}

/** Stored-token fetch when available, public fetch otherwise. */
async function githubFetchMaybeToken(
  token: string | null,
  path: string,
  init?: RequestInit,
): Promise<Response> {
  return token ? githubFetch(token, path, init) : githubFetchPublic(path, init);
}

//! ---------- GitHub proxy routes (protected) ----------
app.get('/github/repos', jwtAuthMiddleware, async (c) => {
  const jwtUser = getJwtUser(c);
  // Accept ?username= query parameter; fall back to JWT subject
  const username = (c.req.query('username') as string) || (jwtUser?.sub as string) || '';
  const db = c.env.GITCHAT_D1;
  const token = await getGitHubToken(db, username);
  if (!token) {
    return c.json({ repos: [], error: 'GitHub token not stored. Re-authenticate.' }, 401);
  }
  const res = await githubFetch(token, '/user/repos?sort=updated&per_page=50');
  if (!res.ok) {
    return c.json({ repos: [], error: 'Failed to fetch repositories' }, res.status as any);
  }
  const repos = (await res.json()) as Record<string, unknown>[];
  return c.json({
    repos: repos.map((r) => ({
      id: r.id,
      name: r.name,
      full_name: r.full_name,
      owner: r.owner,
      private: r.private,
      description: r.description,
      language: r.language,
      stargazers_count: r.stargazers_count,
      default_branch: r.default_branch,
      updated_at: r.updated_at,
    })),
  });
});

//! ---------- GitHub user profile + README proxy (caller's stored token) ----------
//! Routing profile/README reads through here keeps them on the caller's
//! 5,000 req/hr authenticated quota instead of the 60 req/hr unauthenticated
//! per-IP limit that made @username profiles 403 ("profile not found").
app.get('/github/users/:username', optionalAuthMiddleware, async (c) => {
  const jwtUser = getJwtUser(c);
  const caller = (jwtUser?.sub as string) || '';
  const username = c.req.param('username');
  const db = c.env.GITCHAT_D1;
  const token = caller ? await getGitHubToken(db, caller) : null;
  const res = await githubFetchMaybeToken(token, `/users/${encodeURIComponent(username)}`);
  if (!res.ok) {
    return c.json({ user: null, error: 'Failed to fetch GitHub user' }, res.status as any);
  }
  const u = (await res.json()) as Record<string, unknown>;
  return c.json({
    user: {
      login: u.login,
      username: u.login,
      name: u.name ?? null,
      bio: u.bio ?? null,
      avatar_url: u.avatar_url ?? null,
      html_url: u.html_url ?? null,
      company: u.company ?? null,
      location: u.location ?? null,
      blog: u.blog ?? null,
      twitter_username: u.twitter_username ?? null,
      followers: u.followers ?? 0,
      following: u.following ?? 0,
      public_repos: u.public_repos ?? 0,
      public_gists: u.public_gists ?? 0,
      created_at: u.created_at ?? null,
    },
  });
});

app.get('/github/users/:username/readme', optionalAuthMiddleware, async (c) => {
  const jwtUser = getJwtUser(c);
  const caller = (jwtUser?.sub as string) || '';
  const username = c.req.param('username');
  const db = c.env.GITCHAT_D1;
  const token = caller ? await getGitHubToken(db, caller) : null;
  const ref = c.req.query('ref') ?? '';
  const res = await githubFetchMaybeToken(
    token,
    `/repos/${encodeURIComponent(username)}/${encodeURIComponent(username)}/readme${ref ? '?ref=' + encodeURIComponent(ref) : ''}`,
    { headers: { Accept: 'application/vnd.github.raw+json' } },
  );
  if (!res.ok) {
    return c.json({ content: null, html_url: null, error: 'README not found' }, res.status as any);
  }
  const content = await res.text();
  return c.json({ content, html_url: `https://github.com/${username}/${username}` });
});

app.get('/github/repos/:owner/:repo', optionalAuthMiddleware, async (c) => {
  const jwtUser = getJwtUser(c);
  const caller = (jwtUser?.sub as string) || '';
  const owner = c.req.param('owner');
  const repo = c.req.param('repo');
  const db = c.env.GITCHAT_D1;
  const token = caller ? await getGitHubToken(db, caller) : null;
  const res = await githubFetchMaybeToken(token, `/repos/${encodeURIComponent(owner)}/${encodeURIComponent(repo)}`);
  if (!res.ok) {
    return c.json({ repo: null, error: 'Failed to fetch repository' }, res.status as any);
  }
  const r = (await res.json()) as Record<string, unknown>;
  return c.json({
    repo: {
      id: r.id,
      name: r.name,
      full_name: r.full_name,
      owner: r.owner,
      private: r.private,
      description: r.description,
      language: r.language,
      stargazers_count: r.stargazers_count,
      forks_count: r.forks_count,
      html_url: r.html_url,
      default_branch: r.default_branch,
      updated_at: r.updated_at,
    },
  });
});

app.get('/github/repos/:owner/:repo/readme', optionalAuthMiddleware, async (c) => {
  const jwtUser = getJwtUser(c);
  const caller = (jwtUser?.sub as string) || '';
  const owner = c.req.param('owner');
  const repo = c.req.param('repo');
  const db = c.env.GITCHAT_D1;
  const token = caller ? await getGitHubToken(db, caller) : null;
  const ref = c.req.query('ref') ?? '';
  const res = await githubFetchMaybeToken(
    token,
    `/repos/${encodeURIComponent(owner)}/${encodeURIComponent(repo)}/readme${ref ? '?ref=' + encodeURIComponent(ref) : ''}`,
    { headers: { Accept: 'application/vnd.github.raw+json' } },
  );
  if (!res.ok) {
    return c.json({ content: null, html_url: null, error: 'README not found' }, res.status as any);
  }
  const content = await res.text();
  return c.json({ content, html_url: `https://github.com/${owner}/${repo}` });
});

app.get('/github/repos/:owner/:repo/contents', optionalAuthMiddleware, async (c) => {
  const jwtUser = getJwtUser(c);
  const username = (jwtUser?.sub as string) || '';
  const owner = c.req.param('owner');
  const repo = c.req.param('repo');
  const path = c.req.query('path') ?? '';
  const ref = c.req.query('ref') ?? '';
  const db = c.env.GITCHAT_D1;
  const token = username ? await getGitHubToken(db, username) : null;
  const encodedPath = path
    ? '/' + path.split('/').filter(Boolean).map(encodeURIComponent).join('/')
    : '';
  let url = `/repos/${encodeURIComponent(owner)}/${encodeURIComponent(repo)}/contents${encodedPath}`;
  const qs: string[] = [];
  if (ref) qs.push('ref=' + encodeURIComponent(ref));
  if (qs.length) url += '?' + qs.join('&');
  const res = await githubFetchMaybeToken(token, url);
  if (!res.ok) {
    return c.json({ error: 'Failed to fetch contents' }, res.status as any);
  }
  const data = (await res.json()) as Record<string, unknown>;
  if (Array.isArray(data)) {
    return c.json({
      items: data.map((item: Record<string, unknown>) => ({
        name: item.name,
        path: item.path,
        type: item.type,
        size: item.size,
        content: item.content,
        sha: item.sha,
      })),
    });
  }
  return c.json({
    name: data.name,
    path: data.path,
    type: data.type,
    size: data.size,
    content: data.content,
    sha: data.sha,
  });
});

//! ---------- Repository sub-resource proxies (releases/issues/pulls/actions/commits/branches) ----------
async function callerGitHubToken(c: any): Promise<string | null> {
  const jwtUser = getJwtUser(c);
  const caller = (jwtUser?.sub as string) || '';
  return caller ? await getGitHubToken(c.env.GITCHAT_D1, caller) : null;
}

function repoPath(c: any, suffix: string): string {
  return `/repos/${encodeURIComponent(c.req.param('owner'))}/${encodeURIComponent(c.req.param('repo'))}${suffix}`;
}

const ghUserShape = (u: any) =>
  u ? { login: u.login, avatar_url: u.avatar_url ?? null, html_url: u.html_url ?? null } : null;

app.get('/github/repos/:owner/:repo/releases', optionalAuthMiddleware, async (c) => {
  const token = await callerGitHubToken(c);
  const res = await githubFetchMaybeToken(token, repoPath(c, '/releases?per_page=20'));
  if (!res.ok) return c.json({ ok: false, releases: [], error: 'Failed to fetch releases' }, res.status as any);
  const data = (await res.json().catch(() => [])) as any[];
  const releases = (Array.isArray(data) ? data : []).map((r: any) => ({
    id: r.id,
    tag_name: r.tag_name,
    name: r.name,
    body: r.body ?? null,
    prerelease: Boolean(r.prerelease),
    published_at: r.published_at ?? null,
    html_url: r.html_url ?? null,
    assets: (Array.isArray(r.assets) ? r.assets : []).map((a: any) => ({
      id: a.id,
      name: a.name,
      size: a.size ?? 0,
      download_count: a.download_count ?? 0,
      content_type: a.content_type ?? null,
      browser_download_url: a.browser_download_url ?? null,
    })),
  }));
  return c.json({ ok: true, releases });
});

app.get('/github/repos/:owner/:repo/issues', optionalAuthMiddleware, async (c) => {
  const token = await callerGitHubToken(c);
  const state = c.req.query('state') || 'open';
  const res = await githubFetchMaybeToken(token, repoPath(c, `/issues?state=${encodeURIComponent(state)}&per_page=30`));
  if (!res.ok) return c.json({ ok: false, issues: [], error: 'Failed to fetch issues' }, res.status as any);
  const data = (await res.json().catch(() => [])) as any[];
  const issues = (Array.isArray(data) ? data : [])
    .filter((i: any) => !i.pull_request)
    .map((i: any) => ({
      id: i.id,
      number: i.number,
      title: i.title,
      body: i.body ?? null,
      state: i.state,
      html_url: i.html_url ?? null,
      created_at: i.created_at ?? null,
      updated_at: i.updated_at ?? null,
      comments: i.comments ?? 0,
      labels: (Array.isArray(i.labels) ? i.labels : []).map((l: any) =>
        typeof l === 'string' ? { name: l, color: '' } : { name: l.name, color: l.color ?? '' },
      ),
      user: ghUserShape(i.user),
    }));
  return c.json({ ok: true, issues });
});

app.get('/github/repos/:owner/:repo/issues/:number/comments', optionalAuthMiddleware, async (c) => {
  const token = await callerGitHubToken(c);
  const number = encodeURIComponent(c.req.param('number'));
  const res = await githubFetchMaybeToken(token, repoPath(c, `/issues/${number}/comments?per_page=50`));
  if (!res.ok) return c.json({ ok: false, comments: [], error: 'Failed to fetch comments' }, res.status as any);
  const data = (await res.json().catch(() => [])) as any[];
  const comments = (Array.isArray(data) ? data : []).map((cm: any) => ({
    id: cm.id,
    body: cm.body ?? null,
    html_url: cm.html_url ?? null,
    created_at: cm.created_at ?? null,
    user: ghUserShape(cm.user),
  }));
  return c.json({ ok: true, comments });
});

app.get('/github/repos/:owner/:repo/pulls', optionalAuthMiddleware, async (c) => {
  const token = await callerGitHubToken(c);
  const state = c.req.query('state') || 'open';
  const res = await githubFetchMaybeToken(token, repoPath(c, `/pulls?state=${encodeURIComponent(state)}&per_page=30`));
  if (!res.ok) return c.json({ ok: false, pulls: [], error: 'Failed to fetch pull requests' }, res.status as any);
  const data = (await res.json().catch(() => [])) as any[];
  const pulls = (Array.isArray(data) ? data : []).map((pr: any) => ({
    id: pr.id,
    number: pr.number,
    title: pr.title,
    body: pr.body ?? null,
    state: pr.state,
    draft: Boolean(pr.draft),
    merged_at: pr.merged_at ?? null,
    html_url: pr.html_url ?? null,
    created_at: pr.created_at ?? null,
    updated_at: pr.updated_at ?? null,
    head: pr.head ? { ref: pr.head.ref, sha: pr.head.sha } : null,
    base: pr.base ? { ref: pr.base.ref, sha: pr.base.sha } : null,
    user: ghUserShape(pr.user),
  }));
  return c.json({ ok: true, pulls });
});

app.get('/github/repos/:owner/:repo/actions/runs', optionalAuthMiddleware, async (c) => {
  const token = await callerGitHubToken(c);
  const res = await githubFetchMaybeToken(token, repoPath(c, '/actions/runs?per_page=20'));
  if (!res.ok) return c.json({ ok: false, workflow_runs: [], error: 'Failed to fetch workflow runs' }, res.status as any);
  const data = (await res.json().catch(() => ({}))) as any;
  const runs = Array.isArray(data?.workflow_runs) ? data.workflow_runs : [];
  const workflow_runs = runs.map((r: any) => ({
    id: r.id,
    name: r.name,
    status: r.status ?? null,
    conclusion: r.conclusion ?? null,
    head_branch: r.head_branch ?? null,
    head_sha: r.head_sha ?? null,
    display_title: r.display_title ?? null,
    html_url: r.html_url ?? null,
    created_at: r.created_at ?? null,
    updated_at: r.updated_at ?? null,
  }));
  return c.json({ ok: true, workflow_runs });
});

app.get('/github/repos/:owner/:repo/commits', optionalAuthMiddleware, async (c) => {
  const token = await callerGitHubToken(c);
  const sha = c.req.query('sha') || c.req.query('branch') || 'main';
  const res = await githubFetchMaybeToken(token, repoPath(c, `/commits?sha=${encodeURIComponent(sha)}&per_page=30`));
  if (!res.ok) return c.json({ ok: false, commits: [], error: 'Failed to fetch commits' }, res.status as any);
  const data = (await res.json().catch(() => [])) as any[];
  const commits = (Array.isArray(data) ? data : []).map((cm: any) => ({
    sha: cm.sha,
    html_url: cm.html_url ?? null,
    commit: {
      message: cm.commit?.message ?? '',
      author: cm.commit?.author
        ? { name: cm.commit.author.name ?? '', date: cm.commit.author.date ?? null }
        : null,
    },
    author: ghUserShape(cm.author),
  }));
  return c.json({ ok: true, commits });
});

app.get('/github/repos/:owner/:repo/branches', optionalAuthMiddleware, async (c) => {
  const token = await callerGitHubToken(c);
  const res = await githubFetchMaybeToken(token, repoPath(c, '/branches?per_page=50'));
  if (!res.ok) return c.json({ ok: false, branches: [], error: 'Failed to fetch branches' }, res.status as any);
  const data = (await res.json().catch(() => [])) as any[];
  const branches = (Array.isArray(data) ? data : []).map((b: any) => ({
    name: b.name,
    commit: b.commit ? { sha: b.commit.sha } : null,
  }));
  return c.json({ ok: true, branches });
});

function shapeActivityRepo(r: Record<string, unknown> | null | undefined) {
  if (!r) return null;
  const owner = r.owner as Record<string, unknown> | undefined;
  return {
    id: r.id,
    name: r.name,
    full_name: r.full_name,
    description: r.description ?? null,
    language: r.language ?? null,
    stargazers_count: r.stargazers_count ?? 0,
    forks_count: r.forks_count ?? 0,
    html_url: r.html_url ?? null,
    default_branch: r.default_branch ?? null,
    owner: owner
      ? { login: owner.login, avatar_url: owner.avatar_url ?? null, html_url: owner.html_url ?? null }
      : null,
  };
}

function activityEventText(type: unknown, actorLogin: string, repoFullName: string): string {
  const who = actorLogin ? `${actorLogin} ` : '';
  switch (String(type ?? '')) {
    case 'WatchEvent': return `${who}starred a repository`;
    case 'CreateEvent': return `${who}created a repository`;
    case 'ForkEvent': return `${who}forked a repository`;
    case 'PushEvent': return `${who}pushed to ${repoFullName || 'a repository'}`;
    case 'PullRequestEvent': return `${who}updated a pull request in ${repoFullName || 'a repository'}`;
    case 'IssuesEvent': return `${who}updated an issue in ${repoFullName || 'a repository'}`;
    case 'ReleaseEvent': return `${who}published a release in ${repoFullName || 'a repository'}`;
    case 'PublicEvent': return `${who}made ${repoFullName || 'a repository'} public`;
    case 'MemberEvent': return `${who}was added as a collaborator to ${repoFullName || 'a repository'}`;
    default: return `${who}interacted with ${repoFullName || 'a repository'}`;
  }
}

function etagMatches(header: string | null | undefined, current: string | null | undefined): boolean {
  if (!header || !current) return false;
  const norm = (v: string) => v.trim().replace(/^W\//i, '"').replace(/^"|"$/g, '');
  const target = norm(current);
  return header.split(',').some((part) => norm(part) === target);
}

app.get('/github/activity', jwtAuthMiddleware, async (c) => {
  const db = c.env.GITCHAT_D1 as D1Database;
  const jwtUser = getJwtUser(c);
  const username = (jwtUser?.sub as string) || '';
  const token = await getGitHubToken(db, username);
  if (!token) {
    return c.json({ ok: false, events: [], recommended: [], trending: [], stars: [], error: 'GitHub token not stored. Re-authenticate.' }, 401);
  }
  await ensureNotificationSchema(db);
  const me = await resolveCaller(db, c).catch(() => null);
  const meId = me?.id != null ? String(me.id) : username;
  const myLogin = String(me?.username ?? username ?? '');
  let state: any = null;
  try {
    state = await db.prepare('SELECT * FROM github_sync_state WHERE user_id = ? LIMIT 1').bind(meId).first<any>();
  } catch { state = null; }
  const requestEtag = c.req.header('If-None-Match') ?? c.req.query('if_none_match') ?? c.req.query('etag') ?? null;
  if (requestEtag && state?.activity_etag && etagMatches(requestEtag, state.activity_etag) && state.activity_snapshot) {
    return new Response(null, {
      status: 304,
      headers: { ETag: String(state.activity_etag), 'Cache-Control': 'private, max-age=60' },
    });
  }

  const timeoutSignal = () => AbortSignal.timeout(3500);
  const upstreamHeaders: Record<string, string> = {};
  const canRevalidateUpstream = !!(state?.activity_etag && state?.activity_snapshot);
  if (canRevalidateUpstream) upstreamHeaders['If-None-Match'] = String(state!.activity_etag);
  const eventsUrl = `/users/${encodeURIComponent(username)}/received_events?per_page=30`;
  const fetchEvents = (headers: Record<string, string>) =>
    githubFetch(token, eventsUrl, { signal: timeoutSignal(), headers }).catch(() => null);
  // Events + following + Recommended are independent: fetch concurrently.
  let [eventsRes, followingRes, recRes] = await Promise.all([
    fetchEvents(upstreamHeaders),
    githubFetch(token, '/user/following?per_page=100', { signal: timeoutSignal() }).catch(() => null),
    fetch('https://api.github.com/search/repositories?q=stars:>500&sort=updated&order=desc&per_page=10', {
      headers: { 'User-Agent': 'GitChat-Server', Accept: 'application/vnd.github+json' },
      signal: timeoutSignal(),
    }).catch(() => null),
  ]);

  // Upstream 304 without a cached snapshot: re-fetch unconditionally.
  if (eventsRes?.status === 304 && !state?.activity_snapshot) {
    eventsRes = await fetchEvents({});
  }
  let rawEvents: Record<string, unknown>[] = [];
  let upstreamEtag = eventsRes?.headers?.get?.('etag') ?? null;
  if (eventsRes?.status === 304 && state?.activity_snapshot) {
    try {
      const snap = JSON.parse(String(state.activity_snapshot));
      if (requestEtag && etagMatches(requestEtag, state.activity_etag)) {
        return new Response(null, { status: 304, headers: { ETag: String(state.activity_etag), 'Cache-Control': 'private, max-age=60' } });
      }
      if (upstreamEtag == null && state.activity_etag) upstreamEtag = String(state.activity_etag);
      if (snap && typeof snap === 'object') {
        if (upstreamEtag) c.header('ETag', String(upstreamEtag));
        c.header('Cache-Control', 'private, max-age=60');
        return c.json(snap);
      }
    } catch { /* fall through */ }
  }
  if (eventsRes?.ok) {
    const parsed = await eventsRes.json().catch(() => []);
    rawEvents = Array.isArray(parsed) ? parsed as Record<string, unknown>[] : [];
  } else if (eventsRes && eventsRes.status !== 304) {
    console.error('[github/activity] received_events failed', { username, status: eventsRes.status });
  }

  // Strict following-only filter: GitHub following list when available;
  // fall back to local follows; only if neither is available keep legacy.
  let followedSet: Set<string> | null = null;
  if (followingRes?.ok) {
    const parsed = await followingRes.json().catch(() => null);
    if (Array.isArray(parsed)) {
      followedSet = new Set<string>();
      for (const f of parsed) {
        if (f && typeof f === 'object' && typeof (f as any).login === 'string') {
          followedSet.add(String((f as any).login).toLowerCase());
        } else if (typeof f === 'string' && f) {
          followedSet.add(f.toLowerCase());
        }
      }
    }
  }
  if (!followedSet) {
    try {
      const locals = await db.prepare(
        `SELECT LOWER(u.username) AS login FROM follows f JOIN users u ON u.id = f.followee_id WHERE f.follower_id = ?`,
      ).bind(meId).all<any>();
      const rows = ((locals as any).results ?? []);
      if (rows.length) {
        followedSet = new Set(rows.map((r: any) => String(r.login ?? '').toLowerCase()).filter(Boolean));
      }
    } catch { /* pre-follows table */ }
  }
  if (followedSet) {
    const selfLogin = myLogin.toLowerCase();
    rawEvents = rawEvents.filter((e) => {
      const actor = (e.actor as Record<string, unknown> | undefined) ?? {};
      const login = String(actor.login ?? '').toLowerCase();
      if (!login || login === selfLogin) return false;
      return followedSet!.has(login);
    });
  }

  // Enrich top-8 unique event repos in bounded parallel (allSettled, per-request timeout).
  const repoNameOf = (e: Record<string, unknown>) => {
    const repo = e.repo as Record<string, unknown> | undefined;
    if (typeof repo?.name === 'string') return repo.name;
    if (typeof repo?.full_name === 'string') return repo.full_name;
    return '';
  };
  const uniqueRepos = [...new Set(rawEvents.map(repoNameOf).filter(Boolean))].slice(0, 8);
  const enriched = new Map<string, ReturnType<typeof shapeActivityRepo>>();
  await Promise.allSettled(uniqueRepos.map(async (fullName) => {
    const res = await githubFetch(token, `/repos/${fullName}`, { signal: timeoutSignal() });
    if (res.ok) enriched.set(fullName, shapeActivityRepo((await res.json().catch(() => null)) as Record<string, unknown> | null));
  }));

  const ownerLogin = myLogin.toLowerCase();
  const events = rawEvents.map((e) => {
    const actor = (e.actor as Record<string, unknown> | undefined) ?? {};
    const fullName = repoNameOf(e);
    const actorLogin = typeof actor.login === 'string' ? actor.login : '';
    const shaped = enriched.get(fullName) ?? shapeActivityRepo(e.repo as Record<string, unknown>);
    const repoOwner = fullName.split('/')[0]?.toLowerCase() ?? '';
    const ownStar = String(e.type ?? '') === 'WatchEvent' && !!ownerLogin && repoOwner === ownerLogin;
    return {
      id: e.id,
      type: e.type,
      text: activityEventText(e.type, actorLogin, fullName),
      actor: { login: actorLogin, avatar_url: actor.avatar_url ?? null },
      repo: shaped,
      created_at: e.created_at,
      is_own_repo_star: ownStar,
      is_following_actor: followedSet ? followedSet.has(actorLogin.toLowerCase()) : true,
    };
  });

  // Stars on my own repositories by followed accounts become unified
  // notifications (deduped by GitHub event id; never a FollowEvent scrape).
  try {
    for (let i = 0; i < rawEvents.length; i++) {
      const e = rawEvents[i];
      const shapedEvent = events[i];
      if (!shapedEvent?.is_own_repo_star) continue;
      const actor = (e.actor as Record<string, unknown> | undefined) ?? {};
      const actorLogin = String(actor.login ?? '');
      if (!actorLogin || actorLogin.toLowerCase() === ownerLogin) continue;
      const fullName = repoNameOf(e);
      const actorRow = await db.prepare('SELECT id, username FROM users WHERE LOWER(username) = LOWER(?) LIMIT 1')
        .bind(actorLogin).first<any>();
      const actorId = actorRow?.id != null ? String(actorRow.id) : null;
      const dedupeKey = `github_star:${String(e.id ?? `${actorLogin}:${fullName}:${String(e.created_at ?? '')}`)}`;
      await emitNotification(c, db, {
        recipientId: meId,
        actorId,
        actorUsername: actorLogin,
        eventType: 'github_star',
        targetType: 'repo',
        targetId: fullName,
        repoFullName: fullName,
        userLogin: actorLogin,
        snippet: `@${actorLogin} starred ${fullName}`,
        dedupeKey,
        groupKey: `repo:${fullName}`,
        metadata: {
          following: true,
          actor_login: actorLogin,
          actor_avatar: actor.avatar_url ?? null,
          repo_full_name: fullName,
          source: 'github_watch',
        },
        createdAt: e.created_at as any,
      });
    }
  } catch (err) {
    console.error('[github/activity] star notification sync failed', err);
  }

  let recommended: ReturnType<typeof shapeActivityRepo>[] = [];
  if (recRes?.ok) {
    const data = (await recRes.json().catch(() => ({}))) as Record<string, unknown>;
    recommended = ((data.items as Record<string, unknown>[] | undefined) ?? []).map(shapeActivityRepo);
  }

  const stars = events.filter((e) => e.is_own_repo_star);
  const payload = {
    ok: true,
    events,
    stars,
    recommended,
    trending: recommended,
    following_only: true,
    following_filter_applied: !!followedSet,
    etag: upstreamEtag,
  };
  try {
    const nowIso = new Date().toISOString();
    await db.prepare(
      `INSERT INTO github_sync_state (user_id, activity_etag, activity_snapshot, last_sync_at, updated_at)
       VALUES (?, ?, ?, ?, ?)
       ON CONFLICT(user_id) DO UPDATE SET
         activity_etag = COALESCE(excluded.activity_etag, github_sync_state.activity_etag),
         activity_snapshot = excluded.activity_snapshot,
         last_sync_at = excluded.last_sync_at,
         updated_at = excluded.updated_at`,
    ).bind(meId, upstreamEtag ?? state?.activity_etag ?? null, JSON.stringify(payload), nowIso, nowIso).run();
  } catch { /* ETag cache is best-effort */ }
  if (upstreamEtag ?? state?.activity_etag) c.header('ETag', String(upstreamEtag ?? state.activity_etag));
  c.header('Cache-Control', 'private, max-age=60');
  return c.json(payload);
});

app.get('/github/repos/:owner/:repo/starred', jwtAuthMiddleware, async (c) => {
  const jwtUser = getJwtUser(c);
  const username = (jwtUser?.sub as string) || '';
  const owner = c.req.param('owner');
  const repo = c.req.param('repo');
  const db = c.env.GITCHAT_D1;
  const token = await getGitHubToken(db, username);
  if (!token) {
    return c.json({ error: 'GitHub token not stored. Re-authenticate.' }, 401);
  }
  const res = await githubFetch(token, `/user/starred/${owner}/${repo}`);
  return c.json({ starred: res.status === 204, status: res.status });
});

// PUT alias for clients that use REST-style star toggling.
app.put('/github/repos/:owner/:repo/star', jwtAuthMiddleware, async (c) => {
  const jwtUser = getJwtUser(c);
  const username = (jwtUser?.sub as string) || '';
  const owner = c.req.param('owner');
  const repo = c.req.param('repo');
  const db = c.env.GITCHAT_D1;
  const token = await getGitHubToken(db, username);
  if (!token) {
    return c.json({ error: 'GitHub token not stored. Re-authenticate.' }, 401);
  }
  const res = await githubFetch(token, `/user/starred/${owner}/${repo}`, { method: 'PUT' });
  return c.json({ starred: res.ok, status: res.status });
});

app.post('/github/repos/:owner/:repo/star', jwtAuthMiddleware, async (c) => {
  const jwtUser = getJwtUser(c);
  const username = (jwtUser?.sub as string) || '';
  const owner = c.req.param('owner');
  const repo = c.req.param('repo');
  const db = c.env.GITCHAT_D1;
  const token = await getGitHubToken(db, username);
  if (!token) {
    return c.json({ error: 'GitHub token not stored. Re-authenticate.' }, 401);
  }
  const res = await githubFetch(token, `/user/starred/${owner}/${repo}`, { method: 'PUT' });
  return c.json({ starred: res.ok, status: res.status });
});

app.delete('/github/repos/:owner/:repo/star', jwtAuthMiddleware, async (c) => {
  const jwtUser = getJwtUser(c);
  const username = (jwtUser?.sub as string) || '';
  const owner = c.req.param('owner');
  const repo = c.req.param('repo');
  const db = c.env.GITCHAT_D1;
  const token = await getGitHubToken(db, username);
  if (!token) {
    return c.json({ error: 'GitHub token not stored. Re-authenticate.' }, 401);
  }
  const res = await githubFetch(token, `/user/starred/${owner}/${repo}`, { method: 'DELETE' });
  return c.json({ starred: false, status: res.status });
});

app.get('/github/notifications', jwtAuthMiddleware, async (c) => {
  const jwtUser = getJwtUser(c);
  const username = (jwtUser?.sub as string) || '';
  const db = c.env.GITCHAT_D1;
  const token = await getGitHubToken(db, username);
  if (!token) {
    return c.json({ notifications: [], error: 'GitHub token not stored. Re-authenticate.' }, 401);
  }
  const res = await githubFetch(token, '/notifications?all=false&per_page=40');
  if (!res.ok) {
    return c.json({ notifications: [], error: 'Failed to fetch notifications' }, res.status as any);
  }
  const notifs = (await res.json()) as Record<string, unknown>[];
  return c.json({
    notifications: notifs.map((n) => ({
      id: n.id,
      thread_id: n.thread_id,
      repository: n.repository,
      subject: n.subject,
      reason: n.reason,
      unread: n.unread,
      updated_at: n.updated_at,
      url: n.url,
    })),
  });
});

app.post('/github/notifications/:threadId/read', jwtAuthMiddleware, async (c) => {
  const jwtUser = getJwtUser(c);
  const username = (jwtUser?.sub as string) || '';
  const threadId = c.req.param('threadId');
  const db = c.env.GITCHAT_D1;
  const token = await getGitHubToken(db, username);
  if (!token) {
    return c.json({ error: 'GitHub token not stored. Re-authenticate.' }, 401);
  }
  const res = await githubFetch(token, `/notifications/threads/${threadId}`, { method: 'PATCH' });
  return c.json({ read: res.ok, status: res.status });
});

//! ---------- Bot command endpoint ----------
app.post('/bot/command', jwtAuthMiddleware, async (c) => {
  const jwtUser = getJwtUser(c);
  const username = (jwtUser?.sub as string) || '';
  const db = c.env.GITCHAT_D1;
  const body = await c.req.json().catch(() => ({}));
  const command = (body?.command ?? '').toString().trim();
  const repo = (body?.repo ?? null) as string | null;
  const args = (body?.args ?? '') as string;

  if (!command) {
    return c.json({ error: 'command is required' }, 400);
  }

  const token = await getGitHubToken(db, username);
  if (!token) {
    return c.json({ error: 'GitHub token not stored. Re-authenticate.' }, 401);
  }

  const helpText =
    '/help        - Show this command guide\n' +
    '/repos       - List your top 10 recent repos\n' +
    '/workflows <owner/repo> - List recent workflow runs\n' +
    '/rerun <owner/repo> <run_id> - Re-run a workflow\n' +
    '/prs <owner/repo> - List open pull requests\n' +
    '/issues <owner/repo> - List open issues\n' +
    '/comment <owner/repo>#<number> <text> - Comment on an issue/PR';

  if (command === '/help') {
    return c.json({ command: '/help', response: helpText });
  }

  if (command === '/repos') {
    const res = await githubFetch(token, '/user/repos?sort=updated&per_page=10');
    if (!res.ok) return c.json({ error: 'Failed to fetch repos' }, res.status as any);
    const repos = (await res.json()) as Record<string, unknown>[];
    const lines = repos.map((r) => `• ${r.full_name} — ${r.description ?? '(no description)'} (${r.language ?? '?'})`).join('\n');
    return c.json({ command: '/repos', response: lines || 'No repositories found.' });
  }

  const m = command.match(/^\/(\w+)\s+(.+)$/);
  if (!m) {
    return c.json({ error: 'Unknown command. Use /help.' }, 400);
  }
  const sub = m[1];
  const rest = m[2];

  if (sub === 'workflows') {
    const target = repo ?? rest.split(' ')[0];
    const parts = target.split('/');
    if (parts.length !== 2) return c.json({ error: 'repo must be owner/name' }, 400);
    const [owner, rname] = parts;
    const res = await githubFetch(token, `/repos/${owner}/${rname}/actions/runs?per_page=5`);
    if (!res.ok) return c.json({ error: 'Failed to fetch workflows' }, res.status as any);
    const data = (await res.json()) as Record<string, unknown>;
    const runs = (data.workflow_runs as Record<string, unknown>[] ?? []).map((r) => ({
      id: r.id,
      name: r.name,
      branch: r.head_branch,
      status: r.status,
      conclusion: r.conclusion,
      rerun_id: r.rerun_id ?? r.id,
    }));
    const lines = runs.map((r) => `• ${r.name} — ${r.branch} — ${r.status} ${r.conclusion ?? ''} (rerun: ${r.rerun_id})`).join('\n');
    return c.json({ command: '/workflows', response: lines || 'No workflow runs found.', runs });
  }

  if (sub === 'rerun') {
    const parts = rest.split(' ');
    const target = repo ?? parts[0];
    const runId = parts[1];
    const tp = target.split('/');
    if (tp.length !== 2 || !runId) return c.json({ error: 'Usage: /rerun <owner/repo> <run_id>' }, 400);
    const [owner, rname] = tp;
    const res = await githubFetch(token, `/repos/${owner}/${rname}/actions/runs/${runId}/rerun`, { method: 'POST' });
    return c.json({ command: '/rerun', response: res.ok ? 'Re-run triggered.' : 'Failed to re-run.' }, res.status as any);
  }

  if (sub === 'prs') {
    const target = repo ?? rest.split(' ')[0];
    const parts = target.split('/');
    if (parts.length !== 2) return c.json({ error: 'repo must be owner/name' }, 400);
    const [owner, rname] = parts;
    const res = await githubFetch(token, `/repos/${owner}/${rname}/pulls?state=open&per_page=10`);
    if (!res.ok) return c.json({ error: 'Failed to fetch PRs' }, res.status as any);
    const prs = (await res.json()) as Record<string, unknown>[];
    const lines = prs.map((p) => `• #${(p as Record<string, unknown>).number} ${(p as Record<string, unknown>).title} — ${(((p as Record<string, unknown>).user) as Record<string, unknown> | undefined)?.login}`).join('\n');
    return c.json({ command: '/prs', response: lines || 'No open pull requests.', prs });
  }

  if (sub === 'issues') {
    const target = repo ?? rest.split(' ')[0];
    const parts = target.split('/');
    if (parts.length !== 2) return c.json({ error: 'repo must be owner/name' }, 400);
    const [owner, rname] = parts;
    const res = await githubFetch(token, `/repos/${owner}/${rname}/issues?state=open&per_page=10`);
    if (!res.ok) return c.json({ error: 'Failed to fetch issues' }, res.status as any);
    const issues = (await res.json()) as Record<string, unknown>[];
    const lines = issues.map((i) => `• #${(i as Record<string, unknown>).number} ${(i as Record<string, unknown>).title} — ${(((i as Record<string, unknown>).user) as Record<string, unknown> | undefined)?.login}`).join('\n');
    return c.json({ command: '/issues', response: lines || 'No open issues.', issues });
  }

  if (sub === 'comment') {
    // Format: /comment <owner/repo>#<number> <text>
    const cm = rest.match(/^([^/]+\/[^#\s]+)#(\d+)\s+(.+)$/s);
    if (!cm) return c.json({ error: 'Usage: /comment <owner/repo>#<number> <text>' }, 400);
    const [, target, issueNumber, commentText] = cm;
    const tp = target.split('/');
    if (tp.length !== 2) return c.json({ error: 'repo must be owner/name' }, 400);
    const [owner, rname] = tp;
    const res = await githubFetch(token, `/repos/${owner}/${rname}/issues/${issueNumber}/comments`, {
      method: 'POST',
      body: JSON.stringify({ body: commentText }),
    });
    if (!res.ok) return c.json({ error: 'Failed to post comment' }, res.status as any);
    return c.json({ command: '/comment', response: 'Comment posted.', status: res.status });
  }

  return c.json({ error: 'Unknown command. Use /help.' }, 400);
});

//! ---------- WebSocket /ws/call/:roomId ----------
app.get('/ws/call/:roomId', async (c) => {
  const roomId = c.req.param('roomId');
  return c.text(`Connected to ${roomId}`);
});

//! ---------- GitHub Bots: webhook ingestion + JWT bot endpoints ----------
// HMAC-verified POST /webhooks/github, GET /bots/threads*, repo links and
// GET /ws/bots (forwarded to the per-user UserHub DO). See src/bots/.
registerBotRoutes(app, jwtAuthMiddleware);

//! ---------- Durable Objects ----------
export { CallRoom } from './do/CallRoom';
export { UserHub } from './do/UserHub';

//! ---------- Server Start ----------
export default app;
