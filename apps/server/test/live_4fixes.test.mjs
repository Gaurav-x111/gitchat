// Hardware-test regression tests for the 4 fixes:
// 1) Explore DELETE author matching by author_login (legacy author_id =
//    login / case variants) + explicit likes/comments cleanup; POST size guard.
// 2) GET /bots/repos falls back to GET /user/repos when
//    /user/installations returns []; POST /bots/repos/link accepts
//    installation_id omitted/0 and resolves the D1 installation by owner.
import { test, describe, beforeEach, afterEach } from 'node:test';
import assert from 'node:assert/strict';

import app, { resetRateLimits } from './.bundle/app.mjs';
import {
  createTestDb, createFakeUserHub, makeEnv, seedUser, seedInstallation, fakeCtx,
} from './helpers.mjs';

const originalFetch = globalThis.fetch;
let ghCalls = [];
let installationsResponse = { total_count: 0, installations: [] };

beforeEach(() => {
  resetRateLimits();
  ghCalls = [];
  installationsResponse = { total_count: 0, installations: [] };
  globalThis.fetch = async (url, init = {}) => {
    const u = String(url);
    ghCalls.push({ url: u, method: init.method ?? 'GET', headers: init.headers ?? {} });
    if (u.includes('/user/installations')) {
      return new Response(JSON.stringify(installationsResponse), {
        status: 200, headers: { 'Content-Type': 'application/json' },
      });
    }
    if (u.includes('/user/repos')) {
      return new Response(JSON.stringify([
        { id: 777, full_name: 'alice/live-repo' },
        { id: 778, full_name: 'bob/shared-repo' },
      ]), { status: 200, headers: { 'Content-Type': 'application/json' } });
    }
    if (u.includes('github.com/login/oauth/access_token')) {
      return new Response(JSON.stringify({
        access_token: 'app-token-alice',
        refresh_token: 'app-refresh-alice',
        expires_in: 28800,
      }), { status: 200, headers: { 'Content-Type': 'application/json' } });
    }
    if (u.includes('/repos/alice/live-repo')) {
      return new Response(JSON.stringify({ id: 777, full_name: 'alice/live-repo' }), {
        status: 200, headers: { 'Content-Type': 'application/json' },
      });
    }
    return new Response('{}', { status: 200 });
  };
});
afterEach(() => { globalThis.fetch = originalFetch; });

function setup() {
  const db = createTestDb();
  const hub = createFakeUserHub();
  seedUser(db, { id: 'u-alice', githubId: 1001, username: 'alice' });
  seedUser(db, { id: 'u-bob', githubId: 1002, username: 'bob' });
  db.db.exec('ALTER TABLE users ADD COLUMN github_access_token TEXT');
  db.prepare('UPDATE users SET github_access_token = ? WHERE id = ?')
    .bind('gh-token-alice', 'u-alice').run();
  return {
    db, hub,
    env: makeEnv(db, hub, {
      GITHUB_APP_CLIENT_ID: 'Iv23li3gcP41a6XkCV8L',
      GITHUB_APP_CLIENT_SECRET: 'test-app-secret',
      BOT_TOKEN_ENC_KEY: Buffer.alloc(32, 7).toString('base64'),
    }),
  };
}

async function req(env, method, path, { user = 'alice', body } = {}) {
  const { ctx, waits } = fakeCtx();
  const res = await app.request(path, {
    method,
    headers: { 'Content-Type': 'application/json', 'X-User-Id': user },
    ...(body !== undefined ? { body: JSON.stringify(body) } : {}),
  }, env, ctx);
  await Promise.allSettled(waits);
  return res;
}

describe('Explore DELETE author matching', () => {
  test('author_login match deletes when author_id holds the login (legacy format)', async () => {
    const { db, env } = setup();
    const created = await (await req(env, 'POST', '/explore/posts', { body: { body: 'legacy' } })).json();
    const postId = created.post.id;
    // Seed a like+comment so cleanup is observable.
    await req(env, 'POST', `/explore/posts/${postId}/like`, { body: { liked: true } });
    await req(env, 'POST', `/explore/posts/${postId}/comments`, { body: { body: 'hi' } });
    // Legacy format: author_id stored the login, not users.id (FK off to
    // simulate the orphaned legacy row).
    db.db.exec('PRAGMA foreign_keys = OFF');
    db.prepare('UPDATE posts SET author_id = ? WHERE id = ?').bind('ALICE', postId).run();
    db.db.exec('PRAGMA foreign_keys = ON');

    const bobDelete = await req(env, 'DELETE', `/explore/posts/${postId}`, { user: 'bob' });
    assert.equal(bobDelete.status, 403);

    const aliceDelete = await req(env, 'DELETE', `/explore/posts/${postId}`);
    assert.equal(aliceDelete.status, 200);
    const body = await aliceDelete.json();
    assert.equal(body.ok, true);
    assert.equal(body.deleted_id, postId);
    assert.equal(db.dump('SELECT COUNT(*) AS n FROM likes WHERE post_id = ?', postId)[0].n, 0);
    assert.equal(db.dump('SELECT COUNT(*) AS n FROM comments WHERE post_id = ?', postId)[0].n, 0);
    assert.equal(db.dump('SELECT COUNT(*) AS n FROM posts WHERE id = ?', postId)[0].n, 0);
  });

  test('POST rejects oversized data-URI media, accepts compressed-size payload', async () => {
    const { env } = setup();
    const small = `data:image/jpeg;base64,${'A'.repeat(4000)}`;
    const ok = await req(env, 'POST', '/explore/posts', {
      body: { body: 'pic', media_type: 'photo', media_url: small },
    });
    assert.equal(ok.status, 201);

    const huge = `data:image/jpeg;base64,${'A'.repeat(600_000)}`;
    const tooBig = await req(env, 'POST', '/explore/posts', {
      body: { body: 'pic', media_type: 'photo', media_url: huge },
    });
    assert.equal(tooBig.status, 413);
  });
});

