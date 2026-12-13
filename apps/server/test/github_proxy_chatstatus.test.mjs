// Worker GitHub proxy (profile/README/repo detail on the caller's stored
// token), /bots/repos fallback when an installation exposes no repos,
// chat-status sync, and the legacy NULL-id user Explore fix.
import { test, describe, beforeEach, afterEach } from 'node:test';
import assert from 'node:assert/strict';

import app, { resetRateLimits } from './.bundle/app.mjs';
import {
  createTestDb, createFakeUserHub, makeEnv, seedUser, fakeCtx, craftJwt,
} from './helpers.mjs';

const originalFetch = globalThis.fetch;
let ghCalls = [];
let instRepos = [];
let userRepos = [{ id: 555, full_name: 'alice/oauth-repo' }];
let actionsRuns = [];
let openPulls = [];

beforeEach(() => {
  resetRateLimits();
  ghCalls = [];
  instRepos = [];
  userRepos = [{ id: 555, full_name: 'alice/oauth-repo' }];
  actionsRuns = [];
  openPulls = [];
  globalThis.fetch = async (url, init = {}) => {
    const u = String(url);
    ghCalls.push({ url: u, headers: init.headers ?? {} });
    if (u.includes('/actions/runs')) {
      return new Response(JSON.stringify({ workflow_runs: actionsRuns }),
        { status: 200, headers: { 'Content-Type': 'application/json' } });
    }
    if (u.includes('/pulls')) {
      return new Response(JSON.stringify(openPulls),
        { status: 200, headers: { 'Content-Type': 'application/json' } });
    }
    if (u.includes('/contents')) {
      return new Response(JSON.stringify({
        items: [{ name: 'lib', path: 'lib', type: 'dir', size: 0, sha: 'abc' }],
      }), { status: 200, headers: { 'Content-Type': 'application/json' } });
    }
    if (u.includes('/repos/scientiac/scientiac/readme')) {
      return new Response('# Hello from scientiac\n', { status: 200 });
    }
    if (u.includes('/repos/sudipnext/glasstoys/readme')) {
      return new Response('# glasstoys\n', { status: 200 });
    }
    if (u.includes('/repos/sudipnext/glasstoys')) {
      return new Response(JSON.stringify({
        id: 42, name: 'glasstoys', full_name: 'sudipnext/glasstoys',
        owner: { login: 'sudipnext' }, private: false,
        description: 'Glass toys', language: 'Dart',
        stargazers_count: 7, forks_count: 1,
        html_url: 'https://github.com/sudipnext/glasstoys', default_branch: 'main',
      }), { status: 200, headers: { 'Content-Type': 'application/json' } });
    }
    if (u.includes('/users/scientiac')) {
      return new Response(JSON.stringify({
        login: 'scientiac', name: 'Scientia', bio: 'cs', avatar_url: 'https://avatars/x',
        html_url: 'https://github.com/scientiac', followers: 10, following: 3,
        public_repos: 5, public_gists: 1, created_at: '2020-01-01T00:00:00Z',
      }), { status: 200, headers: { 'Content-Type': 'application/json' } });
    }
    if (u.includes('/user/installations/190814041/repositories')) {
      return new Response(JSON.stringify({ repositories: instRepos }),
        { status: 200, headers: { 'Content-Type': 'application/json' } });
    }
    if (u.includes('/user/installations')) {
      return new Response(JSON.stringify({
        installations: [{ id: 190814041, account: { login: 'alice', id: 7 }, suspended_at: null }],
      }), { status: 200, headers: { 'Content-Type': 'application/json' } });
    }
    if (u.includes('/user/repos')) {
      return new Response(JSON.stringify(userRepos),
        { status: 200, headers: { 'Content-Type': 'application/json' } });
    }
    return new Response('{}', { status: 200 });
  };
});
afterEach(() => { globalThis.fetch = originalFetch; });

function setup() {
  const db = createTestDb();
  const hub = createFakeUserHub();
  seedUser(db, { id: 'u-alice', githubId: 1001, username: 'alice' });
  db.db.exec('ALTER TABLE users ADD COLUMN github_access_token TEXT');
  db.prepare('UPDATE users SET github_access_token = ? WHERE id = ?')
    .bind('gh-token-alice', 'u-alice').run();
  const env = makeEnv(db, hub);
  return { db, hub, env };
}

async function req(env, method, path, { user = 'alice', body, headers = {} } = {}) {
  const { ctx, waits } = fakeCtx();
  const res = await app.request(path, {
    method,
    headers: { 'Content-Type': 'application/json', 'X-User-Id': user, ...headers },
    ...(body !== undefined ? { body: JSON.stringify(body) } : {}),
  }, env, ctx);
  await Promise.allSettled(waits);
  return res;
}

