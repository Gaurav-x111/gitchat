// apps/server/src/explore_store.ts
// Lightweight in-memory store for the Phase 2 Explore flow.
// It keeps `wrangler dev` fully functional without requiring a D1 binding.
// Swap these functions for D1 statements when the worker is deployed.

import { makeId } from './ids';

export interface LinkMeta {
  url?: string;
  title?: string;
  description?: string;
  image?: string;
}

export interface ExplorePostRecord {
  id: string;
  author_username: string;
  content: string;
  image_url: string | null;
  gif_url: string | null;
  link_meta: LinkMeta | null;
  created_at: number;
}

export interface ExploreCommentRecord {
  id: string;
  post_id: string;
  author_username: string;
  content: string;
  created_at: number;
}

interface PostView extends ExplorePostRecord {
  likes_count: number;
  comments_count: number;
  is_liked: boolean;
}

const posts = new Map<string, ExplorePostRecord>();
const comments = new Map<string, ExploreCommentRecord[]>();
const likes = new Map<string, Set<string>>();

// Cloudflare Workers forbid random/time I/O at module scope, so seeding runs
// lazily on the first request with deterministic IDs.
let seeded = false;

function seedIfNeeded(): void {
  if (seeded) return;
  seeded = true;
  const seed = (id: string, author: string, content: string, minutesAgo: number) => {
    posts.set(id, {
      id,
      author_username: author,
      content,
      image_url: null,
      gif_url: null,
      link_meta: null,
      created_at: Date.now() - minutesAgo * 60_000,
    });
    comments.set(id, []);
    likes.set(id, new Set());
  };

  seed(
    'seed-octocat',
    'octocat',
    'Shipped iroh QUIC transport behind a single Dart interface. Swapping engines is now a one-line change.',
    12,
  );
  seed(
    'seed-sindresorhus',
    'sindresorhus',
    'Reminder: compress screenshots to WebP under 200KB before posting. Your peers will thank you.',
    48,
  );
  seed(
    'seed-gaearon',
    'gaearon',
    'Anyone else building a master-detail layout that actually works at 360px and 1440px?',
    130,
  );
}

function view(post: ExplorePostRecord, username?: string): PostView {
  const likedBy = likes.get(post.id) ?? new Set<string>();
  return {
    ...post,
    likes_count: likedBy.size,
    comments_count: comments.get(post.id)?.length ?? 0,
    is_liked: username ? likedBy.has(username) : false,
  };
}

export function listPosts(
  username?: string,
  limit = 20,
  before?: string,
): PostView[] {
  seedIfNeeded();
  const all = [...posts.values()].sort((a, b) => b.created_at - a.created_at);
  const start = before ? all.findIndex((p) => p.id === before) + 1 : 0;
  return all
    .slice(start, start + Math.min(Math.max(limit, 1), 50))
    .map((p) => view(p, username));
}

export function getPost(id: string, username?: string): PostView | null {
  seedIfNeeded();
  const post = posts.get(id);
  return post ? view(post, username) : null;
}

export function createPost(input: {
  author_username: string;
  body: string;
  media_type?: string;
  media_url?: string;
  link_json?: LinkMeta;
}): PostView {
  seedIfNeeded();
  const id = makeId();
  const mediaType = input.media_type ?? 'none';
  const record: ExplorePostRecord = {
    id,
    author_username: input.author_username,
    content: input.body,
    image_url: mediaType === 'photo' ? (input.media_url ?? null) : null,
    gif_url: mediaType === 'gif' ? (input.media_url ?? null) : null,
    link_meta: mediaType === 'link' ? (input.link_json ?? null) : null,
    created_at: Date.now(),
  };
  posts.set(id, record);
  comments.set(id, []);
  likes.set(id, new Set());
  return view(record, input.author_username);
}

export function toggleLike(
  postId: string,
  username: string,
  liked?: boolean,
): { liked: boolean; like_count: number } | null {
  seedIfNeeded();
  const set = likes.get(postId);
  if (!set) return null;
  const next = liked ?? !set.has(username);
  if (next) set.add(username);
  else set.delete(username);
  return { liked: next, like_count: set.size };
}

export function listComments(postId: string): ExploreCommentRecord[] {
  seedIfNeeded();
  return [...(comments.get(postId) ?? [])].sort(
    (a, b) => a.created_at - b.created_at,
  );
}

export function addComment(
  postId: string,
  authorUsername: string,
  body: string,
): ExploreCommentRecord | null {
  seedIfNeeded();
  if (!posts.has(postId)) return null;
  const record: ExploreCommentRecord = {
    id: makeId(),
    post_id: postId,
    author_username: authorUsername,
    content: body,
    created_at: Date.now(),
  };
  comments.set(postId, [...(comments.get(postId) ?? []), record]);
  return record;
}
