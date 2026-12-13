// Hardening: media MIME/magic validation + serving headers, rate-limit
// 429s, block filtering (messages/feed/calls), reports, account wipe,
// and IDOR isolation on messages + device tokens.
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
  seedUser(db, { id: 'u-bob', githubId: 1002, username: 'Bob' });
  seedUser(db, { id: 'u-carol', githubId: 1003, username: 'carol' });
  const env = makeEnv(db, hub, { MOCK_MODE: 'false' });
  return { db, hub, env };
}

const asAlice = () => ({ Authorization: `Bearer ${craftJwt({ sub: 'alice', github_id: 1001 })}` });
const asBob = () => ({ Authorization: `Bearer ${craftJwt({ sub: 'bob', github_id: 1002 })}` });
const asCarol = () => ({ Authorization: `Bearer ${craftJwt({ sub: 'carol', github_id: 1003 })}` });

let envRef;
function req(path, { headers = {}, method = 'GET', body } = {}) {
  return app.request(path, {
    method,
    headers: { ...(body ? { 'Content-Type': 'application/json' } : {}), ...headers },
    body: body ? JSON.stringify(body) : undefined,
  }, envRef, fakeCtx().ctx);
}

const PNG = Buffer.concat([
  Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]),
  Buffer.from('real-png'),
]);

describe('media upload hardening', () => {
  test('rejects SVG and HTML uploads (stored-XSS guard)', async () => {
    const s = setup(); envRef = s.env;
    for (const ct of ['image/svg+xml', 'text/html']) {
      const res = await req('/media/upload', {
        method: 'POST', headers: asAlice(),
        body: { dataBase64: Buffer.from('<script>alert(1)</script>').toString('base64'), contentType: ct },
      });
      assert.equal(res.status, 400, ct);
    }
  });

  test('rejects magic-byte mismatch and serves valid uploads sandboxed', async () => {
    const s = setup(); envRef = s.env;
    const fake = await req('/media/upload', {
      method: 'POST', headers: asAlice(),
      body: { dataBase64: Buffer.from('not a png at all').toString('base64'), contentType: 'image/png' },
    });
    assert.equal(fake.status, 400);

    const up = await req('/media/upload', {
      method: 'POST', headers: asAlice(),
      body: { dataBase64: PNG.toString('base64'), contentType: 'image/png', fileName: 'x.png' },
    });
    assert.equal(up.status, 201);
    const { url } = await up.json();
    const got = await req(url);
    assert.equal(got.status, 200);
    assert.match(got.headers.get('content-security-policy') ?? '', /sandbox/);
    assert.equal(got.headers.get('x-content-type-options'), 'nosniff');
    // Global security headers ride along on every response.
    assert.match(got.headers.get('strict-transport-security') ?? '', /max-age=/);
    assert.equal(got.headers.get('x-frame-options'), 'DENY');
    assert.equal(got.headers.get('referrer-policy'), 'no-referrer');
  });
});

describe('rate limiting', () => {
  test('auth bucket returns 429 with Retry-After after budget', async () => {
    const s = setup(); envRef = s.env;
    let saw429 = false;
    for (let i = 0; i < 90 && !saw429; i++) {
      const res = await req('/auth/github/callback');
      if (res.status === 429) {
        saw429 = true;
        assert.ok(Number(res.headers.get('retry-after')) >= 1);
      }
    }
    assert.ok(saw429, 'expected a 429 within the auth budget window');
  });
});

