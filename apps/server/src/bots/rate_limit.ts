// Bounded per-key sliding-window rate limits (per-isolate best effort).
// Cloudflare Workers isolates are ephemeral, so this is a burst guard, not
// a distributed quota: D1 writes, HMAC verification and delivery dedup
// remain the hard guarantees. Limits are calibrated so legitimate bursts
// (50-PR Dependabot storms, normal UI polling) never trip them.

export interface RateLimitResult {
  allowed: boolean;
  retryAfterSec: number;
}

const windows = new Map<string, number[]>();

export function checkRateLimit(
  bucket: string,
  key: string,
  limit: number,
  windowMs = 60_000,
): RateLimitResult {
  const nowMs = Date.now();
  const windowStart = nowMs - windowMs;
  const id = `${bucket}:${key}`;
  const hits = (windows.get(id) ?? []).filter((t) => t > windowStart);
  if (hits.length >= limit) {
    windows.set(id, hits);
    const retryAfterSec = Math.max(
      1,
      Math.ceil((hits[0] + windowMs - nowMs) / 1000),
    );
    return { allowed: false, retryAfterSec };
  }
  hits.push(nowMs);
  windows.set(id, hits);
  return { allowed: true, retryAfterSec: 0 };
}

/** Test hook: clears all limiter state (tests create fresh DBs per case). */
export function resetRateLimits(): void {
  windows.clear();
}

export const RATE_LIMITS = {
  commandsPerMin: 30,
  readsPerMin: 60,
  linksPerMin: 30,
  webhookPerMin: 300,
} as const;