describe('GET /bots/repos fallback to /user/repos', () => {
  test('installations [] -> linkable from /user/repos, installation resolved from D1 by owner', async () => {
    const { db, env } = setup();
    seedInstallation(db, 190814041); // account_login = 'alice'
    const res = await req(env, 'GET', '/bots/repos');
    assert.equal(res.status, 200);
    const body = await res.json();
    assert.equal(body.installations, 0);
    assert.equal(body.repos.length, 0);
    assert.equal(body.linkable.length, 2);
    const alice = body.linkable.find((r) => r.repo_full_name === 'alice/live-repo');
    assert.equal(Number(alice.installation_id), 190814041);
    const bob = body.linkable.find((r) => r.repo_full_name === 'bob/shared-repo');
    assert.equal(Number(bob.installation_id), 0);
    assert.ok(ghCalls.some((c) => c.url.includes('/user/repos') && c.url.includes('affiliation=')));
    assert.ok(ghCalls[0].headers.Authorization === 'Bearer gh-token-alice');

    // Link with installation_id omitted -> resolves D1 installation by owner.
    const link = await req(env, 'POST', '/bots/repos/link', {
      body: { repo_id: 777, repo_full_name: 'alice/live-repo' },
    });
    assert.equal(link.status, 201);
    assert.equal(Number((await link.json()).link.installation_id), 190814041);

    // Link with installation_id: 0 and no repo_id -> resolves both via GitHub/D1.
    const link2 = await req(env, 'POST', '/bots/repos/link', {
      body: { installation_id: 0, repo_full_name: 'alice/live-repo' },
    });
    assert.equal(link2.status, 201);
    const link2Body = await link2.json();
    assert.equal(Number(link2Body.link.repo_id), 777);
    assert.equal(Number(link2Body.link.installation_id), 190814041);
  });

  test('GET /bots/auth/url uses whitelisted /auth/github/callback redirect + bot_auth state', async () => {
    const { env } = setup();
    const authed = await req(env, 'GET', '/bots/auth/url');
    assert.equal(authed.status, 200);
    const { url } = await authed.json();
    assert.ok(url.startsWith('https://github.com/login/oauth/authorize'));
    const decoded = decodeURIComponent(url);
    assert.ok(decoded.includes('/auth/github/callback'));
    assert.ok(!decoded.includes('/bots/auth/callback'));
    const state = new URL(url).searchParams.get('state');
    assert.ok(state);
    const payload = JSON.parse(Buffer.from(state.split('.')[0], 'base64url').toString());
    assert.equal(payload.purpose, 'bot_auth');
    assert.equal(payload.sub, 'u-alice');
  });

  test('bot_auth callback via /auth/github/callback vaults token and syncs installations', async () => {
    const { db, env } = setup();
    installationsResponse = {
      total_count: 1,
      installations: [{ id: 190814041, account: { login: 'alice', id: 7 }, suspended_at: null }],
    };
    const { url } = await (await req(env, 'GET', '/bots/auth/url')).json();
    const state = new URL(url).searchParams.get('state');
    const res = await req(env, 'GET', `/auth/github/callback?code=abc123&state=${encodeURIComponent(state)}`);
    assert.equal(res.status, 200);
    assert.match(await res.text(), /GitHub App authorized/);
    const rows = db.dump('SELECT user_id, refresh_token_encrypted FROM bot_tokens WHERE user_id = ?', 'u-alice');
    assert.equal(rows.length, 1);
    assert.ok(rows[0].refresh_token_encrypted);
    const inst = db.dump('SELECT account_login FROM installations WHERE id = 190814041');
    assert.equal(inst[0].account_login, 'alice');
    assert.equal(
      db.dump('SELECT github_access_token AS t FROM users WHERE id = ?', 'u-alice')[0].t,
      'app-token-alice',
    );
    // Legacy loopback state still relays (non-bot state unaffected).
    const legacy = await req(env, 'GET', '/auth/github/callback?code=x&state=1234::0123456789abcdef');
    assert.equal(legacy.status, 302);
  });
});
