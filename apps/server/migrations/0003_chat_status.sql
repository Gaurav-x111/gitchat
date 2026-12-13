-- 0003_chat_status: dedicated in-app Chat Status (presence) column.
-- JSON: {"preset":"coding","emoji":"💻","text":"Coding"} or NULL.
-- Distinct from any GitHub profile status; synced via POST /auth/chat-status.
ALTER TABLE users ADD COLUMN chat_status TEXT;
