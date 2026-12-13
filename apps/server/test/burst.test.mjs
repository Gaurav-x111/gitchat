// Phase 5 load test: 50-PR Dependabot burst, dedup replay invariant.
import { test, describe, beforeEach } from 'node:test';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';

import app, { resetRateLimits } from './.bundle/app.mjs';
import {
  createTestDb, createFakeUserHub, makeEnv, seedUser, seedInstallation,
  seedLink, fakeCtx, webhookInit, WEBHOOK_SECRET,
} from './helpers.mjs';

describe('webhook burst load test', () => {
  beforeEach(() => resetRateLimits());

  test('50 dependabot PR webhooks: all stored, unread 50, replay dedups', async () => {
    const db = createTestDb();
    const hub = createFakeUserHub();
    seedUser(db, { id: 'u-alice', githubId: 1001, username: 'alice' });
    seedInstallation(db, 4242);
    seedLink(db, { userId: 'u-alice' });
    const env = makeEnv(db, hub);

    const deliveries = [];
    for (let i = 0; i < 50; i++) {
      const delivery = randomUUID();
      deliveries.push(delivery);
      const payload = {
        action: 'opened',
        pull_request: {
          number: 100 + i,
          title: `Bump dep-${i} to v2`,
          state: 'open',
          html_url: `https://github.com/alice/repo/pull/${100 + i}`,
          body: `Updates dep-${i}.`,
          additions: 1, deletions: 1, changed_files: 1,
          head: { sha: 'abc' },
          user: { login: 'dependabot[bot]', type: 'Bot' },
        },
        repository: { id: 123, full_name: 'alice/repo' },
        sender: { login: 'dependabot[bot]', type: 'Bot', avatar_url: 'https://avatars.githubusercontent.com/dep' },
        installation: { id: 4242 },
      };
      const { ctx, waits } = fakeCtx();
      const res = await app.request(
        '/webhooks/github',
        { method: 'POST', ...webhookInit(WEBHOOK_SECRET, payload, { event: 'pull_request', delivery }) },
        env, ctx,
      );
      await Promise.allSettled(waits);
      assert.equal(res.status, 200, `burst #${i} status`);
      assert.equal((await res.json()).delivered, 1, `burst #${i} delivered`);
    }

    const messages = db.dump('SELECT COUNT(*) AS n FROM bot_messages');
    assert.equal(messages[0].n, 50);
    const thread = db.dump('SELECT unread_count FROM bot_threads')[0];
    assert.equal(thread.unread_count, 50);
    assert.equal(hub.calls.length, 50);

    // Replay one delivery: 200 deduplicated, no new message/unread/push.
    const { ctx, waits } = fakeCtx();
    const replayPayload = {
      action: 'opened',
      pull_request: {
        number: 100, title: 'Bump dep-0 to v2', state: 'open',
        html_url: 'https://github.com/alice/repo/pull/100', body: 'x',
        additions: 1, deletions: 1, changed_files: 1, head: { sha: 'abc' },
        user: { login: 'dependabot[bot]', type: 'Bot' },
      },
      repository: { id: 123, full_name: 'alice/repo' },
      sender: { login: 'dependabot[bot]', type: 'Bot' },
      installation: { id: 4242 },
    };
    const replay = await app.request(
      '/webhooks/github',
      { method: 'POST', ...webhookInit(WEBHOOK_SECRET, replayPayload, { event: 'pull_request', delivery: deliveries[0] }) },
      env, ctx,
    );
    await Promise.allSettled(waits);
    assert.equal(replay.status, 200);
    assert.equal((await replay.json()).deduplicated, true);
    assert.equal(db.dump('SELECT COUNT(*) AS n FROM bot_messages')[0].n, 50);
    assert.equal(db.dump('SELECT unread_count FROM bot_threads')[0].unread_count, 50);
    assert.equal(hub.calls.length, 50);
  });
});
