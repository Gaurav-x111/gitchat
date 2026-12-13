// Phase 2 tests: HMAC, size cap, dedup, normalizer fixtures, sanitizer,
// routing/AuthZ, AES-GCM round-trip. Runs the real Hono app against a
// node:sqlite-backed fake D1 (real SQL semantics) + fake UserHub DO.
import { test, describe } from 'node:test';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';

import app, {
  verifyGitHubSignature, encryptToken, decryptToken,
  normalizeEvent, sanitizeMarkdown, safeGitHubUrl,
} from './.bundle/app.mjs';

import {
  createTestDb, createFakeUserHub, makeEnv, seedUser, seedInstallation,
  seedLink, signWebhook, webhookInit, fakeCtx, craftJwt,
  WEBHOOK_SECRET, JWT_SECRET,
  dependabotPrPayload, copilotPrPayload, copilotCommentPayload,
  workflowRunPayload, checkRunPayload, dependabotAlertPayload, renovatePrPayload,
} from './helpers.mjs';

const VAULT_KEY = Buffer.alloc(32, 7).toString('base64');

async function postWebhook(payload, { event, delivery = randomUUID(), env, signature, secret = WEBHOOK_SECRET } = {}) {
  const { ctx, waits } = fakeCtx();
  const init = webhookInit(secret, payload, { event, delivery, signature });
  const res = await app.request('/webhooks/github', { method: 'POST', ...init }, env, ctx);
  await Promise.allSettled(waits);
  return res;
}

function freshEnvWithLinkedAlice() {
  const db = createTestDb();
  const hub = createFakeUserHub();
  seedUser(db, { id: 'u-alice', githubId: 1001, username: 'alice' });
  seedUser(db, { id: 'u-bob', githubId: 1002, username: 'bob' });
  seedInstallation(db, 4242);
  seedLink(db, { userId: 'u-alice' });
  const env = makeEnv(db, hub);
  return { db, hub, env };
}

// ── 1. HMAC + AES-GCM (unit) ─────────────────────────────────────────
describe('crypto helpers', () => {
  test('valid signature verifies; tampered/missing/malformed rejected', async () => {
    const body = '{"zen":"Keep it logically awesome."}';
    const good = signWebhook('s3cret', body);
    assert.equal(await verifyGitHubSignature(new TextEncoder().encode(body), good, 's3cret'), true);
    assert.equal(await verifyGitHubSignature(new TextEncoder().encode(body + ' '), good, 's3cret'), false);
    assert.equal(await verifyGitHubSignature(new TextEncoder().encode(body), null, 's3cret'), false);
    assert.equal(await verifyGitHubSignature(new TextEncoder().encode(body), 'sha256=zz', 's3cret'), false);
    assert.equal(await verifyGitHubSignature(new TextEncoder().encode(body), good, 'wrong'), false);
  });

  test('AES-256-GCM round-trip (nonce||ct||tag), tamper and wrong key throw', async () => {
    const blob = await encryptToken(VAULT_KEY, 'ghu_example_token_value_1234567890');
    assert.ok(blob.length > 12 + 16);
    assert.equal(await decryptToken(VAULT_KEY, blob), 'ghu_example_token_value_1234567890');
    const tampered = Uint8Array.from(blob); tampered[tampered.length - 1] ^= 0xff;
    await assert.rejects(() => decryptToken(VAULT_KEY, tampered));
    await assert.rejects(() => decryptToken(Buffer.alloc(32, 9).toString('base64'), blob));
  });
});

