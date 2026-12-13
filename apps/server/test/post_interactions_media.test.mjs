// Post interactions: like persistence across feed reload (canonical ids),
// DELETE unlike, comment media + counts surviving on GET /posts, and the
// /media/upload -> /media/:id round-trip.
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
  const env = makeEnv(db, hub, { MOCK_MODE: 'false' });
  return { db, hub, env };
}

const asAlice = () => ({ Authorization: `Bearer ${craftJwt({ sub: 'alice', github_id: 1001 })}` });
const asBob = () => ({ Authorization: `Bearer ${craftJwt({ sub: 'BOB', github_id: 1002 })}` });

let envRef;
function req(path, { headers = {}, method = 'GET', body } = {}) {
  return app.request(path, {
    method,
    headers: { ...(body ? { 'Content-Type': 'application/json' } : {}), ...headers },
    body: body ? JSON.stringify(body) : undefined,
  }, envRef, fakeCtx().ctx);
}

async function makePost() {
  const res = await req('/explore/posts', {
    method: 'POST', headers: asAlice(), body: { body: 'hello feed' },
  });
  assert.equal(res.status, 201);
  return (await res.json()).post;
}

describe('post likes persist across GET /posts reload', () => {
  test('like via /posts/:id/like shows likesCount/likedByMe on reload; DELETE unlikes', async () => {
    const s = setup(); envRef = s.env;
    const post = await makePost();

    const liked = await req(`/posts/${post.id}/like`, {
      method: 'POST', headers: asBob(), body: { liked: true },
    });
    assert.equal(liked.status, 200);
    const likedBody = await liked.json();
    assert.equal(likedBody.liked, true);
    assert.equal(likedBody.likesCount, 1);

    // Reload the feed as bob (JWT sub in different case): counts survive.
    const feed = await (await req('/explore/posts', { headers: asBob() })).json();
    const reloaded = feed.posts.find((p) => p.id === post.id);
    assert.equal(reloaded.likesCount, 1);
    assert.equal(reloaded.likes_count, 1);
    assert.equal(reloaded.likedByMe, true);
    assert.equal(reloaded.liked_by_me, true);

    // Alice sees the count but not likedByMe.
    const aliceFeed = await (await req('/posts', { headers: asAlice() })).json();
    const forAlice = aliceFeed.posts.find((p) => p.id === post.id);
    assert.equal(forAlice.likesCount, 1);
    assert.equal(forAlice.likedByMe, false);

    const unliked = await req(`/posts/${post.id}/like`, { method: 'DELETE', headers: asBob() });
    assert.equal(unliked.status, 200);
    const unlikedBody = await unliked.json();
    assert.equal(unlikedBody.liked, false);
    assert.equal(unlikedBody.likesCount, 0);
    const after = await (await req('/explore/posts', { headers: asBob() })).json();
    assert.equal(after.posts.find((p) => p.id === post.id).likesCount, 0);
  });
});

describe('comment media + counts', () => {
  test('POST comment with media returns media fields and commentsCount on GET /posts', async () => {
    const s = setup(); envRef = s.env;
    const post = await makePost();

    const created = await req(`/posts/${post.id}/comments`, {
      method: 'POST', headers: asBob(),
      body: { body: 'look at this', mediaUrl: '/media/abc123', mediaType: 'image', mediaName: 'shot.png' },
    });
    assert.equal(created.status, 201);
    const createdBody = await created.json();
    assert.equal(createdBody.commentsCount, 1);
    assert.equal(createdBody.comment.media_url, '/media/abc123');
    assert.equal(createdBody.comment.mediaType, 'image');
    assert.equal(createdBody.comment.media_name, 'shot.png');

    const feed = await (await req('/explore/posts', { headers: asAlice() })).json();
    const reloaded = feed.posts.find((p) => p.id === post.id);
    assert.equal(reloaded.commentsCount, 1);
    assert.equal(reloaded.comments_count, 1);

    const list = await (await req(`/explore/posts/${post.id}/comments`)).json();
    assert.equal(list.comments.length, 1);
    assert.equal(list.comments[0].mediaUrl, '/media/abc123');
    assert.equal(list.comments[0].media_type, 'image');
  });

  test('media-only comment (empty body) is accepted; empty everything is rejected', async () => {
    const s = setup(); envRef = s.env;
    const post = await makePost();
    const ok = await req(`/explore/posts/${post.id}/comments`, {
      method: 'POST', headers: asAlice(),
      body: { body: '', media_url: '/media/x1', media_type: 'gif' },
    });
    assert.equal(ok.status, 201);
    const bad = await req(`/explore/posts/${post.id}/comments`, {
      method: 'POST', headers: asAlice(), body: { body: '  ' },
    });
    assert.equal(bad.status, 400);
  });
});

describe('media upload + serve', () => {
  test('POST /media/upload stores and GET /media/:id streams bytes with immutable cache', async () => {
    const s = setup(); envRef = s.env;
    const pngMagic = Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);
    const payload = Buffer.concat([pngMagic, Buffer.from('fake-png-bytes')]).toString('base64');
    const up = await req('/media/upload', {
      method: 'POST', headers: asBob(),
      body: { dataBase64: payload, contentType: 'image/png', fileName: 'a.png' },
    });
    assert.equal(up.status, 201);
    const upBody = await up.json();
    assert.equal(upBody.ok, true);
    assert.match(upBody.url, /^\/media\//);
    assert.equal(upBody.mediaType, 'image');

    const got = await req(upBody.url);
    assert.equal(got.status, 200);
    assert.equal(got.headers.get('content-type'), 'image/png');
    assert.match(got.headers.get('cache-control') ?? '', /max-age=31536000/);
    const raw = Buffer.from(await got.arrayBuffer());
    assert.equal(raw[0], 0x89);
    assert.ok(raw.toString('utf8').includes('fake-png-bytes'));
  });

  test('upload requires auth and rejects >4MB payloads', async () => {
    const s = setup(); envRef = s.env;
    const payload = Buffer.from('x').toString('base64');
    const unauth = await req('/media/upload', {
      method: 'POST', body: { dataBase64: payload, contentType: 'image/png' },
    });
    assert.equal(unauth.status, 401);
    const huge = Buffer.alloc(5 * 1024 * 1024, 65).toString('base64');
    const tooBig = await req('/media/upload', {
      method: 'POST', headers: asAlice(),
      body: { dataBase64: huge, contentType: 'image/png' },
    });
    assert.equal(tooBig.status, 413);
  });
});
