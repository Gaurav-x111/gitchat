//! Modular GIF provider adapter.
//!
//! Default `GIF_PROVIDER = "none"`: no third-party GIF API is contacted and
//! no API key exists anywhere — clients send local `.gif` uploads or direct
//! validated HTTPS `.gif` URLs. Deployers may later plug in `"klipy"` or
//! `"giphy"` purely by setting `GIF_PROVIDER` + the `GIF_API_KEY` secret;
//! keys are only ever used server-side (proxied via `/gifs/*`) and never
//! ship in the client. (Tenor is intentionally unsupported: its API was
//! decommissioned on June 30, 2026.)

export interface GifEnv {
  GIF_PROVIDER?: string;
  GIF_API_KEY?: string;
}

export type GifProvider = 'none' | 'klipy' | 'giphy';

export interface GifItem {
  id: string;
  url: string;
  title: string;
  width?: number;
  height?: number;
}

export interface GifResult {
  enabled: boolean;
  items: GifItem[];
}

const DISABLED: GifResult = { enabled: false, items: [] };

export function resolveGifProvider(env: GifEnv = {}): GifProvider {
  const p = (env.GIF_PROVIDER ?? '').trim().toLowerCase();
  if (p === 'klipy' || p === 'giphy') return p;
  return 'none';
}

function num(v: unknown): number | undefined {
  const n = typeof v === 'string' ? Number.parseInt(v, 10) : (v as number);
  return Number.isFinite(n) && n > 0 ? n : undefined;
}

/** Map a GIPHY/Teable-shaped payload to normalized items (tolerant). */
export function mapGifItems(provider: GifProvider, payload: unknown): GifItem[] {
  const root = (payload ?? {}) as Record<string, any>;
  const data: any[] = Array.isArray(root.data) ? root.data : [];
  const items: GifItem[] = [];
  for (const g of data) {
    const fixed = g?.images?.fixed_height ?? g?.images?.downsized ?? g?.images?.original ?? {};
    const url = String(fixed.url ?? g?.url ?? '').trim();
    if (!url || !url.startsWith('https://')) continue;
    items.push({
      id: String(g?.id ?? url),
      url,
      title: String(g?.title ?? '').slice(0, 200),
      width: num(fixed.width),
      height: num(fixed.height),
    });
    if (items.length >= 30) break;
  }
  void provider;
  return items;
}

/**
 * Fetch trending/search GIFs from the configured provider. Always resolves
 * cleanly: `{enabled:false, items:[]}` when unconfigured or unavailable.
 */
export async function fetchGifs(
  env: GifEnv,
  opts: { query?: string; fetchImpl?: typeof fetch } = {},
): Promise<GifResult> {
  const provider = resolveGifProvider(env);
  const key = (env.GIF_API_KEY ?? '').trim();
  if (provider === 'none' || !key) return DISABLED;
  const doFetch = opts.fetchImpl ?? fetch;
  try {
    let url: string;
    if (provider === 'giphy') {
      const q = (opts.query ?? '').trim();
      url = q
        ? `https://api.giphy.com/v1/gifs/search?api_key=${encodeURIComponent(key)}&q=${encodeURIComponent(q)}&limit=24&rating=g`
        : `https://api.giphy.com/v1/gifs/trending?api_key=${encodeURIComponent(key)}&limit=24&rating=g`;
    } else {
      // KLIPY slot: same tolerant mapping; falls back cleanly on any error.
      const q = (opts.query ?? '').trim();
      url = q
        ? `https://api.klipy.com/api/v1/${encodeURIComponent(key)}/gifs/search?q=${encodeURIComponent(q)}&per_page=24`
        : `https://api.klipy.com/api/v1/${encodeURIComponent(key)}/gifs/trending?per_page=24`;
    }
    const res = await doFetch(url, {
      signal: AbortSignal.timeout(5000),
      headers: { Accept: 'application/json' },
    });
    if (!res.ok) return DISABLED;
    const payload = await res.json().catch(() => null);
    const items = mapGifItems(provider, payload);
    return items.length ? { enabled: true, items } : DISABLED;
  } catch {
    return DISABLED;
  }
}
