//! Minimal GitChat Cloudflare Worker server
import { Hono } from 'hono';
import { registerBotRoutes, tryHandleBotAuthCallback } from './bots/routes';
import { checkRateLimit } from './bots/rate_limit';
import { resolveDbUserId } from './bots/store';
import { secretsEqual } from './lib/crypto';
import { sendPushToUser } from './push';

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
  TURN_URLS?: string;
  TURN_USERNAME?: string;
  TURN_CREDENTIAL?: string;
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
app.use('/explore/posts/*', makeRateLimitMiddleware('posts', 300));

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

let realtimeSchemaReady = false;
async function ensureRealtimeSchema(db: D1Database | undefined): Promise<void> {
  if (!db || realtimeSchemaReady) return;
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
    realtimeSchemaReady = true;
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
    created_at: row.created_at,
    delivered_at: row.delivered_at ?? null,
  };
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
       ORDER BY created_at ASC, id ASC LIMIT 200`,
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

/** Register @mentions found in text (skips self + unknown users + dupes). */
async function registerMentions(
  db: D1Database,
  opts: { authorId: string; postId: string; commentId?: string | null; text: string; createdAt: number },
): Promise<number> {
  const mentioned = new Set<string>();
  for (const match of opts.text.matchAll(/@([A-Za-z0-9_-]+)/g)) {
    mentioned.add(match[1].toLowerCase());
  }
  let registered = 0;
  for (const login of mentioned) {
    let user: any = null;
    try {
      user = await db
        .prepare("SELECT id FROM users WHERE lower(replace(username, '@', '')) = ? LIMIT 1")
        .bind(login)
        .first<any>();
    } catch { /* unknown user / table variant */ }
    const mentionedUserId = user?.id != null ? String(user.id) : '';
    if (!mentionedUserId || mentionedUserId === opts.authorId) continue;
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
    registered += 1;
  }
  return registered;
}

/** Mention registration must never delay the HTTP response: run it via
 * waitUntil with a 3s ceiling so downstream slowness can't time out the
 * client (comment POST previously blocked on this + profile lookups). */
function scheduleMentionRegistration(c: any, db: D1Database, opts: Parameters<typeof registerMentions>[1]): void {
  const work = (async () => {
    try {
      await Promise.race([
        registerMentions(db, opts),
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
let postInteractionsSchemaReady = false;
async function ensurePostInteractionSchema(db: D1Database | undefined): Promise<void> {
  if (!db || postInteractionsSchemaReady) return;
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
  postInteractionsSchemaReady = true;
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

app.post('/explore/posts', jwtAuthMiddleware, async (c) => {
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
  const row = await auth.db
    .prepare(`${EXPLORE_POST_SELECT} WHERE p.id = ?`)
    .bind(auth.userId, auth.userId, id)
    .first<any>();
  return c.json({ success: true, post: explorePostView(row) }, 201);
});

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
  return c.json({ success: true, post: explorePostView(row) });
});

async function handlePostLike(c: any, forced?: boolean) {
  const auth = await exploreAuthedUser(c);
  if (!auth) return c.json({ error: 'User not found' }, 401);
  await ensurePostInteractionSchema(auth.db);
  const postId = c.req.param('id');
  const post = await auth.db.prepare('SELECT id FROM posts WHERE id = ?').bind(postId).first();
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
  const post = await auth.db.prepare('SELECT id FROM posts WHERE id = ?').bind(postId).first();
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
  const id = crypto.randomUUID();
  const createdAt = Date.now();
  const effectiveMediaType = mediaUrl
    ? (['image', 'gif', 'file'].includes(mediaType) ? mediaType : 'image')
    : null;
  await auth.db
    .prepare('INSERT INTO comments (id, post_id, author_id, body, media_url, media_type, media_name, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)')
    .bind(id, postId, auth.userId, content, mediaUrl, effectiveMediaType, mediaName, createdAt)
    .run();
  try {
    await auth.db.prepare('INSERT OR IGNORE INTO post_comments (id, post_id, author_id, body, media_url, media_type, media_name, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)')
      .bind(id, postId, auth.userId, content, mediaUrl, effectiveMediaType, mediaName, createdAt)
      .run();
  } catch { /* pre-0008 DB */ }
  const countRow = await auth.db
    .prepare('SELECT COUNT(*) AS n FROM comments WHERE post_id = ?')
    .bind(postId).first<any>();
  const commentCount = Number(countRow?.n ?? 0);
  await auth.db.prepare('UPDATE posts SET comment_count = ? WHERE id = ?').bind(commentCount, postId).run();
  scheduleMentionRegistration(c, auth.db, {
    authorId: auth.userId, postId, commentId: id, text: content, createdAt,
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
    SELECT c.id, c.post_id, c.author_id, c.body, c.media_url, c.media_type, c.media_name, c.created_at, u.username AS author_username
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
    authorId: auth.userId, postId, commentId, text: content, createdAt: Date.now(),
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
  const rows = await db
    .prepare(`${EXPLORE_POST_SELECT}
       WHERE NOT EXISTS (SELECT 1 FROM user_blocks b
         WHERE (b.blocker_id = ? AND b.blocked_id = p.author_id)
            OR (b.blocker_id = p.author_id AND b.blocked_id = ?))
       ORDER BY p.created_at DESC, p.id DESC LIMIT ?`)
    .bind(viewer, viewer, viewer, viewer, limit)
    .all<any>();
  let all = rows.results ?? [];
  if (before) {
    const idx = all.findIndex((r: any) => String(r.id) === before);
    if (idx >= 0) all = all.slice(idx + 1);
  }
  const page = all.slice(0, limit);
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
      `SELECT c.id, c.post_id, c.author_id, c.body, c.media_url, c.media_type, c.media_name, c.created_at, u.username AS author_username
         FROM comments c JOIN users u ON u.id = c.author_id
        WHERE c.post_id = ? ORDER BY c.created_at ASC, c.id ASC`,
    )
    .bind(postId)
    .all<any>();
  const comments = (commentRows.results ?? []).map(exploreCommentView);
  const post = explorePostView(row);
  post.comments_count = comments.length;
  post.comment_count = comments.length;
  post.commentsCount = comments.length;
  return c.json({ post, comments, total: comments.length });
}
app.get('/explore/posts/:id', handlePostDetail);
app.get('/posts/:id', optionalAuthMiddleware, handlePostDetail);

async function handleListComments(c: any) {
  const db = c.env.GITCHAT_D1 as D1Database | undefined;
  if (!db) return c.json({ comments: [], total: 0 });
  const postId = c.req.param('id');
  await ensurePostInteractionSchema(db);
  const commentRows = await db
    .prepare(
      `SELECT c.id, c.post_id, c.author_id, c.body, c.media_url, c.media_type, c.media_name, c.created_at, u.username AS author_username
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
  const posts = (rows.results ?? []).map(explorePostView);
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
  const row = await db.prepare('SELECT content_type, data_base64 FROM media_uploads WHERE id = ? LIMIT 1')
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
  c.header('Content-Disposition', 'inline');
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
  // (created_at stays epoch-ms: the INTEGER column + every client parser
  // expect a number; ISO text would break ordering/cursors.)
  const caller = await resolveCaller(db, c);
  const sender = caller ? await resolveCanonicalUser(db, caller.id) : null;
  const me = sender?.row ?? caller;
  const senderUsername = String(sender?.username ?? me?.username ?? body?.sender_username ?? body?.sender_login ?? getJwtUser(c)?.sub ?? '');
  const recipientCanon = recipientKey != null ? await resolveCanonicalUser(db, recipientKey) : null;
  const recipient = recipientCanon?.row ?? null;
  const now = Date.now();
  const id = crypto.randomUUID();
  const status = recipient ? 'sent' : 'queued';
  const ciphertext = String(body?.ciphertext ?? body?.text ?? body?.body ?? '');
  const row = {
    id, client_message_id: body?.client_message_id ?? null,
    sender_id: me?.id ?? null, sender_username: senderUsername,
    recipient_id: recipient?.id ?? null,
    recipient_username: String(recipient?.username ?? recipientKey ?? ''),
    group_id: body?.group_id ?? null, ciphertext,
    nonce: String(body?.nonce ?? ''), kind: String(body?.kind ?? 'msg'),
    status, created_at: now, delivered_at: null,
  };
  if (db) {
    await db.prepare(
      'INSERT INTO messages (id, client_message_id, sender_id, sender_username, recipient_id, recipient_username, group_id, ciphertext, nonce, kind, status, created_at, delivered_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
    ).bind(row.id, row.client_message_id, row.sender_id, row.sender_username, row.recipient_id, row.recipient_username, row.group_id, row.ciphertext, row.nonce, row.kind, row.status, row.created_at, row.delivered_at).run();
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
      createdAt: String(now),
    }, '2419200s');
  }
  return { row, recipient, recipientOnline };
}

