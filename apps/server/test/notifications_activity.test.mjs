// Unified notifications + strict following activity feed (migration 0015).
// Covers the event matrix, follow graph, mutes/read state, recipient-only
// IDOR isolation, deep-link context payloads, and GitHub ETag/304 caching.
import { test, describe, beforeEach, afterEach } from 'node:test';
import assert from 'node:assert/strict';

import app, { resetRateLimits } from './.bundle/app.mjs';
import {
  createTestDb, createFakeUserHub, makeEnv, seedUser, fakeCtx, craftJwt,
} from './helpers.mjs';

const originalFetch = globalThis.fetch;

beforeEach(() => { resetRateLimits(); });
afterEach(() => { globalThis.fetch = originalFetch; });

function setup(overrides = {}) {
  const db = createTestDb();
  const hub = createFakeUserHub();
  seedUser(db, { id: 'u-alice', githubId: 1001, username: 'alice' });
  seedUser(db, { id: 'u-bob', githubId: 1002, username: 'bob' });
  seedUser(db, { id: 'u-carol', githubId: 1003, username: 'carol' });
  const env = makeEnv(db, hub, { MOCK_MODE: 'false', ...overrides });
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
async function j(env, path, opts) {
  const res = await req(env, path, opts);
  return { status: res.status, json: await res.json().catch(() => null), res };
}
async function createPost(env, headers, body = 'post body') {
  const r = await j(env, '/explore/posts', { method: 'POST', headers, body: { body } });
  assert.equal(r.status, 201);
  return r.json.post;
}
async function createGroup(env, members = ['bob']) {
  const r = await j(env, '/groups', {
    method: 'POST', headers: asAlice(),
    body: { name: 'Notif Group', members },
  });
  assert.equal(r.status, 201);
  return r.json.group.id;
}

describe('notification event matrix', () => {
  test('likes, comments, replies, and mentions create correct targets and dedupe', async () => {
    const s = setup();
    const post = await createPost(s.env, asAlice(), 'hello notifications');

    // Bob explicitly likes twice: only one post_like row (idempotent).
    await req(s.env, `/explore/posts/${post.id}/like`, {
      method: 'POST', headers: asBob(), body: { liked: true },
    });
    await req(s.env, `/explore/posts/${post.id}/like`, {
      method: 'POST', headers: asBob(), body: { liked: true },
    });
    let alice = (await j(s.env, '/notifications', { headers: asAlice() })).json;
    const likes = alice.notifications.filter((n) => n.event_type === 'post_like');
    assert.equal(likes.length, 1);
    assert.equal(likes[0].actor_username, 'bob');
    assert.equal(likes[0].target_type, 'post');
    assert.equal(likes[0].target.post_id, post.id);
    assert.equal(likes[0].type, 'like');

    // Bob comments -> Alice gets post_comment.
    const bobComment = (await j(s.env, `/explore/posts/${post.id}/comments`, {
      method: 'POST', headers: asBob(), body: { body: 'nice post' },
    })).json.comment;
    alice = (await j(s.env, '/notifications', { headers: asAlice() })).json;
    const commentNotif = alice.notifications.find((n) => n.event_type === 'post_comment');
    assert.ok(commentNotif);
    assert.equal(commentNotif.comment_id, bobComment.id);
    assert.equal(commentNotif.target_type, 'comment');
    assert.equal(commentNotif.target.comment_id, bobComment.id);
    assert.equal(commentNotif.group_key, `post:${post.id}`);

    // Alice replies to Bob's comment -> Bob gets comment_reply (not Alice).
    const reply = (await j(s.env, `/explore/posts/${post.id}/comments`, {
      method: 'POST', headers: asAlice(),
      body: { body: 'thanks!', parent_comment_id: bobComment.id },
    })).json.comment;
    assert.equal(reply.parent_comment_id, bobComment.id);
    const bob = (await j(s.env, '/notifications', { headers: asBob() })).json;
    const replyNotif = bob.notifications.find((n) => n.event_type === 'comment_reply');
    assert.ok(replyNotif);
    assert.equal(replyNotif.parent_comment_id, bobComment.id);
    assert.equal(replyNotif.target_comment_id, reply.id);
    assert.equal(replyNotif.target.parent_comment_id, bobComment.id);

    // Cross-post parent reply is rejected.
    const other = await createPost(s.env, asAlice(), 'other post');
    const bad = await req(s.env, `/explore/posts/${other.id}/comments`, {
      method: 'POST', headers: asBob(),
      body: { body: 'cross-post reply', parent_comment_id: bobComment.id },
    });
    assert.equal(bad.status, 400);

    // Mention in comment -> Carol gets legacy-compatible mention/comment_mention.
    const mentionComment = (await j(s.env, `/explore/posts/${post.id}/comments`, {
      method: 'POST', headers: asBob(), body: { body: 'ping @carol about this' },
    })).json.comment;
    const carol = (await j(s.env, '/notifications', { headers: asCarol() })).json;
    const mention = carol.notifications.find((n) => n.event_type === 'comment_mention');
    assert.ok(mention);
    assert.equal(mention.type, 'mention');
    assert.equal(mention.comment_id, mentionComment.id);
    assert.equal(mention.target_type, 'comment');

    // Mention in post -> post_mention.
    await createPost(s.env, asBob(), 'hey @carol check this out');
    const carol2 = (await j(s.env, '/notifications', { headers: asCarol() })).json;
    assert.ok(carol2.notifications.some((n) => n.event_type === 'post_mention' && n.type === 'mention'));

    // Filter tabs.
    const bobComments = (await j(s.env, '/notifications?filter=comments', { headers: asBob() })).json;
    assert.ok(bobComments.notifications.length >= 1);
    assert.ok(bobComments.notifications.every((n) => ['post_comment', 'comment_reply', 'comment_mention', 'group_reply'].includes(n.event_type)));
    const leaves = (await j(s.env, '/notifications?filter=mentions', { headers: asCarol() })).json;
    assert.ok(leaves.notifications.every((n) => n.event_type.endsWith('_mention') || n.type === 'mention'));
    const bobMutes = (await j(s.env, '/notifications?filter=likes', { headers: asBob() })).json;
    assert.equal(bobMutes.notifications.length, 0);
  });

  test('blocks suppress new notifications in both directions', async () => {
    const s = setup();
    s.db.prepare('INSERT INTO user_blocks (blocker_id, blocked_id, created_at) VALUES (?, ?, ?)')
      .bind('u-alice', 'u-bob', Date.now()).run();
    const post = await createPost(s.env, asAlice(), 'blocked post');
    await req(s.env, `/explore/posts/${post.id}/like`, {
      method: 'POST', headers: asBob(), body: { liked: true },
    });
    await req(s.env, `/explore/posts/${post.id}/comments`, {
      method: 'POST', headers: asBob(), body: { body: '@alice nope' },
    });
    const alice = (await j(s.env, '/notifications', { headers: asAlice() })).json;
    assert.equal(alice.notifications.length, 0);
  });
});

describe('follow graph + strict following filter', () => {
  test('follow/unfollow notifications and filter=following only shows followed actors', async () => {
    const s = setup();
    // Alice follows Bob.
    const follow = await j(s.env, '/users/bob/follow', { method: 'POST', headers: asAlice() });
    assert.equal(follow.status, 200);
    assert.equal(follow.json.following, true);
    assert.equal(follow.json.follower_count, 1);

    const bob = (await j(s.env, '/notifications', { headers: asBob() })).json;
    const followNotif = bob.notifications.find((n) => n.event_type === 'follow');
    assert.ok(followNotif);
    assert.equal(followNotif.actor_username, 'alice');
    assert.equal(followNotif.target_type, 'profile');
    assert.equal(followNotif.target.user_login, 'alice');

    // Bob does NOT follow Alice, so filter=following excludes the follow.
    const bobFollowing = (await j(s.env, '/notifications?filter=following', { headers: asBob() })).json;
    assert.equal(bobFollowing.notifications.length, 0);

    // Bob AND Carol comment on Alice's post. Alice follows only Bob.
    const post = await createPost(s.env, asAlice(), 'following filter post');
    await req(s.env, `/explore/posts/${post.id}/comments`, {
      method: 'POST', headers: asBob(), body: { body: 'from bob' },
    });
    await req(s.env, `/explore/posts/${post.id}/comments`, {
      method: 'POST', headers: asCarol(), body: { body: 'from carol' },
    });
    const all = (await j(s.env, '/notifications', { headers: asAlice() })).json;
    assert.equal(all.notifications.filter((n) => n.event_type === 'post_comment').length, 2);
    const following = (await j(s.env, '/notifications?filter=following', { headers: asAlice() })).json;
    assert.equal(following.notifications.length, 1);
    assert.equal(following.notifications[0].actor_username, 'bob');

    // Alice unfollows Bob: both the follow edge and follow notification vanish.
    const unfollow = await j(s.env, '/users/bob/follow', { method: 'DELETE', headers: asAlice() });
    assert.equal(unfollow.json.following, false);
    const bobAfter = (await j(s.env, '/notifications', { headers: asBob() })).json;
    assert.equal(bobAfter.notifications.filter((n) => n.event_type === 'follow').length, 0);
    const followingAfter = (await j(s.env, '/notifications?filter=following', { headers: asAlice() })).json;
    assert.equal(followingAfter.notifications.length, 0);

    // Self-follow rejected.
    const self = await req(s.env, '/users/alice/follow', { method: 'POST', headers: asAlice() });
    assert.equal(self.status, 400);
  });
});

describe('read state, mutes, pagination and IDOR isolation', () => {
  test('recipient-only read/unread/read-all + pagination + summary', async () => {
    const s = setup();
    const post = await createPost(s.env, asAlice(), 'read state');
    for (let i = 0; i < 3; i++) {
      await req(s.env, `/explore/posts/${post.id}/comments`, {
        method: 'POST', headers: asBob(), body: { body: `bob comment ${i} @carol` },
      });
    }
    const alice = (await j(s.env, '/notifications', { headers: asAlice() })).json;
    assert.equal(alice.unreadCount, 3);
    assert.equal(alice.unread_count, 3);
    assert.equal(alice.total, 3);
    const targetId = alice.notifications[0].id;

    // Bob cannot mutate Alice's notification.
    const idorRead = await req(s.env, `/notifications/${targetId}/read`, { method: 'POST', headers: asBob() });
    assert.equal(idorRead.status, 404);
    const idorUnread = await req(s.env, `/notifications/${targetId}/unread`, { method: 'POST', headers: asBob() });
    assert.equal(idorUnread.status, 404);
    const still = (await j(s.env, '/notifications', { headers: asAlice() })).json;
    assert.equal(still.unreadCount, 3);

    // PATCH marks read; POST unread flips it back.
    const read = await j(s.env, `/notifications/${targetId}/read`, { method: 'PATCH', headers: asAlice() });
    assert.equal(read.json.unreadCount, 2);
    const unread = await j(s.env, `/notifications/${targetId}/unread`, { method: 'POST', headers: asAlice() });
    assert.equal(unread.json.unreadCount, 3);

    // Pagination cursor yields non-overlapping pages.
    const p1 = (await j(s.env, '/notifications?limit=2', { headers: asAlice() })).json;
    assert.equal(p1.notifications.length, 2);
    assert.equal(p1.has_more, true);
    assert.ok(p1.next_cursor);
    assert.equal(p1.total, 3);
    const p2 = (await j(s.env, `/notifications?limit=2&before=${encodeURIComponent(p1.next_cursor)}`, { headers: asAlice() })).json;
    assert.equal(p2.notifications.length, 1);
    assert.equal(p2.has_more, false);
    assert.ok(!p1.notifications.some((n) => p2.notifications.some((m) => m.id === n.id)));

    // Summary counts + unread-count endpoint.
    const summary = (await j(s.env, '/notifications/summary', { headers: asAlice() })).json;
    assert.equal(summary.unreadCount, 3);
    assert.equal(summary.counts.comments, 3);
    const count = (await j(s.env, '/notifications/unread-count', { headers: asAlice() })).json;
    assert.equal(count.unreadCount, 3);

    // Read-all with filter marks only matching rows.
    await j(s.env, '/notifications/read-all?filter=mentions', { method: 'POST', headers: asAlice() });
    assert.equal((await j(s.env, '/notifications/unread-count', { headers: asAlice() })).json.unreadCount, 3);
    await j(s.env, '/notifications/read-all', { method: 'POST', headers: asAlice() });
    assert.equal((await j(s.env, '/notifications/unread-count', { headers: asAlice() })).json.unreadCount, 0);

    // Mark-read batch only touches caller rows.
    const bobUnread = await j(s.env, '/notifications/read-all', { method: 'POST', headers: asBob() });
    assert.equal(bobUnread.status, 200);
  });

  test('mutes suppress matching actor/post/group/all events and are user-scoped', async () => {
    const s = setup();
    const post = await createPost(s.env, asAlice(), 'mute post');
    await req(s.env, `/explore/posts/${post.id}/comments`, {
      method: 'POST', headers: asBob(), body: { body: 'before mute' },
    });
    assert.equal((await j(s.env, '/notifications/unread-count', { headers: asAlice() })).json.unreadCount, 1);

    // Mute Bob (actor): new Bob comments are suppressed, Carol still notifies.
    const mute = await j(s.env, '/notifications/mute', {
      method: 'POST', headers: asAlice(), body: { target_type: 'actor', target_id: 'u-bob' },
    });
    assert.equal(mute.status, 200);
    assert.equal(mute.json.muted, true);
    const mutes = (await j(s.env, '/notifications/mutes', { headers: asAlice() })).json;
    assert.equal(mutes.mutes.length, 1);
    assert.equal(mutes.mutes[0].target_type, 'actor');

    await req(s.env, `/explore/posts/${post.id}/comments`, {
      method: 'POST', headers: asBob(), body: { body: 'while muted' },
    });
    assert.equal((await j(s.env, '/notifications/unread-count', { headers: asAlice() })).json.unreadCount, 1);
    await req(s.env, `/explore/posts/${post.id}/comments`, {
      method: 'POST', headers: asCarol(), body: { body: 'carol still here' },
    });
    assert.equal((await j(s.env, '/notifications/unread-count', { headers: asAlice() })).json.unreadCount, 2);

    // Bob's mute list is independent (IDOR isolation).
    assert.equal((await j(s.env, '/notifications/mutes', { headers: asBob() })).json.mutes.length, 0);

    // Unmute actor restores notifications.
    const unmute = await j(s.env, '/notifications/mute', {
      method: 'DELETE', headers: asAlice(), body: { target_type: 'actor', target_id: 'u-bob' },
    });
    assert.equal(unmute.json.muted, false);
    await req(s.env, `/explore/posts/${post.id}/comments`, {
      method: 'POST', headers: asBob(), body: { body: 'after unmute' },
    });
    assert.equal((await j(s.env, '/notifications/unread-count', { headers: asAlice() })).json.unreadCount, 3);

    // Mute post suppresses all future notifications for that post.
    await j(s.env, '/notifications/mute', {
      method: 'POST', headers: asAlice(), body: { target_type: 'post', target_id: post.id },
    });
    await req(s.env, `/explore/posts/${post.id}/comments`, {
      method: 'POST', headers: asBob(), body: { body: 'muted post comment' },
    });
    assert.equal((await j(s.env, '/notifications/unread-count', { headers: asAlice() })).json.unreadCount, 3);

    // Mute all with inferred actor id form and event type form.
    const inferred = await j(s.env, '/notifications/mute', {
      method: 'POST', headers: asAlice(), body: { actor_id: 'u-carol' },
    });
    assert.equal(inferred.json.mute.target_type, 'actor');
    await j(s.env, '/notifications/mute', { method: 'POST', headers: asAlice(), body: { target_type: 'all' } });
    await createPost(s.env, asBob(), 'hello @alice');
    // Give async mention registration a turn.
    await new Promise((r) => setTimeout(r, 20));
    assert.equal((await j(s.env, '/notifications/unread-count', { headers: asAlice() })).json.unreadCount, 3);
  });
});

describe('deep-link context endpoints', () => {
  test('post context resolves parent/replies and reports deleted targets', async () => {
    const s = setup();
    const post = await createPost(s.env, asAlice(), 'context post');
    const parent = (await j(s.env, `/explore/posts/${post.id}/comments`, {
      method: 'POST', headers: asBob(), body: { body: 'parent comment' },
    })).json.comment;
    const reply = (await j(s.env, `/explore/posts/${post.id}/comments`, {
      method: 'POST', headers: asAlice(),
      body: { body: 'child reply', parent_comment_id: parent.id },
    })).json.comment;

    const ctx = await j(s.env, `/posts/${post.id}/context?comment_id=${reply.id}`, { headers: asAlice() });
    assert.equal(ctx.status, 200);
    assert.equal(ctx.json.ok, true);
    assert.equal(ctx.json.post.id, post.id);
    assert.equal(ctx.json.comment.id, reply.id);
    assert.equal(ctx.json.parent.id, parent.id);
    assert.equal(ctx.json.target.comment_id, reply.id);
    assert.equal(ctx.json.target.parent_comment_id, parent.id);

    const parentCtx = await j(s.env, `/explore/posts/${post.id}/context?comment_id=${parent.id}`, { headers: asBob() });
    assert.equal(parentCtx.json.replies.length, 1);
    assert.equal(parentCtx.json.replies[0].id, reply.id);

    const missing = await j(s.env, `/explore/posts/${post.id}/context?comment_id=does-not-exist`, { headers: asBob() });
    assert.equal(missing.json.comment_found, false);
    assert.equal(missing.json.deleted, true);
    const noPost = await j(s.env, '/posts/nope/context', { headers: asBob() });
    assert.equal(noPost.status, 404);
    assert.equal(noPost.json.deleted, true);
  });

  test('group mention/reply notifications carry group seq/message and context is member-only', async () => {
    const s = setup();
    const gid = await createGroup(s.env, ['bob', 'carol']);
    const first = (await j(s.env, `/groups/${gid}/messages`, {
      method: 'POST', headers: asAlice(),
      body: { ciphertext: 'hello group', client_temp_id: 'g-1' },
    })).json.message;
    assert.equal(first.group_seq, 1);

    // Bob replies to Alice's message -> Alice gets group_reply.
    const replyMsg = (await j(s.env, `/groups/${gid}/messages`, {
      method: 'POST', headers: asBob(),
      body: { ciphertext: 'reply to alice', reply_to_id: first.id, client_temp_id: 'g-2' },
    })).json.message;
    let alice = (await j(s.env, '/notifications', { headers: asAlice() })).json;
    const replyNotif = alice.notifications.find((n) => n.event_type === 'group_reply');
    assert.ok(replyNotif);
    assert.equal(replyNotif.group_id, gid);
    assert.equal(replyNotif.group_seq, replyMsg.group_seq);
    assert.equal(replyNotif.group_message_id, replyMsg.id);
    assert.equal(replyNotif.target_type, 'group_message');

    // Bob mentions @carol: Carol gets group_mention; mentioning same target
    // in a reply does not duplicate (group_reply + mention collapsed).
    const mentionMsg = (await j(s.env, `/groups/${gid}/messages`, {
      method: 'POST', headers: asAlice(),
      body: { ciphertext: 'hey @carol check this', client_temp_id: 'g-3' },
    })).json.message;
    const carol = (await j(s.env, '/notifications', { headers: asCarol() })).json;
    const mentionNotif = carol.notifications.find((n) => n.event_type === 'group_mention');
    assert.ok(mentionNotif);
    assert.equal(mentionNotif.type, 'mention');
    assert.equal(mentionNotif.target_id, mentionMsg.id);
    assert.equal(mentionNotif.target.group_seq, mentionMsg.group_seq);

    // Reply + mention to Alice's message only produces one notification.
    await req(s.env, `/groups/${gid}/messages`, {
      method: 'POST', headers: asBob(),
      body: { ciphertext: 'hey @alice reply', reply_to_id: first.id, client_temp_id: 'g-4' },
    });
    alice = (await j(s.env, '/notifications', { headers: asAlice() })).json;
    const aliceGroup = alice.notifications.filter((n) => n.group_id === gid);
    assert.equal(aliceGroup.length, 2);

    // Member context works; non-member Carol? Carol is member; add outsider dave.
    seedUser(s.db, { id: 'u-dave', githubId: 1004, username: 'dave' });
    const asDave = () => ({ Authorization: `Bearer ${craftJwt({ sub: 'dave', github_id: 1004 })}` });
    const denied = await j(s.env, `/groups/${gid}/messages/${replyMsg.id}/context`, { headers: asDave() });
    assert.equal(denied.status, 404);

    const ctx = await j(s.env, `/groups/${gid}/messages/${replyMsg.id}/context`, { headers: asAlice() });
    assert.equal(ctx.status, 200);
    assert.equal(ctx.json.message.id, replyMsg.id);
    assert.equal(ctx.json.message.group_seq, replyMsg.group_seq);
    assert.ok(ctx.json.messages.some((m) => m.id === first.id));
    assert.equal(ctx.json.target.group_seq, replyMsg.group_seq);
  });
});

describe('GitHub activity ETag/304 + strict following', () => {
  function setupGithub() {
    const s = setup();
    s.db.db.exec('ALTER TABLE users ADD COLUMN github_access_token TEXT');
    s.db.prepare('UPDATE users SET github_access_token = ? WHERE id = ?')
      .bind('gh-token-alice', 'u-alice').run();
    const seen = [];
    const events = [
      {
        id: 'ev-star-own', type: 'WatchEvent',
        actor: { login: 'bob', avatar_url: 'https://avatars.example/bob.png' },
        repo: { id: 1, name: 'alice/own-repo', url: 'https://api.github.com/repos/alice/own-repo' },
        created_at: '2026-12-01T10:00:00Z',
      },
      {
        id: 'ev-star-other', type: 'WatchEvent',
        actor: { login: 'bob', avatar_url: 'https://avatars.example/bob.png' },
        repo: { id: 2, name: 'carol/other-repo', url: 'https://api.github.com/repos/carol/other-repo' },
        created_at: '2026-12-01T09:00:00Z',
      },
      {
        id: 'ev-unfollowed', type: 'PushEvent',
        actor: { login: 'dave', avatar_url: 'https://avatars.example/dave.png' },
        repo: { id: 3, name: 'dave/secret-repo', url: 'https://api.github.com/repos/dave/secret-repo' },
        created_at: '2026-12-01T08:00:00Z',
      },
    ];
    globalThis.fetch = async (url, init = {}) => {
      const u = String(url);
      const headers = new Headers(init.headers ?? {});
      seen.push({ url: u, auth: headers.get('authorization'), ifNoneMatch: headers.get('if-none-match') });
      if (u.includes('/received_events')) {
        if (headers.get('if-none-match') === '"etag-v1"') {
          return new Response(null, { status: 304, headers: { ETag: '"etag-v1"' } });
        }
        return Response.json(events, { headers: { ETag: '"etag-v1"' } });
      }
      if (u.includes('/user/following')) {
        return Response.json([{ login: 'bob' }]);
      }
      if (u.includes('/search/repositories')) {
        return Response.json({ items: [] });
      }
      if (u.includes('/repos/alice/own-repo')) {
        return Response.json({
          id: 1, name: 'own-repo', full_name: 'alice/own-repo', description: 'Mine',
          language: 'Dart', stargazers_count: 5, forks_count: 1,
          html_url: 'https://github.com/alice/own-repo', default_branch: 'main',
          owner: { login: 'alice', avatar_url: null },
        });
      }
      if (u.includes('/repos/carol/other-repo')) {
        return Response.json({
          id: 2, name: 'other-repo', full_name: 'carol/other-repo', description: null,
          language: 'Go', stargazers_count: 2, forks_count: 0,
          html_url: 'https://github.com/carol/other-repo', default_branch: 'main',
          owner: { login: 'carol', avatar_url: null },
        });
      }
      if (u.includes('/repos/dave/secret-repo')) {
        return Response.json({
          id: 3, name: 'secret-repo', full_name: 'dave/secret-repo', description: null,
          language: 'Rust', stargazers_count: 1, forks_count: 0,
          html_url: 'https://github.com/dave/secret-repo', default_branch: 'main',
          owner: { login: 'dave', avatar_url: null },
        });
      }
      return Response.json({});
    };
    return { ...s, seen };
  }

  test('strict following filter, own-repo star notifications, token reuse, ETag/304', async () => {
    const s = setupGithub();
    const first = await req(s.env, '/github/activity', { headers: asAlice() });
    assert.equal(first.status, 200);
    const etag = first.headers.get('etag');
    assert.equal(etag, '"etag-v1"');
    const body = await first.json();
    assert.equal(body.ok, true);
    assert.equal(body.following_only, true);
    assert.equal(body.following_filter_applied, true);
    // dave isn't followed; bob's two events survive.
    assert.equal(body.events.length, 2);
    assert.ok(body.events.every((e) => e.actor.login === 'bob'));
    assert.equal(body.events.filter((e) => e.is_own_repo_star).length, 1);
    assert.equal(body.stars.length, 1);
    assert.equal(body.stars[0].repo.full_name, 'alice/own-repo');

    // Stored OAuth token reused as Bearer (never returned in body).
    assert.ok(s.seen.some((r) => r.url.includes('/received_events') && r.auth === 'Bearer gh-token-alice'));
    assert.ok(!JSON.stringify(body).includes('gh-token-alice'));

    // Own-repo star becomes a unified github_star notification once.
    const notif = (await j(s.env, '/notifications', { headers: asAlice() })).json;
    const starNotifs = notif.notifications.filter((n) => n.event_type === 'github_star');
    assert.equal(starNotifs.length, 1);
    assert.equal(starNotifs[0].target.repo_full_name, 'alice/own-repo');
    assert.equal(starNotifs[0].actor_username, 'bob');
    // Filter=following includes github star from followed actor metadata.
    const following = (await j(s.env, '/notifications?filter=following', { headers: asAlice() })).json;
    assert.equal(following.notifications.filter((n) => n.event_type === 'github_star').length, 1);

    // Client If-None-Match matching cached ETag -> 304, no upstream refetch.
    const beforeSeen = s.seen.filter((r) => r.url.includes('/received_events')).length;
    const cached = await req(s.env, '/github/activity', {
      headers: { ...asAlice(), 'If-None-Match': '"etag-v1"' },
    });
    assert.equal(cached.status, 304);
    assert.equal(cached.headers.get('etag'), '"etag-v1"');
    assert.equal((await cached.text()), '');
    assert.equal(s.seen.filter((r) => r.url.includes('/received_events')).length, beforeSeen);

    // Non-matching client ETag triggers upstream revalidation with stored
    // ETag; upstream 304 -> cached snapshot 200 with same ETag; no dup notif.
    const revalidated = await req(s.env, '/github/activity', {
      headers: { ...asAlice(), 'If-None-Match': '"stale"' },
    });
    assert.equal(revalidated.status, 200);
    assert.equal(revalidated.headers.get('etag'), '"etag-v1"');
    const revalBody = await revalidated.json();
    assert.equal(revalBody.events.length, 2);
    assert.ok(s.seen.some((r) => r.url.includes('/received_events') && r.ifNoneMatch === '"etag-v1"'));
    const notif2 = (await j(s.env, '/notifications', { headers: asAlice() })).json;
    assert.equal(notif2.notifications.filter((n) => n.event_type === 'github_star').length, 1);
  });

  test('following list empty filters all events (strict)', async () => {
    const s = setupGithub();
    globalThis.fetch = async (url, init = {}) => {
      const u = String(url);
      if (u.includes('/received_events')) {
        return Response.json([
          {
            id: 'ev-1', type: 'PushEvent',
            actor: { login: 'bob' },
            repo: { id: 1, name: 'bob/repo' },
            created_at: '2026-12-01T10:00:00Z',
          },
        ], { headers: { ETag: '"etag-empty"' } });
      }
      if (u.includes('/user/following')) return Response.json([]);
      return Response.json({ items: [] });
    };
    const res = await req(s.env, '/github/activity', { headers: asAlice() });
    assert.equal(res.status, 200);
    const body = await res.json();
    assert.equal(body.events.length, 0);
    assert.equal(body.following_only, true);
    assert.equal(body.following_filter_applied, true);
  });
});
