//! Modular ICE configuration for calls.
//!
//! The default provider is STUN-only: free Cloudflare + Google STUN servers,
//! no TURN relay and no credentials. Deployers can later plug in a TURN
//! relay purely by setting `TURN_PROVIDER` plus the matching secrets below;
//! no call-engine code changes are required. Every provider falls back
//! cleanly to the STUN set when its secrets are missing, so a misconfigured
//! deploy still serves working ICE config instead of broken TURN entries.

export interface IceEnv {
  TURN_PROVIDER?: string;
  TURN_URLS?: string;
  TURN_USERNAME?: string;
  TURN_CREDENTIAL?: string;
  METERED_DOMAIN?: string;
  METERED_API_KEY?: string;
  TURN_KEY_ID?: string;
  TURN_KEY_API_TOKEN?: string;
}

export type IceProvider = 'stun' | 'static' | 'metered' | 'cloudflare';

export interface IceConfig {
  iceServers: Array<Record<string, unknown>>;
  hasTurn: boolean;
  iceProvider: IceProvider;
}

/// Free, unlimited STUN endpoints (Cloudflare first, then Google).
export const STUN_URLS: readonly string[] = [
  'stun:stun.cloudflare.com:3478',
  'stun:stun.l.google.com:19302',
  'stun:stun1.l.google.com:19302',
];

function stunConfig(): IceConfig {
  return {
    iceServers: [{ urls: [...STUN_URLS] }],
    hasTurn: false,
    iceProvider: 'stun',
  };
}

function nonEmpty(value: string | undefined): string {
  return (value ?? '').trim();
}

/// `"static"` adapter (e.g. a self-hosted coturn): TURN_URLS is a
/// comma-separated list; the relay is only emitted when URL(s) and both
/// credentials are complete, otherwise we fall back to STUN.
function resolveStaticIceServers(env: IceEnv): IceConfig {
  const urls = nonEmpty(env.TURN_URLS)
    .split(',')
    .map((s) => s.trim())
    .filter(Boolean);
  const username = nonEmpty(env.TURN_USERNAME);
  const credential = nonEmpty(env.TURN_CREDENTIAL);
  if (urls.length === 0 || !username || !credential) return stunConfig();
  const expanded: string[] = [];
  for (const u of urls) {
    expanded.push(u);
    // Derive a TCP variant for plain turn: URLs so NATs blocking UDP can
    // fall back to TCP relaying.
    if (u.startsWith('turn:') && !u.includes('transport=')) {
      expanded.push(`${u}?transport=tcp`);
    }
  }
  return {
    iceServers: [
      { urls: [...STUN_URLS] },
      { urls: expanded, username, credential },
    ],
    hasTurn: true,
    iceProvider: 'static',
  };
}

/// `"metered"` adapter slot: reads the optional METERED_DOMAIN /
/// METERED_API_KEY secrets. Metered credentials are fetched from the
/// Metered TURN REST API at deploy time; until that fetch is wired in this
/// slot falls back cleanly to STUN (never emits a half-configured entry).
function resolveMeteredIceServers(env: IceEnv): IceConfig {
  if (!nonEmpty(env.METERED_DOMAIN) || !nonEmpty(env.METERED_API_KEY)) {
    return stunConfig();
  }
  return stunConfig();
}

/// `"cloudflare"` adapter slot: reads the optional TURN_KEY_ID /
/// TURN_KEY_API_TOKEN secrets. Cloudflare TURN credentials are minted via
/// the Calls API; until that mint call is wired in this slot falls back
/// cleanly to STUN (never emits a half-configured entry).
function resolveCloudflareIceServers(env: IceEnv): IceConfig {
  if (!nonEmpty(env.TURN_KEY_ID) || !nonEmpty(env.TURN_KEY_API_TOKEN)) {
    return stunConfig();
  }
  return stunConfig();
}

/// Resolve the ICE servers for a call from the deploy environment.
/// Unknown/absent `TURN_PROVIDER` values default to `"stun"`.
export function resolveIceServers(env: IceEnv = {}): IceConfig {
  const provider = nonEmpty(env.TURN_PROVIDER).toLowerCase();
  switch (provider) {
    // Legacy deployments configured static TURN credentials without an
    // explicit TURN_PROVIDER; keep honoring complete static credentials.
    case '':
    case 'static':
      return resolveStaticIceServers(env);
    case 'metered':
      return resolveMeteredIceServers(env);
    case 'cloudflare':
      return resolveCloudflareIceServers(env);
    case 'stun':
    default:
      return stunConfig();
  }
}
