// Real-time DMs + calls: canonical LOWER(login) resolution, sent/delivered
// lifecycle + queued flush, conversation recency ordering, call.invite
// 45s pending buffer, and GET /calls/ice-servers (STUN + TURN).
import { test, describe } from 'node:test';
import assert from 'node:assert/strict';

import app from './.bundle/app.mjs';
import {
  createTestDb, createFakeUserHub, makeEnv, seedUser, fakeCtx, craftJwt,
} from './helpers.mjs';

function setup(envOverrides = {}) {
  const db = createTestDb();
  const hub = createFakeUserHub();
  seedUser(db, { id: 'u-alice', githubId: 1001, username: 'alice' });
  seedUser(db, { id: 'u-bob', githubId: 1002, username: 'Bob' });
  seedUser(db, { id: 'u-carol', githubId: 1003, username: 'carol' });
  const env = makeEnv(db, hub, { MOCK_MODE: 'false', ...envOverrides });
  return { db, hub, env };
}

const asAlice = () => ({ Authorization: `Bearer ${craftJwt({ sub: 'alice', github_id: 1001 })}` });
const asBob = () => ({ Authorization: `Bearer ${craftJwt({ sub: 'bob', github_id: 1002 })}` });
const asCarol = () => ({ Authorization: `Bearer ${craftJwt({ sub: 'carol', github_id: 1003 })}` });

let setupEnv;
function req(path, { headers = {}, method = 'GET', body } = {}) {
  return app.request(path, {
    method,
    headers: { ...(body ? { 'Content-Type': 'application/json' } : {}), ...headers },
    body: body ? JSON.stringify(body) : undefined,
  }, setupEnv, fakeCtx().ctx);
}

describe('canonical case-insensitive user/key lookup', () => {
  test('GET /users/:identifier matches LOWER(login), id, and github_id', async () => {
    const s = setup(); setupEnv = s.env;
    for (const key of ['BOB', 'bob', 'u-bob', '1002']) {
      const res = await req(`/users/${key}`, { headers: asAlice() });
      assert.equal(res.status, 200, key);
      const body = await res.json();
      assert.equal(body.user.username, 'Bob');
      assert.equal(body.user.login, 'Bob');
    }
    const missing = await req('/users/nobody', { headers: asAlice() });
    assert.equal(missing.status, 404);
  });

  test('GET /keys/:identifier returns keys case-insensitively', async () => {
    const s = setup(); setupEnv = s.env;
    s.db.prepare('UPDATE users SET public_key = ?, mlkem768_public_key_b64 = ? WHERE id = ?')
      .bind('pk-bob', 'pq-bob', 'u-bob').run();
    const res = await req('/keys/BOB', { headers: asAlice() });
    assert.equal(res.status, 200);
    const body = await res.json();
    assert.equal(body.public_key, 'pk-bob');
    assert.equal(body.mlkem768_public_key_b64, 'pq-bob');
    assert.equal(body.pq_ready, true);
    assert.equal(body.has_e2e_key, true);
  });

  test('PUT /users/node persists node + keys for the JWT owner', async () => {
    const s = setup(); setupEnv = s.env;
    const res = await req('/users/node', {
      method: 'PUT', headers: asBob(),
      body: { iroh_node_id: 'node-bob', x25519_public_key_b64: 'pk-bob', mlkem768_public_key_b64: 'pq-bob' },
    });
    assert.equal(res.status, 200);
    const row = s.db.dump('SELECT iroh_node_id, public_key FROM users WHERE id = ?', 'u-bob')[0];
    assert.equal(row.iroh_node_id, 'node-bob');
    assert.equal(row.public_key, 'pk-bob');
  });
});

