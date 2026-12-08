// apps/server/src/do/CallRoom.ts
//! SQLite-backed call signaling room using WebSocket Hibernation.
//! Signaling only: WebRTC media stays peer-to-peer between participants.

interface SignalMessage {
  type: 'join' | 'offer' | 'answer' | 'ice-candidate' | 'ring-user' | 'leave';
  from?: string;
  to?: string;
  username?: string;
  video?: boolean;
  sdp?: string;
  candidate?: unknown;
  roomId?: string;
  participants?: Participant[];
}

interface Participant {
  username: string;
  video: boolean;
  joinedAt: number;
}

interface SqlStorageLike {
  exec(
    query: string,
    ...bindings: unknown[]
  ): { toArray(): Record<string, unknown>[] };
}

type StateWithSql = DurableObjectState & { sql?: SqlStorageLike };

export class CallRoom {
  private state: DurableObjectState;
  private roomId: string;

  constructor(state: DurableObjectState) {
    this.state = state;
    this.roomId = 'room';
    this.sql.exec(
      'CREATE TABLE IF NOT EXISTS participants (username TEXT PRIMARY KEY, video INTEGER NOT NULL, joined_at INTEGER NOT NULL)',
    );
  }

  private get sql(): SqlStorageLike {
    const direct = (this.state as StateWithSql).sql;
    if (direct) return direct;
    const storage = this.state.storage as unknown as { sql?: SqlStorageLike };
    if (storage.sql) return storage.sql;
    throw new Error('SQLite storage is not available in this Durable Object');
  }

  private participants(): Participant[] {
    const rows = this.sql
      .exec('SELECT username, video, joined_at FROM participants')
      .toArray();
    return rows.map((row: Record<string, unknown>) => ({
      username: String(row.username),
      video: Boolean(row.video),
      joinedAt: Number(row.joined_at),
    }));
  }

  private broadcast(message: SignalMessage, except?: WebSocket): void {
    const payload = JSON.stringify(message);
    for (const ws of this.state.getWebSockets()) {
      if (ws === except) continue;
      try {
        ws.send(payload);
      } catch {
        // A stale socket will be cleaned up by hibernation.
      }
    }
  }

  private sendTo(ws: WebSocket, message: SignalMessage): void {
    try {
      ws.send(JSON.stringify(message));
    } catch {
      // Ignore closed sockets.
    }
  }

  async fetch(request: Request): Promise<Response> {
    if (request.headers.get('Upgrade') !== 'websocket') {
      return new Response('Expected WebSocket upgrade', { status: 426 });
    }
    const url = new URL(request.url);
    this.roomId = url.searchParams.get('roomId') ?? this.roomId;
    const pair = new WebSocketPair();
    const [client, server] = Object.values(pair);
    this.state.acceptWebSocket(server);
    this.sendTo(server, {
      type: 'join',
      roomId: this.roomId,
      from: 'room',
      to: undefined,
      username: undefined,
    });
    return new Response(null, { status: 101, webSocket: client });
  }

  async webSocketMessage(ws: WebSocket, data: string | ArrayBuffer): Promise<void> {
    let message: SignalMessage;
    try {
      message = JSON.parse(typeof data === 'string' ? data : '{}') as SignalMessage;
    } catch {
      return;
    }

    const tag = ws.deserializeAttachment() as { username?: string } | null;
    const from = tag?.username ?? message.from ?? 'guest';

    switch (message.type) {
      case 'join': {
        const username = message.username ?? from;
        ws.serializeAttachment({ username });
        this.sql.exec(
          'INSERT OR REPLACE INTO participants (username, video, joined_at) VALUES (?, ?, ?)',
          username,
          message.video ? 1 : 0,
          Date.now(),
        );
        this.sendTo(ws, {
          type: 'join',
          roomId: this.roomId,
          from: 'room',
          to: username,
          participants: this.participants(),
        });
        this.broadcast(
          { type: 'join', from, username, video: message.video },
          ws,
        );
        break;
      }
      case 'offer':
      case 'answer':
      case 'ice-candidate':
        this.broadcast({ ...message, from }, ws);
        break;
      case 'ring-user':
        this.broadcast({ type: 'ring-user', from, to: message.to, roomId: this.roomId });
        break;
      case 'leave': {
        this.sql.exec('DELETE FROM participants WHERE username = ?', from);
        this.broadcast({ type: 'leave', from });
        break;
      }
    }
  }

  async webSocketClose(
    ws: WebSocket,
    code: number,
    reason: string,
    wasClean: boolean,
  ): Promise<void> {
    const tag = ws.deserializeAttachment() as { username?: string } | null;
    if (tag?.username) {
      this.sql.exec('DELETE FROM participants WHERE username = ?', tag.username);
      this.broadcast({ type: 'leave', from: tag.username });
    }
  }
}
