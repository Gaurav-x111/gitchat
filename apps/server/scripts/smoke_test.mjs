// apps/server/scripts/smoke_test.mjs
// End-to-end verification of every Phase 2 Worker endpoint.
// Usage: node scripts/smoke_test.mjs  (starts `wrangler dev` when needed)

import { spawn } from 'node:child_process';
import assert from 'node:assert/strict';

const BASE = process.env.SMOKE_BASE_URL ?? 'http://localhost:8787';
const WEBHOOK_SECRET = process.env.GITHUB_WEBHOOK_SECRET ?? 'test-webhook-secret';
const MAX_PQ_KEY_CHARS = 4 * 1024;
const MAX_INBOX_CHARS = 32 * 1024;
let child = null;

async function ping() {
  try {
    const res = await fetch(`${BASE}/health`, { signal: AbortSignal.timeout(2000) });
    return res.ok;
  } catch {
    return false;
  }
}

async function startServer() {
  if (await ping()) return;
  console.log('Starting wrangler dev...');
  child = spawn('npx', ['wrangler', 'dev', '--port', '8787', '--local'], {
    cwd: process.cwd(),
    stdio: 'inherit',
  });
  for (let i = 0; i < 60; i++) {
    await new Promise((r) => setTimeout(r, 1000));
    if (await ping()) return;
  }
  throw new Error('wrangler dev did not become ready');
}

async function call(method, path, { body, headers = {}, raw = false } = {}) {
  const response = await fetch(`${BASE}${path}`, {
    method,
    headers: {
      ...(body !== undefined && !raw ? { 'Content-Type': 'application/json' } : {}),
      ...headers,
    },
    body: body === undefined ? undefined : raw ? body : JSON.stringify(body),
    signal: AbortSignal.timeout(15000),
  });
  const text = await response.text();
  let data;
  try {
    data = JSON.parse(text);
  } catch {
    data = text;
  }
  return { status: response.status, data };
}

function ok(label, condition, detail = '') {
  assert.ok(condition, `${label} failed ${detail}`);
  console.log(`  ok  ${label}`);
}

async function sign(payload) {
  const key = await crypto.subtle.importKey(
    'raw',
    new TextEncoder().encode(WEBHOOK_SECRET),
    { name: 'HMAC', hash: 'SHA-256' },
    false,
    ['sign'],
  );
  const digest = await crypto.subtle.sign('HMAC', key, new TextEncoder().encode(payload));
  return `sha256=${[...new Uint8Array(digest)].map((b) => b.toString(16).padStart(2, '0')).join('')}`;
}

