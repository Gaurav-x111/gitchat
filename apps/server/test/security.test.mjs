// Phase 5: per-user rate limits, token revocation, SSRF/XSS sanitization.
import { test, describe, beforeEach, afterEach } from 'node:test';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';

import app, {
  encryptToken, sanitizeMarkdown, safeHttpUrl, isPrivateHostname, resetRateLimits,
} from './.bundle/app.mjs';
import {
  createTestDb, createFakeUserHub, makeEnv, seedUser, seedInstallation,
  seedLink, fakeCtx, webhookInit, WEBHOOK_SECRET,
} from './helpers.mjs';

const VAULT_KEY = Buffer.alloc(32, 7).toString('base64');
const originalFetch = globalThis.fetch;

beforeEach(() => {
  resetRateLimits();
  globalThis.fetch = async (url, init = {}) => {
    const u = String(url);
    if (u.includes('api.github.com/repos/alice/repo') && (init.method ?? 'GET') === 'GET') {
      return new Response(JSON.stringify({ permissions: { push: true, triage: true } }), { status: 200 });
    }
    return new Response(JSON.stringify({}), { status: 200 });
  };
});
afterEach(() => { globalThis.fetch = originalFetch; });

async function setupWithVaultToken() {
  const db = createTestDb();
  const hub = createFakeUserHub();
  seedUser(db, { id: 'u-alice', githubId: 1001, username: 'alice' });
  seedInstallation(db, 4242);
  seedLink(db, { userId: 'u-alice' });
  db.prepare(
    `INSERT INTO bot_threads (id, user_id, repo_id, repo_full_name, bot_login, created_at)
     VALUES ('thread-1', 'u-alice', 123, 'alice/repo', 'dependabot[bot]', ?)`,
  ).bind(Date.now()).run();
  db.prepare(
    `INSERT INTO bot_tokens (id, user_id, token_key, encrypted_token, created_at)
     VALUES (?, 'u-alice', 'github_user', ?, ?)`,
  ).bind(randomUUID(), await encryptToken(VAULT_KEY, 'vault-token'), Date.now()).run();
  const env = makeEnv(db, hub, { BOT_TOKEN_ENC_KEY: VAULT_KEY });
  return { db, hub, env };
}

describe('rate limiting', () => {
  test('exceeding 30 commands/min -> 429 + Retry-After + structured body', async () => {
    const { env } = await setupWithVaultToken();
    let last;
    for (let i = 0; i < 31; i++) {
      const { ctx, waits } = fakeCtx();
      last = await app.request('/bots/threads/thread-1/command', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', 'X-User-Id': 'alice' },
        body: JSON.stringify({ command: 'rebase', target_number: 7 }),
      }, env, ctx);
      await Promise.allSettled(waits);
      if (i < 30) assert.equal(last.status, 200, `command #${i + 1}`);
    }
    assert.equal(last.status, 429);
    assert.ok(Number(last.headers.get('Retry-After')) >= 1);
    const body = await last.json();
    assert.equal(body.ok, false);
    assert.equal(body.code, 'rate_limited');
  });
});

describe('token revocation', () => {
  test('POST /bots/tokens/revoke deletes bot_tokens rows, leaks no secret', async () => {
    const { db, env } = await setupWithVaultToken();
    assert.equal(db.dump('SELECT COUNT(*) AS n FROM bot_tokens')[0].n, 1);

    const { ctx } = fakeCtx();
    const res = await app.request('/bots/tokens/revoke', {
      method: 'POST',
      headers: { 'X-User-Id': 'alice' },
    }, env, ctx);
    assert.equal(res.status, 200);
    const body = await res.json();
    assert.equal(body.ok, true);
    assert.ok(body.revoked >= 1);
    assert.equal(db.dump('SELECT COUNT(*) AS n FROM bot_tokens')[0].n, 0);
    assert.ok(!JSON.stringify(body).includes('vault-token'));
  });
});

