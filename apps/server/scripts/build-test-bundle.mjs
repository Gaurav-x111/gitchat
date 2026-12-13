// Bundles test/entry.ts (Worker app + bot helpers) to a plain ESM file the
// node:test suite can import. Uses the esbuild already vendored by wrangler.
import { build } from 'esbuild';
import { mkdirSync } from 'node:fs';
import { dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = dirname(dirname(fileURLToPath(import.meta.url)));
const outfile = `${root}/test/.bundle/app.mjs`;
mkdirSync(dirname(outfile), { recursive: true });

await build({
  entryPoints: [`${root}/test/entry.ts`],
  bundle: true,
  platform: 'node',
  format: 'esm',
  outfile,
  logLevel: 'warning',
});
console.log(`built ${outfile}`);