// ── 5. Sanitizer ─────────────────────────────────────────────────────
describe('sanitizeMarkdown', () => {
  test('strips script/onclick/javascript: but preserves safe content', () => {
    const dirty = [
      'Hello <script>alert(1)</script> world',
      '<img src="https://github.com/x.png" onerror="alert(1)">',
      '[click](javascript:alert(1)) and [safe](https://github.com/alice/repo/pull/7)',
      '<style>body{display:none}</style>visible',
      '![badge](data:image/svg+xml;base64,AAAA)',
    ].join('\n');
    const clean = sanitizeMarkdown(dirty);
    assert.ok(!clean.includes('<script'), clean);
    assert.ok(!clean.includes('alert(1)'), clean);
    assert.ok(!clean.includes('onerror'), clean);
    assert.ok(!clean.includes('javascript:'), clean);
    assert.ok(!clean.includes('data:image'), clean);
    assert.ok(clean.includes('Hello'), clean);
    assert.ok(clean.includes('visible'), clean);
    assert.ok(clean.includes('[safe](https://github.com/alice/repo/pull/7)'), clean);
    assert.ok(clean.includes('[click](#)'), clean);
  });

  test('safeGitHubUrl only allows https://github.com', () => {
    assert.equal(safeGitHubUrl('https://github.com/a/b/pull/1'), 'https://github.com/a/b/pull/1');
    assert.equal(safeGitHubUrl('http://github.com/a/b'), null);
    assert.equal(safeGitHubUrl('https://evil.example/a/b'), null);
    assert.equal(safeGitHubUrl('https://github.com.evil.example/a'), null);
  });
});

// ── 4. Normalizer fixtures ───────────────────────────────────────────
describe('normalizeEvent fixtures', () => {
  test('dependabot PR opened + updated', () => {
    const opened = normalizeEvent('pull_request', dependabotPrPayload('opened'));
    assert.equal(opened.botLogin, 'dependabot[bot]');
    assert.equal(opened.kind, 'pr_opened');
    assert.equal(opened.number, 7);
    assert.equal(opened.state, 'open');
    assert.equal(opened.url, 'https://github.com/alice/repo/pull/7');
    assert.equal(opened.meta.additions, 2);
    const ids = opened.actions.map((a) => a.id);
    assert.ok(ids.includes('rebase') && ids.includes('merge') && ids.includes('squash_merge') && ids.includes('close') && ids.includes('ignore_dependency'));
    assert.ok(!ids.some((i) => i.includes('dependabot_comment')), 'no deprecated @dependabot merge comments');
    assert.equal(opened.actions.find((a) => a.id === 'merge').destructive, true);

    const updated = normalizeEvent('pull_request', dependabotPrPayload('synchronized'));
    assert.equal(updated.kind, 'pr_updated');
  });

  test('copilot PR + issue_comment', () => {
    const pr = normalizeEvent('pull_request', copilotPrPayload());
    assert.equal(pr.botLogin, 'copilot-swe-agent[bot]');
    assert.equal(pr.kind, 'pr_opened');
    assert.ok(pr.actions.some((a) => a.id === 'ask_copilot'));

    const comment = normalizeEvent('issue_comment', copilotCommentPayload());
    assert.equal(comment.botLogin, 'copilot-swe-agent[bot]');
    assert.equal(comment.kind, 'comment');
    assert.equal(comment.number, 11);
    assert.equal(comment.meta.target_type, 'pull_request');
  });

  test('github-actions check_run/workflow_run failed + passed', () => {
    const failed = normalizeEvent('workflow_run', workflowRunPayload('failure'));
    assert.equal(failed.botLogin, 'github-actions[bot]');
    assert.equal(failed.kind, 'check_failed');
    assert.equal(failed.meta.run_id, 555);
    assert.deepEqual(failed.meta.failing_jobs, ['CI']);
    assert.ok(failed.actions.some((a) => a.id === 'rerun_failed_jobs'));

    const passed = normalizeEvent('workflow_run', workflowRunPayload('success'));
    assert.equal(passed.kind, 'check_passed');
    assert.equal(passed.actions.length, 0);

    const check = normalizeEvent('check_run', checkRunPayload('failure'));
    assert.equal(check.kind, 'check_failed');
    assert.deepEqual(check.meta.failing_jobs, ['build (node 20)']);
  });

  test('dependabot_alert critical', () => {
    const alert = normalizeEvent('dependabot_alert', dependabotAlertPayload('critical'));
    assert.equal(alert.botLogin, 'dependabot[bot]');
    assert.equal(alert.kind, 'alert');
    assert.equal(alert.meta.severity, 'critical');
    assert.equal(alert.meta.package, 'lodash');
    assert.equal(alert.meta.ecosystem, 'npm');
    assert.ok(alert.title.includes('lodash'));
  });

  test('renovate PR', () => {
    const pr = normalizeEvent('pull_request', renovatePrPayload());
    assert.equal(pr.botLogin, 'renovate[bot]');
    assert.equal(pr.kind, 'pr_opened');
    assert.equal(pr.number, 21);
  });

  test('human sender is ignored (null)', () => {
    const payload = dependabotPrPayload();
    payload.sender = { login: 'alice', type: 'User' };
    payload.pull_request.user = { login: 'alice', type: 'User' };
    assert.equal(normalizeEvent('pull_request', payload), null);
  });
});

