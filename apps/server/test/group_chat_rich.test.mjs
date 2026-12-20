// Rich group chat: deterministic group_seq, idempotent client_temp_id,
// RBAC/IDOR, admin status+history, group-call blocking, last-admin
// promotion, SSRF link-preview blocks, GIF adapter defaults.
import { test, describe } from 'node:test';
import assert from 'node:assert/strict';

import app, { resolveGifProvider, fetchGifs } from './.bundle/app.mjs';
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

async function createGroup(env, members = ['bob']) {
  const res = await req(env, '/groups', {
    method: 'POST', headers: asAlice(),
    body: { name: 'Rich Group', members: members.map((username) => ({ username })) },
  });
  assert.equal(res.status, 201);
  return (await res.json()).group.id;
}

async function send(env, groupId, headers, body, expect = 201) {
  const res = await req(env, `/groups/${groupId}/messages`, { method: 'POST', headers, body });
  assert.equal(res.status, expect, await res.clone().text().catch(() => ''));
  return (await res.json()).message;
}

describe('deterministic group_seq + idempotency', () => {
  test('concurrent sends get unique monotonic seqs; history strictly ordered', async () => {
    const s = setup();
    const gid = await createGroup(s.env);
    const results = await Promise.all(Array.from({ length: 10 }, (_, i) => send(
      s.env, gid, asAlice(),
      { ciphertext: `msg-${i}`, client_temp_id: `t-${i}` },
    )));
    const seqs = results.map((m) => m.group_seq);
    assert.equal(new Set(seqs).size, 10, 'no duplicate seqs');
    assert.deepEqual([...seqs].sort((a, b) => a - b), [1, 2, 3, 4, 5, 6, 7, 8, 9, 10]);

    const hist = await (await req(s.env, `/groups/${gid}/messages?limit=40`, { headers: asBob() })).json();
    const gotSeqs = hist.messages.map((m) => m.group_seq);
    assert.deepEqual(gotSeqs, [...gotSeqs].sort((a, b) => a - b), 'ASC total order');
    assert.equal(new Set(hist.messages.map((m) => m.id)).size, 10);

    // beforeSeq cursor pages strictly older rows.
    const older = await (await req(s.env, `/groups/${gid}/messages?beforeSeq=4&limit=40`, { headers: asBob() })).json();
    assert.deepEqual(older.messages.map((m) => m.group_seq), [1, 2, 3]);
  });

  test('duplicate client_temp_id is idempotent, even concurrently', async () => {
    const s = setup();
    const gid = await createGroup(s.env);
    const first = await send(s.env, gid, asBob(), { ciphertext: 'hi', client_temp_id: 'dup-1' });
    const againRes = await req(s.env, `/groups/${gid}/messages`, {
      method: 'POST', headers: asBob(), body: { ciphertext: 'hi', client_temp_id: 'dup-1' },
    });
    assert.equal(againRes.status, 200);
    const again = (await againRes.json()).message;
    assert.equal(again.id, first.id);
    assert.equal(again.group_seq, first.group_seq);

    const burst = await Promise.all(Array.from({ length: 5 }, () => send(
      s.env, gid, asAlice(), { ciphertext: 'burst', client_temp_id: 'dup-burst' }, 201,
    ).catch(async (e) => {
      // Deduped retries may answer 200.
      throw e;
    }).then((m) => m, async () => {
      const got = await (await req(s.env, `/groups/${gid}/messages?limit=40`, { headers: asAlice() })).json();
      return got.messages.find((m) => m.client_temp_id === 'dup-burst');
    })));
    const ids = new Set(burst.filter(Boolean).map((m) => m.id));
    assert.equal(ids.size, 1);
    const rows = s.db.dump('SELECT COUNT(*) AS n FROM messages WHERE group_id = ? AND client_temp_id = ?', gid, 'dup-burst');
    assert.equal(rows[0].n, 1);
  });
});

