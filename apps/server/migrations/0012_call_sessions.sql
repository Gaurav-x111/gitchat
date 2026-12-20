-- Gitchat D1 schema — migration 0012_call_sessions
-- Durable call sessions on top of pending_calls (0006): state machine,
-- answer SDP and buffered ICE so a cold-launched callee can recover the
-- complete offer via GET /calls/:callId after tapping Accept.

ALTER TABLE pending_calls ADD COLUMN state TEXT NOT NULL DEFAULT 'ringing';
ALTER TABLE pending_calls ADD COLUMN answer_sdp TEXT;
ALTER TABLE pending_calls ADD COLUMN caller_ice TEXT NOT NULL DEFAULT '[]';
ALTER TABLE pending_calls ADD COLUMN callee_ice TEXT NOT NULL DEFAULT '[]';
