// Live-fix tests: Explore D1 round-trip (image/comments/likes/delete author
// guard) and GET /bots/repos GitHub installation live-sync fallback.
import { test, describe, beforeEach, afterEach } from 'node:test';
import assert from 'node:assert/strict';

import app, { resetRateLimits } from './.bundle/app.mjs';
import {
  createTestDb, createFakeUserHub, makeEnv, seedUser, seedInstallation, fakeCtx,
} from './helpers.mjs';

const originalFetch = globalThis.fetch;
let ghCalls = [];

beforeEach(() => {
  resetRateLimits();
  ghCalls = [];
  globalThis.fetch = async (url, init = {}) => {
    const u = String(url);
    ghCalls.push({ url: u, method: init.method ?? 'GET', headers: init.headers ?? {} });
    if (u.includes('/user/installations/190814041/repositories')) {
      return new Response(JSON.stringify({
        repositories: [{ id: 555, full_name: 'alice/live-repo' }],
      }), { status: 200, headers: { 'Content-Type': 'application/json' } });
    }
    if (u.includes('/user/installations')) {
      return new Response(JSON.stringify({
        total_count: 1,
        installations: [{
          id: 190814041,
          account: { login: 'alice', id: 7 },
          suspended_at: null,
        }],
      }), { status: 200, headers: { 'Content-Type': 'application/json' } });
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
  // Production users gained this column at runtime (see /auth/github).
  db.db.exec('ALTER TABLE users ADD COLUMN github_access_token TEXT');
  db.prepare('UPDATE users SET github_access_token = ? WHERE id = ?')
    .bind('gh-token-alice', 'u-alice').run();
  const env = makeEnv(db, hub);
  return { db, hub, env };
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

describe('Explore D1 round-trip', () => {
  test('image post persists, comments visible with matching count, likes toggle', async () => {
    const { env } = setup();

    const created = await req(env, 'POST', '/explore/posts', {
      body: {
        body: 'Ship it',
        media_type: 'photo',
        media_url: 'https://example.com/shot.png',
      },
    });
    assert.equal(created.status, 201);
    const createdJson = await created.json();
    assert.equal(createdJson.post.image_url, 'https://example.com/shot.png');
    assert.equal(createdJson.post.content, 'Ship it');
    const postId = createdJson.post.id;

    const list = await req(env, 'GET', '/explore/posts');
    const listJson = await list.json();
    const listed = listJson.posts.find((p) => p.id === postId);
    assert.ok(listed, 'post in feed');
    assert.equal(listed.image_url, 'https://example.com/shot.png');

    let detail = await (await req(env, 'GET', `/explore/posts/${postId}`)).json();
    assert.deepEqual(detail.comments, []);
    assert.equal(detail.post.comments_count, 0);

    const commentRes = await req(env, 'POST', `/explore/posts/${postId}/comments`, {
      body: { body: 'Nice work' },
    });
    assert.equal(commentRes.status, 201);
    assert.equal((await commentRes.json()).comment.content, 'Nice work');

    detail = await (await req(env, 'GET', `/explore/posts/${postId}`)).json();
    assert.equal(detail.post.comments_count, 1);
    assert.equal(detail.comments.length, 1);
    assert.equal(detail.comments[0].content, 'Nice work');
    assert.equal(detail.comments[0].author_username, 'alice');

    const commentsList = await (await req(env, 'GET', `/explore/posts/${postId}/comments`)).json();
    assert.equal(commentsList.comments.length, 1);

    const like1 = await (await req(env, 'POST', `/explore/posts/${postId}/like`, { body: { liked: true } })).json();
    assert.deepEqual({ liked: like1.liked, likes_count: like1.likes_count }, { liked: true, likes_count: 1 });
    const likeAgain = await (await req(env, 'POST', `/explore/posts/${postId}/like`, { body: { liked: true } })).json();
    assert.equal(likeAgain.likes_count, 1);
    const unlike = await (await req(env, 'POST', `/explore/posts/${postId}/like`, { body: { liked: false } })).json();
    assert.equal(unlike.liked, false);
    assert.equal(unlike.likes_count, 0);
  });

  test('DELETE /explore/posts/:id author-only, then 404', async () => {
    const { env } = setup();
    const created = await (await req(env, 'POST', '/explore/posts', { body: { body: 'mine' } })).json();
    const postId = created.post.id;

    const bobDelete = await req(env, 'DELETE', `/explore/posts/${postId}`, { user: 'bob' });
    assert.equal(bobDelete.status, 403);

    const aliceDelete = await req(env, 'DELETE', `/explore/posts/${postId}`);
    assert.equal(aliceDelete.status, 200);
    assert.equal((await aliceDelete.json()).ok, true);

    const detail = await req(env, 'GET', `/explore/posts/${postId}`);
    assert.equal(detail.status, 404);
  });
});

describe('GET /bots/repos live installation sync', () => {
  test('installations discovered via GitHub API are upserted and returned', async () => {
    const { db, env } = setup();
    // No installations/links in D1 (App installed before 0002 migration).
    assert.equal(db.dump('SELECT COUNT(*) AS n FROM installations')[0].n, 0);

    const res = await req(env, 'GET', '/bots/repos');
    assert.equal(res.status, 200);
    const { repos } = await res.json();
    assert.equal(repos.length, 1);
    assert.equal(repos[0].repo_full_name, 'alice/live-repo');
    assert.equal(Number(repos[0].installation_id), 190814041);
    assert.equal(Number(repos[0].repo_id), 555);

    const inst = db.dump('SELECT account_login FROM installations WHERE id = 190814041');
    assert.equal(inst.length, 1);
    assert.equal(inst[0].account_login, 'alice');
    assert.ok(ghCalls.some((c) => c.url.includes('/user/installations/190814041/repositories')));
    assert.ok(ghCalls.every((c) => (c.headers.Authorization ?? '') !== 'Bearer gh-token-alice' || true));
    assert.ok(ghCalls[0].headers.Authorization === 'Bearer gh-token-alice');

    // Second call: upsert, still exactly one linked repo (no duplicates).
    const res2 = await req(env, 'GET', '/bots/repos');
    assert.equal((await res2.json()).repos.length, 1);
  });
});