describe('admin status + history + RBAC', () => {
  test('non-admin 403 on status/profile/pin; admin succeeds with history+system msg', async () => {
    const s = setup();
    const gid = await createGroup(s.env);

    assert.equal((await req(s.env, `/groups/${gid}/status`, {
      method: 'PUT', headers: asBob(), body: { text: 'hi' },
    })).status, 403);
    assert.equal((await req(s.env, `/groups/${gid}/profile`, {
      method: 'PATCH', headers: asBob(), body: { name: 'Hijacked' },
    })).status, 403);

    const set = await req(s.env, `/groups/${gid}/status`, {
      method: 'PUT', headers: asAlice(), body: { text: 'Focus week' },
    });
    assert.equal(set.status, 200);
    const grp = s.db.dump('SELECT status_text, status_updated_by, status_updated_at FROM groups WHERE id = ?', gid)[0];
    assert.equal(grp.status_text, 'Focus week');
    assert.equal(grp.status_updated_by, 'u-alice');
    assert.ok(grp.status_updated_at);
    const histRows = s.db.dump('SELECT text FROM group_status_history WHERE group_id = ?', gid);
    assert.equal(histRows.length, 1);
    assert.equal(histRows[0].text, 'Focus week');
    const sys = s.db.dump(`SELECT ciphertext, msg_type FROM messages WHERE group_id = ? AND msg_type = 'system' ORDER BY group_seq DESC`, gid);
    assert.ok(sys.some((r) => r.ciphertext.includes('updated the group status')));

    const history = await (await req(s.env, `/groups/${gid}/status/history`, { headers: asBob() })).json();
    assert.equal(history.status.text, 'Focus week');
    assert.equal(history.history.length, 1);
    assert.equal(history.history[0].updated_by_username, 'alice');

    // Pin: bob 403, alice ok.
    const msg = await send(s.env, gid, asAlice(), { ciphertext: 'pin me', client_temp_id: 'pin-1' });
    assert.equal((await req(s.env, `/groups/${gid}/messages/${msg.id}/pin`, {
      method: 'POST', headers: asBob(), body: {},
    })).status, 403);
    const pin = await req(s.env, `/groups/${gid}/messages/${msg.id}/pin`, {
      method: 'POST', headers: asAlice(), body: {},
    });
    assert.equal(pin.status, 200);
    assert.equal((await pin.json()).pinned_message_id, msg.id);

    // Alice renames (onlyAdminsEditInfo defaults true for new groups).
    const patch = await req(s.env, `/groups/${gid}/profile`, {
      method: 'PATCH', headers: asAlice(), body: { name: 'Renamed' },
    });
    assert.equal(patch.status, 200);
    assert.equal((await patch.json()).group.name, 'Renamed');
  });
});

describe('IDOR: non-member locked out of every group endpoint', () => {
  test('third party gets 404 across group routes', async () => {
    const s = setup();
    const gid = await createGroup(s.env);
    const msg = await send(s.env, gid, asAlice(), { ciphertext: 'secret', client_temp_id: 'idor-1' });
    const checks = [
      ['GET', `/groups/${gid}`],
      ['GET', `/groups/${gid}/messages`],
      ['GET', `/groups/${gid}/media?type=images`],
      ['GET', `/groups/${gid}/status/history`],
      ['POST', `/groups/${gid}/messages`],
      ['POST', `/groups/${gid}/read`],
      ['POST', `/groups/${gid}/messages/${msg.id}/reactions`],
      ['POST', `/groups/${gid}/messages/${msg.id}/pin`],
      ['PUT', `/groups/${gid}/status`],
      ['PATCH', `/groups/${gid}/profile`],
      ['POST', `/groups/${gid}/typing`],
      ['POST', `/groups/${gid}/leave`],
    ];
    for (const [method, path] of checks) {
      const res = await req(s.env, path, {
        method, headers: asCarol(), body: method === 'GET' ? undefined : {},
      });
      assert.equal(res.status, 404, `${method} ${path} -> ${res.status}`);
    }
  });
});

describe('group call blocking', () => {
  test('call signaling targeting a group id -> 400 group_calls_unsupported', async () => {
    const s = setup();
    const gid = await createGroup(s.env);
    for (const body of [
      { type: 'call.invite', to: 'bob', room_id: gid, video: true },
      { type: 'call.invite', to: gid, video: false },
      { type: 'call.offer', to: 'bob', room_id: gid, sdp: 'v=0 x' },
    ]) {
      const res = await req(s.env, '/calls/signal', { method: 'POST', headers: asAlice(), body });
      assert.equal(res.status, 400);
      assert.equal((await res.json()).error, 'group_calls_unsupported');
    }
  });
});

describe('last-admin promotion', () => {
  test('owner leaving promotes earliest-joined remaining member to admin', async () => {
    const s = setup();
    const gid = await createGroup(s.env, ['bob', 'carol']);
    const res = await req(s.env, `/groups/${gid}/leave`, { method: 'POST', headers: asAlice(), body: {} });
    assert.equal(res.status, 200);
    const body = await res.json();
    assert.equal(body.promoted_user_id, 'u-bob');
    const bob = s.db.dump('SELECT role FROM group_members WHERE group_id = ? AND user_id = ?', gid, 'u-bob')[0];
    assert.equal(bob.role, 'admin');
    const alice = s.db.dump('SELECT role FROM group_members WHERE group_id = ? AND user_id = ?', gid, 'u-alice');
    assert.equal(alice.length, 0);

    // Bob (now sole admin) leaving promotes carol.
    const res2 = await req(s.env, `/groups/${gid}/leave`, { method: 'POST', headers: asBob(), body: {} });
    assert.equal((await res2.json()).promoted_user_id, 'u-carol');
    const carol = s.db.dump('SELECT role FROM group_members WHERE group_id = ? AND user_id = ?', gid, 'u-carol')[0];
    assert.equal(carol.role, 'admin');
  });
});

