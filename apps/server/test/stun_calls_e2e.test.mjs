// STUN-only 1:1 call E2E (server side): full audio/video lifecycles with
// cold-start recovery, concurrent trickled ICE from both roles, sinceIce
// polling, monotonic guards, timeout/permission_denied ends, IDOR, and the
// group-call blocker not misfiring on genuine 1:1 identifiers.
import { test, describe } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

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

async function signal(env, headers, body, expectStatus) {
  const res = await req(env, '/calls/signal', { method: 'POST', headers, body });
  if (expectStatus != null) assert.equal(res.status, expectStatus, JSON.stringify(body));
  return res;
}

async function invite(env, { video = false } = {}) {
  const res = await signal(env, asAlice(), {
    type: 'call.invite', to: 'bob', video, room_id: 'alice-bob', sdp: 'v=0 invite-offer',
  }, 200);
  return (await res.json()).call_id;
}

async function getCall(env, callId, headers = asBob()) {
  const res = await req(env, `/calls/${callId}`, { headers });
  assert.equal(res.status, 200);
  return res.json();
}

describe('config wiring', () => {
  test('wrangler.jsonc vars carry TURN_PROVIDER stun + GIF_PROVIDER none', () => {
    const root = join(dirname(fileURLToPath(import.meta.url)), '..');
    const raw = readFileSync(join(root, 'wrangler.jsonc'), 'utf8');
    assert.ok(raw.includes('"TURN_PROVIDER": "stun"'));
    assert.ok(raw.includes('"GIF_PROVIDER": "none"'));
    assert.ok(!raw.includes('wrangler.toml'));
  });

  test('ice-servers: unauth 401; auth returns Cloudflare+Google STUN only', async () => {
    const s = setup();
    assert.equal((await req(s.env, '/calls/ice-servers')).status, 401);
    const body = await (await req(s.env, '/calls/ice-servers', { headers: asAlice() })).json();
    assert.equal(body.hasTurn, false);
    assert.equal(body.iceProvider, 'stun');
    const urls = body.iceServers.flatMap((x) => x.urls);
    for (const u of ['stun:stun.cloudflare.com:3478', 'stun:stun.l.google.com:19302', 'stun:stun1.l.google.com:19302']) {
      assert.ok(urls.includes(u), u);
    }
    assert.ok(!urls.some((u) => String(u).startsWith('turn:')));
  });
});

