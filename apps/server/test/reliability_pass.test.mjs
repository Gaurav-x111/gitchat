// Reliability pass: canonical ISO ordering + reply round-trip, durable call
// sessions (offer/ICE buffering, IDOR, end propagation), post_media compat,
// @mention notifications, and real group routes.
import { test, describe } from 'node:test';
import assert from 'node:assert/strict';

import app, { extractMentionLogins } from './.bundle/app.mjs';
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

async function req(env, path, { headers = {}, method = 'GET', body } = {}) {
  const { ctx, waits } = fakeCtx();
  const res = await app.request(path, {
    method,
    headers: { ...(body ? { 'Content-Type': 'application/json' } : {}), ...headers },
    body: body ? JSON.stringify(body) : undefined,
  }, env, ctx);
  await Promise.allSettled(waits);
  return res;
}

describe('mention extraction', () => {
  test('boundary-safe: ignores emails, keeps punctuated mentions', () => {
    assert.deepEqual(extractMentionLogins('mail a@b.com and @Bob! (@carol-x)'), ['bob', 'carol-x']);
    assert.deepEqual(extractMentionLogins('no handles here'), []);
    assert.deepEqual(extractMentionLogins('@alice @ALICE @alice'), ['alice']);
  });
});

describe('chronological ISO ordering + reply round-trip', () => {
  test('created_at is ISO server-side; replies persist and ordering is ASC', async () => {
    const s = setup();
    // Legacy epoch-ms row (pre-0010 shape, no reply columns set).
    s.db.prepare(
      "INSERT INTO messages (id, client_message_id, sender_id, sender_username, recipient_id, recipient_username, ciphertext, nonce, kind, status, created_at) VALUES ('legacy-1', 'c-old', 'u-bob', 'Bob', 'u-alice', 'alice', 'legacy-env', 'n', 'msg', 'delivered', 1700000000000)",
    ).run();
    const m1 = await (await req(s.env, '/messages', {
      method: 'POST', headers: asAlice(),
      body: { recipient_username: 'bob', ciphertext: 'reply-target' },
    })).json();
    assert.match(m1.message.created_at, /^\d{4}-\d{2}-\d{2}T.*Z$/);
    const m2res = await req(s.env, '/messages', {
      method: 'POST', headers: asAlice(),
      body: {
        recipient_username: 'bob', ciphertext: 'the-reply',
        replyToId: m1.message.id, replyToSender: 'alice', replyToPreview: 'reply-target',
      },
    });
    const m2 = await m2res.json();
    assert.equal(m2.message.reply_to_id, m1.message.id);
    assert.equal(m2.message.replyToSender, 'alice');
    assert.equal(m2.message.reply_to_preview, 'reply-target');

    const got = await (await req(s.env, '/messages/alice', { headers: asBob() })).json();
    const ids = got.messages.map((m) => m.id);
    assert.deepEqual(ids, ['legacy-1', m1.message.id, m2.message.id]);
    assert.equal(got.messages[2].reply_to_id, m1.message.id);
  });
});

describe('durable call sessions', () => {
  test('offer/ICE buffering, IDOR rejection, hangup propagation to both hubs', async () => {
    const s = setup();
    const invite = await (await req(s.env, '/calls/signal', {
      method: 'POST', headers: asAlice(),
      body: { type: 'call.invite', to: 'bob', video: true, room_id: 'room-r', sdp: 'v=0 offer-v1' },
    })).json();
    const callId = invite.call_id;
    assert.ok(callId);
    await req(s.env, '/calls/signal', {
      method: 'POST', headers: asAlice(),
      body: { type: 'call.offer', to: 'bob', call_id: callId, sdp: 'v=0 offer-v2' },
    });
    await req(s.env, '/calls/signal', {
      method: 'POST', headers: asAlice(),
      body: { type: 'call.ice', to: 'bob', call_id: callId, candidate: { candidate: 'candidate:1' } },
    });

    // Cold-started callee recovers offer + buffered caller ICE.
    const got = await req(s.env, `/calls/${callId}`, { headers: asBob() });
    assert.equal(got.status, 200);
    const gotBody = await got.json();
    assert.equal(gotBody.offer_sdp, 'v=0 offer-v2');
    assert.equal(gotBody.iceCandidates.length, 1);
    assert.equal(gotBody.iceCandidates[0].role, 'caller');
    assert.ok(gotBody.lastIceId >= 1);
    assert.equal(gotBody.state, 'calling');

    // Non-participant IDOR: read + signal both rejected.
    assert.equal((await req(s.env, `/calls/${callId}`, { headers: asCarol() })).status, 403);
    const intruder = await req(s.env, '/calls/signal', {
      method: 'POST', headers: asCarol(),
      body: { type: 'call.hangup', to: 'alice', call_id: callId },
    });
    assert.equal(intruder.status, 403);

    // Callee answers, then hangs up: both hubs see call.end, state=ended.
    s.hub.calls.length = 0;
    await req(s.env, '/calls/signal', {
      method: 'POST', headers: asBob(),
      body: { type: 'call.answer', to: 'alice', call_id: callId, sdp: 'v=0 answer-v1' },
    });
    const answered = await (await req(s.env, `/calls/${callId}`, { headers: asAlice() })).json();
    assert.equal(answered.answer_sdp, 'v=0 answer-v1');

    await req(s.env, '/calls/signal', {
      method: 'POST', headers: asBob(),
      body: { type: 'call.hangup', to: 'alice', call_id: callId },
    });
    const ended = await (await req(s.env, `/calls/${callId}`, { headers: asAlice() })).json();
    assert.equal(ended.state, 'ended');
    assert.ok(s.hub.calls.some((c2) => c2.body?.type === 'call.end' && c2.user === 'u-alice'));
    assert.ok(s.hub.calls.some((c2) => c2.body?.type === 'call.end' && c2.user === 'u-bob'));
  });
});

