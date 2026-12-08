// apps/server/src/ids.ts
// Simple ID generation

/** Generate a short ULID-compatible string for DB rows (without dashes). */
export function makeId(): string {
  return crypto.randomUUID().replace(/-/g, '');
}