async function main() {
  await startServer();

  console.log('health');
  let r = await call('GET', '/health');
  ok('GET /health', r.status === 200 && r.data.ok === true);

  console.log('auth & phonebook');
  const login = (username) => call('POST', '/auth/github', { body: { username } });
  const alice = await login('alice');
  const bob = await login('bob');
  ok('POST /auth/github (dev user alice)', alice.status === 200 && alice.data.user.username === 'alice');
  ok('POST /auth/github (dev user bob)', bob.status === 200 && bob.data.user.username === 'bob');

  const pqKey = (username) => Buffer.from(`mlkem768-public-key-${username}`).toString('base64');
  const node = (username, id, mlkem = pqKey(username)) => call('PUT', '/users/node', {
    body: {
      username,
      iroh_node_id: id,
      x25519_public_key_b64: Buffer.from(`key-${username}`).toString('base64'),
      mlkem768_public_key_b64: mlkem,
    },
    headers: { 'X-User-Id': username },
  });
  ok('PUT /users/node (alice)', (await node('alice', 'node-alice')).data.success === true);
  ok('PUT /users/node (bob)', (await node('bob', 'node-bob')).data.success === true);
  r = await call('GET', '/users/alice', { headers: { 'X-User-Id': 'bob' } });
  ok('GET /users/:username', r.status === 200 && r.data.user.iroh_node_id === 'node-alice' && r.data.user.x25519_public_key_b64 === Buffer.from('key-alice').toString('base64'));
  ok('GET /users/:username returns ML-KEM-768 key', r.data.user.mlkem768_public_key_b64 === pqKey('alice'));
  r = await call('PUT', '/users/node', {
    body: {
      username: 'alice',
      iroh_node_id: 'node-alice',
      x25519_public_key_b64: Buffer.from('key-alice').toString('base64'),
      mlkem768_public_key_b64: 'A'.repeat(MAX_PQ_KEY_CHARS + 1),
    },
    headers: { 'X-User-Id': 'alice' },
  });
  ok('PUT /users/node rejects oversized ML-KEM key', r.status === 400);

  console.log('offline inbox');
  const envelope = { epk: 'epk', nonce: 'nonce', ciphertext: 'cipher' };
  r = await call('POST', '/inbox', {
    body: {
      recipient_username: 'bob',
      sender_username: 'alice',
      ciphertext: JSON.stringify(envelope),
      nonce: 'n1',
    },
    headers: { 'X-User-Id': 'alice' },
  });
  const messageId = r.data.message_id;
  ok('POST /inbox', r.status === 201 && !!messageId);

  const pqEnvelope = {
    v: 2,
    alg: 'X25519-MLKEM768-ChaCha20Poly1305',
    epk: Buffer.from('ephemeral-x25519').toString('base64'),
    pq_ct: Buffer.from('mlkem-ciphertext').toString('base64'),
    nonce: Buffer.from('nonce12bytes').toString('base64'),
    ct: Buffer.from('sealed').toString('base64'),
  };
  r = await call('POST', '/inbox', {
    body: {
      recipient_username: 'bob',
      sender_username: 'alice',
      ciphertext: JSON.stringify(pqEnvelope),
      nonce: 'n2',
    },
    headers: { 'X-User-Id': 'alice' },
  });
  const pqMessageId = r.data.message_id;
  ok('POST /inbox accepts v2 hybrid PQ envelope', r.status === 201 && !!pqMessageId);

  r = await call('POST', '/inbox', {
    body: {
      recipient_username: 'bob',
      sender_username: 'alice',
      ciphertext: 'A'.repeat(MAX_INBOX_CHARS + 1),
      nonce: 'n3',
    },
    headers: { 'X-User-Id': 'alice' },
  });
  ok('POST /inbox rejects payload over 32 KB', r.status === 413);

  r = await call('GET', '/inbox?username=bob', { headers: { 'X-User-Id': 'bob' } });
  ok('GET /inbox', r.status === 200 && r.data.messages.some((m) => m.id === messageId));
  r = await call('DELETE', '/inbox/ack', {
    body: { ids: [messageId, pqMessageId] },
    headers: { 'X-User-Id': 'bob' },
  });
  ok('DELETE /inbox/ack', r.status === 200 && r.data.removed === 2);
  r = await call('GET', '/inbox?username=bob', { headers: { 'X-User-Id': 'bob' } });
  ok('ACK hard-deletes payload', r.data.messages.every((m) => m.id !== messageId && m.id !== pqMessageId));

  console.log('groups');
  r = await call('POST', '/groups', {
    body: {
      name: 'core-team',
      created_by: 'alice',
      members: ['bob'],
      linked_repo: 'octo/demo',
    },
    headers: { 'X-User-Id': 'alice' },
  });
  const groupId = r.data.group_id;
  ok('POST /groups', r.status === 201 && !!groupId);
  r = await call('GET', '/groups?username=bob', { headers: { 'X-User-Id': 'bob' } });
  ok('GET /groups', r.data.groups.some((g) => g.id === groupId));
  r = await call('POST', `/groups/${groupId}/members`, {
    body: { username: 'carol', role: 'member' },
    headers: { 'X-User-Id': 'alice' },
  });
  ok('POST /groups/:id/members', r.data.group?.members?.some((m) => m.username === 'carol'));

  console.log('github webhook');
  const eventBody = JSON.stringify({
    event: 'push',
    repository: { full_name: 'octo/demo' },
    ref: 'refs/heads/main',
    pusher: { name: 'alice' },
    commits: [{ id: 'abc' }],
  });
  const signature = await sign(eventBody);
  r = await call('POST', '/webhooks/github', {
    body: eventBody,
    raw: true,
    headers: { 'X-Hub-Signature-256': signature, 'X-GitHub-Event': 'push' },
  });
  ok('POST /webhooks/github (valid HMAC)', r.status === 200 && r.data.verified === true && r.data.delivered >= 2, JSON.stringify(r.data));
  ok('bot card formatting', String(r.data.card).includes('Push'));
  r = await call('POST', '/webhooks/github', {
    body: eventBody,
    raw: true,
    headers: { 'X-Hub-Signature-256': 'sha256=deadbeef' },
  });
  ok('POST /webhooks/github rejects bad HMAC', r.status === 401);

  console.log('explore');
  r = await call('POST', '/explore/posts', {
    body: { author_username: 'alice', body: 'Hello @bob from smoke test' },
    headers: { 'X-User-Id': 'alice' },
  });
  const postId = r.data.post_id;
  ok('POST /explore/posts', r.status === 201 && !!postId);
  r = await call('GET', '/explore/posts?username=alice');
  ok('GET /explore/posts', r.data.posts.some((p) => p.id === postId));
  r = await call('POST', `/explore/posts/${postId}/like`, {
    body: { username: 'bob', liked: true },
    headers: { 'X-User-Id': 'bob' },
  });
  ok('POST /explore/posts/:id/like', r.data.liked === true);
  r = await call('POST', `/explore/posts/${postId}/comments`, {
    body: { author_username: 'bob', body: 'Nice @alice' },
    headers: { 'X-User-Id': 'bob' },
  });
  ok('POST /explore/posts/:id/comments', r.status === 201);
  r = await call('GET', `/explore/posts/${postId}/comments`);
  ok('GET /explore/posts/:id/comments', r.data.comments.length >= 1);
  r = await call('GET', `/explore/posts/${postId}`);
  ok('GET /explore/posts/:id', r.data.post?.id === postId);
  r = await call('POST', '/explore/unfurl', {
    body: { url: 'https://example.com' },
    headers: { 'X-User-Id': 'alice' },
  });
  ok('POST /explore/unfurl', r.status === 200 && r.data.url === 'https://example.com');
  r = await call('GET', '/explore/mentions?username=bob', { headers: { 'X-User-Id': 'bob' } });
  ok('GET /explore/mentions', r.data.mentions.some((m) => m.post_id === postId));
  r = await call('GET', '/ws/call/smoke-room');
  ok('GET /ws/call/:roomId routed to CallRoom', r.status === 426);

  console.log('\nAll server smoke checks passed.');
}

main()
  .catch((error) => {
    console.error('\nSmoke test FAILED:', error.message);
    process.exitCode = 1;
  })
  .finally(() => {
    if (child) child.kill('SIGTERM');
    setTimeout(() => process.exit(process.exitCode ?? 0), 250).unref();
  });
