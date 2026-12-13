// Canonical alias delivery: a message from Gaurav-x111 to andsnap must be
// stored under canonical users.id values, pushed to the recipient's hub,
// returned by GET /messages/:peer under any alias/case, and flipped to
// 'delivered' (with a message.status push to the sender) on fetch — even
// for legacy rows written under github_id/username aliases.
import { test, describe } from 'node:test';
import assert from 'node:assert/strict';

import app from './.bundle/app.mjs';
import {
  createTestDb, createFakeUserHub, makeEnv, seedUser, fakeCtx, craftJwt,
} from './helpers.mjs';

function setup() {
  const db = createTestDb();
  const hub = createFakeUserHub();
  seedUser(db, { id: 'u-gaurav', githubId: 1111, username: 'Gaurav-x111' });
  seedUser(db, { id: 'u-andsnap', githubId: 2222, username: 'andsnap' });
  const env = makeEnv(db, hub, { MOCK_MODE: 'false' });
  return { db, hub, env };
}

const asGaurav = () => ({ Authorization: `Bearer ${craftJwt({ sub: 'Gaurav-x111', github_id: 1111 })}` });
const asAndsnap = () => ({ Authorization: `Bearer ${craftJwt({ sub: 'andsnap', github_id: 2222 })}` });

let envRef;
function req(path, { headers = {}, method = 'GET', body } = {}) {
  return app.request(path, {
    method,
    headers: { ...(body ? { 'Content-Type': 'application/json' } : {}), ...headers },
    body: body ? JSON.stringify(body) : undefined,
  }, envRef, fakeCtx().ctx);
}

describe('canonical alias message delivery (Gaurav-x111 <-> andsnap)', () => {
  test('POST with upper-case alias stores canonical ids and pushes to recipient hub', async () => {
    const s = setup(); envRef = s.env;
    const res = await req('/messages', {
      method: 'POST', headers: asGaurav(),
      body: { recipient_username: 'ANDSNAP', ciphertext: 'hello alias', nonce: 'n', client_message_id: 'c-alias-1' },
    });
    assert.equal(res.status, 201);
    const body = await res.json();
    assert.equal(body.message.sender_id, 'u-gaurav');
    assert.equal(body.message.recipient_id, 'u-andsnap');
    assert.equal(body.message.recipient_username, 'andsnap');
    const push = s.hub.calls.find((c) => c.body?.type === 'message.new');
    assert.ok(push, 'recipient hub received message.new');
    assert.equal(push.user, 'u-andsnap');
  });

  test('POST addressed by github_id resolves to canonical recipient', async () => {
    const s = setup(); envRef = s.env;
    const res = await req('/messages', {
      method: 'POST', headers: asGaurav(),
      body: { recipient_id: '2222', ciphertext: 'by github id', nonce: 'n' },
    });
    assert.equal(res.status, 201);
    const body = await res.json();
    assert.equal(body.message.recipient_id, 'u-andsnap');
    assert.equal(body.message.status, 'sent');
  });

  test('legacy alias row is returned regardless of alias/case and flips to delivered', async () => {
    const s = setup(); envRef = s.env;
    // Legacy row: sender/recipient ids carry aliases, not canonical uuids.
    s.db.prepare(
      `INSERT INTO messages (id, client_message_id, sender_id, sender_username, recipient_id, recipient_username, ciphertext, nonce, kind, status, created_at)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
    ).bind('legacy-1', 'c-legacy-1', '1111', 'Gaurav-x111', 'ANDSNAP', 'andsnap', 'legacy body', 'n', 'msg', 'sent', Date.now()).run();
    s.hub.calls.length = 0;
    const got = await req('/messages/GAURAV-X111', { headers: asAndsnap() });
    assert.equal(got.status, 200);
    const gotBody = await got.json();
    assert.equal(gotBody.messages.length, 1);
    assert.equal(gotBody.messages[0].ciphertext, 'legacy body');
    assert.equal(gotBody.messages[0].status, 'delivered');
    const statusPush = s.hub.calls.find((c) => c.body?.type === 'message.status');
    assert.ok(statusPush, 'sender canonical hub got message.status');
    assert.equal(statusPush.user, 'u-gaurav');
    assert.equal(statusPush.body.status, 'delivered');
    const stored = s.db.dump('SELECT status, recipient_id FROM messages WHERE id = ?', 'legacy-1')[0];
    assert.equal(stored.status, 'delivered');
    assert.equal(stored.recipient_id, 'u-andsnap');
  });

  test('bidirectional: reply from andsnap (lowercase JWT sub) reaches Gaurav-x111', async () => {
    const s = setup(); envRef = s.env;
    const res = await req('/messages', {
      method: 'POST', headers: asAndsnap(),
      body: { recipient_username: 'gaurav-x111', ciphertext: 'reply back', nonce: 'n' },
    });
    assert.equal(res.status, 201);
    const body = await res.json();
    assert.equal(body.message.sender_id, 'u-andsnap');
    assert.equal(body.message.recipient_id, 'u-gaurav');
    const got = await (await req('/messages/andsnap', { headers: asGaurav() })).json();
    assert.equal(got.messages.length, 1);
    assert.equal(got.messages[0].status, 'delivered');
  });
});
