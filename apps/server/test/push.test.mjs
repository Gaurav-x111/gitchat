// FCM push: device-token endpoints, WebCrypto JWT signing, FCM v1 payload
// generation, UNREGISTERED cleanup, and /messages -> push triggering.
import { test, describe, beforeEach } from 'node:test';
import assert from 'node:assert/strict';
import { generateKeyPairSync, createVerify } from 'node:crypto';

import app, {
  parseServiceAccount, createServiceAccountJwt, buildFcmMessage,
  stringifyPushData, isStaleTokenError, sendPushToUser, resetPushTokenCache,
} from './.bundle/app.mjs';
import {
  createTestDb, createFakeUserHub, makeEnv, seedUser, fakeCtx, craftJwt,
} from './helpers.mjs';

const { privateKey, publicKey } = generateKeyPairSync('rsa', { modulusLength: 2048 });
const privatePem = privateKey.export({ type: 'pkcs8', format: 'pem' });
const SA = {
  project_id: 'gitchat-test',
  client_email: 'firebase-adminsdk@gitchat-test.iam.gserviceaccount.com',
  private_key: privatePem,
};
const SA_JSON = JSON.stringify(SA);

function setup(envOverrides = {}) {
  const db = createTestDb();
  const hub = createFakeUserHub();
  seedUser(db, { id: 'u-alice', githubId: 1001, username: 'alice' });
  seedUser(db, { id: 'u-bob', githubId: 1002, username: 'Bob' });
  const env = makeEnv(db, hub, {
    MOCK_MODE: 'false',
    FIREBASE_SERVICE_ACCOUNT_JSON: SA_JSON,
    ...envOverrides,
  });
  return { db, hub, env };
}

const asAlice = () => ({ Authorization: `Bearer ${craftJwt({ sub: 'alice', github_id: 1001 })}` });
const asBob = () => ({ Authorization: `Bearer ${craftJwt({ sub: 'bob', github_id: 1002 })}` });

beforeEach(() => resetPushTokenCache());

describe('service-account JWT (WebCrypto RS256)', () => {
  test('parseServiceAccount validates shape', () => {
    assert.equal(parseServiceAccount(SA_JSON).project_id, 'gitchat-test');
    assert.equal(parseServiceAccount(undefined), null);
    assert.equal(parseServiceAccount('not json'), null);
    assert.equal(parseServiceAccount('{"project_id":"x"}'), null);
  });

  test('createServiceAccountJwt signs verifiable RS256 claims', async () => {
    const now = 1700000000;
    const jwt = await createServiceAccountJwt(SA, now);
    const [h, p, s] = jwt.split('.');
    const header = JSON.parse(Buffer.from(h, 'base64url').toString());
    const claims = JSON.parse(Buffer.from(p, 'base64url').toString());
    assert.equal(header.alg, 'RS256');
    assert.equal(claims.iss, SA.client_email);
    assert.equal(claims.scope, 'https://www.googleapis.com/auth/firebase.messaging');
    assert.equal(claims.exp - claims.iat, 3600);
    const verifier = createVerify('sha256');
    verifier.update(`${h}.${p}`);
    const ok = verifier.verify(publicKey, Buffer.from(s, 'base64url'));
    assert.equal(ok, true);
  });
});

describe('FCM v1 payload generation', () => {
  test('buildFcmMessage: HIGH priority, ttl, all-string data', () => {
    const msg = buildFcmMessage('tok-1', { type: 'message.new', n: 42, ok: true, isVideo: false }, '30s');
    assert.equal(msg.message.token, 'tok-1');
    assert.equal(msg.message.android.priority, 'HIGH');
    assert.equal(msg.message.android.ttl, '30s');
    assert.deepEqual(msg.message.data, {
      type: 'message.new', n: '42', ok: 'true', isVideo: 'false',
    });
    assert.deepEqual(stringifyPushData({ a: null, b: undefined }), { a: '', b: '' });
  });

  test('isStaleTokenError detects UNREGISTERED / INVALID_ARGUMENT', () => {
    assert.equal(isStaleTokenError(404, { error: { status: 'UNREGISTERED' } }), true);
    assert.equal(isStaleTokenError(400, { error: { status: 'INVALID_ARGUMENT' } }), true);
    assert.equal(isStaleTokenError(400, { error: { status: 'PERMISSION_DENIED' } }), false);
    assert.equal(isStaleTokenError(500, null), false);
  });
});

