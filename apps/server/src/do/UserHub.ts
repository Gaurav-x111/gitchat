// Per-user Durable Object (one instance per canonical users.id) fanning out
// real-time events to the user's live WebSocket clients: bot messages,
// DM `message.new` / `message.status`, `presence`, and call signaling.
// SQLite-backed with WebSocket Hibernation: idle sockets cost nothing, and
// the DO can wake to deliver a push. D1 remains the source of truth for
// offline delivery (clients reconcile via GET /messages/:peer cursors).
//
// Entrypoints:
//   GET  /ws[/bots]          (Worker verifies JWT, then forwards upgrade)
//   GET  /presence           -> { online, last_seen } for this user
//   POST /notify             (internal, Worker -> DO stub fetch)
//        body: any event payload, usually { type, ... }
//        -> broadcasts the payload verbatim to all live sockets and
//           returns { ok, delivered } (0 = recipient offline)

interface NotifyPayload {
  type?: string;
  [key: string]: unknown;
}

import { sendPushToUser } from '../push';

interface HubEnv {
  GITCHAT_D1?: D1Database;
  USER_HUB?: DurableObjectNamespace;
  FIREBASE_SERVICE_ACCOUNT_JSON?: string;
}

export class UserHub {
  private ctx: DurableObjectState;
  private env: HubEnv;

  constructor(ctx: DurableObjectState, env: HubEnv) {
    this.ctx = ctx;
    this.env = env ?? {};
    try {
      this.ctx.storage.sql.exec(
        `CREATE TABLE IF NOT EXISTS hub_state (
           key TEXT PRIMARY KEY, value TEXT NOT NULL)`,
      );
    } catch {
      // SQLite storage unavailable in this runtime: hibernation still works
      // via ctx.getWebSockets(); state is best-effort only.
    }
  }

  private sockets(): WebSocket[] {
    try {
      return this.ctx.getWebSockets();
    } catch {
      return [];
    }
  }

  private broadcast(payload: unknown): number {
    const frame = JSON.stringify(payload);
    let delivered = 0;
    for (const ws of this.sockets()) {
      try {
        ws.send(frame);
        delivered++;
      } catch {
        // Stale socket: hibernation cleanup handles removal.
      }
    }
    return delivered;
  }

  private remember(key: string, value: string): void {
    try {
      this.ctx.storage.sql.exec(
        'INSERT OR REPLACE INTO hub_state (key, value) VALUES (?, ?)',
        key,
        value,
      );
    } catch { /* best-effort */ }
  }

  private recall(key: string): string | null {
    try {
      const rows = this.ctx.storage.sql
        .exec('SELECT value FROM hub_state WHERE key = ?', key)
        .toArray() as Array<{ value: unknown }>;
      return rows.length ? String(rows[0].value) : null;
    } catch {
      return null;
    }
  }

  private presencePayload(online: boolean): Record<string, unknown> {
    let userId = 'unknown';
    let login: string | null = null;
    for (const ws of this.sockets()) {
      try {
        const tag = ws.deserializeAttachment() as { userId?: string; login?: string } | null;
        if (tag?.userId) userId = tag.userId;
        if (tag?.login) login = tag.login;
        if (userId !== 'unknown' || login) break;
      } catch { /* untagged socket */ }
    }
    return {
      type: 'presence', user_id: userId, login, username: login,
      online, last_seen: Date.now(),
    };
  }