// ── 1-3,6. Webhook HTTP behavior ─────────────────────────────────────
describe('POST /webhooks/github', () => {
  test('missing/bad signature -> 401; valid -> 200 delivered + UserHub push', async () => {
    const { db, hub, env } = freshEnvWithLinkedAlice();
    const payload = dependabotPrPayload();

    const missing = await postWebhook(payload, { event: 'pull_request', env, signature: '' });
    assert.equal(missing.status, 401);

    const body = JSON.stringify(payload);
    const tampered = await postWebhook(body, {
      event: 'pull_request', env,
      signature: signWebhook(WEBHOOK_SECRET, body + 'x'),
    });
    assert.equal(tampered.status, 401);

    const res = await postWebhook(payload, { event: 'pull_request', env });
    assert.equal(res.status, 200);
    const json = await res.json();
    assert.equal(json.ok, true);
    assert.equal(json.delivered, 1);

    const messages = db.dump('SELECT kind, title FROM bot_messages');
    assert.equal(messages.length, 1);
    assert.equal(messages[0].kind, 'pr_opened');

    assert.equal(hub.calls.length, 1);
    assert.equal(hub.calls[0].user, 'u-alice');
    assert.equal(hub.calls[0].body.type, 'bot_message');
    assert.equal(hub.calls[0].body.message.kind, 'pr_opened');
    assert.equal(hub.calls[0].body.message.bot_login, 'dependabot[bot]');
  });

  test('oversized payload (>1MiB) with valid signature -> 413', async () => {
    const { env } = freshEnvWithLinkedAlice();
    const big = dependabotPrPayload();
    big.pull_request.body = 'x'.repeat(1_100_000);
    const res = await postWebhook(big, { event: 'pull_request', env });
    assert.equal(res.status, 413);
  });

  test('unknown event -> 200 gracefully, no crash/no message', async () => {
    const { db, env } = freshEnvWithLinkedAlice();
    const res = await postWebhook({ zen: 'hi' }, { event: 'ping', env });
    assert.equal(res.status, 200);
    const json = await res.json();
    assert.equal(json.ok, true);
    assert.equal(json.ignored, true);
    assert.equal(db.dump('SELECT * FROM bot_messages').length, 0);
  });

  test('replayed X-GitHub-Delivery -> 200 deduplicated, single message', async () => {
    const { db, env } = freshEnvWithLinkedAlice();
    const delivery = randomUUID();
    const first = await postWebhook(dependabotPrPayload(), { event: 'pull_request', env, delivery });
    assert.equal(first.status, 200);
    const second = await postWebhook(dependabotPrPayload(), { event: 'pull_request', env, delivery });
    assert.equal(second.status, 200);
    const json = await second.json();
    assert.equal(json.deduplicated, true);
    assert.equal(db.dump('SELECT * FROM bot_messages').length, 1);
  });

  test('routes only to linked users; unlinked repo delivers 0', async () => {
    const { db, env } = freshEnvWithLinkedAlice();
    seedLink(db, { userId: 'u-bob' }); // bob also linked to alice/repo

    const res = await postWebhook(workflowRunPayload('failure'), { event: 'workflow_run', env });
    assert.equal((await res.json()).delivered, 2);
    assert.equal(db.dump('SELECT * FROM bot_threads').length, 2);

    const other = dependabotPrPayload();
    other.repository = { id: 999, full_name: 'alice/other' };
    const res2 = await postWebhook(other, { event: 'pull_request', env });
    assert.equal((await res2.json()).delivered, 0);
    assert.equal(db.dump('SELECT * FROM bot_threads').length, 2);
  });

  test('installation event upserts installations row', async () => {
    const { db, env } = freshEnvWithLinkedAlice();
    const payload = {
      action: 'created',
      installation: { id: 7777, account: { login: 'alice', id: 7, type: 'User' } },
      repositories: [{ id: 123, full_name: 'alice/repo' }],
    };
    const res = await postWebhook(payload, { event: 'installation', env });
    assert.equal(res.status, 200);
    const rows = db.dump('SELECT id, account_login FROM installations WHERE id = 7777');
    assert.equal(rows.length, 1);
    assert.equal(rows[0].account_login, 'alice');
  });
});

