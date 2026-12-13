// Edit post / edit comment (author-only) + @mention registration on comments.
import { test, describe, beforeEach, afterEach } from 'node:test';
import assert from 'node:assert/strict';

import app, { resetRateLimits } from './.bundle/app.mjs';
import {
  createTestDb, createFakeUserHub, makeEnv, seedUser, fakeCtx,
} from './helpers.mjs';

beforeEach(() => resetRateLimits());

function setup() {
  const db = createTestDb();
  const hub = createFakeUserHub();
  seedUser(db, { id: 'u-alice', githubId: 1001, username: 'alice' });
  seedUser(db, { id: 'u-bob', githubId: 1002, username: 'bob' });
  const env = makeEnv(db, hub);
  return { db, env };
}

async function req(env, method, path, { user = 'alice', body } = {}) {
  const { ctx, waits } = fakeCtx();
  const res = await app.request(path, {
    method,
    headers: { 'Content-Type': 'application/json', 'X-User-Id': user },
    ...(body !== undefined ? { body: JSON.stringify(body) } : {}),
  }, env, ctx);
  await Promise.allSettled(waits);
  return res;
}

describe('edit post / edit comment + comment mentions', () => {
  test('author can edit post and comment; non-author gets 403', async () => {
    const { env } = setup();
    const created = await (await req(env, 'POST', '/explore/posts', {
      body: { body: 'original post' },
    })).json();
    const postId = created.post.id;
    assert.ok(postId);

    const bobEdit = await req(env, 'PATCH', `/explore/posts/${postId}`, {
      user: 'bob', body: { body: 'hijacked' },
    });
    assert.equal(bobEdit.status, 403);

    const edited = await req(env, 'PATCH', `/explore/posts/${postId}`, {
      body: { body: 'edited post' },
    });
    assert.equal(edited.status, 200);
    const editedJson = await edited.json();
    assert.equal(editedJson.post.body, 'edited post');
    assert.equal(editedJson.post.content, 'edited post');

    const commentRes = await req(env, 'POST', `/explore/posts/${postId}/comments`, {
      body: { body: 'original comment' },
    });
    assert.equal(commentRes.status, 201);
    const comment = (await commentRes.json()).comment;

    const bobCommentEdit = await req(env, 'PATCH', `/explore/posts/${postId}/comments/${comment.id}`, {
      user: 'bob', body: { body: 'hijacked comment' },
    });
    assert.equal(bobCommentEdit.status, 403);

    const editedComment = await req(env, 'PATCH', `/explore/posts/${postId}/comments/${comment.id}`, {
      body: { body: 'edited comment' },
    });
    assert.equal(editedComment.status, 200);
    const editedCommentJson = await editedComment.json();
    assert.equal(editedCommentJson.comment.body, 'edited comment');

    const list = await (await req(env, 'GET', `/explore/posts/${postId}/comments`)).json();
    assert.equal(list.comments[0].body, 'edited comment');
  });

  test('@mention in a comment registers a mention for the mentioned user', async () => {
    const { env } = setup();
    const created = await (await req(env, 'POST', '/explore/posts', {
      body: { body: 'post for mentions' },
    })).json();
    const postId = created.post.id;

    const commentRes = await req(env, 'POST', `/explore/posts/${postId}/comments`, {
      body: { body: 'hey @bob check this' },
    });
    assert.equal(commentRes.status, 201);
    const comment = (await commentRes.json()).comment;

    const bobMentions = await (await req(env, 'GET', '/explore/mentions', { user: 'bob' })).json();
    assert.equal(bobMentions.mentions.length, 1);
    assert.equal(bobMentions.mentions[0].comment_id, comment.id);
    assert.equal(bobMentions.mentions[0].post_id, postId);

    // Re-editing with the same mention does not duplicate the row.
    const edit = await req(env, 'PATCH', `/explore/posts/${postId}/comments/${comment.id}`, {
      body: { body: 'hey @bob edited text' },
    });
    assert.equal(edit.status, 200);
    const bobMentions2 = await (await req(env, 'GET', '/explore/mentions', { user: 'bob' })).json();
    assert.equal(bobMentions2.mentions.length, 1);
  });
});