describe('POST /messages delivery lifecycle', () => {
  test('existing recipient (any case) -> sent + hub push + recipient_online', async () => {
    const s = setup(); setupEnv = s.env;
    const res = await req('/messages', {
      method: 'POST', headers: asAlice(),
      body: { recipient_username: 'BOB', ciphertext: 'env-1', nonce: 'n1', client_message_id: 'c-1' },
    });
    assert.equal(res.status, 201);
    const body = await res.json();
    assert.equal(body.ok, true);
    assert.equal(body.message.status, 'sent');
    assert.equal(body.message.recipient_username, 'Bob');
    assert.equal(body.recipient_online, true); // fake hub reports delivered: 1
    const push = s.hub.calls.find((c) => c.body?.type === 'message.new');
    assert.ok(push, 'hub received message.new');
    assert.equal(push.user, 'u-bob');
    assert.equal(push.body.message.id, body.message.id);
    const stored = s.db.dump('SELECT status, recipient_id FROM messages WHERE id = ?', body.message.id)[0];
    assert.equal(stored.status, 'sent');
    assert.equal(stored.recipient_id, 'u-bob');
  });

  test('unknown recipient -> queued; GET /messages flushes to delivered + notifies sender', async () => {
    const s = setup(); setupEnv = s.env;
    // 'dave' is not a users row yet: message queues by username.
    const sent = await req('/messages', {
      method: 'POST', headers: asAlice(),
      body: { recipient_username: 'dave', ciphertext: 'env-d', nonce: 'n' },
    });
    assert.equal(sent.status, 201);
    const sentBody = await sent.json();
    assert.equal(sentBody.message.status, 'queued');
    assert.equal(sentBody.recipient_online, false);

    // Dave signs in (row appears), then fetches the conversation.
    seedUser(s.db, { id: 'u-dave', githubId: 1004, username: 'Dave' });
    const asDave = { Authorization: `Bearer ${craftJwt({ sub: 'dave', github_id: 1004 })}` };
    s.hub.calls.length = 0;
    const got = await req('/messages/alice', { headers: asDave });
    assert.equal(got.status, 200);
    const gotBody = await got.json();
    assert.equal(gotBody.messages.length, 1);
    assert.equal(gotBody.messages[0].status, 'delivered');
    const stored = s.db.dump('SELECT status, recipient_id FROM messages WHERE id = ?', sentBody.message.id)[0];
    assert.equal(stored.status, 'delivered');
    assert.equal(stored.recipient_id, 'u-dave');
    const statusPush = s.hub.calls.find((c) => c.body?.type === 'message.status');
    assert.ok(statusPush, 'sender hub got message.status');
    assert.equal(statusPush.user, 'u-alice');
    assert.equal(statusPush.body.status, 'delivered');
    assert.equal(statusPush.body.message_id, sentBody.message.id);
  });

  test('GET /messages/:peer?after= returns only newer messages', async () => {
    const s = setup(); setupEnv = s.env;
    const first = await (await req('/messages', {
      method: 'POST', headers: asAlice(),
      body: { recipient_username: 'bob', ciphertext: 'one' },
    })).json();
    await req('/messages', {
      method: 'POST', headers: asBob(),
      body: { recipient_username: 'alice', ciphertext: 'two' },
    });
    const res = await req(`/messages/bob?after=${first.message.id}`, { headers: asAlice() });
    const body = await res.json();
    assert.equal(body.messages.length, 1);
    assert.equal(body.messages[0].ciphertext, 'two');
  });
});

describe('GET /conversations ordering', () => {
  test('most recently active conversation sorts first (last_message_at DESC)', async () => {
    const s = setup(); setupEnv = s.env;
    await req('/messages', { method: 'POST', headers: asAlice(), body: { recipient_username: 'bob', ciphertext: 'to-bob' } });
    await req('/messages', { method: 'POST', headers: asAlice(), body: { recipient_username: 'carol', ciphertext: 'to-carol' } });
    // Bob writes last -> bob's conversation must jump toposition #1.
    await req('/messages', { method: 'POST', headers: asBob(), body: { recipient_username: 'alice', ciphertext: 'from-bob-latest' } });
    const res = await req('/conversations?username=alice', { headers: asAlice() });
    assert.equal(res.status, 200);
    const body = await res.json();
    assert.equal(body.conversations.length, 2);
    assert.equal(body.conversations[0].username.toLowerCase(), 'bob');
    assert.ok(body.conversations[0].last_message_at >= body.conversations[1].last_message_at);
    assert.equal(body.conversations[0].last_message, 'from-bob-latest');
  });
});