describe('blocks, reports, and filtering', () => {
  test('block filters messages, feed posts, and call signals both ways', async () => {
    const s = setup(); envRef = s.env;
    // Alice posts; Bob blocks Alice.
    const post = await (await req('/explore/posts', {
      method: 'POST', headers: asAlice(), body: { body: 'alice post' },
    })).json();
    const block = await req('/users/ALICE/block', { method: 'POST', headers: asBob() });
    assert.equal(block.status, 200);

    const blockedList = await (await req('/users/blocked', { headers: asBob() })).json();
    assert.equal(blockedList.blocked[0].username, 'alice');

    // Messages: Bob -> Alice rejected, and Alice's history hidden from Bob.
    const send = await req('/messages', {
      method: 'POST', headers: asBob(),
      body: { recipient_username: 'alice', ciphertext: 'hi', nonce: 'n' },
    });
    assert.equal(send.status, 403);

    // Feed: Alice's post filtered out for Bob, visible for Carol.
    const bobFeed = await (await req('/posts', { headers: asBob() })).json();
    assert.ok(!bobFeed.posts.some((p) => p.id === post.post.id));
    const carolFeed = await (await req('/posts', { headers: asCarol() })).json();
    assert.ok(carolFeed.posts.some((p) => p.id === post.post.id));

    // Calls: signaling to a blocked user is rejected.
    const call = await req('/calls/signal', {
      method: 'POST', headers: asBob(),
      body: { type: 'call.invite', to: 'alice', room_id: 'r1' },
    });
    assert.equal(call.status, 403);

    // Unblock restores messaging.
    const unblock = await req('/users/alice/block', { method: 'DELETE', headers: asBob() });
    assert.equal(unblock.status, 200);
    const send2 = await req('/messages', {
      method: 'POST', headers: asBob(),
      body: { recipient_username: 'alice', ciphertext: 'hi again', nonce: 'n' },
    });
    assert.equal(send2.status, 201);
  });

  test('reports persist with reporter + target canonical ids', async () => {
    const s = setup(); envRef = s.env;
    const res = await req('/reports', {
      method: 'POST', headers: asAlice(),
      body: { target: 'BOB', reason: 'spam', details: 'posted links' },
    });
    assert.equal(res.status, 201);
    const body = await res.json();
    assert.equal(body.report.target_user_id, 'u-bob');
    assert.equal(body.report.reporter_id, 'u-alice');
    const stored = s.db.dump('SELECT reason FROM user_reports WHERE id = ?', body.report.id)[0];
    assert.equal(stored.reason, 'spam');
    const noReason = await req('/reports', {
      method: 'POST', headers: asAlice(), body: { target: 'bob' },
    });
    assert.equal(noReason.status, 400);
  });
});

describe('IDOR isolation', () => {
  test('conversation fetch only returns the caller pair; device tokens are owner-scoped', async () => {
    const s = setup(); envRef = s.env;
    await req('/messages', {
      method: 'POST', headers: asAlice(),
      body: { recipient_username: 'carol', ciphertext: 'alice-to-carol-secret', nonce: 'hybrid-v2' },
    });
    await req('/messages', {
      method: 'POST', headers: asAlice(),
      body: { recipient_username: 'bob', ciphertext: 'alice-to-bob', nonce: 'hybrid-v2' },
    });
    const bobView = await (await req('/messages/alice', { headers: asBob() })).json();
    assert.equal(bobView.messages.length, 1);
    assert.equal(bobView.messages[0].ciphertext, 'alice-to-bob');

    await req('/devices/token', {
      method: 'POST', headers: asAlice(), body: { token: 'alice-device', platform: 'android' },
    });
    // Bob deleting Alice's token must not touch Alice's row.
    await req('/devices/token', {
      method: 'DELETE', headers: asBob(), body: { token: 'alice-device' },
    });
    const rows = s.db.dump('SELECT user_id FROM device_tokens WHERE token = ?', 'alice-device');
    assert.equal(rows.length, 1);
    assert.equal(rows[0].user_id, 'u-alice');
  });
});

describe('DELETE /account wipes everything', () => {
  test('profile, posts, messages, media, and tokens are erased', async () => {
    const s = setup(); envRef = s.env;
    const post = await (await req('/explore/posts', {
      method: 'POST', headers: asAlice(), body: { body: 'wipe me' },
    })).json();
    await req(`/explore/posts/${post.post.id}/like`, {
      method: 'POST', headers: asBob(), body: { liked: true },
    });
    await req('/messages', {
      method: 'POST', headers: asAlice(),
      body: { recipient_username: 'bob', ciphertext: 'secret', nonce: 'n' },
    });
    const up = await req('/media/upload', {
      method: 'POST', headers: asAlice(),
      body: { dataBase64: PNG.toString('base64'), contentType: 'image/png' },
    });
    assert.equal(up.status, 201);
    await req('/devices/token', {
      method: 'POST', headers: asAlice(), body: { token: 'alice-device' },
    });

    const del = await req('/account', { method: 'DELETE', headers: asAlice() });
    assert.equal(del.status, 200);
    assert.equal(s.db.dump('SELECT id FROM users WHERE id = ?', 'u-alice').length, 0);
    assert.equal(s.db.dump('SELECT id FROM posts WHERE author_id = ?', 'u-alice').length, 0);
    assert.equal(s.db.dump('SELECT id FROM messages WHERE sender_id = ?', 'u-alice').length, 0);
    assert.equal(s.db.dump('SELECT id FROM media_uploads WHERE user_id = ?', 'u-alice').length, 0);
    assert.equal(s.db.dump('SELECT token FROM device_tokens WHERE user_id = ?', 'u-alice').length, 0);
    // Bob's like on Alice's (deleted) post is gone too; Bob himself remains.
    assert.equal(s.db.dump('SELECT post_id FROM likes WHERE post_id = ?', post.post.id).length, 0);
    assert.equal(s.db.dump('SELECT id FROM users WHERE id = ?', 'u-bob').length, 1);
  });
});
