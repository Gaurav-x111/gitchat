// Phase 4: POST /bots/threads/:id/command against mocked GitHub fetch.
import { test, describe, beforeEach, afterEach } from 'node:test';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';

import app, { encryptToken, decryptToken, resetRateLimits } from './.bundle/app.mjs';
import {
  createTestDb, createFakeUserHub, makeEnv, seedUser, seedInstallation,
  seedLink, fakeCtx,
} from './helpers.mjs';

const VAULT_KEY = Buffer.alloc(32, 7).toString('base64');
const originalFetch = globalThis.fetch;
let calls = [];
let dispatchQueues = new Map();
let permissions = { push: true, triage: true, maintain: false, admin: false };

function jsonResponse(status, body) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { 'Content-Type': 'application/json' },
  });
}

beforeEach(() => {
  resetRateLimits();
  calls = [];
  dispatchQueues = new Map();
  permissions = { push: true, triage: true, maintain: false, admin: false };
  globalThis.fetch = async (url, init = {}) => {
    const entry = {
      url: String(url),
      method: init.method ?? 'GET',
      headers: init.headers ?? {},
      body: init.body ? JSON.parse(init.body) : null,
    };
    calls.push(entry);
    if (entry.url.includes('github.com/login/oauth/access_token')) {
      return jsonResponse(200, {
        access_token: 'new-token',
        refresh_token: 'refresh-def',
        expires_in: 3600,
      });
    }
    if (entry.url.includes('api.github.com/repos/alice/repo') && entry.method === 'GET') {
      return jsonResponse(200, { permissions });
    }
    for (const [needle, queue] of dispatchQueues) {
      if (entry.url.includes(needle)) {
        const next = queue.length > 1 ? queue.shift() : queue[0];
        return jsonResponse(next[0], next[1] ?? {});
      }
    }
    return jsonResponse(200, {});
  };
});

afterEach(() => { globalThis.fetch = originalFetch; });

function queueDispatch(needle, ...responses) {
  dispatchQueues.set(needle, responses);
}

function insertThread(db, { id, botLogin, repoId = 123, repoFullName = 'alice/repo', userId = 'u-alice' }) {
  db.prepare(
    `INSERT INTO bot_threads (id, user_id, repo_id, repo_full_name, bot_login, created_at)
     VALUES (?, ?, ?, ?, ?, ?)`,
  ).bind(id, userId, repoId, repoFullName, botLogin, Date.now()).run();
}

async function setup({ tokenMode = 'legacy' } = {}) {
  const db = createTestDb();
  const hub = createFakeUserHub();
  seedUser(db, { id: 'u-alice', githubId: 1001, username: 'alice' });
  seedUser(db, { id: 'u-bob', githubId: 1002, username: 'bob' });
  seedInstallation(db, 4242);
  seedLink(db, { userId: 'u-alice' });
  insertThread(db, { id: 'thread-dep', botLogin: 'dependabot[bot]' });
  insertThread(db, { id: 'thread-copilot', botLogin: 'copilot-swe-agent[bot]' });
  insertThread(db, { id: 'thread-actions', botLogin: 'github-actions[bot]' });
  insertThread(db, { id: 'thread-unlinked', botLogin: 'dependabot[bot]', repoId: 999, repoFullName: 'alice/other' });

  // legacy OAuth token on users row (fallback path); prod DB gained this
  // column via runtime ALTER, mirror it here.
  try { db.db.exec('ALTER TABLE users ADD COLUMN github_access_token TEXT'); } catch {}
  db.prepare('UPDATE users SET github_access_token = ? WHERE id = ?')
    .bind('gh-token', 'u-alice').run();

  if (tokenMode === 'vault' || tokenMode === 'expired') {
    const expired = tokenMode === 'expired';
    db.prepare(
      `INSERT INTO bot_tokens (id, user_id, token_key, encrypted_token, refresh_token_encrypted, expires_at, created_at)
       VALUES (?, 'u-alice', 'github_user', ?, ?, ?, ?)`,
    ).bind(
      randomUUID(),
      await encryptToken(VAULT_KEY, expired ? 'old-token' : 'vault-token'),
      expired ? await encryptToken(VAULT_KEY, 'refresh-abc') : null,
      expired ? Date.now() - 1000 : Date.now() + 3600_000,
      Date.now(),
    ).run();
  }

  const env = makeEnv(db, hub, {
    BOT_TOKEN_ENC_KEY: VAULT_KEY,
    GITHUB_APP_ID: '12345',
    GITHUB_APP_PRIVATE_KEY: 'pk-test',
  });
  return { db, hub, env };
}

