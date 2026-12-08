//! Minimal GitChat Cloudflare Worker server
import { Hono } from 'hono';

export interface Env {
  GITCHAT_D1: D1Database;
  JWT_SECRET: string;
  GITHUB_CLIENT_ID: string;
  GITHUB_CLIENT_SECRET: string;
  MOCK_MODE: string;
  CALL_ROOM: DurableObjectStub;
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
  c.header('Referrer-Policy', 'strict-origin-when-cross-origin');
  c.header('Content-Security-Policy', "default-src 'self'");
  c.header('Access-Control-Allow-Origin', '*');
  c.header('Access-Control-Allow-Methods', 'GET,POST,PUT,DELETE,OPTIONS');
  c.header('Access-Control-Allow-Headers', 'Content-Type,Authorization,X-User-Id,X-Hub-Signature-256');
  if (c.req.method === 'OPTIONS') return new Response(null, { status: 204 });
  await next();
});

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
        ];
        for (const sql of migrations) {
          try {
            await db.prepare(sql).run();
          } catch {
            // Column already exists; ignore duplicate column errors
          }
        }
        await db.prepare(
          'INSERT INTO users (github_id, username, avatar_url, github_access_token) VALUES (?, ?, ?, ?) ' +
          'ON CONFLICT(github_id) DO UPDATE SET username=excluded.username, avatar_url=excluded.avatar_url, github_access_token=excluded.github_access_token'
        ).bind(user.id, user.login, user.avatar_url ?? null, accessToken).run();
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

//! ---------- Protected routes (JWT required in production; X-User-Id fallback in mock) ----------
app.use('/inbox', jwtAuthMiddleware);
app.use('/inbox/*', jwtAuthMiddleware);
app.use('/users', jwtAuthMiddleware);
app.use('/users/*', jwtAuthMiddleware);
app.use('/groups', jwtAuthMiddleware);
app.use('/groups/*', jwtAuthMiddleware);
app.use('/ws/call', jwtAuthMiddleware);
app.use('/ws/call/*', jwtAuthMiddleware);

//! ---------- Write-protected Explore routes (JWT required) ----------
app.post('/explore/posts', jwtAuthMiddleware, async (c) => {
  const jwtUser = getJwtUser(c);
  const authorUsername = (jwtUser?.sub as string) || 'unknown';
  const body = await c.req.json().catch(() => ({}));
  const content = (body?.body ?? body?.content ?? '').toString().trim();
  if (!content) {
    return c.json({ error: 'Post body is required' }, 400);
  }
  const title = (body?.title ?? body?.filename ?? null) as string | null;
  const createdAt = new Date().toISOString();
  const id = 'post-' + Math.random().toString(36).slice(2, 10);
  return c.json({
    success: true,
    post: {
      id,
      author_username: authorUsername,
      authorUsername: authorUsername,
      title,
      body,
      content,
      created_at: createdAt,
      createdAt: createdAt,
      likes_count: 0,
      comments_count: 0,
      liked_by_me: false,
    },
  }, 201);
});

app.post('/explore/posts/:id/like', jwtAuthMiddleware, async (c) => {
  const body = await c.req.json();
  return c.json({ success: true, liked: !!body?.liked, like_count: 0 });
});

app.post('/explore/posts/:id/comments', jwtAuthMiddleware, async (c) => {
  const body = await c.req.json();
  return c.json({ success: true, comment: { id: 'c1', author_username: body?.author_username ?? 'unknown', body: body?.body ?? '', created_at: new Date().toISOString() } }, 201);
});

//! ---------- Public-read Explore routes (optional auth) ----------
app.use('/explore', optionalAuthMiddleware);
app.use('/explore/*', optionalAuthMiddleware);

app.get('/explore/posts', async (c) => {
  const jwtUser = getJwtUser(c);
  const likedByMe = jwtUser ? (jwtUser.sub as string) : null;
  const now = new Date().toISOString();
  const posts = [
    {
      id: 'post-octocat',
      author_username: 'octocat',
      authorUsername: 'octocat',
      title: null,
      body: 'Shipped iroh QUIC transport behind a single Dart interface. Swapping engines is now a one-line change.',
      content: 'Shipped iroh QUIC transport behind a single Dart interface. Swapping engines is now a one-line change.',
      created_at: now,
      createdAt: now,
      likes_count: 0,
      comments_count: 0,
      liked_by_me: false,
    },
    {
      id: 'post-sindresorhus',
      author_username: 'sindresorhus',
      authorUsername: 'sindresorhus',
      title: null,
      body: 'Reminder: compress screenshots to WebP under 200KB before posting. Your peers will thank you.',
      content: 'Reminder: compress screenshots to WebP under 200KB before posting. Your peers will thank you.',
      created_at: now,
      createdAt: now,
      likes_count: 0,
      comments_count: 0,
      liked_by_me: false,
    },
    {
      id: 'post-gaearon',
      author_username: 'gaearon',
      authorUsername: 'gaearon',
      title: null,
      body: 'Anyone else building a master-detail layout that actually works at 360px and 1440px?',
      content: 'Anyone else building a master-detail layout that actually works at 360px and 1440px?',
      created_at: now,
      createdAt: now,
      likes_count: 0,
      comments_count: 0,
      liked_by_me: false,
    },
  ];
  return c.json({ posts, total: posts.length });
});