describe('GET /github/users and readme proxy', () => {
  test('profile fetched with caller token, clean user JSON', async () => {
    const { env } = setup();
    const res = await req(env, 'GET', '/github/users/scientiac');
    assert.equal(res.status, 200);
    const body = await res.json();
    assert.equal(body.user.login, 'scientiac');
    assert.equal(body.user.followers, 10);
    assert.ok(ghCalls.some((c) => c.url.includes('/users/scientiac')
      && c.headers.Authorization === 'Bearer gh-token-alice'));
  });

  test('profile README returns raw content + html_url', async () => {
    const { env } = setup();
    const res = await req(env, 'GET', '/github/users/scientiac/readme');
    assert.equal(res.status, 200);
    const body = await res.json();
    assert.match(body.content, /Hello from scientiac/);
    assert.equal(body.html_url, 'https://github.com/scientiac/scientiac');
  });

  test('repo detail proxy', async () => {
    const { env } = setup();
    const res = await req(env, 'GET', '/github/repos/sudipnext/glasstoys');
    assert.equal(res.status, 200);
    const body = await res.json();
    assert.equal(body.repo.full_name, 'sudipnext/glasstoys');
    assert.equal(body.repo.language, 'Dart');
  });

  test('no stored token -> public fallback, not 401', async () => {
    const { db, env } = setup();
    seedUser(db, { id: 'u-bob', githubId: 1002, username: 'bob' });
    const res = await req(env, 'GET', '/github/users/scientiac', { user: 'bob' });
    assert.equal(res.status, 200);
    assert.equal((await res.json()).user.login, 'scientiac');
    const call = ghCalls.find((c) => c.url.includes('/users/scientiac'));
    assert.equal(call.headers.Authorization, undefined);
    assert.equal(call.headers['User-Agent'], 'GitChat-App');
  });

  test('no JWT at all (real auth mode) -> public proxy still 200', async () => {
    const { db } = setup();
    const envReal = makeEnv(db, createFakeUserHub(), { MOCK_MODE: 'false' });
    for (const path of [
      '/github/users/scientiac',
      '/github/users/scientiac/readme',
      '/github/repos/sudipnext/glasstoys',
      '/github/repos/sudipnext/glasstoys/contents?ref=main',
    ]) {
      const res = await app.request(path, {}, envReal, fakeCtx().ctx);
      assert.equal(res.status, 200, path);
    }
  });
});

describe('GET /bots/repos empty-installation fallback', () => {
  test('installation with zero repos falls back to /user/repos OAuth list', async () => {
    const { env } = setup();
    const res = await req(env, 'GET', '/bots/repos');
    assert.equal(res.status, 200);
    const body = await res.json();
    assert.equal(body.ok, true);
    assert.equal(body.linkable.length, 1);
    assert.equal(body.linkable[0].repo_full_name, 'alice/oauth-repo');
    assert.deepEqual(body.repositories, body.linkable);
    assert.ok(ghCalls.some((c) => c.url.includes('/user/repos')));
  });
});

describe('GET /bots/repos always merges /user/repos', () => {
  test('installation repos stay linked; oauth-only repos surface in linkable', async () => {
    instRepos = [{ id: 555, full_name: 'alice/live-repo' }];
    userRepos = [
      { id: 555, full_name: 'alice/live-repo' },
      { id: 777, full_name: 'alice/oauth-only' },
    ];
    const { env } = setup();
    const res = await req(env, 'GET', '/bots/repos');
    assert.equal(res.status, 200);
    const body = await res.json();
    assert.equal(body.repos.length, 1);
    assert.equal(body.repos[0].repo_full_name, 'alice/live-repo');
    assert.deepEqual(body.linkable.map((r) => r.repo_full_name), ['alice/oauth-only']);
  });

  test('POST /bots/repos/link returns ok+link with active=1 (name-only resolves id)', async () => {
    const { db, env } = setup();
    const res = await req(env, 'POST', '/bots/repos/link', {
      body: { repo_full_name: 'sudipnext/glasstoys' },
    });
    assert.equal(res.status, 201);
    const body = await res.json();
    assert.equal(body.ok, true);
    assert.equal(body.link.repo_full_name, 'sudipnext/glasstoys');
    assert.equal(Number(body.link.repo_id), 42);
    assert.equal(Number(body.link.active), 1);
    const rows = db.dump('SELECT active FROM user_repo_links WHERE repo_full_name = ?', 'sudipnext/glasstoys');
    assert.equal(Number(rows[0].active), 1);
  });
});

