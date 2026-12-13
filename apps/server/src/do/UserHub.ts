// Per-user Durable Object (one instance per GitChat user_id) that fans out
// server-bridged GitHub Bot messages to the user's live WebSocket clients.
// SQLite-backed with WebSocket Hibernation: idle sockets cost nothing, and
// the DO can wake to deliver a push. Offline delivery is NOT this DO's job —
// clients reconcile via GET /bots/threads/:id/messages cursors (D1 is truth).
//
// Entrypoints:
//   GET  /ws/bots            (Worker verifies JWT, then forwards the upgrade)
//   POST /notify             (internal, Worker -> DO stub fetch)
//        body: { type: "bot_message", thread_id, message }
//        -> broadcasts { type: "bot_message", thread_id, message } frames

interface NotifyPayload {
  type?: string;
  thread_id?: string;
  message?: unknown;
}

export class UserHub {
  private ctx: DurableObjectState;

  constructor(ctx: DurableObjectState, _env: unknown) {
    this.ctx = ctx;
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

  async fetch(request: Request): Promise<Response> {
    const url = new URL(request.url);

    if (request.method === 'POST' && url.pathname.endsWith('/notify')) {
      const body = (await request.json().catch(() => ({}))) as NotifyPayload;
      const delivered = this.broadcast({
        type: 'bot_message',
        thread_id: body.thread_id ?? null,
        message: body.message ?? null,
      });
      return Response.json({ ok: true, delivered });
    }

    if (request.headers.get('Upgrade') === 'websocket') {
      const userId = url.searchParams.get('userId') ?? 'unknown';
      const pair = new WebSocketPair();
      const [client, server] = Object.values(pair);
      this.ctx.acceptWebSocket(server);
      server.serializeAttachment({ userId, connectedAt: Date.now() });
      try {
        server.send(JSON.stringify({ type: 'connected', user_id: userId }));
      } catch { /* socket racing closed */ }
      return new Response(null, { status: 101, webSocket: client });
    }

    return new Response('Expected WebSocket upgrade or POST /notify', { status: 426 });
  }

  async webSocketMessage(ws: WebSocket, data: string | ArrayBuffer): Promise<void> {
    const text = typeof data === 'string' ? data : '';
    let parsed: { type?: string } | null = null;
    try { parsed = JSON.parse(text); } catch { /* non-JSON: ignore */ }
    if (parsed?.type === 'ping') {
      try { ws.send(JSON.stringify({ type: 'pong' })); } catch { /* closed */ }
    }
    // Any other client frame is ignored: bots are push-only over this socket.
  }

  async webSocketClose(ws: WebSocket, code: number, reason: string, _wasClean: boolean): Promise<void> {
    try { ws.close(code, reason); } catch { /* already closed */ }
  }

  async webSocketError(ws: WebSocket, _error: unknown): Promise<void> {
    try { ws.close(1011, 'error'); } catch { /* already closed */ }
  }
}
