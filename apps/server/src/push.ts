// apps/server/src/push.ts
//! Zero-dependency FCM HTTP v1 sender for Cloudflare Workers.
//!
//! Signs a Google OAuth2 service-account JWT with Web Crypto
//! (RSASSA-PKCS1-v1_5 + SHA-256), exchanges it for an access token
//! (cached in memory until shortly before expiry), and POSTs data-only,
//! HIGH-priority messages to FCM. Tokens FCM reports as UNREGISTERED /
//! INVALID_ARGUMENT are deleted from device_tokens automatically. When
//! FIREBASE_SERVICE_ACCOUNT_JSON is unset this is a clean no-op (warn
//! only) so callers never fail because push is unconfigured.

export interface FirebaseServiceAccount {
  project_id: string;
  client_email: string;
  private_key: string;
  token_uri?: string;
}

export interface PushEnv {
  FIREBASE_SERVICE_ACCOUNT_JSON?: string;
}

type FetchLike = (input: string, init?: RequestInit) => Promise<Response>;

const TOKEN_URL = 'https://oauth2.googleapis.com/token';
const SCOPE = 'https://www.googleapis.com/auth/firebase.messaging';

let cachedToken: { accessToken: string; expiresAtMs: number; projectId: string } | null = null;

/** Test seam: drop the in-memory access-token cache. */
export function resetPushTokenCache(): void {
  cachedToken = null;
}

export function parseServiceAccount(raw: string | undefined): FirebaseServiceAccount | null {
  if (!raw) return null;
  try {
    const parsed = JSON.parse(raw) as FirebaseServiceAccount;
    if (!parsed.project_id || !parsed.client_email || !parsed.private_key) return null;
    return parsed;
  } catch {
    return null;
  }
}

function base64urlEncode(bytes: Uint8Array): string {
  let binary = '';
  for (const b of bytes) binary += String.fromCharCode(b);
  return btoa(binary).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

function pemToKeyBytes(pem: string): Uint8Array {
  const body = pem
    .replace('-----BEGIN PRIVATE KEY-----', '')
    .replace('-----END PRIVATE KEY-----', '')
    .replace(/\s+/g, '');
  const binary = atob(body);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) bytes[i] = binary.charCodeAt(i);
  return bytes;
}

