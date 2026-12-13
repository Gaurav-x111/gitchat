// Timing-safe GitHub webhook HMAC verification + AES-256-GCM token vault.
// Secrets arrive via Worker env (BOT_TOKEN_ENC_KEY / webhook secret) and are
// never logged. Encrypted token layout: nonce(12) || ciphertext || tag(16),
// matching the bot_tokens.encrypted_token BLOB in migration 0002.

function base64ToBytes(input: string): Uint8Array {
  const cleaned = input.trim().replace(/-/g, '+').replace(/_/g, '/');
  const padded = cleaned + '='.repeat((4 - (cleaned.length % 4)) % 4);
  const binary = atob(padded);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) bytes[i] = binary.charCodeAt(i);
  return bytes;
}

export function bytesToBase64(bytes: Uint8Array): string {
  let binary = '';
  const CHUNK = 0x8000;
  for (let i = 0; i < bytes.length; i += CHUNK) {
    binary += String.fromCharCode(...bytes.subarray(i, i + CHUNK));
  }
  return btoa(binary);
}

/**
 * Constant-time string equality for tokens/secrets: uses WebCrypto
 * `timingSafeEqual` when available, else a padded XOR loop that never
 * short-circuits on the first differing byte.
 */
export function secretsEqual(a: string, b: string): boolean {
  const enc = new TextEncoder();
  const ba = enc.encode(a);
  const bb = enc.encode(b);
  const subtle: any = crypto.subtle as any;
  if (typeof subtle?.timingSafeEqual === 'function' && ba.length === bb.length) {
    try {
      return subtle.timingSafeEqual(ba, bb);
    } catch { /* fall through to manual loop */ }
  }
  let diff = ba.length ^ bb.length;
  const len = Math.max(ba.length, bb.length);
  for (let i = 0; i < len; i++) {
    diff |= (ba[i] ?? 0) ^ (bb[i] ?? 0);
  }
  return diff === 0;
}

function hexToBytes(hex: string): Uint8Array | null {
  if (hex.length % 2 !== 0 || !/^[0-9a-fA-F]+$/.test(hex)) return null;
  const bytes = new Uint8Array(hex.length / 2);
  for (let i = 0; i < bytes.length; i++) {
    bytes[i] = parseInt(hex.slice(i * 2, i * 2 + 2), 16);
  }
  return bytes;
}

/**
 * Verify `X-Hub-Signature-256: sha256=<hex>` over the raw webhook body.
 * Uses crypto.subtle.verify (constant-time). Any malformed input -> false.
 */
export async function verifyGitHubSignature(
  rawBody: ArrayBuffer | Uint8Array,
  signatureHeader: string | null | undefined,
  secret: string,
): Promise<boolean> {
  if (!signatureHeader || !secret) return false;
  const match = /^sha256=([0-9a-fA-F]{64})$/.exec(signatureHeader.trim());
  if (!match) return false;
  const given = hexToBytes(match[1]);
  if (!given || given.length !== 32) return false;
  try {
    const key = await crypto.subtle.importKey(
      'raw',
      new TextEncoder().encode(secret),
      { name: 'HMAC', hash: 'SHA-256' },
      false,
      ['verify'],
    );
    return await crypto.subtle.verify('HMAC', key, given, rawBody as ArrayBuffer);
  } catch {
    return false;
  }
}

async function importVaultKey(encodedKey: string): Promise<CryptoKey> {
  const raw = base64ToBytes(encodedKey);
  if (raw.length !== 32) {
    throw new Error('BOT_TOKEN_ENC_KEY must decode to 32 bytes (AES-256)');
  }
  return crypto.subtle.importKey('raw', raw, { name: 'AES-GCM' }, false, [
    'encrypt',
    'decrypt',
  ]);
}

/** Encrypt a plaintext token -> nonce(12) || ciphertext || tag(16). */
export async function encryptToken(
  encodedKey: string,
  plaintext: string,
): Promise<Uint8Array> {
  const key = await importVaultKey(encodedKey);
  const nonce = crypto.getRandomValues(new Uint8Array(12));
  const ciphertext = new Uint8Array(
    await crypto.subtle.encrypt(
      { name: 'AES-GCM', iv: nonce },
      key,
      new TextEncoder().encode(plaintext),
    ),
  );
  const out = new Uint8Array(nonce.length + ciphertext.length);
  out.set(nonce, 0);
  out.set(ciphertext, nonce.length);
  return out;
}

/** Reverse encryptToken. Throws on tamper/wrong key (GCM auth failure). */
export async function decryptToken(
  encodedKey: string,
  blob: Uint8Array,
): Promise<string> {
  if (blob.length < 12 + 16) throw new Error('Encrypted token blob too short');
  const key = await importVaultKey(encodedKey);
  const nonce = blob.subarray(0, 12);
  const ciphertext = blob.subarray(12);
  const plaintext = await crypto.subtle.decrypt(
    { name: 'AES-GCM', iv: nonce },
    key,
    ciphertext,
  );
  return new TextDecoder().decode(plaintext);
}
