-- Gitchat D1 schema — migration 0010_chat_timeline_replies
-- Reply metadata on realtime messages (see 0006_realtime for base shape).
-- Plain ALTER TABLE ... ADD COLUMN (same style as 0003/0004): applied once by
-- wrangler in order; never edit an already-applied migration.

ALTER TABLE messages ADD COLUMN reply_to_id TEXT;
ALTER TABLE messages ADD COLUMN reply_to_sender TEXT;
ALTER TABLE messages ADD COLUMN reply_to_preview TEXT;