describe('sendPushToUser', () => {
  test('no service account -> clean skip, no fetch', async () => {
    const s = setup({ FIREBASE_SERVICE_ACCOUNT_JSON: undefined });
    let fetched = false;
    const res = await sendPushToUser(s.env, s.db, 'u-bob', { type: 'message.new' }, {
      fetchImpl: async () => { fetched = true; return new Response('{}'); },
    });
    assert.equal(res.skipped, true);
    assert.equal(res.sent, 0);
    assert.equal(fetched, false);
  });

  test('sends to all tokens, deletes UNREGISTERED token', async () => {
    const s = setup();
    s.db.prepare('INSERT INTO device_tokens (user_id, token, platform) VALUES (?, ?, ?)')
      .bind('u-bob', 'good-token', 'android').run();
    s.db.prepare('INSERT INTO device_tokens (user_id, token, platform) VALUES (?, ?, ?)')
      .bind('u-bob', 'stale-token', 'android').run();

    const calls = [];
    const fetchImpl = async (url, init) => {
      calls.push({ url: String(url), init });
      if (String(url).includes('oauth2.googleapis.com/token')) {
        return Response.json({ access_token: 'ya29.test', expires_in: 3600 });
      }
      const body = JSON.parse(init.body);
      if (body.message.token === 'stale-token') {
        return Response.json(
          { error: { code: 404, status: 'UNREGISTERED', message: 'token gone' } },
          { status: 404 },
        );
      }
      return Response.json({ name: 'projects/gitchat-test/messages/abc' });
    };

    const res = await sendPushToUser(s.env, s.db, 'u-bob', {
      type: 'call.invite', callId: 'c1', isVideo: true,
    }, { ttl: '30s', fetchImpl });

    assert.equal(res.sent, 1);
    assert.equal(res.removed, 1);
    const remaining = s.db.dump('SELECT token FROM device_tokens WHERE user_id = ?', 'u-bob');
    assert.deepEqual(remaining.map((r) => r.token), ['good-token']);
    const fcmCall = calls.find((c) => c.url.includes('fcm.googleapis.com'));
    assert.ok(fcmCall.url.includes('/v1/projects/gitchat-test/messages:send'));
    assert.equal(fcmCall.init.headers.Authorization, 'Bearer ya29.test');
    const sentBody = JSON.parse(fcmCall.init.body);
    assert.equal(sentBody.message.android.ttl, '30s');
    assert.equal(sentBody.message.data.isVideo, 'true');
    // Access token cached: second send does not re-exchange.
    const tokenCallsBefore = calls.filter((c) => c.url.includes('oauth2')).length;
    await sendPushToUser(s.env, s.db, 'u-bob', { type: 'x' }, { fetchImpl });
    assert.equal(calls.filter((c) => c.url.includes('oauth2')).length, tokenCallsBefore);
  });
});

describe('POST/DELETE /devices/token', () => {
  test('registers token for canonical user, deletes on sign-out', async () => {
    const s = setup();
    const res = await app.request('/devices/token', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', ...asBob() },
      body: JSON.stringify({ token: 'bob-phone-token', platform: 'android' }),
    }, s.env, fakeCtx().ctx);
    assert.equal(res.status, 200);
    assert.equal((await res.json()).ok, true);
    let rows = s.db.dump('SELECT user_id, platform FROM device_tokens WHERE token = ?', 'bob-phone-token');
    assert.equal(rows.length, 1);
    assert.equal(rows[0].user_id, 'u-bob');

    // Upsert idempotent.
    await app.request('/devices/token', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', ...asBob() },
      body: JSON.stringify({ token: 'bob-phone-token', platform: 'android' }),
    }, s.env, fakeCtx().ctx);
    rows = s.db.dump('SELECT token FROM device_tokens WHERE token = ?', 'bob-phone-token');
    assert.equal(rows.length, 1);

    const del = await app.request('/devices/token', {
      method: 'DELETE',
      headers: { 'Content-Type': 'application/json', ...asBob() },
      body: JSON.stringify({ token: 'bob-phone-token' }),
    }, s.env, fakeCtx().ctx);
    assert.equal(del.status, 200);
    rows = s.db.dump('SELECT token FROM device_tokens WHERE token = ?', 'bob-phone-token');
    assert.equal(rows.length, 0);
  });

  test('unauthenticated -> 401; missing token -> 400', async () => {
    const s = setup();
    const anon = await app.request('/devices/token', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ token: 'x' }),
    }, s.env, fakeCtx().ctx);
    assert.equal(anon.status, 401);
    const bad = await app.request('/devices/token', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', ...asAlice() },
      body: JSON.stringify({}),
    }, s.env, fakeCtx().ctx);
    assert.equal(bad.status, 400);
  });
});