  /// Route a client-originated direct frame (`message.send`, `call.*`,
  /// `presence`) to the target user's hub. Best-effort: the Worker's
  /// POST /messages + POST /calls/signal are the canonical paths; this
  /// covers clients that talk straight over the socket. Returns true when
  /// a frame was forwarded.
  private async relayClientFrame(fromUserId: string, frame: Record<string, unknown>): Promise<boolean> {
    try {
      const type = String(frame.type ?? '');
      if (!type.startsWith('call.') && type !== 'message.send' && type !== 'presence') return false;
      const to = String(
        frame.to ?? frame.recipient_username ?? frame.recipient_id ?? frame.recipient ?? frame.peer ?? '',
      );
      if (!to || !this.env.USER_HUB) return false;
      // Resolve the recipient canonically (id | github_id | LOWER(username))
      // so a socket frame addressed to 'ANDSNAP' or a github_id still lands
      // on that user's canonical hub instance.
      let targetId: string | null = null;
      if (this.env.GITCHAT_D1) {
        try {
          const row = await this.env.GITCHAT_D1
            .prepare('SELECT id FROM users WHERE id = ? OR CAST(github_id AS TEXT) = ? OR LOWER(username) = LOWER(?) LIMIT 1')
            .bind(to, to, to)
            .first<{ id: unknown }>();
          if (row?.id != null) targetId = String(row.id);
        } catch { /* fall through */ }
      }
      if (!targetId) targetId = to;
      // Blocked pairs never relay (socket frame or FCM wake-up), in
      // either direction.
      if (this.env.GITCHAT_D1 && fromUserId !== 'unknown' && targetId !== fromUserId) {
        try {
          const blocked = await this.env.GITCHAT_D1
            .prepare('SELECT 1 AS x FROM user_blocks WHERE (blocker_id = ? AND blocked_id = ?) OR (blocker_id = ? AND blocked_id = ?) LIMIT 1')
            .bind(fromUserId, targetId, targetId, fromUserId)
            .first();
          if (blocked) return false;
        } catch { /* pre-0009 DB: no blocks to enforce */ }
      }
      const stub = this.env.USER_HUB.get(this.env.USER_HUB.idFromName(targetId));
      const relayType = type === 'message.send' ? 'message.new' : type;
      await stub.fetch('https://userhub/notify', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ ...frame, type: relayType, from: frame.from ?? fromUserId }),
      });
      // Wake the recipient's devices over FCM (best-effort; the Worker
      // POST /messages path is the canonical push trigger).
      try {
        if (type === 'message.send') {
          await sendPushToUser(this.env, this.env.GITCHAT_D1, targetId, {
            type: 'message.new',
            messageId: String(frame.message_id ?? frame.messageId ?? ''),
            senderId: fromUserId,
            senderLogin: String(frame.from ?? ''),
            senderAvatar: String(frame.senderAvatar ?? ''),
            preview: String(frame.preview ?? ''),
            createdAt: String(frame.created_at ?? Date.now()),
          }, { ttl: '2419200s' });
        } else if (type === 'call.invite') {
          await sendPushToUser(this.env, this.env.GITCHAT_D1, targetId, {
            type: 'call.invite',
            callId: String(frame.call_id ?? frame.callId ?? ''),
            callerId: fromUserId,
            callerLogin: String(frame.from ?? ''),
            callerAvatar: String(frame.callerAvatar ?? ''),
            isVideo: String(frame.video === true),
            sdpOffer: String(frame.sdp ?? ''),
          }, { ttl: '30s' });
        } else if (type === 'call.hangup' || type === 'call.reject') {
          await sendPushToUser(this.env, this.env.GITCHAT_D1, targetId, {
            type: 'call.ended',
            callId: String(frame.call_id ?? frame.callId ?? ''),
          }, { ttl: '30s' });
        }
      } catch { /* push never fails the relay */ }
      return true;
    } catch {
      return false;
    }
  }

  async fetch(request: Request): Promise<Response> {
    const url = new URL(request.url);

    if (request.method === 'GET' && url.pathname.endsWith('/presence')) {
      const lastPing = Number(this.recall('last_ping') ?? 0);
      const online = this.sockets().length > 0 || (lastPing > 0 && Date.now() - lastPing < 60_000);
      return Response.json({ online, last_seen: lastPing || null, sockets: this.sockets().length });
    }

    if (request.method === 'POST' && url.pathname.endsWith('/notify')) {
      const body = (await request.json().catch(() => ({}))) as NotifyPayload;
      // Bots keep their historical {type:'bot_message', thread_id, message}
      // shape; every other producer's payload broadcasts verbatim.
      const payload = body.type === 'bot_message' || body.thread_id !== undefined
        ? { type: 'bot_message', thread_id: body.thread_id ?? null, message: body.message ?? null }
        : body;
      const delivered = this.broadcast(payload);
      return Response.json({ ok: true, delivered });
    }

    if (request.headers.get('Upgrade') === 'websocket') {
      const userId = url.searchParams.get('userId') ?? 'unknown';
      const login = url.searchParams.get('login');
      const pair = new WebSocketPair();
      const [client, server] = Object.values(pair);
      this.ctx.acceptWebSocket(server);
      server.serializeAttachment({ userId, login, connectedAt: Date.now() });
      this.remember('last_ping', String(Date.now()));
      try {
        server.send(JSON.stringify({ type: 'connected', user_id: userId, login }));
        server.send(JSON.stringify(this.presencePayload(true)));
      } catch { /* socket racing closed */ }
      return new Response(null, { status: 101, webSocket: client });
    }

    return new Response('Expected WebSocket upgrade or POST /notify', { status: 426 });
  }

  async webSocketMessage(ws: WebSocket, data: string | ArrayBuffer): Promise<void> {
    const text = typeof data === 'string' ? data : '';
    let parsed: Record<string, unknown> | null = null;
    try { parsed = JSON.parse(text) as Record<string, unknown>; } catch { /* non-JSON: ignore */ }
    this.remember('last_ping', String(Date.now()));
    if (parsed?.type === 'ping') {
      try { ws.send(JSON.stringify({ type: 'pong' })); } catch { /* closed */ }
      return;
    }
    if (parsed) {
      let fromUserId = 'unknown';
      try {
        const tag = ws.deserializeAttachment() as { userId?: string } | null;
        if (tag?.userId) fromUserId = tag.userId;
      } catch { /* untagged */ }
      await this.relayClientFrame(fromUserId, parsed);
    }
  }

  async webSocketClose(ws: WebSocket, code: number, reason: string, _wasClean: boolean): Promise<void> {
    this.remember('last_ping', String(Date.now()));
    try { ws.close(code, reason); } catch { /* already closed */ }
    // Remaining sockets of this same user learn the tab closed; peers are
    // fanned out by the Worker on next connect/message activity.
    if (this.sockets().length === 0) {
      this.broadcast(this.presencePayload(false));
    }
  }

  async webSocketError(ws: WebSocket, _error: unknown): Promise<void> {
    try { ws.close(1011, 'error'); } catch { /* already closed */ }
  }
}
