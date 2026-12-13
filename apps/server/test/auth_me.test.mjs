// GET /auth/me: JWT owner receives their stored GitHub token; anon -> 401.
import { test, describe } from 'node:test';
import assert from 'node:assert/strict';

import app from './.bundle/app.mjs';
import {
  createTestDb, createFakeUserHub, makeEnv, seedUser, fakeCtx, craftJwt,
} from './helpers.mjs';

function setup() {
  const db = createTestDb();
  const hub = createFakeUserHub();
  seedUser(db, { id: 'u-alice', githubId: 1001, username: 'alice' });
  seedUser(db, { id: 'u-bob', githubId: 1002, username: 'bob' });
  db.db.exec('ALTER TABLE users ADD COLUMN github_access_token TEXT');
  db.prepare('UPDATE users SET github_access_token = ? WHERE id = ?')
    .bind('gh-secret-alice', 'u-alice').run();
  const env = makeEnv(db, hub, { MOCK_MODE: 'false' });
  return { db, env };
}

describe('GET /auth/me', () => {
  test('unauthenticated -> 401', async () => {
    const { env } = setup();
    const res = await app.request('/auth/me', {}, env, fakeCtx().ctx);
    assert.equal(res.status, 401);
  });

  test('owner JWT receives own stored github_access_token only', async () => {
    const { env } = setup();
    const token = craftJwt({ sub: 'alice', github_id: 1001 });
    const res = await app.request(
      '/auth/me',
      { headers: { Authorization: `Bearer ${token}` } },
      env, fakeCtx().ctx,
    );
    assert.equal(res.status, 200);
    const body = await res.json();
    assert.equal(body.user.username, 'alice');
    assert.equal(body.github_access_token, 'gh-secret-alice');

    const bobToken = craftJwt({ sub: 'bob', github_id: 1002 });
    const bobRes = await app.request(
      '/auth/me',
      { headers: { Authorization: `Bearer ${bobToken}` } },
      env, fakeCtx().ctx,
    );
    const bobBody = await bobRes.json();
    assert.equal(bobBody.user.username, 'bob');
    assert.equal(bobBody.github_access_token, null);
  });
});
