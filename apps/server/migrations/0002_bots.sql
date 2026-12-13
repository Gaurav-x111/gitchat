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
