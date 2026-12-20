-- Gitchat D1 schema — migration 0015_notifications_and_activity
-- Unified notifications + strict following activity: richer event matrix,
-- group/reply/comment targets, per-user mutes, comment reply threading and
-- ETag/304 GitHub sync state. Backward-compatible with legacy notifications
-- (0011) and the existing follows table (0001).

ALTER TABLE notifications ADD COLUMN event_type TEXT;
ALTER TABLE notifications ADD COLUMN target_type TEXT;
ALTER TABLE notifications ADD COLUMN target_id TEXT;
ALTER TABLE notifications ADD COLUMN target_post_id TEXT;
ALTER TABLE notifications ADD COLUMN target_comment_id TEXT;
ALTER TABLE notifications ADD COLUMN target_parent_comment_id TEXT;
ALTER TABLE notifications ADD COLUMN target_group_id TEXT;
ALTER TABLE notifications ADD COLUMN target_group_seq INTEGER;
ALTER TABLE notifications ADD COLUMN target_group_message_id TEXT;
ALTER TABLE notifications ADD COLUMN target_repo_full_name TEXT;
ALTER TABLE notifications ADD COLUMN target_user_login TEXT;
ALTER TABLE notifications ADD COLUMN snippet TEXT;
ALTER TABLE notifications ADD COLUMN metadata_json TEXT;
ALTER TABLE notifications ADD COLUMN dedupe_key TEXT;
ALTER TABLE notifications ADD COLUMN group_key TEXT;
ALTER TABLE notifications ADD COLUMN updated_at TEXT;

CREATE INDEX IF NOT EXISTS idx_notif_recipient_read
  ON notifications (recipient_id, read_at, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_notif_recipient_event
  ON notifications (recipient_id, event_type, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_notif_actor
  ON notifications (actor_id, created_at DESC);
CREATE UNIQUE INDEX IF NOT EXISTS idx_notif_dedupe
  ON notifications (dedupe_key) WHERE dedupe_key IS NOT NULL;

-- Threaded post comments (reply notifications deep-link to both ids).
ALTER TABLE comments ADD COLUMN parent_comment_id TEXT;
ALTER TABLE post_comments ADD COLUMN parent_comment_id TEXT;
CREATE INDEX IF NOT EXISTS idx_comments_parent ON comments (post_id, parent_comment_id);
CREATE INDEX IF NOT EXISTS idx_post_comments_parent ON post_comments (post_id, parent_comment_id);

-- Per-recipient mute rules. target_type is actor | post | group | repo |
-- event | all; target_id is the concrete id (or '*' for all of a type).
CREATE TABLE IF NOT EXISTS notification_mutes (
  user_id     TEXT NOT NULL REFERENCES users (id) ON DELETE CASCADE,
  target_type TEXT NOT NULL,
  target_id   TEXT NOT NULL DEFAULT '*',
  muted_until TEXT,
  created_at  TEXT NOT NULL,
  PRIMARY KEY (user_id, target_type, target_id)
);
CREATE INDEX IF NOT EXISTS idx_notification_mutes_user
  ON notification_mutes (user_id, target_type);

-- GitHub activity ETag/304 cache + sync cursor per user (server-side token
-- remains the only place the OAuth credential is used).
CREATE TABLE IF NOT EXISTS github_sync_state (
  user_id           TEXT PRIMARY KEY REFERENCES users (id) ON DELETE CASCADE,
  activity_etag     TEXT,
  activity_snapshot TEXT,
  stars_etag        TEXT,
  stars_snapshot    TEXT,
  last_sync_at      TEXT,
  updated_at        TEXT NOT NULL
);

-- Backfill legacy mention rows so new endpoints/filters see them.
UPDATE notifications
   SET event_type = CASE WHEN comment_id IS NOT NULL THEN 'comment_mention' ELSE 'post_mention' END,
       target_type = CASE WHEN comment_id IS NOT NULL THEN 'comment' ELSE 'post' END,
       target_id = COALESCE(comment_id, post_id),
       target_post_id = post_id,
       target_comment_id = comment_id,
       snippet = COALESCE(snippet, excerpt)
 WHERE event_type IS NULL AND type = 'mention';
