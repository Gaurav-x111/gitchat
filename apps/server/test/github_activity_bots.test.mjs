// Regression tests:
// 1. GET /github/activity: WatchEvent -> "<actor> starred a repository"
//    with enriched repo card data + recommended repos.
// 2. Bot threads for repo-only links (installation_id client placeholder 0
//    -> NULL): both users liking the same repo get their own thread
//    (backfill dedup must be per-user, not global).
import { test, describe, beforeEach, afterEach } from 'node:test';
import assert from 'node:assert/strict';

import app, { resetRateLimits } from './.bundle/app.mjs';
import {
  createTestDb, createFakeUserHub, makeEnv, seedUser, fakeCtx,
} from './helpers.mjs';

const originalFetch = globalThis.fetch;

beforeEach(() => {
  resetRateLimits();
  globalThis.fetch = async (url) => {
    const u = String(url);
    if (u.includes('/users/alice/received_events')) {
      return Response.json([
        {
          id: 'e1', type: 'WatchEvent',
          actor: { login: 'bob', avatar_url: 'https://avatars.example/bob.png' },
          repo: { id: 999, name: 'carol/repo-x', url: 'https://api.github.com/repos/carol/repo-x' },
          created_at: '2026-12-01T10:00:00Z',
        },
        {
          id: 'e2', type: 'CreateEvent',
          actor: { login: 'dave', avatar_url: 'https://avatars.example/dave.png' },
          repo: { id: 998, name: 'dave/new-thing', url: 'https://api.github.com/repos/dave/new-thing' },
          created_at: '2026-12-01T09:00:00Z',
        },
      ]);
    }
    if (u.includes('/repos/carol/repo-x')) {
      return Response.json({
        id: 999, name: 'repo-x', full_name: 'carol/repo-x',
        description: 'A shiny thing', language: 'Dart',
        stargazers_count: 1234, forks_count: 42,
        html_url: 'https://github.com/carol/repo-x', default_branch: 'main',
        owner: { login: 'carol', avatar_url: 'https://avatars.example/carol.png' },
      });
    }
    if (u.includes('/repos/dave/new-thing')) {
      return Response.json({
        id: 998, name: 'new-thing', full_name: 'dave/new-thing',
        description: null, language: null, stargazers_count: 3, forks_count: 0,
        html_url: 'https://github.com/dave/new-thing', default_branch: 'main',
        owner: { login: 'dave', avatar_url: 'https://avatars.example/dave.png' },
      });
    }
    if (u.includes('/search/repositories')) {
      return Response.json({
        items: [{
          id: 555, name: 'pop', full_name: 'oss/pop', description: 'Popular',
          language: 'TypeScript', stargazers_count: 9000, forks_count: 100,
          html_url: 'https://github.com/oss/pop', default_branch: 'main',
          owner: { login: 'oss', avatar_url: 'https://avatars.example/oss.png' },
        }],
      });
    }
    return Response.json({});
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

describe('GET /github/activity', () => {
  test('WatchEvent formats as starred with enriched repo + recommended', async () => {
    const { env } = setup();
    const res = await req(env, 'GET', '/github/activity');
    assert.equal(res.status, 200);
    const json = await res.json();
    assert.equal(json.ok, true);
    assert.equal(json.events.length, 2);

    const [watch, create] = json.events;
    assert.equal(watch.type, 'WatchEvent');
    assert.equal(watch.text, 'bob starred a repository');
    assert.equal(watch.actor.login, 'bob');
    assert.equal(watch.repo.full_name, 'carol/repo-x');
    assert.equal(watch.repo.description, 'A shiny thing');
    assert.equal(watch.repo.stargazers_count, 1234);
    assert.equal(watch.repo.language, 'Dart');
    assert.equal(watch.repo.owner.login, 'carol');

    assert.equal(create.text, 'dave created a repository');

    assert.equal(json.recommended.length, 1);
    assert.equal(json.recommended[0].full_name, 'oss/pop');
    assert.deepEqual(json.trending, json.recommended);
  });
});

describe('bot threads for installation_id=0/NULL links', () => {
  test('link with installation_id 0 creates a thread returned in threads+items', async () => {
    const { env } = setup();
    const linkRes = await req(env, 'POST', '/bots/repos/link', {
      body: { repo_id: 123, repo_full_name: 'alice/repo', installation_id: 0 },
    });
    assert.equal(linkRes.status, 201);
    const linkJson = await linkRes.json();
    assert.equal(linkJson.link.installation_id, null);

    const res = await req(env, 'GET', '/bots/threads');
    assert.equal(res.status, 200);
    const json = await res.json();
    assert.equal(json.ok, true);
    assert.equal(json.threads.length, 1);
    assert.equal(json.threads[0].repo_full_name, 'alice/repo');
    assert.deepEqual(json.items, json.threads);
  });

  test('second user linking the same repo also gets a thread (per-user dedup)', async () => {
    const { env } = setup();
    const aliceLink = await req(env, 'POST', '/bots/repos/link', {
      body: { repo_id: 123, repo_full_name: 'alice/repo', installation_id: 0 },
    });
    assert.equal(aliceLink.status, 201);

    const bobLink = await req(env, 'POST', '/bots/repos/link', {
      user: 'bob',
      body: { repo_id: 123, repo_full_name: 'alice/repo', installation_id: 0 },
    });
    assert.equal(bobLink.status, 201);

    const bobThreads = await (await req(env, 'GET', '/bots/threads', { user: 'bob' })).json();
    assert.equal(bobThreads.threads.length, 1);
    assert.equal(bobThreads.threads[0].repo_full_name, 'alice/repo');

    const aliceThreads = await (await req(env, 'GET', '/bots/threads')).json();
    assert.equal(aliceThreads.threads.length, 1);
  });
});
