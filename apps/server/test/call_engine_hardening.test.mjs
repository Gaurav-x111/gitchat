// Call engine hardening: append-only ICE under concurrency, monotonic
// state machine + end_reason persistence, IDOR, TURN/STUN builder.
import { test, describe } from 'node:test';
import assert from 'node:assert/strict';

import app from './.bundle/app.mjs';
import {
  createTestDb, createFakeUserHub, makeEnv, seedUser, fakeCtx, craftJwt,
} from './helpers.mjs';

function setup(overrides = {}) {
  const db = createTestDb();
  const hub = createFakeUserHub();
  seedUser(db, { id: 'u-alice', githubId: 1001, username: 'alice' });
  seedUser(db, { id: 'u-bob', githubId: 1002, username: 'Bob' });
  seedUser(db, { id: 'u-carol', githubId: 1003, username: 'carol' });
  const env = makeEnv(db, hub, { MOCK_MODE: 'false', ...overrides });
  return { db, hub, env };
}
const asAlice = () => ({ Authorization: `Bearer ${craftJwt({ sub: 'alice', github_id: 1001 })}` });
const asBob = () => ({ Authorization: `Bearer ${craftJwt({ sub: 'bob', github_id: 1002 })}` });
const asCarol = () => ({ Authorization: `Bearer ${craftJwt({ sub: 'carol', github_id: 1003 })}` });

async function req(env, path, { headers = {}, method = 'GET', body } = {}) {
  return app.request(path, {
    method,
    headers: { ...(body ? { 'Content-Type': 'application/json' } : {}), ...headers },
    body: body ? JSON.stringify(body) : undefined,
  }, env, fakeCtx().ctx);
}

async function invite(env) {
  const res = await req(env, '/calls/signal', {
    method: 'POST', headers: asAlice(),
    body: { type: 'call.invite', to: 'bob', video: true, room_id: 'r-hard', sdp: 'v=0 invite-offer' },
  });
  assert.equal(res.status, 200);
  return (await res.json()).call_id;
}

describe('append-only ICE candidates', () => {
  test('concurrent ICE writes preserve every candidate; sinceIce pages newer rows', async () => {
    const s = setup();
    const callId = await invite(s.env);
    const N = 20;
    await Promise.all(Array.from({ length: N }, (_, i) => req(s.env, '/calls/signal', {
      method: 'POST', headers: asAlice(),
      body: {
        type: 'call.ice', to: 'bob', call_id: callId,
        candidate: { candidate: `candidate:${i}`, sdpMid: '0', sdpMLineIndex: 0 },
      },
    })));
    const rows = s.db.dump('SELECT COUNT(*) AS n FROM call_ice_candidates WHERE call_id = ?', callId);
    assert.equal(rows[0].n, N);

    const all = await (await req(s.env, `/calls/${callId}`, { headers: asBob() })).json();
    assert.equal(all.iceCandidates.length, N);
    assert.equal(all.lastIceId, N);
    const values = new Set(all.iceCandidates.map((c) => c.candidate.candidate));
    assert.equal(values.size, N);

    const page = await (await req(s.env, `/calls/${callId}?sinceIce=10`, { headers: asBob() })).json();
    assert.equal(page.iceCandidates.length, 10);
    assert.ok(page.iceCandidates.every((c) => c.id > 10));
    assert.equal(page.lastIceId, N);
  });
});