describe('full audio lifecycle with cold-start recovery', () => {
  test('invite/offer -> cold GET -> accept/answer -> ICE both roles -> connected -> hangup', async () => {
    const s = setup();
    const callId = await invite(s.env, { video: false });
    assert.ok(callId);
    await signal(s.env, asAlice(), { type: 'call.offer', to: 'bob', call_id: callId, sdp: 'v=0 audio-offer', video: false }, 200);
    // Caller trickles ICE before callee even accepts (cold-start buffer).
    await signal(s.env, asAlice(), {
      type: 'call.ice', to: 'bob', call_id: callId,
      candidate: { candidate: 'candidate:early', sdpMid: '0', sdpMLineIndex: 0 },
    }, 200);

    // Cold-start callee fetch: complete offer + buffered ICE + STUN config.
    const cold = await getCall(s.env, callId);
    assert.equal(cold.state, 'calling');
    assert.equal(cold.offerSdp, 'v=0 audio-offer');
    assert.equal(cold.isVideo, false);
    assert.equal(cold.video, false);
    assert.equal(cold.iceProvider, 'stun');
    assert.equal(cold.hasTurn, false);
    assert.ok(cold.iceCandidates.some((c) => c.candidate.candidate === 'candidate:early' && c.role === 'caller'));
    const since = cold.lastIceId;

    await signal(s.env, asBob(), { type: 'call.accept', to: 'alice', call_id: callId }, 200);
    let got = await getCall(s.env, callId, asAlice());
    assert.equal(got.state, 'accepted');
    assert.ok(got.acceptedAt);

    await signal(s.env, asBob(), { type: 'call.answer', to: 'alice', call_id: callId, sdp: 'v=0 audio-answer' }, 200);
    // Caller poll recovery (no WS): answer + sinceIce delta.
    got = await getCall(s.env, callId, asAlice());
    assert.equal(got.state, 'connecting');
    assert.equal(got.answerSdp, 'v=0 audio-answer');
    const page = await (await req(s.env, `/calls/${callId}?sinceIce=${since}`, { headers: asAlice() })).json();
    assert.equal(page.iceCandidates.length, 0, 'no new ICE since cold fetch');

    // Concurrent trickle from BOTH roles: zero lost candidates.
    const N = 12;
    await Promise.all([
      ...Array.from({ length: N }, (_, i) => signal(s.env, asAlice(), {
        type: 'call.ice', to: 'bob', call_id: callId,
        candidate: { candidate: `candidate:a-${i}`, sdpMid: '0', sdpMLineIndex: 0 },
      })),
      ...Array.from({ length: N }, (_, i) => signal(s.env, asBob(), {
        type: 'call.ice', to: 'alice', call_id: callId,
        candidate: { candidate: `candidate:b-${i}`, sdpMid: '0', sdpMLineIndex: 0 },
      })),
    ]);
    const delta = await (await req(s.env, `/calls/${callId}?sinceIce=${since}`, { headers: asAlice() })).json();
    assert.equal(delta.iceCandidates.length, 2 * N);
    assert.equal(delta.iceCandidates.filter((c) => c.role === 'caller').length, N);
    assert.equal(delta.iceCandidates.filter((c) => c.role === 'callee').length, N);
    assert.equal(new Set(delta.iceCandidates.map((c) => c.id)).size, 2 * N);
    assert.equal(delta.lastIceId, since + 2 * N);

    await signal(s.env, asAlice(), { type: 'call.connected', to: 'bob', call_id: callId }, 200);
    got = await getCall(s.env, callId, asBob());
    assert.equal(got.state, 'connected');

    await signal(s.env, asBob(), { type: 'call.hangup', to: 'alice', call_id: callId }, 200);
    got = await getCall(s.env, callId, asAlice());
    assert.equal(got.state, 'ended');
    assert.equal(got.end_reason, 'hangup');
    assert.ok(got.ended_at);

    // Monotonic guard: ended cannot be resurrected.
    for (const body of [
      { type: 'call.offer', to: 'bob', call_id: callId, sdp: 'v=0 zombie' },
      { type: 'call.accept', to: 'alice', call_id: callId },
      { type: 'call.ice', to: 'alice', call_id: callId, candidate: { candidate: 'candidate:zombie' } },
      { type: 'call.invite', to: 'bob', call_id: callId, video: false },
    ]) {
      // invite with existing call_id is a non-terminal frame against an
      // ended call -> 409 (or a fresh invite without call_id would be 200;
      // here call_id pins it to the ended session).
      const res = await signal(s.env, body.to === 'bob' ? asAlice() : asBob(), body);
      assert.equal(res.status, 409, JSON.stringify(body));
    }
  });
});

describe('full video lifecycle', () => {
  test('isVideo:true round-trips through invite/offer/answer/session', async () => {
    const s = setup();
    const callId = await invite(s.env, { video: true });
    await signal(s.env, asAlice(), { type: 'call.offer', to: 'bob', call_id: callId, sdp: 'v=0 video-offer', video: true }, 200);
    let got = await getCall(s.env, callId);
    assert.equal(got.isVideo, true);
    assert.equal(got.video, true);
    assert.equal(got.offerSdp, 'v=0 video-offer');
    await signal(s.env, asBob(), { type: 'call.accept', to: 'alice', call_id: callId }, 200);
    await signal(s.env, asBob(), { type: 'call.answer', to: 'alice', call_id: callId, sdp: 'v=0 video-answer', video: true }, 200);
    got = await getCall(s.env, callId, asAlice());
    assert.equal(got.answerSdp, 'v=0 video-answer');
    assert.equal(got.isVideo, true);
    await signal(s.env, asAlice(), { type: 'call.connected', to: 'bob', call_id: callId }, 200);
    await signal(s.env, asAlice(), { type: 'call.hangup', to: 'bob', call_id: callId }, 200);
    got = await getCall(s.env, callId);
    assert.equal(got.state, 'ended');
    assert.equal(got.endReason, 'hangup');
  });
});