async function postCommand(env, threadId, body, user = 'alice') {
  const { ctx, waits } = fakeCtx();
  const res = await app.request(`/bots/threads/${threadId}/command`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', 'X-User-Id': user },
    body: JSON.stringify(body),
  }, env, ctx);
  await Promise.allSettled(waits);
  return res;
}

const dispatchCalls = () => calls.filter((c) => !c.url.includes('/repos/alice/repo') || c.method !== 'GET');

describe('POST /bots/threads/:id/command', () => {
  test('dependabot rebase comment + native merge + native close', async () => {
    const { db, hub, env } = await setup();
    queueDispatch('/issues/7/comments', [201, { id: 1 }]);
    queueDispatch('/pulls/7/merge', [200, { merged: true }]);
    queueDispatch('/pulls/7', [200, { number: 7, state: 'closed' }]);

    const rebase = await postCommand(env, 'thread-dep', { command: 'rebase', target_number: 7 });
    assert.equal(rebase.status, 200);
    const rebaseJson = await rebase.json();
    assert.equal(rebaseJson.ok, true);
    assert.match(rebaseJson.message, /@dependabot rebase/);
    const commentCall = calls.find((c) => c.url.includes('/issues/7/comments'));
    assert.equal(commentCall.method, 'POST');
    assert.deepEqual(commentCall.body, { body: '@dependabot rebase' });
    assert.equal(commentCall.headers.Authorization, 'Bearer gh-token');

    const merge = await postCommand(env, 'thread-dep', { command: 'merge', target_number: 7 });
    assert.equal((await merge.json()).ok, true);
    const mergeCall = calls.find((c) => c.url.includes('/pulls/7/merge'));
    assert.equal(mergeCall.method, 'PUT');
    assert.deepEqual(mergeCall.body, { merge_method: 'merge' });

    const close = await postCommand(env, 'thread-dep', { command: 'close', target_number: 7 });
    assert.equal((await close.json()).ok, true);
    const closeCall = calls.find((c) => c.url.includes('/pulls/7') && c.method === 'PATCH');
    assert.deepEqual(closeCall.body, { state: 'closed' });

    const cards = db.dump("SELECT kind, title, state FROM bot_messages WHERE kind = 'status'");
    assert.equal(cards.length, 3);
    assert.ok(cards.every((c) => c.state === 'success'));
    assert.ok(hub.calls.length >= 3);
    assert.equal(hub.calls[0].body.message.kind, 'status');
  });

  test('copilot assign_copilot + ask_copilot comment', async () => {
    const { env } = await setup();
    queueDispatch('/assignees', [201, {}]);
    queueDispatch('/issues/10/comments', [201, { id: 2 }]);

    const assign = await postCommand(env, 'thread-copilot', { command: 'assign_copilot', target_number: 10 });
    assert.equal((await assign.json()).ok, true);
    const assignCall = calls.find((c) => c.url.includes('/assignees'));
    assert.deepEqual(assignCall.body, { assignees: ['copilot-swe-agent[bot]'] });

    const ask = await postCommand(env, 'thread-copilot', {
      command: 'ask_copilot', target_number: 10,
      args: { instruction: 'Fix the flaky login test' },
    });
    assert.equal((await ask.json()).ok, true);
    const askCall = calls.find((c) => c.url.includes('/issues/10/comments'));
    assert.deepEqual(askCall.body, { body: '@copilot Fix the flaky login test' });

    const empty = await postCommand(env, 'thread-copilot', {
      command: 'ask_copilot', target_number: 10, args: { instruction: '  ' },
    });
    assert.equal(empty.status, 400);
  });

  test('actions rerun_failed_jobs + approve + request_changes validation', async () => {
    const { env } = await setup();
    queueDispatch('/rerun-failed-jobs', [201, {}]);
    queueDispatch('/pulls/7/reviews', [200, { id: 9 }]);

    const rerun = await postCommand(env, 'thread-actions', { command: 'rerun_failed_jobs', run_id: 555 });
    assert.equal((await rerun.json()).ok, true);
    assert.ok(calls.some((c) => c.url.includes('/actions/runs/555/rerun-failed-jobs') && c.method === 'POST'));

    const approve = await postCommand(env, 'thread-actions', { command: 'approve', target_number: 7 });
    assert.equal((await approve.json()).ok, true);
    const approveCall = calls.find((c) => c.url.includes('/pulls/7/reviews'));
    assert.equal(approveCall.body.event, 'APPROVE');

    const before = calls.length;
    const blank = await postCommand(env, 'thread-actions', {
      command: 'request_changes', target_number: 7, args: { body: ' ' },
    });
    assert.equal(blank.status, 400);
    assert.equal(calls.length, before, 'no GitHub call for blank request_changes');
  });

  test('permission rejection: 403 when user lacks push/triage', async () => {
    const { db, env } = await setup();
    permissions = { pull: true, push: false, triage: false, maintain: false, admin: false };
    const res = await postCommand(env, 'thread-dep', { command: 'merge', target_number: 7 });
    assert.equal(res.status, 403);
    const json = await res.json();
    assert.equal(json.ok, false);
    assert.equal(json.code, 'forbidden');
    assert.equal(dispatchCalls().length, 0);
    const cards = db.dump("SELECT state FROM bot_messages WHERE kind = 'status'");
    assert.equal(cards.length, 1);
    assert.equal(cards[0].state, 'error');
  });

  test('ownership: other user gets 404; unlinked repo gets 403', async () => {
    const { env } = await setup();
    const bob = await postCommand(env, 'thread-dep', { command: 'rebase', target_number: 7 }, 'bob');
    assert.equal(bob.status, 404);
    const unlinked = await postCommand(env, 'thread-unlinked', { command: 'rebase', target_number: 7 });
    assert.equal(unlinked.status, 403);
    assert.equal((await unlinked.json()).code, 'not_linked');
    assert.equal(calls.length, 0);
  });

  test('error mapping: 422 merge conflict, 429 rate limit, 404 missing', async () => {
    const { env } = await setup();
    queueDispatch('/pulls/7/merge', [422, { message: 'Base branch was modified' }]);
    const conflict = await postCommand(env, 'thread-dep', { command: 'merge', target_number: 7 });
    assert.equal(conflict.status, 422);
    assert.equal((await conflict.json()).code, 'unprocessable');

    queueDispatch('/issues/7/comments', [429, { message: 'rate limit' }]);
    const limited = await postCommand(env, 'thread-dep', { command: 'rebase', target_number: 7 });
    assert.equal(limited.status, 429);
    assert.equal((await limited.json()).code, 'rate_limited');

    queueDispatch('/pulls/99/merge', [404, { message: 'Not Found' }]);
    const missing = await postCommand(env, 'thread-dep', { command: 'merge', target_number: 99 });
    assert.equal(missing.status, 404);
    assert.equal((await missing.json()).code, 'not_found');
  });

  test('503 transient responses retried with backoff then succeed', async () => {
    const { env } = await setup();
    queueDispatch('/issues/7/comments', [503, {}], [503, {}], [201, { id: 3 }]);
    const res = await postCommand(env, 'thread-dep', { command: 'rebase', target_number: 7 });
    assert.equal(res.status, 200);
    assert.equal((await res.json()).ok, true);
    assert.equal(calls.filter((c) => c.url.includes('/issues/7/comments')).length, 3);
  });

  test('expired vault token refreshed, re-encrypted, new token used', async () => {
    const { db, env } = await setup({ tokenMode: 'expired' });
    queueDispatch('/issues/7/comments', [201, { id: 4 }]);
    const res = await postCommand(env, 'thread-dep', { command: 'rebase', target_number: 7 });
    assert.equal(res.status, 200);

    const authHeaders = calls.map((c) => c.headers.Authorization).filter(Boolean);
    assert.ok(authHeaders.length > 0);
    assert.ok(authHeaders.every((h) => h === 'Bearer new-token'), authHeaders.join(','));

    const row = db.dump('SELECT encrypted_token, refresh_token_encrypted, expires_at FROM bot_tokens')[0];
    assert.equal(await decryptToken(VAULT_KEY, row.encrypted_token), 'new-token');
    assert.equal(await decryptToken(VAULT_KEY, row.refresh_token_encrypted), 'refresh-def');
    assert.ok(row.expires_at > Date.now());
  });

  test('unknown command -> 400 without GitHub calls', async () => {
    const { env } = await setup();
    const res = await postCommand(env, 'thread-dep', { command: 'explode', target_number: 7 });
    assert.equal(res.status, 400);
    assert.equal((await res.json()).code, 'unknown_command');
    assert.equal(calls.length, 0);
  });
});
