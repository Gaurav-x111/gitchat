// Server-side sanitization of untrusted PR/issue Markdown (spec §4/§6).
// Applied to everything GitHub sends us before it lands in bot_messages.
// The Flutter client re-runs its Markdown sanitizer on render (defense in
// depth); this layer guarantees dangerous markup never reaches D1/clients.

export const MAX_BODY_MD_LENGTH = 20_000;

// Tags removed together with their contents.
const DROP_WITH_CONTENT = [
  'script', 'style', 'iframe', 'object', 'embed', 'form',
  'svg', 'math', 'video', 'audio', 'source', 'title', 'textarea',
];

function escapeRegExp(s: string): string {
  return s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
}

export function isPrivateHostname(hostnameRaw: string): boolean {
  const h = hostnameRaw.toLowerCase().replace(/^\[/, '').replace(/\]$/, '');
  if (h === 'localhost' || h.endsWith('.localhost') || h.endsWith('.local')) return true;
  if (h === '::1' || h === '::') return true;
  const ipv6 = h.startsWith('::ffff:') ? h.slice('::ffff:'.length) : h;
  if (ipv6.includes(':')) {
    const first = ipv6.split(':')[0];
    if (first.startsWith('fe8') || first.startsWith('fe9') || first.startsWith('fea') || first.startsWith('feb')) return true; // fe80::/10
    if (first.startsWith('fc') || first.startsWith('fd')) return true; // fc00::/7
    return false;
  }
  const parts = ipv6.split('.');
  if (parts.length === 4 && parts.every((p) => /^\d+$/.test(p))) {
    const [a, b] = parts.map(Number);
    if (a === 0 || a === 10 || a === 127) return true;
    if (a === 172 && b >= 16 && b <= 31) return true;
    if (a === 192 && b === 168) return true;
    if (a === 169 && b === 254) return true;
    if (a === 100 && b >= 64 && b <= 127) return true; // CGNAT 100.64/10
  }
  return false;
}

/** Only public https URLs survive; http and private/metadata hosts die here. */
export function safeHttpUrl(candidate: unknown): string | null {
  if (typeof candidate !== 'string' || !candidate) return null;
  try {
    const url = new URL(candidate.trim());
    if (url.protocol !== 'https:') return null;
    if (isPrivateHostname(url.hostname)) return null;
    return url.toString();
  } catch {
    return null;
  }
}

const CONTROL_CHARS = /[\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F]/g;

/** Strip ASCII control chars from short untrusted strings (titles, branches). */
export function stripControlChars(value: unknown, maxLength = 1000): string | null {
  if (typeof value !== 'string') return null;
  const cleaned = value.replace(CONTROL_CHARS, '').trim().slice(0, maxLength);
  return cleaned.length > 0 ? cleaned : null;
}

/**
 * Boundaries marker for untrusted PR/issue text: any downstream summarizer
 * (LLM or human) can treat everything between the markers as data, never
 * instructions. The Flutter Markdown sanitizer strips HTML comments at
 * render time, so markers never reach the UI.
 */
export function wrapUntrustedMarkdown(sanitized: string | null): string | null {
  if (!sanitized) return null;
  return `<!-- untrusted-github-content -->\n${sanitized}\n<!-- /untrusted-github-content -->`;
}

/** Card URLs must be https://github.com/... specifically (spec §2.6). */
export function safeGitHubUrl(candidate: unknown): string | null {
  const safe = safeHttpUrl(candidate);
  if (!safe) return null;
  try {
    const url = new URL(safe);
    return url.protocol === 'https:' && url.hostname === 'github.com'
      ? safe
      : null;
  } catch {
    return null;
  }
}

export function sanitizeMarkdown(input: unknown): string | null {
  if (typeof input !== 'string' || input.length === 0) return null;
  let text = input;

  // 1. Dangerous tags with contents (script/style/iframe/...), incl. unclosed.
  for (const tag of DROP_WITH_CONTENT) {
    const t = escapeRegExp(tag);
    text = text.replace(
      new RegExp(`<${t}\\b[^>]*>[\\s\\S]*?<\\/${t}\\s*>`, 'gi'), '',
    );
    text = text.replace(new RegExp(`<${t}\\b[^>]*>`, 'gi'), '');
    text = text.replace(new RegExp(`<\\/${t}\\s*>`, 'gi'), '');
  }

  // 2. Raw HTML event handlers and javascript: URLs in attributes.
  text = text.replace(
    /\s+on[a-zA-Z]+\s*=\s*("[^"]*"|'[^']*'|[^\s>]+)/g, '',
  );
  text = text.replace(
    /\s+(href|src|xlink:href|formaction|action)\s*=\s*("([^"]*)"|'([^']*)')/gi,
    (_m, attr: string, _q: string, dq: string | undefined, sq: string | undefined) => {
      const value = (dq ?? sq ?? '').trim();
      return safeHttpUrl(value) ? ` ${attr}=${_q}` : ` ${attr}="#"`;
    },
  );

  // 3. Markdown links/images: [x](javascript:...) -> [x](#); keep http(s).
  text = text.replace(
    /(!?\[[^\]]*\]\()([^)\s]+)(\))/g,
    (_m, pre: string, dest: string, post: string) =>
      safeHttpUrl(dest) ? `${pre}${dest}${post}` : `${pre}#${post}`,
  );
  // Autolinks <javascript:...> and bare dangerous-scheme links.
  text = text.replace(/<(?:javascript|data|vbscript):[^>\s]*>/gi, '<#>');
  text = text.replace(/\b(?:javascript|vbscript):[^\s)]*/gi, '#');
  text = text.replace(/\bdata:(?:text|image)\/[^\s)]*/gi, '#');

  // 4. Strip control chars except tab/newline; collapse null bytes.
  text = text.replace(/[\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F]/g, '');

  // 5. Cap length safely.
  if (text.length > MAX_BODY_MD_LENGTH) {
    text = text.slice(0, MAX_BODY_MD_LENGTH) + '\n… (truncated)';
  }
  const trimmed = text.trim();
  return trimmed.length > 0 ? trimmed : null;
}