describe('push triggers', () => {
  test('POST /messages fans a HIGH-priority data push to recipient devices', async () => {
    const s = setup();
    s.db.prepare('INSERT INTO device_tokens (user_id, token, platform) VALUES (?, ?, ?)')
      .bind('u-bob', 'bob-token', 'android').run();

    const fcmCalls = [];
    const originalFetch = globalThis.fetch;
    globalThis.fetch = async (url, init) => {
      const u = String(url);
      if (u.includes('oauth2.googleapis.com/token')) {
        return Response.json({ access_token: 'ya29.test', expires_in: 3600 });
      }
      if (u.includes('fcm.googleapis.com')) {
        fcmCalls.push(JSON.parse(init.body));
        return Response.json({ name: 'projects/gitchat-test/messages/xyz' });
      }
      return originalFetch(url, init);
    };
    try {
      const ctx = fakeCtx();
      const res = await app.request('/messages', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', ...asAlice() },
        body: JSON.stringify({
          recipient_username: 'bob', ciphertext: 'env', nonce: 'n',
          preview: 'hello bob', client_message_id: 'c-1',
        }),
      }, s.env, ctx.ctx);
      assert.equal(res.status, 201);
      await Promise.allSettled(ctx.waits);
      assert.equal(fcmCalls.length, 1);
      const data = fcmCalls[0].message.data;
      assert.equal(fcmCalls[0].message.android.priority, 'HIGH');
      assert.equal(fcmCalls[0].message.android.ttl, '2419200s');
      assert.equal(data.type, 'message.new');
      assert.equal(data.senderLogin, 'alice');
      assert.equal(data.preview, 'hello bob');
      assert.ok(data.messageId);
      assert.ok(data.createdAt);
    } finally {
      globalThis.fetch = originalFetch;
    }
  });

  test('call.invite pushes call.invite with 30s ttl; hangup pushes call.ended', async () => {
    const s = setup();
    s.db.prepare('INSERT INTO device_tokens (user_id, token, platform) VALUES (?, ?, ?)')
      .bind('u-bob', 'bob-token', 'android').run();
    const fcmCalls = [];
    const originalFetch = globalThis.fetch;
    globalThis.fetch = async (url, init) => {
      const u = String(url);
      if (u.includes('oauth2.googleapis.com/token')) {
        return Response.json({ access_token: 'ya29.test', expires_in: 3600 });
      }
      if (u.includes('fcm.googleapis.com')) {
        fcmCalls.push(JSON.parse(init.body));
        return Response.json({ name: 'projects/gitchat-test/messages/xyz' });
      }
      return originalFetch(url, init);
    };
    try {
      const ctx = fakeCtx();
      const invite = await app.request('/calls/signal', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', ...asAlice() },
        body: JSON.stringify({ type: 'call.invite', to: 'bob', video: true, room_id: 'r1', sdp: 'offer-sdp' }),
      }, s.env, ctx.ctx);
      const inviteBody = await invite.json();
      await app.request('/calls/signal', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', ...asAlice() },
        body: JSON.stringify({ type: 'call.hangup', to: 'bob', call_id: inviteBody.call_id }),
      }, s.env, ctx.ctx);
      await Promise.allSettled(ctx.waits);
      assert.equal(fcmCalls.length, 2);
      assert.equal(fcmCalls[0].message.data.type, 'call.invite');
      assert.equal(fcmCalls[0].message.data.callerLogin, 'alice');
      assert.equal(fcmCalls[0].message.data.isVideo, 'true');
      assert.equal(fcmCalls[0].message.data.sdpOffer, 'offer-sdp');
      assert.equal(fcmCalls[0].message.android.ttl, '30s');
      assert.equal(fcmCalls[1].message.data.type, 'call.ended');
      assert.equal(fcmCalls[1].message.data.callId, inviteBody.call_id);
    } finally {
      globalThis.fetch = originalFetch;
    }
  });
});
