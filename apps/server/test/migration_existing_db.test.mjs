// Phase 5: D1 existing-DB upgrade — 0001 data must survive 0002 applied twice.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { DatabaseSync } from 'node:sqlite';
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');
const m1 = readFileSync(join(root, 'migrations/0001_init.sql'), 'utf8');
const m2 = readFileSync(join(root, 'migrations/0002_bots.sql'), 'utf8');

test('0001 + runtime columns + data, then 0002 twice: rows intact, bot FKs work', () => {
  const db = new DatabaseSync(':memory:');
  db.exec('PRAGMA foreign_keys = ON');
  db.exec(m1);
  // Columns the production Worker added at runtime (see /auth/github).
  db.exec('ALTER TABLE users ADD COLUMN display_name TEXT');
  db.exec('ALTER TABLE users ADD COLUMN github_access_token TEXT');

  db.prepare(
    "INSERT INTO users (id, github_id, username, display_name, github_access_token, created_at) VALUES ('u1', 42, 'alice', 'Alice', 'tok', 1000)",
  ).run();
  db.prepare(
    "INSERT INTO posts (id, author_id, body, created_at) VALUES ('p1', 'u1', 'hello gitchat', 2000)",
  ).run();
  db.prepare(
    "INSERT INTO inbox (id, recipient_id, sender_id, ciphertext, created_at, expires_at) VALUES ('i1', 'u1', 'u1', 'cipher', 3000, 4000)",
  ).run();

  db.exec(m2);
  db.exec(m2); // idempotent re-apply

  assert.equal(db.prepare('SELECT username, display_name FROM users').get().username, 'alice');
  assert.equal(db.prepare('SELECT display_name FROM users').get().display_name, 'Alice');
  assert.equal(db.prepare('SELECT body FROM posts').get().body, 'hello gitchat');
  assert.equal(db.prepare('SELECT ciphertext FROM inbox').get().ciphertext, 'cipher');

  const tables = db.prepare(
    "SELECT name FROM sqlite_master WHERE type='table' AND name IN ('bots','installations','user_repo_links','bot_threads','bot_messages','bot_tokens','webhook_deliveries')",
  ).all().map((r) => r.name).sort();
  assert.deepEqual(tables, [
    'bot_messages', 'bot_threads', 'bot_tokens', 'bots',
    'installations', 'user_repo_links', 'webhook_deliveries',
  ]);

  // Bot registry seeded exactly once despite double-apply.
  assert.equal(db.prepare('SELECT COUNT(*) AS n FROM bots').get().n, 4);

  // FK chain works end to end.
  db.prepare("INSERT INTO installations (id, account_login, updated_at, created_at) VALUES (4242, 'alice', 1, 1)").run();
  db.prepare("INSERT INTO user_repo_links (id, user_id, installation_id, repo_id, repo_full_name, added_at) VALUES ('l1', 'u1', 4242, 123, 'alice/repo', 1)").run();
  db.prepare("INSERT INTO bot_threads (id, user_id, repo_id, repo_full_name, bot_login, created_at) VALUES ('t1', 'u1', 123, 'alice/repo', 'dependabot[bot]', 1)").run();
  db.prepare("INSERT INTO bot_messages (id, thread_id, bot_login, kind, created_at) VALUES ('m1', 't1', 'dependabot[bot]', 'pr_opened', 2)").run();
  assert.equal(db.prepare('SELECT COUNT(*) AS n FROM bot_messages').get().n, 1);

  // FK enforcement: message for a nonexistent thread is rejected.
  assert.throws(() =>
    db.prepare("INSERT INTO bot_messages (id, thread_id, bot_login, kind, created_at) VALUES ('m2', 'nope', 'dependabot[bot]', 'status', 3)").run(),
  );
  db.close();
});