describe('terminal reasons via poll recovery', () => {
  test('ring timeout: cancel with end_reason timeout persists', async () => {
    const s = setup();
    const callId = await invite(s.env);
    await signal(s.env, asAlice(), { type: 'call.cancel', to: 'bob', call_id: callId, end_reason: 'timeout' }, 200);
    const got = await getCall(s.env, callId, asBob());
    assert.equal(got.state, 'ended');
    assert.equal(got.end_reason, 'timeout');
  });

  test('mic-denied reject: permission_denied persists', async () => {
    const s = setup();
    const callId = await invite(s.env);
    await signal(s.env, asBob(), { type: 'call.reject', to: 'alice', call_id: callId, end_reason: 'permission_denied' }, 200);
    const got = await getCall(s.env, callId, asAlice());
    assert.equal(got.state, 'ended');
    assert.equal(got.end_reason, 'permission_denied');
  });

  test('caller poll detects callee reject with no WS involvement', async () => {
    const s = setup();
    const callId = await invite(s.env);
    await signal(s.env, asAlice(), { type: 'call.offer', to: 'bob', call_id: callId, sdp: 'v=0 o' }, 200);
    await signal(s.env, asBob(), { type: 'call.reject', to: 'alice', call_id: callId }, 200);
    const got = await getCall(s.env, callId, asAlice());
    assert.equal(got.state, 'ended');
    assert.equal(got.end_reason, 'rejected');
  });
});

describe('IDOR + group-call blocker precision', () => {
  test('third party 403 on signal and session read', async () => {
    const s = setup();
    const callId = await invite(s.env);
    assert.equal((await req(s.env, `/calls/${callId}`, { headers: asCarol() })).status, 403);
    assert.equal((await signal(s.env, asCarol(), {
      type: 'call.ice', to: 'alice', call_id: callId, candidate: { candidate: 'x' },
    })).status, 403);
  });

  test('genuine group id -> 400; genuine 1:1 identifiers -> 200', async () => {
    const s = setup();
    const created = await (await req(s.env, '/groups', {
      method: 'POST', headers: asAlice(),
      body: { name: 'Block Target', members: [{ username: 'bob' }] },
    })).json();
    const gid = created.group.id;

    for (const body of [
      { type: 'call.invite', to: 'bob', room_id: gid, video: true },
      { type: 'call.invite', to: gid, video: false },
      { type: 'call.offer', to: 'bob', room_id: gid, sdp: 'v=0 x' },
      { type: 'call.invite', to: 'bob', group_id: gid, video: false },
    ]) {
      const res = await signal(s.env, asAlice(), body);
      assert.equal(res.status, 400, JSON.stringify(body));
      assert.equal((await res.json()).error, 'group_calls_unsupported');
    }

    // Legit 1:1 flows with username room, peer id, and call uuid all pass.
    const c1 = await invite(s.env, { video: true });
    assert.ok(c1);
    const byPeerId = await signal(s.env, asAlice(), {
      type: 'call.offer', to: 'u-bob', call_id: c1, sdp: 'v=0 peer-id-offer',
    });
    assert.equal(byPeerId.status, 200);
    const byUuid = await signal(s.env, asBob(), {
      type: 'call.answer', to: 'alice', call_id: c1, sdp: 'v=0 peer-id-answer',
    });
    assert.equal(byUuid.status, 200);
  });
});
