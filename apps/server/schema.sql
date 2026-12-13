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
  mlkem768_public_key_b64 TEXT,  -- ML-KEM-768 public key, base64 (optional, for PQ)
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

CREATE TABLE IF NOT EXISTS saved_posts (
  user_id    TEXT NOT NULL REFERENCES users (id) ON DELETE CASCADE,
  post_id    TEXT NOT NULL REFERENCES posts (id) ON DELETE CASCADE,
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  PRIMARY KEY (user_id, post_id)
);
CREATE INDEX IF NOT EXISTS idx_saved_posts_user_created ON saved_posts (user_id, created_at DESC);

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

-- Gitchat D1 schema — migration 0002_bots (GitHub Bots feature)
-- Idempotent: safe on a fresh DB (after 0001_init) and on re-apply.
-- Conventions: timestamps are epoch milliseconds; repo_id is the numeric
-- GitHub repository id; users.id is the TEXT id from 0001_init.
-- Bot threads are SERVER-BRIDGED GitHub activity, not E2EE P2P chats:
-- bot_messages.body_md is sanitized GitHub Markdown (untrusted input),
-- never ciphertext, and never routed through the iroh transport.

PRAGMA foreign_keys = ON;

-- ── Bot registry ────────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS bots (
  login                TEXT PRIMARY KEY,
  display_name         TEXT NOT NULL,
  avatar_url           TEXT,
  supported_commands   TEXT NOT NULL DEFAULT '[]',  -- JSON array of command ids
  created_at           INTEGER NOT NULL
);

-- Seeded registry (spec §2). avatar_url stays NULL until Phase 2 fills it
-- from the webhook sender / GitHub API; the client falls back to an icon.
INSERT OR IGNORE INTO bots (login, display_name, avatar_url, supported_commands, created_at) VALUES
  ('dependabot[bot]', 'Dependabot', NULL,
   '["rebase","recreate","ignore_major","ignore_minor","ignore_dependency","show_ignore_conditions","merge","squash_merge","close","reopen"]',
   CAST(strftime('%s','now') AS INTEGER) * 1000),
  ('copilot-swe-agent[bot]', 'GitHub Copilot', NULL,
   '["assign_copilot","follow_up_comment"]',
   CAST(strftime('%s','now') AS INTEGER) * 1000),
  ('github-actions[bot]', 'GitHub Actions', NULL,
   '["rerun_failed_jobs","approve","request_changes","merge","squash_merge","close","reopen","comment"]',
   CAST(strftime('%s','now') AS INTEGER) * 1000),
  ('renovate[bot]', 'Renovate', NULL,
   '["rebase","comment"]',
   CAST(strftime('%s','now') AS INTEGER) * 1000);

-- ── GitHub App installations ────────────────────────────────────────
-- id is the numeric GitHub installation id. The installing account may be
-- an org the GitChat user merely collaborates on, so there is deliberately
-- no NOT NULL author_id; linkage to GitChat users lives in user_repo_links.
CREATE TABLE IF NOT EXISTS installations (
  id                INTEGER PRIMARY KEY,
  account_login     TEXT,
  account_id        INTEGER,
  suspended_at      INTEGER,
  updated_at        INTEGER NOT NULL,
  created_at        INTEGER NOT NULL
);

-- ── Per-user repository links (routing key for webhooks) ───────────
CREATE TABLE IF NOT EXISTS user_repo_links (
  id              TEXT PRIMARY KEY,
  user_id         TEXT NOT NULL REFERENCES users (id) ON DELETE CASCADE,
  -- Nullable so a repo can be linked (Settings UI) before the installation
  -- webhook has created the installations row; routing falls back to repo_id.
  installation_id INTEGER REFERENCES installations (id) ON DELETE CASCADE,
  repo_id         INTEGER NOT NULL,
  repo_full_name  TEXT NOT NULL,
  added_at        INTEGER NOT NULL,
  UNIQUE (user_id, repo_id)
);
CREATE INDEX IF NOT EXISTS idx_user_repo_links_route
  ON user_repo_links (installation_id, repo_id);

-- ── Bot threads: one per (user, repo, bot) ──────────────────────────
CREATE TABLE IF NOT EXISTS bot_threads (
  id             TEXT PRIMARY KEY,
  user_id        TEXT NOT NULL REFERENCES users (id) ON DELETE CASCADE,
  repo_id        INTEGER NOT NULL,
  repo_full_name TEXT NOT NULL DEFAULT '',
  bot_login      TEXT NOT NULL REFERENCES bots (login) ON DELETE CASCADE,
  is_muted       INTEGER NOT NULL DEFAULT 0 CHECK (is_muted IN (0, 1)),
  unread_count   INTEGER NOT NULL DEFAULT 0,
  last_read_at   INTEGER,
  last_message_at INTEGER,
  created_at     INTEGER NOT NULL,
  UNIQUE (user_id, repo_id, bot_login)
);
CREATE INDEX IF NOT EXISTS idx_bot_threads_user
  ON bot_threads (user_id, last_message_at DESC);