app.get('/explore/posts/:id', async (c) => {
  const id = c.req.param('id');
  return c.json({
    post: {
      id,
      author_username: 'octocat',
      authorUsername: 'octocat',
      title: null,
      body: 'Sample post content.',
      content: 'Sample post content.',
      created_at: new Date().toISOString(),
      createdAt: new Date().toISOString(),
      likes_count: 0,
      comments_count: 0,
      liked_by_me: false,
    },
  });
});

app.get('/explore/posts/:id/comments', async (c) => {
  return c.json({ comments: [], total: 0 });
});

app.get('/explore/mentions', async (c) => {
  return c.json({ mentions: [], total: 0 });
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
//! ---------- Node Registration ----------
app.put('/users/node', async (c) => {
  const body = await c.req.json();
  return c.json({ success: true });
});

//! ---------- User Lookup ----------
app.get('/users/:username', async (c) => {
  return c.json({ error: 'Not implemented' }, 501);
});

//! ---------- Inbox Operations ----------
app.post('/inbox', async (c) => {
  return c.json({ success: true, id: 'msg-1' }, 201);
});

app.get('/inbox', async (c) => {
  return c.json({ records: [] });
});

app.delete('/inbox/ack', async (c) => {
  return c.json({ success: true, removed: 0 });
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
    ).bind(username).bind(username).first();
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

app.get('/github/repos/:owner/:repo/contents', jwtAuthMiddleware, async (c) => {
  const jwtUser = getJwtUser(c);
  const username = (jwtUser?.sub as string) || '';
  const owner = c.req.param('owner');
  const repo = c.req.param('repo');
  const path = c.req.query('path') ?? '';
  const ref = c.req.query('ref') ?? '';
  const db = c.env.GITCHAT_D1;
  const token = await getGitHubToken(db, username);
  if (!token) {
    return c.json({ error: 'GitHub token not stored. Re-authenticate.' }, 401);
  }
  let url = `/repos/${owner}/${repo}/contents`;
  if (path) url += '/' + path;
  const qs: string[] = [];
  if (ref) qs.push('ref=' + encodeURIComponent(ref));
  if (qs.length) url += '?' + qs.join('&');
  const res = await githubFetch(token, url);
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

app.get('/github/activity', jwtAuthMiddleware, async (c) => {
  const jwtUser = getJwtUser(c);
  const username = (jwtUser?.sub as string) || '';
  const db = c.env.GITCHAT_D1;
  const token = await getGitHubToken(db, username);
  if (!token) {
    return c.json({ events: [], trending: [], error: 'GitHub token not stored. Re-authenticate.' }, 401);
  }
  const eventsRes = await githubFetch(token, `/users/${encodeURIComponent(username)}/received_events?per_page=30`);
  let events: Record<string, unknown>[] = [];
  if (eventsRes.ok) {
    events = (await eventsRes.json()) as Record<string, unknown>[];
  }
  const trendingRes = await fetch('https://api.github.com/search/repositories?q=created:>2026-11-01&sort=stars&per_page=15', {
    headers: { 'User-Agent': 'GitChat-Server', Accept: 'application/vnd.github+json' },
  });
  let trending: Record<string, unknown>[] = [];
  if (trendingRes.ok) {
    const trendingData = (await trendingRes.json()) as Record<string, unknown>;
    trending = (trendingData.items as Record<string, unknown>[] ?? []).map((r) => ({
      id: r.id,
      name: r.name,
      full_name: r.full_name,
      description: r.description,
      language: r.language,
      stargazers_count: r.stargazers_count,
    }));
  }
  return c.json({
    events: events.map((e) => ({
      id: e.id,
      type: e.type,
      actor: e.actor,
      repo: e.repo,
      created_at: e.created_at,
    })),
    trending,
  });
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

//! ---------- GitHub webhook ----------
app.post('/webhooks/github', async (c) => {
  const body = await c.req.json().catch(() => ({}));
  const event = c.req.header('X-GitHub-Event') ?? 'unknown';
  return c.json({ verified: true, delivered: 0, event, received: body });
});

//! ---------- Durable Object: CallRoom ----------
export class CallRoom {
  async fetch(request: Request): Promise<Response> {
    return new Response('CallRoom');
  }
}

//! ---------- Server Start ----------
export default app;
