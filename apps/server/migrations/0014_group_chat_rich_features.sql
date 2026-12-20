-- Gitchat D1 schema — migration 0014_group_chat_rich_features
-- Rich group chat: profiles, admin status, roles (incl. 'admin'), read
-- cursors, deterministic per-group message sequencing, reactions, pins.
-- group_members is rebuilt so its role CHECK can admit 'admin'
-- (migration 0001 only allowed 'owner'/'member'); joined_at keeps its
-- existing INTEGER epoch type to stay compatible with 0001 rows.

-- ── groups: profile / status / sequencing / pin / invite ──
ALTER TABLE groups ADD COLUMN avatar_url TEXT;
ALTER TABLE groups ADD COLUMN description TEXT;
ALTER TABLE groups ADD COLUMN status_text TEXT;
ALTER TABLE groups ADD COLUMN status_updated_by TEXT;
ALTER TABLE groups ADD COLUMN status_updated_at TEXT;
ALTER TABLE groups ADD COLUMN settings_json TEXT;
ALTER TABLE groups ADD COLUMN next_seq INTEGER NOT NULL DEFAULT 1;
ALTER TABLE groups ADD COLUMN pinned_message_id TEXT;
ALTER TABLE groups ADD COLUMN invite_code TEXT;
ALTER TABLE groups ADD COLUMN updated_at TEXT;

-- ── group_members: role rebuild + read cursor / mute ──
CREATE TABLE group_members_new (
  group_id      TEXT NOT NULL REFERENCES groups (id) ON DELETE CASCADE,
  user_id       TEXT NOT NULL REFERENCES users (id) ON DELETE CASCADE,
  role          TEXT NOT NULL DEFAULT 'member' CHECK (role IN ('owner', 'admin', 'member')),
  joined_at     INTEGER NOT NULL,
  last_read_seq INTEGER NOT NULL DEFAULT 0,
  last_read_at  TEXT,
  muted_until   TEXT,
  PRIMARY KEY (group_id, user_id)
);
INSERT INTO group_members_new (group_id, user_id, role, joined_at)
  SELECT group_id, user_id,
         CASE WHEN role = 'owner' THEN 'owner' ELSE 'member' END,
         joined_at
  FROM group_members;
DROP TABLE group_members;
ALTER TABLE group_members_new RENAME TO group_members;
CREATE INDEX IF NOT EXISTS idx_group_members_user ON group_members (user_id);
CREATE INDEX IF NOT EXISTS idx_group_members_group_joined ON group_members (group_id, joined_at);

-- ── messages: deterministic group order + rich fields ──
ALTER TABLE messages ADD COLUMN group_seq INTEGER;
ALTER TABLE messages ADD COLUMN client_temp_id TEXT;
ALTER TABLE messages ADD COLUMN msg_type TEXT NOT NULL DEFAULT 'text';
ALTER TABLE messages ADD COLUMN attachment_json TEXT;
ALTER TABLE messages ADD COLUMN edited_at TEXT;
ALTER TABLE messages ADD COLUMN deleted_at TEXT;
CREATE INDEX IF NOT EXISTS idx_group_messages_order ON messages (group_id, group_seq DESC);
-- Unique so concurrent retries with the same client_temp_id collapse to one
-- row (NULL temp ids — DMs/legacy rows — stay exempt in SQLite).
CREATE UNIQUE INDEX IF NOT EXISTS idx_group_temp_id ON messages (group_id, sender_id, client_temp_id);
CREATE INDEX IF NOT EXISTS idx_group_messages_type ON messages (group_id, msg_type, group_seq DESC);

-- ── status history + reactions ──
CREATE TABLE IF NOT EXISTS group_status_history (
  id         TEXT PRIMARY KEY,
  group_id   TEXT NOT NULL,
  text       TEXT NOT NULL,
  updated_by TEXT NOT NULL,
  created_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_group_status_history_group
  ON group_status_history (group_id, created_at DESC);

CREATE TABLE IF NOT EXISTS message_reactions (
  message_id TEXT NOT NULL,
  user_id    TEXT NOT NULL,
  emoji      TEXT NOT NULL,
  created_at TEXT NOT NULL,
  PRIMARY KEY (message_id, user_id, emoji)
);
CREATE INDEX IF NOT EXISTS idx_message_reactions_message ON message_reactions (message_id);
CREATE INDEX IF NOT EXISTS idx_message_reactions_user ON message_reactions (user_id, created_at DESC);