// ── 3,6. JWT endpoints + AuthZ ───────────────────────────────────────
describe('bot read/link endpoints', () => {
  async function seedThreadViaWebhook(env) {
    await postWebhook(dependabotPrPayload('opened'), { event: 'pull_request', env });
    await postWebhook(dependabotPrPayload('synchronized'), { event: 'pull_request', env });
  }

  test('GET threads lists own threads with preview; messages cursor-paginate', async () => {
    const { env } = freshEnvWithLinkedAlice();
    await seedThreadViaWebhook(env);
    const headers = { 'X-User-Id': 'alice' };

    const list = await app.request('/bots/threads', { headers }, env, fakeCtx().ctx);
    assert.equal(list.status, 200);
    const { threads } = await list.json();
    assert.equal(threads.length, 1);
    assert.equal(threads[0].bot_login, 'dependabot[bot]');
    assert.equal(threads[0].unread_count, 2);
    assert.equal(threads[0].latest_message.kind, 'pr_updated');

    const page1 = await app.request(`/bots/threads/${threads[0].id}/messages?limit=1`, { headers }, env, fakeCtx().ctx);
    const p1 = await page1.json();
    assert.equal(p1.messages.length, 1);
    assert.ok(p1.next_cursor);

    const page2 = await app.request(`/bots/threads/${threads[0].id}/messages?limit=1&cursor=${p1.next_cursor}`, { headers }, env, fakeCtx().ctx);
    const p2 = await page2.json();
    assert.equal(p2.messages.length, 1);
    assert.notEqual(p2.messages[0].id, p1.messages[0].id);
    assert.equal(p2.next_cursor, null);
  });

  test("user B gets 404 for user A's thread (messages + read)", async () => {
    const { env } = freshEnvWithLinkedAlice();
    await seedThreadViaWebhook(env);
    const aliceList = await (await app.request('/bots/threads', { headers: { 'X-User-Id': 'alice' } }, env, fakeCtx().ctx)).json();
    const threadId = aliceList.threads[0].id;

    const bobMessages = await app.request(`/bots/threads/${threadId}/messages`, { headers: { 'X-User-Id': 'bob' } }, env, fakeCtx().ctx);
    assert.equal(bobMessages.status, 404);
    const bobRead = await app.request(`/bots/threads/${threadId}/read`, { method: 'POST', headers: { 'X-User-Id': 'bob' } }, env, fakeCtx().ctx);
    assert.equal(bobRead.status, 404);
  });

  test('POST read resets unread_count for owner', async () => {
    const { env } = freshEnvWithLinkedAlice();
    await seedThreadViaWebhook(env);
    const headers = { 'X-User-Id': 'alice' };
    const list = await (await app.request('/bots/threads', { headers }, env, fakeCtx().ctx)).json();
    const threadId = list.threads[0].id;
    assert.equal(list.threads[0].unread_count, 2);

    const read = await app.request(`/bots/threads/${threadId}/read`, { method: 'POST', headers }, env, fakeCtx().ctx);
    assert.equal(read.status, 200);
    const after = await (await app.request('/bots/threads', { headers }, env, fakeCtx().ctx)).json();
    assert.equal(after.threads[0].unread_count, 0);
  });

  test('prod JWT mode: no token -> 401; valid HS256 JWT -> 200', async () => {
    const { db, hub } = freshEnvWithLinkedAlice();
    const env = makeEnv(db, hub, { MOCK_MODE: 'false' });
    await seedThreadViaWebhook(env);

    const anon = await app.request('/bots/threads', {}, env, fakeCtx().ctx);
    assert.equal(anon.status, 401);

    const forged = await app.request('/bots/threads', { headers: { Authorization: 'Bearer x.y.z' } }, env, fakeCtx().ctx);
    assert.equal(forged.status, 401);

    const token = craftJwt({ sub: 'alice', github_id: 1001 });
    const ok = await app.request('/bots/threads', { headers: { Authorization: `Bearer ${token}` } }, env, fakeCtx().ctx);
    assert.equal(ok.status, 200);
    assert.equal((await ok.json()).threads.length, 1);
  });

  test('repos/link validates format, links, deletes; scoped to owner', async () => {
    const { env } = freshEnvWithLinkedAlice();
    const headers = { 'Content-Type': 'application/json', 'X-User-Id': 'bob' };

    const bad = await app.request('/bots/repos/link', {
      method: 'POST', headers,
      body: JSON.stringify({ repo_id: 321, repo_full_name: 'not a repo!' }),
    }, env, fakeCtx().ctx);
    assert.equal(bad.status, 400);

    const good = await app.request('/bots/repos/link', {
      method: 'POST', headers,
      body: JSON.stringify({ installation_id: 4242, repo_id: 321, repo_full_name: 'bob/proj' }),
    }, env, fakeCtx().ctx);
    assert.equal(good.status, 201);
    const { link } = await good.json();
    assert.equal(link.repo_full_name, 'bob/proj');

    // Alice cannot delete Bob's link.
    const wrongUser = await app.request(`/bots/repos/${link.id}`, {
      method: 'DELETE', headers: { 'X-User-Id': 'alice' },
    }, env, fakeCtx().ctx);
    assert.equal(wrongUser.status, 404);

    const del = await app.request(`/bots/repos/${link.id}`, { method: 'DELETE', headers }, env, fakeCtx().ctx);
    assert.equal(del.status, 200);
  });

  test('GET /bots/repos lists only own links', async () => {
    const { env } = freshEnvWithLinkedAlice();
    const res = await app.request('/bots/repos', { headers: { 'X-User-Id': 'alice' } }, env, fakeCtx().ctx);
    assert.equal(res.status, 200);
    const { repos } = await res.json();
    assert.equal(repos.length, 1);
    assert.equal(repos[0].repo_full_name, 'alice/repo');
    const bob = await app.request('/bots/repos', { headers: { 'X-User-Id': 'bob' } }, env, fakeCtx().ctx);
    assert.equal((await bob.json()).repos.length, 0);
  });

  test('GET /ws/bots requires upgrade (426) and forwards to UserHub when present', async () => {
    const { env, hub } = freshEnvWithLinkedAlice();
    const headers = { 'X-User-Id': 'alice' };

    const noUpgrade = await app.request('/ws/bots', { headers }, env, fakeCtx().ctx);
    assert.equal(noUpgrade.status, 426);

    const upgraded = await app.request('/ws/bots', { headers: { ...headers, Upgrade: 'websocket' } }, env, fakeCtx().ctx);
    assert.equal(upgraded.status, 200);
    assert.equal(upgraded.headers.get('x-userhub'), 'u-alice');
    assert.equal(hub.calls.length, 1);
  });
});
