-- Gitchat D1 schema — migration 0011_post_media_and_mentions
-- Multi-photo posts (post_media) + first-class mention notifications.
-- Backward compatible: legacy single-image posts keep posts.media_url and
-- readers synthesize a one-element media[] when no post_media rows exist.

CREATE TABLE IF NOT EXISTS post_media (
  id         TEXT PRIMARY KEY,
  post_id    TEXT NOT NULL,
  media_url  TEXT NOT NULL,
  media_type TEXT NOT NULL,
  position   INTEGER NOT NULL DEFAULT 0,
  width      INTEGER,
  height     INTEGER,
  created_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_post_media_post
  ON post_media (post_id, position);

CREATE TABLE IF NOT EXISTS notifications (
  id           TEXT PRIMARY KEY,
  recipient_id TEXT NOT NULL,
  actor_id     TEXT,
  type         TEXT NOT NULL DEFAULT 'mention',
  post_id      TEXT,
  comment_id   TEXT,
  excerpt      TEXT,
  read_at      TEXT,
  created_at   TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_notif_recipient
  ON notifications (recipient_id, created_at DESC);