describe('calls: ICE servers + 45s pending invites + canonical signaling', () => {
  test('GET /calls/ice-servers returns STUN always and TURN from env', async () => {
    const s = setup({ TURN_URLS: 'turn:turn.example.com:3478', TURN_USERNAME: 'u1', TURN_CREDENTIAL: 'secret1' });
    setupEnv = s.env;
    const res = await req('/calls/ice-servers', { headers: asAlice() });
    assert.equal(res.status, 200);
    const body = await res.json();
    assert.equal(body.ok, true);
    const urls = body.iceServers.flatMap((s2) => s2.urls);
    assert.ok(urls.includes('stun:stun.l.google.com:19302'));
    assert.ok(urls.includes('stun:stun.cloudflare.com:3478'));
    assert.ok(urls.includes('turn:turn.example.com:3478'));
    assert.ok(urls.some((u) => u.includes('transport=tcp')));
    const turn = body.iceServers.find((s2) => (s2.urls ?? []).some((u) => String(u).startsWith('turn:')));
    assert.equal(turn.username, 'u1');
    assert.equal(turn.credential, 'secret1');
  });

  test('ice-servers without TURN env still returns STUN fallback', async () => {
    const s = setup(); setupEnv = s.env;
    const res = await req('/calls/ice-servers', { headers: asAlice() });
    const body = await res.json();
    const urls = body.iceServers.flatMap((x) => x.urls);
    assert.ok(urls.some((u) => u.startsWith('stun:')));
  });

  test('call.invite is buffered 45s, visible via /calls/pending, routed to callee hub', async () => {
    const s = setup(); setupEnv = s.env;
    const res = await req('/calls/signal', {
      method: 'POST', headers: asAlice(),
      body: { type: 'call.invite', to: 'BOB', video: true, room_id: 'room-1' },
    });
    assert.equal(res.status, 200);
    const body = await res.json();
    assert.equal(body.ok, true);
    assert.ok(body.call_id);
    const push = s.hub.calls.find((c) => c.body?.type === 'call.invite');
    assert.ok(push, 'callee hub got call.invite');
    assert.equal(push.user, 'u-bob');
    assert.equal(push.body.from, 'alice');

    // Offer follows invite and is persisted for late joiners.
    const offer = await req('/calls/signal', {
      method: 'POST', headers: asAlice(),
      body: { type: 'call.offer', to: 'bob', room_id: 'room-1', call_id: body.call_id, sdp: 'v=0 offer-sdp' },
    });
    assert.equal(offer.status, 200);

    const pending = await req('/calls/pending', { headers: asBob() });
    const pendingBody = await pending.json();
    assert.equal(pendingBody.calls.length, 1);
    assert.equal(pendingBody.calls[0].caller, 'alice');
    assert.equal(pendingBody.calls[0].video, true);
    assert.equal(pendingBody.calls[0].offer_sdp, 'v=0 offer-sdp');
    assert.ok(pendingBody.calls[0].expires_at > Date.now());
    assert.ok(pendingBody.calls[0].expires_at - pendingBody.calls[0].created_at <= 45_000);

    // Caller rejects/hangs up -> pending invite cleared.
    await req('/calls/signal', {
      method: 'POST', headers: asAlice(),
      body: { type: 'call.hangup', to: 'bob', call_id: body.call_id },
    });
    const after = await (await req('/calls/pending', { headers: asBob() })).json();
    assert.equal(after.calls.length, 0);
  });

  test('call.ice routes canonically (case-insensitive callee)', async () => {
    const s = setup(); setupEnv = s.env;
    s.hub.calls.length = 0;
    const res = await req('/calls/signal', {
      method: 'POST', headers: asAlice(),
      body: { type: 'call.ice', to: 'BoB', candidate: { candidate: 'candidate:1 1 udp 1 1.2.3.4 9 typ host' } },
    });
    assert.equal(res.status, 200);
    const push = s.hub.calls.find((c) => c.body?.type === 'call.ice');
    assert.ok(push);
    assert.equal(push.user, 'u-bob');
  });

  test('unauthenticated /calls/ice-servers -> 401', async () => {
    const s = setup(); setupEnv = s.env;
    const res = await req('/calls/ice-servers');
    assert.equal(res.status, 401);
  });
});