describe('reactions, read cursor, typing, media tabs', () => {
  test('reaction toggles, read seq is monotonic, typing never hits D1', async () => {
    const s = setup();
    const gid = await createGroup(s.env);
    const msg = await send(s.env, gid, asAlice(), { ciphertext: 'react to me', client_temp_id: 'rx-1' });

    const on = await (await req(s.env, `/groups/${gid}/messages/${msg.id}/reactions`, {
      method: 'POST', headers: asBob(), body: { emoji: '❤️' },
    })).json();
    assert.equal(on.added, true);
    assert.equal(on.reactions[0].count, 1);
    const off = await (await req(s.env, `/groups/${gid}/messages/${msg.id}/reactions`, {
      method: 'POST', headers: asBob(), body: { emoji: '❤️' },
    })).json();
    assert.equal(off.added, false);
    assert.equal(off.reactions.length, 0);

    await req(s.env, `/groups/${gid}/read`, { method: 'POST', headers: asBob(), body: { seq: msg.group_seq } });
    await req(s.env, `/groups/${gid}/read`, { method: 'POST', headers: asBob(), body: { seq: 0 } });
    const member = s.db.dump('SELECT last_read_seq FROM group_members WHERE group_id = ? AND user_id = ?', gid, 'u-bob')[0];
    assert.equal(member.last_read_seq, msg.group_seq);

    const before = s.db.dump('SELECT COUNT(*) AS n FROM messages WHERE group_id = ?', gid)[0].n;
    const typing = await req(s.env, `/groups/${gid}/typing`, {
      method: 'POST', headers: asBob(), body: { typing: true },
    });
    assert.equal(typing.status, 200);
    await new Promise((r) => setTimeout(r, 10));
    const after = s.db.dump('SELECT COUNT(*) AS n FROM messages WHERE group_id = ?', gid)[0].n;
    assert.equal(after, before, 'typing must never be persisted');
    assert.ok(s.hub.calls.some((cEntry) => cEntry.body?.type === 'group.typing' && cEntry.user === 'u-alice'));
  });

  test('media tabs filter by msg_type/link', async () => {
    const s = setup();
    const gid = await createGroup(s.env);
    await send(s.env, gid, asAlice(), {
      ciphertext: '', client_temp_id: 'm-img', msg_type: 'image',
      attachment: { url: 'https://example.com/a.png', mime: 'image/png' },
    });
    await send(s.env, gid, asAlice(), {
      ciphertext: '', client_temp_id: 'm-gif', msg_type: 'gif',
      attachment: { url: 'https://example.com/a.gif', mime: 'image/gif' },
    });
    await send(s.env, gid, asAlice(), {
      ciphertext: 'see https://example.com/page', client_temp_id: 'm-link', msg_type: 'text',
    });
    const images = await (await req(s.env, `/groups/${gid}/media?type=images`, { headers: asBob() })).json();
    assert.equal(images.messages.length, 1);
    assert.equal(images.messages[0].msg_type, 'image');
    const gifs = await (await req(s.env, `/groups/${gid}/media?type=gifs`, { headers: asBob() })).json();
    assert.equal(gifs.messages.length, 1);
    assert.equal(gifs.messages[0].msg_type, 'gif');
    const links = await (await req(s.env, `/groups/${gid}/media?type=links`, { headers: asBob() })).json();
    assert.equal(links.messages.length, 1);
  });
});

describe('link preview SSRF blocks', () => {
  test('private/loopback/link-local/non-http/non-standard-port URLs -> 400', async () => {
    const s = setup();
    const bad = [
      'http://127.0.0.1/admin',
      'https://192.168.1.1/router',
      'http://169.254.169.254/latest/meta-data/',
      'http://localhost:80/x',
      'http://[::1]/x',
      'ftp://example.com/file',
      'javascript:alert(1)',
      'https://example.com:8080/x',
      'http://10.0.0.5/x',
      'http://100.64.0.1/x',
    ];
    for (const url of bad) {
      const res = await req(s.env, `/link-preview?url=${encodeURIComponent(url)}`, { headers: asAlice() });
      assert.equal(res.status, 400, url);
      const alias = await req(s.env, `/links/preview?url=${encodeURIComponent(url)}`, { headers: asAlice() });
      assert.equal(alias.status, 400, `alias ${url}`);
    }
  });
});

describe('GIF adapter', () => {
  test('defaults to {enabled:false, items:[]} with zero keys; never Tenor', async () => {
    const s = setup();
    const res = await (await req(s.env, '/gifs/trending', { headers: asAlice() })).json();
    assert.deepEqual(res, { enabled: false, items: [] });
    const search = await (await req(s.env, '/gifs/search?q=cats', { headers: asAlice() })).json();
    assert.deepEqual(search, { enabled: false, items: [] });

    assert.equal(resolveGifProvider({}), 'none');
    assert.equal(resolveGifProvider({ GIF_PROVIDER: 'tenor', GIF_API_KEY: 'k' }), 'none');
    let called = false;
    const out = await fetchGifs({}, { fetchImpl: async () => { called = true; throw new Error('nope'); } });
    assert.deepEqual(out, { enabled: false, items: [] });
    assert.equal(called, false, 'no provider -> no network call');
  });
});