describe('SSRF / XSS hardening', () => {
  test('isPrivateHostname blocks loopback, RFC1918, link-local, CGNAT, ::1', () => {
    for (const h of [
      'localhost', '127.0.0.1', '127.5.0.9', '10.1.2.3', '172.16.0.5',
      '172.31.255.255', '192.168.1.1', '169.254.169.254', '0.0.0.0',
      '::1', '[::1]', '100.64.0.1', 'fe80::1', 'fd00::1',
    ]) {
      assert.equal(isPrivateHostname(h), true, h);
    }
    for (const h of ['github.com', 'api.github.com', '8.8.8.8', '172.32.0.1', 'example.com']) {
      assert.equal(isPrivateHostname(h), false, h);
    }
  });

  test('safeHttpUrl https-public only', () => {
    assert.equal(safeHttpUrl('https://github.com/a/b'), 'https://github.com/a/b');
    assert.equal(safeHttpUrl('http://github.com/a/b'), null);
    assert.equal(safeHttpUrl('http://169.254.169.254/latest/meta-data'), null);
    assert.equal(safeHttpUrl('https://169.254.169.254/latest/meta-data'), null);
    assert.equal(safeHttpUrl('https://127.0.0.1/admin'), null);
    assert.equal(safeHttpUrl('javascript:alert(1)'), null);
    assert.equal(safeHttpUrl('file:///etc/passwd'), null);
  });

  test('sanitizeMarkdown strips SSRF links, scripts, control chars', () => {
    const dirty = [
      '[metadata](http://169.254.169.254/latest/meta-data)',
      '[local](https://192.168.1.1/admin)',
      '[evil](javascript:alert(1))',
      '<script>alert(1)</script>safe text',
      'bell\u0007 null\u0000 tab\u0009kept',
      '[ok](https://github.com/alice/repo/pull/7)',
    ].join('\n');
    const clean = sanitizeMarkdown(dirty);
    assert.ok(!clean.includes('169.254'), clean);
    assert.ok(!clean.includes('192.168'), clean);
    assert.ok(!clean.includes('javascript:'), clean);
    assert.ok(!clean.includes('<script'), clean);
    assert.ok(!clean.includes('\u0007') && !clean.includes('\u0000'), JSON.stringify(clean));
    assert.ok(clean.includes('safe text'), clean);
    assert.ok(clean.includes('[ok](https://github.com/alice/repo/pull/7)'), clean);
  });

  test('webhook with malicious html_url/body: url nulled, body sanitized + wrapped', async () => {
    const { db, env } = await setupWithVaultToken();
    const payload = {
      action: 'opened',
      pull_request: {
        number: 7,
        title: 'Evil\u0001 title',
        state: 'open',
        html_url: 'http://169.254.169.254/latest/meta-data',
        body: '<script>alert(1)</script>innocent\u0002 text [x](javascript:alert(1))',
        additions: 1, deletions: 1, changed_files: 1,
        head: { sha: 'abc' },
        user: { login: 'dependabot[bot]', type: 'Bot' },
      },
      repository: { id: 123, full_name: 'alice/repo' },
      sender: { login: 'dependabot[bot]', type: 'Bot' },
      installation: { id: 4242 },
    };
    const { ctx, waits } = fakeCtx();
    const res = await app.request('/webhooks/github', {
      method: 'POST',
      ...webhookInit(WEBHOOK_SECRET, payload, { event: 'pull_request', delivery: randomUUID() }),
    }, env, ctx);
    await Promise.allSettled(waits);
    assert.equal(res.status, 200);

    const row = db.dump('SELECT url, title, body_md FROM bot_messages')[0];
    assert.equal(row.url, null);
    assert.ok(!row.title.includes('\u0001'), JSON.stringify(row.title));
    assert.ok(!row.body_md.includes('<script'), row.body_md);
    assert.ok(!row.body_md.includes('\u0002'), JSON.stringify(row.body_md));
    assert.ok(!row.body_md.toLowerCase().includes('javascript:'), row.body_md);
    assert.ok(row.body_md.includes('innocent'), row.body_md);
    assert.ok(row.body_md.includes('<!-- untrusted-github-content -->'), row.body_md);
  });
});
