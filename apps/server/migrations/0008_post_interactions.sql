-- Post interactions: canonical like/comment tables + comment media +
-- user media uploads (mobile uploads without external hosting).
-- The legacy `likes` / `comments` tables remain the runtime source of
-- truth; the Worker dual-writes to these tables so counts computed from
-- either shape agree, and existing rows are copied over below.

CREATE TABLE IF NOT EXISTS post_likes (
  post_id    TEXT NOT NULL REFERENCES posts (id) ON DELETE CASCADE,
  user_id    TEXT NOT NULL REFERENCES users (id) ON DELETE CASCADE,
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  PRIMARY KEY (post_id, user_id)
);
CREATE INDEX IF NOT EXISTS idx_post_likes_post ON post_likes(post_id);

CREATE TABLE IF NOT EXISTS post_comments (
  id          TEXT PRIMARY KEY,
  post_id     TEXT NOT NULL REFERENCES posts (id) ON DELETE CASCADE,
  author_id   TEXT NOT NULL REFERENCES users (id) ON DELETE CASCADE,
  body        TEXT NOT NULL DEFAULT '',
  media_url   TEXT,
  media_type  TEXT CHECK (media_type IS NULL OR media_type IN ('image', 'gif', 'file')),
  media_name  TEXT,
  created_at  INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX IF NOT EXISTS idx_post_comments_post ON post_comments(post_id);

-- Media columns on the runtime `comments` table (added once; the
-- migration ledger prevents re-runs on deployed databases).
ALTER TABLE comments ADD COLUMN media_url TEXT;
ALTER TABLE comments ADD COLUMN media_type TEXT;
ALTER TABLE comments ADD COLUMN media_name TEXT;

CREATE TABLE IF NOT EXISTS media_uploads (
  id          TEXT PRIMARY KEY,
  user_id     TEXT NOT NULL,
  content_type TEXT NOT NULL,
  file_name   TEXT,
  data_base64 TEXT NOT NULL,
  created_at  TEXT NOT NULL DEFAULT (datetime('now'))
);

-- Backfill the new tables from the legacy ones (idempotent).
INSERT OR IGNORE INTO post_likes (post_id, user_id, created_at)
SELECT post_id, user_id, datetime(created_at / 1000, 'unixepoch')
FROM likes;

INSERT OR IGNORE INTO post_comments (id, post_id, author_id, body, media_url, media_type, media_name, created_at)
SELECT id, post_id, author_id, body, media_url, media_type, media_name, created_at
FROM comments;