describe('saved posts + likes list + delete comment', () => {
  test('save/unsave toggles saved_by_me and GET /explore/saved lists saved posts', async () => {
    const { env } = setup();
    const created = await (await req(env, 'POST', '/explore/posts', {
      body: { body: 'bookmark me' },
    })).json();
    const postId = created.post.id;

    const before = await (await req(env, 'GET', '/explore/posts')).json();
    assert.equal(before.posts.find((p) => p.id === postId).saved_by_me, false);

    const save = await req(env, 'POST', `/explore/posts/${postId}/save`, { user: 'bob', body: {} });
    assert.equal(save.status, 200);
    assert.deepEqual(await save.json(), { ok: true, saved: true });

    // Idempotent re-save.
    const save2 = await req(env, 'POST', `/explore/posts/${postId}/save`, { user: 'bob', body: {} });
    assert.equal(save2.status, 200);

    const after = await (await req(env, 'GET', '/explore/posts', { user: 'bob' })).json();
    assert.equal(after.posts.find((p) => p.id === postId).saved_by_me, true);

    const saved = await (await req(env, 'GET', '/explore/saved', { user: 'bob' })).json();
    assert.equal(saved.ok, true);
    assert.equal(saved.posts.length, 1);
    assert.equal(saved.posts[0].id, postId);
    assert.equal(saved.posts[0].saved_by_me, true);

    const unsave = await req(env, 'DELETE', `/explore/posts/${postId}/save`, { user: 'bob' });
    assert.equal(unsave.status, 200);
    assert.deepEqual(await unsave.json(), { ok: true, saved: false });

    const savedAfter = await (await req(env, 'GET', '/explore/saved', { user: 'bob' })).json();
    assert.equal(savedAfter.posts.length, 0);
  });

  test('GET likes lists likers with login/avatar fallback; delete comment is author-only', async () => {
    const { env } = setup();
    const created = await (await req(env, 'POST', '/explore/posts', {
      body: { body: 'likeable' },
    })).json();
    const postId = created.post.id;

    await req(env, 'POST', `/explore/posts/${postId}/like`, { user: 'bob', body: { liked: true } });
    await req(env, 'POST', `/explore/posts/${postId}/like`, { body: { liked: true } });

    const likesRes = await req(env, 'GET', `/explore/posts/${postId}/likes`);
    assert.equal(likesRes.status, 200);
    const likesJson = await likesRes.json();
    assert.equal(likesJson.ok, true);
    assert.equal(likesJson.likes.length, 2);
    const logins = likesJson.likes.map((l) => l.login).sort();
    assert.deepEqual(logins, ['alice', 'bob']);
    for (const like of likesJson.likes) {
      assert.ok(like.avatar_url.startsWith('https://'), `avatar for ${like.login}`);
      assert.ok(like.created_at, 'created_at present');
    }

    const commentRes = await req(env, 'POST', `/explore/posts/${postId}/comments`, {
      user: 'bob', body: { body: 'bob comment' },
    });
    assert.equal(commentRes.status, 201);
    const commentJson = await commentRes.json();
    assert.equal(commentJson.ok, true);
    const commentId = commentJson.comment.id;

    const aliceDelete = await req(env, 'DELETE', `/explore/posts/${postId}/comments/${commentId}`);
    assert.equal(aliceDelete.status, 403);

    const bobDelete = await req(env, 'DELETE', `/explore/posts/${postId}/comments/${commentId}`, { user: 'bob' });
    assert.equal(bobDelete.status, 200);
    assert.equal((await bobDelete.json()).comments_count, 0);

    const list = await (await req(env, 'GET', `/explore/posts/${postId}/comments`)).json();
    assert.equal(list.comments.length, 0);
  });
});

