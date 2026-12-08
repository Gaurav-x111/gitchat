-- Gitchat Cloudflare D1 SQLite schema
-- Migration: 0001_initial

CREATE TABLE IF NOT EXISTS users (
  github_id INTEGER PRIMARY KEY AUTOINCREMENT,
  username TEXT NOT NULL UNIQUE,
  avatar_url TEXT,
  iroh_node_id TEXT,
  public_key TEXT,
  mlkem768_public_key_b64 TEXT,
  last_seen INTEGER,
  created_at INTEGER NOT NULL DEFAULT (strftime('%s','now'))
);

CREATE TABLE IF NOT EXISTS offline_inbox (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  recipient_username TEXT NOT NULL,
  sender_username TEXT NOT NULL,
  group_id TEXT,
  encrypted_payload TEXT NOT NULL,
  created_at INTEGER NOT NULL DEFAULT (strftime('%s','now')),
  FOREIGN KEY (recipient_username) REFERENCES users (username) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS idx_offline_inbox_recipient ON offline_inbox (recipient_username, created_at);

CREATE TABLE IF NOT EXISTS groups (
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  created_by TEXT NOT NULL,
  linked_github_repo TEXT,
  created_at INTEGER NOT NULL DEFAULT (strftime('%s','now'))
);

CREATE TABLE IF NOT EXISTS group_members (
  group_id TEXT NOT NULL,
  username TEXT NOT NULL,
  role TEXT NOT NULL DEFAULT 'member',
  joined_at INTEGER NOT NULL DEFAULT (strftime('%s','now')),
  PRIMARY KEY (group_id, username),
  FOREIGN KEY (group_id) REFERENCES groups (id) ON DELETE CASCADE
);

CREATE TABLE IF NOT EXISTS explore_posts (
  id TEXT PRIMARY KEY,
  author_username TEXT NOT NULL,
  content TEXT NOT NULL,
  image_url TEXT,
  gif_url TEXT,
  link_meta_json TEXT,
  created_at INTEGER NOT NULL DEFAULT (strftime('%s','now'))
);

CREATE TABLE IF NOT EXISTS explore_comments (
  id TEXT PRIMARY KEY AUTOINCREMENT,
  post_id TEXT NOT NULL,
  author_username TEXT NOT NULL,
  content TEXT NOT NULL,
  created_at INTEGER NOT NULL DEFAULT (strftime('%s','now'))
);

CREATE TABLE IF NOT EXISTS explore_likes (
  post_id TEXT NOT NULL,
  username TEXT NOT NULL,
  PRIMARY KEY (post_id, username)
);

CREATE TABLE IF NOT EXISTS mentions (
  id TEXT PRIMARY KEY AUTOINCREMENT,
  post_id TEXT NOT NULL,
  mentioned_username TEXT NOT NULL,
  author_username TEXT NOT NULL,
  is_read INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL DEFAULT (strftime('%s','now'))
);