describe('post_media multi-photo + legacy compat', () => {
  test('create with media[] round-trips ordered; legacy single image synthesizes media[1]', async () => {
    const s = setup();
    const created = await req(s.env, '/explore/posts', {
      method: 'POST', headers: asAlice(),
      body: {
        body: 'two pics', media_type: 'photo', media_url: 'data:image/jpeg;base64,AAA',
        media: [
          { url: 'data:image/jpeg;base64,AAA', type: 'image', width: 800, height: 600 },
          { url: 'data:image/gif;base64,BBB', type: 'gif', width: 400, height: 300 },
        ],
      },
    });
    assert.equal(created.status, 201);
    const createdBody = await created.json();
    assert.equal(createdBody.post.media.length, 2);
    assert.equal(createdBody.post.media[1].type, 'gif');

    const detail = await (await req(s.env, `/posts/${createdBody.post.id}`, { headers: asBob() })).json();
    assert.deepEqual(detail.post.media.map((m) => m.url),
      ['data:image/jpeg;base64,AAA', 'data:image/gif;base64,BBB']);
    assert.equal(detail.post.media[0].width, 800);

    const legacy = await (await req(s.env, '/posts', {
      method: 'POST', headers: asAlice(),
      body: { body: 'legacy one', media_type: 'photo', media_url: 'data:image/jpeg;base64,CCC' },
    })).json();
    assert.equal(legacy.post.media.length, 1);
    assert.equal(legacy.post.media[0].url, 'data:image/jpeg;base64,CCC');
  });
});

describe('@mention notifications', () => {
  test('post + comment mentions insert notifications, skip self/blocked/email, feed filter works', async () => {
    const s = setup();
    const post = await (await req(s.env, '/explore/posts', {
      method: 'POST', headers: asAlice(),
      body: { body: 'hey @Bob and @alice (self) mail a@b.com' },
    })).json();
    let rows = s.db.dump('SELECT recipient_id, excerpt FROM notifications');
    assert.equal(rows.length, 1);
    assert.equal(rows[0].recipient_id, 'u-bob');

    const notif = await (await req(s.env, '/notifications', { headers: asBob() })).json();
    assert.equal(notif.unreadCount, 1);
    assert.equal(notif.notifications[0].post_id, post.post.id);
    assert.equal(notif.notifications[0].actor_username, 'alice');

    const filtered = await (await req(s.env, '/posts?filter=mentions', { headers: asBob() })).json();
    assert.ok(filtered.posts.some((p) => p.id === post.post.id));

    // Mark read (owner-scoped).
    await req(s.env, `/notifications/${notif.notifications[0].id}/read`, { method: 'POST', headers: asBob() });
    const afterRead = await (await req(s.env, '/notifications', { headers: asBob() })).json();
    assert.equal(afterRead.unreadCount, 0);

    // Bob blocks Alice: subsequent comment mention must not notify.
    s.db.prepare('INSERT INTO user_blocks (blocker_id, blocked_id, created_at) VALUES (?, ?, ?)').bind('u-bob', 'u-alice', Date.now()).run();
    await req(s.env, `/explore/posts/${post.post.id}/comments`, {
      method: 'POST', headers: asAlice(), body: { body: 'again @bob' },
    });
    rows = s.db.dump('SELECT id FROM notifications');
    assert.equal(rows.length, 1);
  });
});

describe('groups', () => {
  test('create/list/message with membership IDOR', async () => {
    const s = setup();
    const created = await req(s.env, '/groups', {
      method: 'POST', headers: asAlice(),
      body: { name: 'Core devs', members: ['bob'] },
    });
    assert.equal(created.status, 201);
    const group = (await created.json()).group;
    assert.ok(group.id);

    const list = await (await req(s.env, '/groups', { headers: asBob() })).json();
    assert.ok(list.groups.some((g) => g.id === group.id));

    const sent = await req(s.env, `/groups/${group.id}/messages`, {
      method: 'POST', headers: asAlice(), body: { ciphertext: 'group-env-1', nonce: 'n' },
    });
    assert.equal(sent.status, 201);
    const got = await (await req(s.env, `/groups/${group.id}/messages`, { headers: asBob() })).json();
    assert.equal(got.messages.length, 1);
    assert.equal(got.messages[0].group_id, group.id);

    // Non-member Carol: list hides it, messages 404.
    const carolList = await (await req(s.env, '/groups', { headers: asCarol() })).json();
    assert.equal(carolList.groups.length, 0);
    assert.equal((await req(s.env, `/groups/${group.id}/messages`, { headers: asCarol() })).status, 404);
    assert.equal((await req(s.env, `/groups/${group.id}/messages`, {
      method: 'POST', headers: asCarol(), body: { ciphertext: 'x' },
    })).status, 404);
  });
});
