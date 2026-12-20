-- Gitchat D1 schema — migration 0013_call_engine_hardening
-- Atomic call signaling: monotonic state machine metadata on pending_calls
-- (created in 0006, extended in 0012) + append-only ICE candidate table.
-- Pure INSERTs into call_ice_candidates eliminate the JSON-array
-- read-modify-write races on pending_calls.caller_ice/callee_ice (kept for
-- backward compatibility with older readers).

ALTER TABLE pending_calls ADD COLUMN end_reason TEXT;
ALTER TABLE pending_calls ADD COLUMN accepted_at TEXT;
ALTER TABLE pending_calls ADD COLUMN ended_at TEXT;
ALTER TABLE pending_calls ADD COLUMN updated_at TEXT;

CREATE TABLE IF NOT EXISTS call_ice_candidates (
  id             INTEGER PRIMARY KEY AUTOINCREMENT,
  call_id        TEXT NOT NULL,
  role           TEXT NOT NULL CHECK (role IN ('caller', 'callee')),
  candidate_json TEXT NOT NULL,
  created_at     TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_call_ice_lookup
  ON call_ice_candidates (call_id, role, id);