/** Build + sign the 1-hour service-account JWT (RS256 via Web Crypto). */
export async function createServiceAccountJwt(
  sa: FirebaseServiceAccount,
  nowSeconds: number,
): Promise<string> {
  const enc = (obj: Record<string, unknown>) =>
    base64urlEncode(new TextEncoder().encode(JSON.stringify(obj)));
  const signingInput = `${enc({ alg: 'RS256', typ: 'JWT' })}.${enc({
    iss: sa.client_email,
    scope: SCOPE,
    aud: sa.token_uri ?? TOKEN_URL,
    exp: nowSeconds + 3600,
    iat: nowSeconds,
  })}`;
  const key = await crypto.subtle.importKey(
    'pkcs8',
    pemToKeyBytes(sa.private_key) as BufferSource,
    { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' },
    false,
    ['sign'],
  );
  const sig = await crypto.subtle.sign(
    'RSASSA-PKCS1-v1_5',
    key,
    new TextEncoder().encode(signingInput),
  );
  return `${signingInput}.${base64urlEncode(new Uint8Array(sig))}`;
}

export async function getFcmAccessToken(
  env: PushEnv,
  fetchImpl: FetchLike = fetch,
  nowMs: number = Date.now(),
): Promise<string | null> {
  const sa = parseServiceAccount(env.FIREBASE_SERVICE_ACCOUNT_JSON);
  if (!sa) return null;
  if (cachedToken && cachedToken.projectId === sa.project_id && cachedToken.expiresAtMs > nowMs + 30_000) {
    return cachedToken.accessToken;
  }
  const assertion = await createServiceAccountJwt(sa, Math.floor(nowMs / 1000));
  const form = new URLSearchParams({
    grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer',
    assertion,
  });
  const res = await fetchImpl(TOKEN_URL, {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: form.toString(),
  });
  const body = (await res.json().catch(() => null)) as { access_token?: string; expires_in?: number } | null;
  if (!res.ok || !body?.access_token) return null;
  const expiresInMs = (body.expires_in ?? 3600) * 1000;
  cachedToken = {
    accessToken: body.access_token,
    expiresAtMs: nowMs + expiresInMs,
    projectId: sa.project_id,
  };
  return body.access_token;
}

/** All FCM data values must be strings. */
export function stringifyPushData(
  data: Record<string, unknown>,
): Record<string, string> {
  const out: Record<string, string> = {};
  for (const [k, v] of Object.entries(data)) {
    out[k] = v == null ? '' : typeof v === 'string' ? v : String(v);
  }
  return out;
}

export function buildFcmMessage(
  token: string,
  data: Record<string, unknown>,
  ttl: string,
): Record<string, unknown> {
  return {
    message: {
      token,
      data: stringifyPushData(data),
      android: {
        priority: 'HIGH',
        ttl,
      },
    },
  };
}

export function isStaleTokenError(status: number, body: unknown): boolean {
  const err = (body as any)?.error;
  if (!err) return false;
  const code = String(err.status ?? '');
  const details = Array.isArray(err.details) ? err.details : [];
  const detailCode = String(details[0]?.errorCode ?? '');
  return (
    code === 'UNREGISTERED' ||
    code === 'INVALID_ARGUMENT' ||
    detailCode === 'UNREGISTERED' ||
    detailCode === 'INVALID_ARGUMENT' ||
    (status === 404 && code.includes('UNREGISTERED'))
  );
}

export interface SendPushResult {
  sent: number;
  removed: number;
  skipped: boolean;
}

interface DeviceTokenDb {
  prepare(sql: string): {
    bind(...args: unknown[]): {
      all<T = unknown>(): Promise<{ results: T[] }>;
      run(): Promise<unknown>;
    };
  };
}

/**
 * Send a HIGH-priority data-only push to every device token registered
 * for [userId]. Deletes tokens FCM rejects as stale. Never throws:
 * push failures must not fail the parent message/call request.
 */
export async function sendPushToUser(
  env: PushEnv,
  db: DeviceTokenDb | undefined,
  userId: unknown,
  data: Record<string, unknown>,
  options: { ttl?: string; fetchImpl?: FetchLike } = {},
): Promise<SendPushResult> {
  const done: SendPushResult = { sent: 0, removed: 0, skipped: false };
  const sa = parseServiceAccount(env?.FIREBASE_SERVICE_ACCOUNT_JSON);
  if (!sa) {
    console.warn('[push] FIREBASE_SERVICE_ACCOUNT_JSON not configured; skipping FCM send');
    done.skipped = true;
    return done;
  }
  if (!db || userId == null || userId === '') return done;
  const fetchImpl = options.fetchImpl ?? fetch;
  const ttl = options.ttl ?? '2419200s';
  let tokens: string[] = [];
  try {
    const res = await db
      .prepare('SELECT token FROM device_tokens WHERE user_id = ?')
      .bind(String(userId))
      .all<{ token: string }>();
    tokens = (res.results ?? []).map((r) => String(r.token)).filter(Boolean);
  } catch {
    return done;
  }
  if (tokens.length === 0) return done;

  let accessToken: string | null = null;
  try {
    accessToken = await getFcmAccessToken(env, fetchImpl);
  } catch {
    accessToken = null;
  }
  if (!accessToken) return done;

  for (const token of tokens) {
    try {
      const res = await fetchImpl(
        `https://fcm.googleapis.com/v1/projects/${sa.project_id}/messages:send`,
        {
          method: 'POST',
          headers: {
            Authorization: `Bearer ${accessToken}`,
            'Content-Type': 'application/json',
          },
          body: JSON.stringify(buildFcmMessage(token, data, ttl)),
        },
      );
      const body = await res.json().catch(() => null);
      if (res.ok) {
        done.sent++;
      } else if (isStaleTokenError(res.status, body)) {
        done.removed++;
        try {
          await db
            .prepare('DELETE FROM device_tokens WHERE user_id = ? AND token = ?')
            .bind(String(userId), token)
            .run();
        } catch { /* best-effort cleanup */ }
      }
    } catch {
      // Per-token failures never abort the fan-out.
    }
  }
  return done;
}
