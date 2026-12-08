-- Gitchat D1 schema — migration 0001_init
-- 8 core tables + follows (documented deviation for the `following` feed filter)

PRAGMA foreign_keys = ON;

CREATE TABLE IF NOT EXISTS users (
  id            TEXT PRIMARY KEY,
  github_id     INTEGER NOT NULL UNIQUE,
  username      TEXT NOT NULL UNIQUE COLLATE NOCASE,
  avatar_url    TEXT,
  iroh_node_id  TEXT,
  public_key    TEXT,               -- X25519 public key, base64
  mlkem768_public_key_b64 TEXT,     -- ML-KEM-768 public key, base64 (optional, for PQ)
  last_seen     INTEGER NOT NULL DEFAULT 0,
  created_at    INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_users_username ON users (username COLLATE NOCASE);

CREATE TABLE IF NOT EXISTS inbox (
  id            TEXT PRIMARY KEY,
  recipient_id  TEXT NOT NULL REFERENCES users (id) ON DELETE CASCADE,
  sender_id     TEXT NOT NULL REFERENCES users (id) ON DELETE CASCADE,
  ciphertext    TEXT NOT NULL,
  nonce         TEXT NOT NULL DEFAULT '',
  kind          TEXT NOT NULL DEFAULT 'msg' CHECK (kind IN ('msg', 'bot', 'call-invite')),
  created_at    INTEGER NOT NULL,
  expires_at    INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_inbox_recipient ON inbox (recipient_id, created_at);
CREATE INDEX IF NOT EXISTS idx_inbox_expires ON inbox (expires_at);

CREATE TABLE IF NOT EXISTS groups (
  id            TEXT PRIMARY KEY,
  name          TEXT NOT NULL,
  owner_id      TEXT NOT NULL REFERENCES users (id) ON DELETE CASCADE,
  linked_repo   TEXT,               -- "owner/name"
  created_at    INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_groups_linked_repo ON groups (linked_repo);

CREATE TABLE IF NOT EXISTS group_members (
  group_id      TEXT NOT NULL REFERENCES groups (id) ON DELETE CASCADE,
  user_id       TEXT NOT NULL REFERENCES users (id) ON DELETE CASCADE,
  role          TEXT NOT NULL DEFAULT 'member' CHECK (role IN ('owner', 'member')),
  joined_at     INTEGER NOT NULL,
  PRIMARY KEY (group_id, user_id)
);
CREATE INDEX IF NOT EXISTS idx_group_members_user ON group_members (user_id);

CREATE TABLE IF NOT EXISTS posts (
  id            TEXT PRIMARY KEY,
  author_id     TEXT NOT NULL REFERENCES users (id) ON DELETE CASCADE,
  body          TEXT NOT NULL CHECK (length(body) <= 500),
  media_type    TEXT NOT NULL DEFAULT 'none' CHECK (media_type IN ('none', 'photo', 'gif', 'link')),
  media_url     TEXT,
  link_json     TEXT,
  like_count    INTEGER NOT NULL DEFAULT 0,
  comment_count INTEGER NOT NULL DEFAULT 0,
  created_at    INTEGER NOT NULL,
  -- "max one media item per post": none implies no media_url
  CHECK (media_type <> 'none' OR media_url IS NULL)
);
CREATE INDEX IF NOT EXISTS idx_posts_created ON posts (created_at DESC, id DESC);
CREATE INDEX IF NOT EXISTS idx_posts_author ON posts (author_id, created_at DESC);

CREATE TABLE IF NOT EXISTS likes (
  post_id       TEXT NOT NULL REFERENCES posts (id) ON DELETE CASCADE,
  user_id       TEXT NOT NULL REFERENCES users (id) ON DELETE CASCADE,
  created_at    INTEGER NOT NULL,
  PRIMARY KEY (post_id, user_id)
);
CREATE INDEX IF NOT EXISTS idx_likes_user ON likes (user_id, created_at DESC);

CREATE TABLE IF NOT EXISTS comments (
  id            TEXT PRIMARY KEY,
  post_id       TEXT NOT NULL REFERENCES posts (id) ON DELETE CASCADE,
  author_id     TEXT NOT NULL REFERENCES users (id) ON DELETE CASCADE,
  body          TEXT NOT NULL CHECK (length(body) <= 500),
  created_at    INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_comments_post ON comments (post_id, created_at);

CREATE TABLE IF NOT EXISTS mentions (
  id                  TEXT PRIMARY KEY,
  mentioned_user_id   TEXT NOT NULL REFERENCES users (id) ON DELETE CASCADE,
  post_id             TEXT REFERENCES posts (id) ON DELETE CASCADE,
  comment_id          TEXT REFERENCES comments (id) ON DELETE CASCADE,
  author_id           TEXT NOT NULL REFERENCES users (id) ON DELETE CASCADE,
  read_at             INTEGER,
  created_at          INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_mentions_unread ON mentions (mentioned_user_id, read_at);

-- Deviation (documented in PROGRESS.md): a follows table is required to make the
-- `following` feed filter real, since chat history lives only on the client.
CREATE TABLE IF NOT EXISTS follows (
  follower_id   TEXT NOT NULL REFERENCES users (id) ON DELETE CASCADE,
  followee_id   TEXT NOT NULL REFERENCES users (id) ON DELETE CASCADE,
  created_at    INTEGER NOT NULL,
  PRIMARY KEY (follower_id, followee_id)
);
CREATE INDEX IF NOT EXISTS idx_follows_followee ON follows (followee_id);
