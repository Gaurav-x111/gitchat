-- Gitchat D1 schema — migration 0006_realtime
-- Real-time DM delivery + call signaling persistence.
-- messages.status: 'queued' (recipient not a users row yet) -> 'sent'
-- (stored + pushed to recipient hub) -> 'delivered' (recipient fetched /
-- connected). pending_calls buffers call.invite + latest offer for 45s so a
-- callee whose socket briefly dropped still sees the incoming call sheet.

CREATE TABLE IF NOT EXISTS messages (
  id                TEXT PRIMARY KEY,
  client_message_id TEXT,
  sender_id         TEXT,
  sender_username   TEXT NOT NULL DEFAULT '',
  recipient_id      TEXT,
  recipient_username TEXT NOT NULL DEFAULT '',
  group_id          TEXT,
  ciphertext        TEXT NOT NULL DEFAULT '',
  nonce             TEXT NOT NULL DEFAULT '',
  kind              TEXT NOT NULL DEFAULT 'msg',
  status            TEXT NOT NULL DEFAULT 'sent'
                    CHECK (status IN ('sent', 'delivered', 'queued')),
  created_at        INTEGER NOT NULL,
  delivered_at      INTEGER
);
CREATE INDEX IF NOT EXISTS idx_messages_recipient
  ON messages (recipient_id, created_at, id);
CREATE INDEX IF NOT EXISTS idx_messages_pair
  ON messages (sender_id, recipient_id, created_at, id);
CREATE INDEX IF NOT EXISTS idx_messages_queued
  ON messages (status, recipient_username);
CREATE INDEX IF NOT EXISTS idx_messages_client
  ON messages (client_message_id);

CREATE TABLE IF NOT EXISTS pending_calls (
  id              TEXT PRIMARY KEY,
  caller_id       TEXT,
  caller_username TEXT NOT NULL DEFAULT '',
  callee_id       TEXT,
  callee_username TEXT NOT NULL DEFAULT '',
  room_id         TEXT NOT NULL DEFAULT '',
  is_video        INTEGER NOT NULL DEFAULT 0,
  invite_payload  TEXT NOT NULL DEFAULT '{}',
  offer_sdp       TEXT,
  created_at      INTEGER NOT NULL,
  expires_at      INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_pending_calls_callee
  ON pending_calls (callee_id, expires_at);
