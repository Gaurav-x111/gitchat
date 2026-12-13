-- 0004: active flag on repo links (1 = linked). Unlinking hard-deletes the
-- row today; the flag marks live links written by POST /bots/repos/link.
ALTER TABLE user_repo_links ADD COLUMN active INTEGER NOT NULL DEFAULT 1;