describe('monotonic state machine + end_reason', () => {
  test('ended call cannot be resurrected by offer/accept; reason persists', async () => {
    const s = setup();
    const callId = await invite(s.env);
    const rej = await req(s.env, '/calls/signal', {
      method: 'POST', headers: asBob(),
      body: { type: 'call.reject', to: 'alice', call_id: callId },
    });
    assert.equal(rej.status, 200);

    const got = await (await req(s.env, `/calls/${callId}`, { headers: asAlice() })).json();
    assert.equal(got.state, 'ended');
    assert.equal(got.endReason, 'rejected');
    assert.ok(got.endedAt);

    const offer = await req(s.env, '/calls/signal', {
      method: 'POST', headers: asAlice(),
      body: { type: 'call.offer', to: 'bob', call_id: callId, sdp: 'v=0 late-offer' },
    });
    assert.equal(offer.status, 409);
    const accept = await req(s.env, '/calls/signal', {
      method: 'POST', headers: asBob(),
      body: { type: 'call.accept', to: 'alice', call_id: callId },
    });
    assert.equal(accept.status, 409);
    const after = await (await req(s.env, `/calls/${callId}`, { headers: asAlice() })).json();
    assert.equal(after.state, 'ended');
    assert.equal(after.endReason, 'rejected');
  });

  test('happy path transitions ringing -> accepted -> connecting -> connected', async () => {
    const s = setup();
    const callId = await invite(s.env);
    await req(s.env, '/calls/signal', {
      method: 'POST', headers: asBob(),
      body: { type: 'call.accept', to: 'alice', call_id: callId },
    });
    let got = await (await req(s.env, `/calls/${callId}`, { headers: asAlice() })).json();
    assert.equal(got.state, 'accepted');
    assert.ok(got.acceptedAt);
    await req(s.env, '/calls/signal', {
      method: 'POST', headers: asBob(),
      body: { type: 'call.answer', to: 'alice', call_id: callId, sdp: 'v=0 the-answer' },
    });
    got = await (await req(s.env, `/calls/${callId}`, { headers: asAlice() })).json();
    assert.equal(got.state, 'connecting');
    await req(s.env, '/calls/signal', {
      method: 'POST', headers: asAlice(),
      body: { type: 'call.connected', to: 'bob', call_id: callId },
    });
    got = await (await req(s.env, `/calls/${callId}`, { headers: asBob() })).json();
    assert.equal(got.state, 'connected');
  });

  test('invalid SDP on offer is rejected with 400', async () => {
    const s = setup();
    const callId = await invite(s.env);
    const res = await req(s.env, '/calls/signal', {
      method: 'POST', headers: asAlice(),
      body: { type: 'call.offer', to: 'bob', call_id: callId, sdp: 'not-sdp-at-all' },
    });
    assert.equal(res.status, 400);
  });

  test('third-party IDOR rejected on signal and session read', async () => {
    const s = setup();
    const callId = await invite(s.env);
    assert.equal((await req(s.env, `/calls/${callId}`, { headers: asCarol() })).status, 403);
    assert.equal((await req(s.env, '/calls/signal', {
      method: 'POST', headers: asCarol(),
      body: { type: 'call.ice', to: 'alice', call_id: callId, candidate: { candidate: 'x' } },
    })).status, 403);
  });
});

describe('ICE server builder', () => {
  test('STUN defaults + hasTurn:false when TURN unset', async () => {
    const s = setup();
    const body = await (await req(s.env, '/calls/ice-servers', { headers: asAlice() })).json();
    assert.equal(body.hasTurn, false);
    assert.equal(body.iceProvider, 'stun');
    assert.ok(body.iceServers.flatMap((x) => x.urls).includes('stun:stun.cloudflare.com:3478'));
    const urls = body.iceServers.flatMap((x) => x.urls);
    assert.ok(urls.includes('stun:stun.l.google.com:19302'));
    assert.ok(urls.includes('stun:stun1.l.google.com:19302'));
    // No fabricated TURN credentials anywhere.
    assert.ok(!urls.some((u) => String(u).startsWith('turn:')));
  });

  test('TURN entry + hasTurn:true when TURN env configured', async () => {
    const s = setup({
      TURN_PROVIDER: 'static',
      TURN_URLS: 'turn:turn.example.com:3478',
      TURN_USERNAME: 'caller-user',
      TURN_CREDENTIAL: 'caller-cred',
    });
    const body = await (await req(s.env, '/calls/ice-servers', { headers: asAlice() })).json();
    assert.equal(body.hasTurn, true);
    const turn = body.iceServers.find((x) => (x.urls ?? []).some((u) => String(u).startsWith('turn:')));
    assert.ok(turn);
    assert.equal(turn.username, 'caller-user');
    assert.equal(turn.credential, 'caller-cred');
    // Session payload embeds the same builder result.
    const callId = await invite(s.env);
    const got = await (await req(s.env, `/calls/${callId}`, { headers: asBob() })).json();
    assert.equal(got.hasTurn, true);
    assert.ok(Array.isArray(got.iceServers));
  });
});