describe('github repo sub-resource proxies', () => {
  const originalFetch = globalThis.fetch;
  beforeEach(() => {
    globalThis.fetch = async (url) => {
      const u = String(url);
      if (u.includes('/releases')) {
        return Response.json([{
          id: 1, tag_name: 'v2.0.0', name: 'Two', body: 'notes', prerelease: false,
          published_at: '2026-12-01T00:00:00Z', html_url: 'https://github.com/o/r/releases/tag/v2.0.0',
          assets: [{
            id: 9, name: 'app-release.apk', size: 44826624, download_count: 12,
            content_type: 'application/vnd.android.package-archive',
            browser_download_url: 'https://github.com/o/r/releases/download/v2.0.0/app-release.apk',
          }],
        }]);
      }
      if (u.includes('/issues/7/comments')) {
        return Response.json([{
          id: 5, body: 'a comment', html_url: 'https://github.com/o/r/issues/7#c5',
          created_at: '2026-12-01T00:00:00Z', user: { login: 'bob', avatar_url: 'https://x/b.png' },
        }]);
      }
      if (u.includes('/issues')) {
        return Response.json([
          {
            id: 1, number: 7, title: 'Real bug', body: 'details', state: 'open',
            html_url: 'https://github.com/o/r/issues/7', created_at: '2026-12-01T00:00:00Z',
            updated_at: '2026-12-02T00:00:00Z', comments: 3,
            labels: [{ name: 'bug', color: 'd73a4a' }],
            user: { login: 'alice', avatar_url: 'https://x/a.png' },
          },
          {
            id: 2, number: 8, title: 'A PR mistaken as issue', state: 'open',
            pull_request: { url: 'https://api.github.com/repos/o/r/pulls/8' },
            user: { login: 'bob' },
          },
        ]);
      }
      if (u.includes('/pulls')) {
        return Response.json([{
          id: 3, number: 8, title: 'Feature PR', body: 'b', state: 'open', draft: true,
          merged_at: null, html_url: 'https://github.com/o/r/pull/8',
          created_at: '2026-12-01T00:00:00Z', updated_at: '2026-12-01T00:00:00Z',
          head: { ref: 'feat', sha: 'abc1234' }, base: { ref: 'main', sha: 'def5678' },
          user: { login: 'bob', avatar_url: null },
        }]);
      }
      if (u.includes('/actions/runs')) {
        return Response.json({
          total_count: 1,
          workflow_runs: [{
            id: 11, name: 'CI', status: 'completed', conclusion: 'success',
            head_branch: 'main', head_sha: 'abc1234', display_title: 'feat',
            html_url: 'https://github.com/o/r/actions/runs/11',
            created_at: '2026-12-01T00:00:00Z', updated_at: '2026-12-01T00:00:00Z',
          }],
        });
      }
      if (u.includes('/commits')) {
        return Response.json([{
          sha: 'abc1234def',
          html_url: 'https://github.com/o/r/commit/abc1234def',
          commit: { message: 'fix: thing', author: { name: 'Alice', date: '2026-12-01T00:00:00Z' } },
          author: { login: 'alice', avatar_url: 'https://x/a.png' },
        }]);
      }
      if (u.includes('/branches')) {
        return Response.json([
          { name: 'main', commit: { sha: 'aaa' } },
          { name: 'dev', commit: { sha: 'bbb' } },
        ]);
      }
      return Response.json({});
    };
  });
  afterEach(() => { globalThis.fetch = originalFetch; });

  test('releases/issues/pulls/runs/commits/branches proxy shapes', async () => {
    const { env } = setup();

    const releases = await (await req(env, 'GET', '/github/repos/o/r/releases')).json();
    assert.equal(releases.ok, true);
    assert.equal(releases.releases[0].tag_name, 'v2.0.0');
    assert.equal(releases.releases[0].assets[0].name, 'app-release.apk');
    assert.ok(releases.releases[0].assets[0].browser_download_url.endsWith('.apk'));

    const issues = await (await req(env, 'GET', '/github/repos/o/r/issues?state=open')).json();
    assert.equal(issues.issues.length, 1); // PR-shaped item filtered out
    assert.equal(issues.issues[0].number, 7);
    assert.equal(issues.issues[0].labels[0].name, 'bug');

    const issueComments = await (await req(env, 'GET', '/github/repos/o/r/issues/7/comments')).json();
    assert.equal(issueComments.comments[0].body, 'a comment');

    const pulls = await (await req(env, 'GET', '/github/repos/o/r/pulls?state=open')).json();
    assert.equal(pulls.pulls[0].head.ref, 'feat');
    assert.equal(pulls.pulls[0].base.ref, 'main');
    assert.equal(pulls.pulls[0].draft, true);

    const runs = await (await req(env, 'GET', '/github/repos/o/r/actions/runs')).json();
    assert.equal(runs.workflow_runs[0].conclusion, 'success');

    const commits = await (await req(env, 'GET', '/github/repos/o/r/commits?sha=dev')).json();
    assert.equal(commits.commits[0].sha, 'abc1234def');
    assert.equal(commits.commits[0].commit.message, 'fix: thing');

    const branches = await (await req(env, 'GET', '/github/repos/o/r/branches')).json();
    assert.deepEqual(branches.branches.map((b) => b.name), ['main', 'dev']);
  });
});