//! ---------- Safety & privacy: blocks, reports, account wipe ----------
let safetySchemaReady = false;
async function ensureSafetySchema(db: D1Database | undefined): Promise<void> {
  if (!db || safetySchemaReady) return;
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
  safetySchemaReady = true;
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
          sql += ' AND CAST(created_at AS INTEGER) > ?';
          args.push(Number(after));
        } else if (/^\d{4}-\d{2}-\d{2}/.test(after)) {
          sql += " AND REPLACE(CAST(created_at AS TEXT), ' ', 'T') > ?";
          args.push(after);
        } else {
          sql += ' AND id != ?';
          args.push(after);
        }
      }
      sql += ' ORDER BY rowid ASC LIMIT 200';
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
      `SELECT * FROM messages WHERE ${recipIn.sql} OR LOWER(recipient_username) = LOWER(?) ORDER BY created_at ASC, id ASC LIMIT 200`,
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
function iceServersFor(env: Env): Array<Record<string, unknown>> {
  const servers: Array<Record<string, unknown>> = [
    { urls: ['stun:stun.l.google.com:19302'] },
    { urls: ['stun:stun.cloudflare.com:3478'] },
  ];
  const extra = String(env.TURN_URLS ?? '').split(',').map((s) => s.trim()).filter(Boolean);
  const urls: string[] = [];
  for (const u of extra) {
    urls.push(u);
    // Derive TCP/TLS variants for plain turn: URLs so mobile NATs on
    // blocked UDP ports can fall back to TCP 443 relaying.
    if (u.startsWith('turn:') && !u.includes('transport=')) {
      urls.push(`${u}?transport=tcp`);
    }
  }
  if (urls.length > 0) {
    const entry: Record<string, unknown> = { urls };
    if (env.TURN_USERNAME) entry.username = env.TURN_USERNAME;
    if (env.TURN_CREDENTIAL) entry.credential = env.TURN_CREDENTIAL;
    servers.push(entry);
  }
  return servers;
}