describe('chat status', () => {
  test('POST then GET other user + /auth/me carry chat_status', async () => {
    const { db, env } = setup();
    seedUser(db, { id: 'u-bob', githubId: 1002, username: 'bob' });

    const post = await req(env, 'POST', '/auth/chat-status', {
      body: { chat_status: { preset: 'coding', emoji: '💻', text: 'Shipping' } },
    });
    assert.equal(post.status, 200);
    assert.equal((await post.json()).chat_status.preset, 'coding');

    const asBob = await req(env, 'GET', '/auth/chat-status/alice', { user: 'bob' });
    assert.equal(asBob.status, 200);
    const bobBody = await asBob.json();
    assert.equal(bobBody.chat_status.text, 'Shipping');
    assert.equal(bobBody.chat_status.emoji, '💻');

    // /auth/me (real JWT mode) includes it.
    const jwt = craftJwt({ sub: 'alice', github_id: 1001 });
    const envReal = makeEnv(db, createFakeUserHub(), { MOCK_MODE: 'false' });
    const me = await app.request('/auth/me',
      { headers: { Authorization: `Bearer ${jwt}` } }, envReal, fakeCtx().ctx);
    assert.equal(me.status, 200);
    const meBody = await me.json();
    assert.equal(meBody.chat_status.preset, 'coding');
  });

  test('clearing with null chat_status unsets', async () => {
    const { env } = setup();
    await req(env, 'POST', '/auth/chat-status', {
      body: { chat_status: { preset: 'busy', emoji: '🔴', text: 'Focus' } },
    });
    const cleared = await req(env, 'POST', '/auth/chat-status', {
      body: { chat_status: null },
    });
    assert.equal((await cleared.json()).chat_status, null);
    const got = await (await req(env, 'GET', '/auth/chat-status/alice')).json();
    assert.equal(got.chat_status, null);
  });
});

describe('Explore legacy NULL-id user', () => {
  test('user row with NULL id can still publish (id backfilled)', async () => {
    const db = createTestDb();
    const hub = createFakeUserHub();
    db.prepare('INSERT INTO users (id, github_id, username, created_at) VALUES (?, ?, ?, ?)')
      .bind(null, 2001, 'legacy', 0).run();
    const env = makeEnv(db, hub);
    const res = await req(env, 'POST', '/explore/posts', {
      user: 'legacy',
      body: { body: 'hello from legacy' },
    });
    assert.equal(res.status, 201);
    const row = db.dump('SELECT id FROM users WHERE username = ?', 'legacy');
    assert.equal(row[0].id, 'legacy');
  });
});


import { seedLink, seedInstallation, dependabotPrPayload, webhookInit, WEBHOOK_SECRET } from './helpers.mjs';

describe('GET /bots/repos owner-first sorting + linked/app_installed flags', () => {
  test('own repos first; flags reflect linked state and installation presence', async () => {
    userRepos = [
      { id: 900, full_name: 'bob/shared-repo' },
      { id: 555, full_name: 'alice/mine' },
      { id: 777, full_name: 'alice/linked-repo' },
    ];
    const { db, env } = setup();
    seedInstallation(db, 4242); // account_login 'alice'
    seedLink(db, { userId: 'u-alice', repoId: 777, repoFullName: 'alice/linked-repo', installationId: 4242 });

    const res = await req(env, 'GET', '/bots/repos');
    assert.equal(res.status, 200);
    const body = await res.json();

    // Linked repo surfaces in repos with linked:true + app installed.
    const linked = body.repos.find((r) => r.repo_full_name === 'alice/linked-repo');
    assert.ok(linked, 'linked repo in repos');
    assert.equal(linked.linked, true);
    assert.equal(linked.app_installed, true);
    assert.equal(linked.owner, 'alice');

    // Remaining linkable repos: alice's first (app installed), then bob's.
    assert.deepEqual(
      body.linkable.map((r) => r.repo_full_name),
      ['alice/mine', 'bob/shared-repo'],
    );
    assert.equal(body.linkable[0].linked, false);
    assert.equal(body.linkable[0].app_installed, true);
    assert.equal(body.linkable[0].owner, 'alice');
    assert.equal(body.linkable[1].app_installed, false);
  });
});

