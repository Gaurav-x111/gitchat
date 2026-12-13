-- Gitchat D1 schema — migration 0007_device_tokens
-- FCM device tokens per user (prompt numbered this 0006; 0006_realtime was
-- already applied, so this lands as 0007 with the exact requested DDL).
CREATE TABLE IF NOT EXISTS device_tokens (user_id TEXT NOT NULL, token TEXT NOT NULL, platform TEXT NOT NULL DEFAULT 'android', updated_at TEXT NOT NULL DEFAULT (datetime('now')), PRIMARY KEY (user_id, token));
CREATE INDEX IF NOT EXISTS idx_device_tokens_user ON device_tokens(user_id);