app.get('/calls/ice-servers', jwtAuthMiddleware, async (c) => {
  return c.json({ ok: true, iceServers: iceServersFor(c.env) });
});

app.get('/calls/pending', jwtAuthMiddleware, async (c) => {
  const db = c.env.GITCHAT_D1 as D1Database | undefined;
  await ensureRealtimeSchema(db);
  const me = await resolveCaller(db, c);
  if (!db || !me) return c.json({ ok: true, calls: [] });
  const now = Date.now();
  let rows: any[] = [];
  try {
    await db.prepare('DELETE FROM pending_calls WHERE expires_at <= ?').bind(now).run();
  } catch { /* best-effort sweep */ }
  try {
    const res = await db.prepare(
      'SELECT * FROM pending_calls WHERE callee_id = ? AND expires_at > ? ORDER BY created_at DESC LIMIT 20',
    ).bind(String(me.id), now).all<any>();
    rows = (res as any).results ?? [];
  } catch { rows = []; }
  const calls = rows.map((r: any) => {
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
  const allowed = ['call.invite', 'call.ringing', 'call.accept', 'call.reject', 'call.offer', 'call.answer', 'call.ice', 'call.hangup'];
  if (!allowed.includes(type)) return c.json({ error: 'Unknown signaling type' }, 400);
  const me = await resolveCaller(db, c);
  const toKey = body?.to ?? body?.callee ?? body?.recipient_username;
  const peer = toKey != null ? await findUserByIdentifier(db, toKey) : null;
  if (!peer) return c.json({ error: 'Callee not found' }, 404);
  if (me && (await isBlockedBetween(db, String(me.id), String(peer.id)))) {
    return c.json({ error: 'You cannot call this user' }, 403);
  }
  const now = Date.now();
  const roomId = String(body?.room_id ?? body?.roomId ?? `${me?.username ?? 'caller'}-${peer.username}`);
  const payload: Record<string, unknown> = {
    type, from: me?.username ?? body?.from ?? '',
    from_id: me?.id ?? null, to: peer.username, to_id: peer.id,
    room_id: roomId, roomId, video: Boolean(body?.video ?? body?.is_video),
    sdp: body?.sdp ?? null, candidate: body?.candidate ?? null,
    call_id: body?.call_id ?? null,
  };
  let callId = body?.call_id != null ? String(body.call_id) : null;
  if (db && me) {
    try {
      if (type === 'call.invite') {
        callId = crypto.randomUUID();
        payload.call_id = callId;
        await db.prepare(
          'INSERT INTO pending_calls (id, caller_id, caller_username, callee_id, callee_username, room_id, is_video, invite_payload, offer_sdp, created_at, expires_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
        ).bind(callId, String(me.id), me.username, String(peer.id), peer.username, roomId, payload.video ? 1 : 0, JSON.stringify(payload), body?.sdp ?? null, now, now + 45_000).run();
      } else if (type === 'call.offer' && body?.sdp) {
        if (callId) {
          await db.prepare('UPDATE pending_calls SET offer_sdp = ? WHERE id = ? AND callee_id = ?').bind(String(body.sdp), callId, String(peer.id)).run();
        }
      } else if (type === 'call.reject' || type === 'call.hangup' || type === 'call.accept') {
        if (callId) {
          await db.prepare('DELETE FROM pending_calls WHERE id = ?').bind(callId).run();
        }
      }
    } catch { /* signaling still forwards over the hub */ }
  }
  const delivered = await notifyHub(c.env, peer.id, payload);
  // Lock-screen wake-up: invites ring immediately (30s TTL), hangup /
  // reject dismiss a ringing overlay on the callee's device.
  if (type === 'call.invite') {
    pushToUserDevices(c, peer.id, {
      type: 'call.invite',
      callId: callId ?? '',
      callerId: me?.id != null ? String(me.id) : '',
      callerLogin: me?.username ?? '',
      callerAvatar: me?.avatar_url ?? '',
      isVideo: String(Boolean(payload.video)),
      sdpOffer: body?.sdp != null ? String(body.sdp) : '',
    }, '30s');
  } else if (type === 'call.hangup' || type === 'call.reject') {
    pushToUserDevices(c, peer.id, {
      type: 'call.ended',
      callId: callId ?? String(body?.call_id ?? ''),
    }, '30s');
  }
  return c.json({ ok: true, delivered, call_id: callId, room_id: roomId });
});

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

//! ---------- Group Operations ----------
app.post('/groups', async (c) => {
  return c.json({ success: true }, 201);
});

app.post('/groups/:id/members', async (c) => {
  return c.json({ success: true });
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

app.get('/github/activity', jwtAuthMiddleware, async (c) => {
  const jwtUser = getJwtUser(c);
  const username = (jwtUser?.sub as string) || '';
  const db = c.env.GITCHAT_D1;
  const token = await getGitHubToken(db, username);
  if (!token) {
    return c.json({ ok: false, events: [], recommended: [], trending: [], error: 'GitHub token not stored. Re-authenticate.' }, 401);
  }

  // Edge cache (3 min, keyed by login): repeat visits skip GitHub entirely.
  const cache: any = (globalThis as any).caches?.default;
  const cacheKey = new Request(
    `https://gitchat-cache.local/github/activity/${encodeURIComponent(username)}`,
  );
  if (cache) {
    const hit = await cache.match(cacheKey).catch(() => null);
    if (hit) return hit;
  }

  const timeoutSignal = () => AbortSignal.timeout(3500);
  // Events + Recommended are independent: fetch concurrently, not in a ladder.
  const [eventsRes, recRes] = await Promise.all([
    githubFetch(token, `/users/${encodeURIComponent(username)}/received_events?per_page=30`, {
      signal: timeoutSignal(),
    }).catch(() => null),
    fetch('https://api.github.com/search/repositories?q=stars:>500&sort=updated&order=desc&per_page=10', {
      headers: { 'User-Agent': 'GitChat-Server', Accept: 'application/vnd.github+json' },
      signal: timeoutSignal(),
    }).catch(() => null),
  ]);

  let rawEvents: Record<string, unknown>[] = [];
  if (eventsRes?.ok) {
    rawEvents = (await eventsRes.json().catch(() => [])) as Record<string, unknown>[];
  } else {
    console.error('[github/activity] received_events failed', { username, status: eventsRes?.status ?? 'fetch-error' });
  }

  // Enrich top-8 unique event repos in bounded parallel (allSettled, per-request timeout).
  const repoNameOf = (e: Record<string, unknown>) => {
    const repo = e.repo as Record<string, unknown> | undefined;
    return typeof repo?.name === 'string' ? repo.name : '';
  };
  const uniqueRepos = [...new Set(rawEvents.map(repoNameOf).filter(Boolean))].slice(0, 8);
  const enriched = new Map<string, ReturnType<typeof shapeActivityRepo>>();
  await Promise.allSettled(uniqueRepos.map(async (fullName) => {
    const res = await githubFetch(token, `/repos/${fullName}`, { signal: timeoutSignal() });
    if (res.ok) enriched.set(fullName, shapeActivityRepo((await res.json().catch(() => null)) as Record<string, unknown> | null));
  }));

  const events = rawEvents.map((e) => {
    const actor = (e.actor as Record<string, unknown> | undefined) ?? {};
    const fullName = repoNameOf(e);
    const actorLogin = typeof actor.login === 'string' ? actor.login : '';
    const shaped = enriched.get(fullName) ?? shapeActivityRepo(e.repo as Record<string, unknown>);
    return {
      id: e.id,
      type: e.type,
      text: activityEventText(e.type, actorLogin, fullName),
      actor: { login: actorLogin, avatar_url: actor.avatar_url ?? null },
      repo: shaped,
      created_at: e.created_at,
    };
  });

  let recommended: ReturnType<typeof shapeActivityRepo>[] = [];
  if (recRes?.ok) {
    const data = (await recRes.json().catch(() => ({}))) as Record<string, unknown>;
    recommended = ((data.items as Record<string, unknown>[] | undefined) ?? []).map(shapeActivityRepo);
  }

  const payload = { ok: true, events, recommended, trending: recommended };
  if (cache) {
    const cachedResponse = new Response(JSON.stringify(payload), {
      headers: {
        'Content-Type': 'application/json',
        'Cache-Control': 'public, max-age=180',
      },
    });
    await cache.put(cacheKey, cachedResponse).catch(() => null);
  }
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