describe('webhook delivery to installation_id = 0 / NULL subscribers', () => {
  test('repo_full_name matching delivers regardless of installation_id', async () => {
    const { db, env } = setup();
    seedLink(db, { userId: 'u-alice', repoId: 123, repoFullName: 'alice/repo', installationId: null });

    const payload = { ...dependabotPrPayload(), installation: { id: 9999 } };
    const bodyStr = JSON.stringify(payload);
    const { ctx, waits } = fakeCtx();
    const res = await app.request('/webhooks/github', {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        'X-Hub-Signature-256': webhookInit(WEBHOOK_SECRET, bodyStr).headers['X-Hub-Signature-256'],
        'X-GitHub-Delivery': 'delivery-inst0-1',
        'X-GitHub-Event': 'pull_request',
      },
      body: bodyStr,
    }, env, ctx);
    await Promise.allSettled(waits);
    assert.equal(res.status, 200);
    const body = await res.json();
    assert.equal(body.delivered, 1);

    const threads = await req(env, 'GET', '/bots/threads');
    assert.equal(threads.status, 200);
    const tBody = await threads.json();
    assert.equal(tBody.threads.length, 1);
    assert.equal(tBody.threads[0].repo_full_name, 'alice/repo');
  });
});

describe('backfill on link + POST /bots/sync', () => {
  test('link with recent Actions run seeds github-actions thread; re-link dedupes', async () => {
    actionsRuns = [{
      id: 501, name: 'CI', display_title: 'CI on main', run_number: 9,
      status: 'completed', conclusion: 'success', head_branch: 'main',
      head_sha: 'abcdef123456', html_url: 'https://github.com/sudipnext/glasstoys/actions/runs/501',
    }];
    const { db, env } = setup();

    const first = await req(env, 'POST', '/bots/repos/link', {
      body: { repo_full_name: 'sudipnext/glasstoys' },
    });
    assert.equal(first.status, 201);
    const firstBody = await first.json();
    assert.equal(firstBody.backfill.created, 1);

    let threads = await (await req(env, 'GET', '/bots/threads')).json();
    const actionsThread = threads.threads.find((t) => t.bot_login === 'github-actions[bot]');
    assert.ok(actionsThread, 'actions thread backfilled');
    assert.equal(actionsThread.latest_message.kind, 'check_passed');

    const again = await req(env, 'POST', '/bots/repos/link', {
      body: { repo_full_name: 'sudipnext/glasstoys' },
    });
    assert.equal(again.status, 201);
    assert.equal((await again.json()).backfill.created, 0);
    const msgs = db.dump("SELECT COUNT(*) AS n FROM bot_messages WHERE github_event_id = 'backfill:run:42:501'");
    assert.equal(msgs[0].n, 1);
  });

  test('link with no activity creates welcome thread; sync is idempotent', async () => {
    const { db, env } = setup();
    const link = await req(env, 'POST', '/bots/repos/link', {
      body: { repo_full_name: 'sudipnext/glasstoys' },
    });
    assert.equal(link.status, 201);
    assert.equal((await link.json()).backfill.welcome, true);

    const threads = await (await req(env, 'GET', '/bots/threads')).json();
    assert.equal(threads.threads.length, 1);
    assert.equal(threads.threads[0].bot_login, 'github-actions[bot]');
    const welcome = db.dump("SELECT body_md FROM bot_messages WHERE github_event_id = 'backfill:welcome:sudipnext/glasstoys'");
    assert.match(welcome[0].body_md, /Connected to sudipnext\/glasstoys/);

    const sync1 = await req(env, 'POST', '/bots/sync');
    assert.equal(sync1.status, 200);
    const sync1Body = await sync1.json();
    assert.equal(sync1Body.synced, 1);
    assert.equal(sync1Body.results[0].created, 0);
    const count = db.dump('SELECT COUNT(*) AS n FROM bot_messages');
    assert.equal(count[0].n, 1);
  });

  test('backfill creates dependabot PR thread from open pulls', async () => {
    openPulls = [{
      id: 88, number: 12, title: 'Bump lodash from 4.17.20 to 4.17.21', draft: false,
      html_url: 'https://github.com/sudipnext/glasstoys/pull/12',
      user: { login: 'dependabot[bot]', type: 'Bot', avatar_url: 'https://avatars/dep' },
    }];
    const { env } = setup();
    const link = await req(env, 'POST', '/bots/repos/link', {
      body: { repo_full_name: 'sudipnext/glasstoys' },
    });
    assert.equal(link.status, 201);
    const threads = await (await req(env, 'GET', '/bots/threads')).json();
    const dep = threads.threads.find((t) => t.bot_login === 'dependabot[bot]');
    assert.ok(dep, 'dependabot thread backfilled');
    assert.equal(dep.latest_message.kind, 'pr_opened');
  });
});