-- ── Normalized bot messages (spec §2 unified schema) ───────────────
CREATE TABLE IF NOT EXISTS bot_messages (
  id              TEXT PRIMARY KEY,
  thread_id       TEXT NOT NULL REFERENCES bot_threads (id) ON DELETE CASCADE,
  bot_login       TEXT NOT NULL,
  repo_full_name  TEXT NOT NULL DEFAULT '',
  kind            TEXT NOT NULL CHECK (kind IN (
                    'pr_opened', 'pr_updated', 'review', 'comment',
                    'check_failed', 'check_passed', 'alert', 'status')),
  title           TEXT,
  url             TEXT,
  number          INTEGER,
  state           TEXT,
  body_md         TEXT,
  meta_json       TEXT,
  actions         TEXT NOT NULL DEFAULT '[]',  -- JSON array of quick-action chips
  github_event_id TEXT,                        -- X-GitHub-Delivery id
  created_at      INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_bot_messages_cursor
  ON bot_messages (thread_id, created_at, id);

-- ── Encrypted user-to-server tokens (never plaintext) ──────────────
-- encrypted_token layout (Phase 2, AES-256-GCM under BOT_TOKEN_ENC_KEY):
--   nonce(12 bytes) || ciphertext || authTag(16 bytes), stored as one BLOB.
-- expires_at is NULL for non-expiring OAuth tokens.
CREATE TABLE IF NOT EXISTS bot_tokens (
  id                TEXT PRIMARY KEY,
  user_id           TEXT NOT NULL REFERENCES users (id) ON DELETE CASCADE,
  installation_id   INTEGER REFERENCES installations (id) ON DELETE CASCADE,
  token_key         TEXT NOT NULL DEFAULT 'github_user',
  encrypted_token   BLOB NOT NULL,
  refresh_token_encrypted BLOB,  -- AES-GCM, same layout as encrypted_token
  scopes            TEXT NOT NULL DEFAULT '',
  expires_at        INTEGER,
  refreshed_at      INTEGER,
  revoked_at        INTEGER,
  created_at        INTEGER NOT NULL,
  UNIQUE (user_id, token_key)
);
CREATE INDEX IF NOT EXISTS idx_bot_tokens_user ON bot_tokens (user_id);

-- ── Webhook delivery dedup (replays are 200 no-ops) ────────────────
-- repo_id / installation_id are nullable: installation events carry no repo.
CREATE TABLE IF NOT EXISTS webhook_deliveries (
  delivery_id     TEXT PRIMARY KEY,
  event_type      TEXT NOT NULL,
  installation_id INTEGER,
  repo_id         INTEGER,
  received_at     INTEGER NOT NULL,
  processed       INTEGER NOT NULL DEFAULT 0 CHECK (processed IN (0, 1))
);
CREATE INDEX IF NOT EXISTS idx_webhook_deliveries_received
  ON webhook_deliveries (received_at);
-- 0003_chat_status: dedicated in-app Chat Status (presence) column.
-- JSON: {"preset":"coding","emoji":"💻","text":"Coding"} or NULL.
-- Distinct from any GitHub profile status; synced via POST /auth/chat-status.
ALTER TABLE users ADD COLUMN chat_status TEXT;
-- 0004: active flag on repo links (1 = linked). Unlinking hard-deletes the
-- row today; the flag marks live links written by POST /bots/repos/link.
ALTER TABLE user_repo_links ADD COLUMN active INTEGER NOT NULL DEFAULT 1;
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
-- Gitchat D1 schema — migration 0007_device_tokens
-- FCM device tokens per user (prompt numbered this 0006; 0006_realtime was
-- already applied, so this lands as 0007 with the exact requested DDL).
CREATE TABLE IF NOT EXISTS device_tokens (user_id TEXT NOT NULL, token TEXT NOT NULL, platform TEXT NOT NULL DEFAULT 'android', updated_at TEXT NOT NULL DEFAULT (datetime('now')), PRIMARY KEY (user_id, token));
CREATE INDEX IF NOT EXISTS idx_device_tokens_user ON device_tokens(user_id);
