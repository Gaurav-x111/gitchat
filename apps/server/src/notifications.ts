// Unified notification schema + event storage helpers (migration 0015).
// Legacy `notifications` rows (type='mention', post_id, comment_id, excerpt)
// remain readable and are enriched with event/target/snippet fields.

const NOTIFICATION_COLUMNS: Array<[string, string]> = [
  ['event_type', 'TEXT'],
  ['target_type', 'TEXT'],
  ['target_id', 'TEXT'],
  ['target_post_id', 'TEXT'],
  ['target_comment_id', 'TEXT'],
  ['target_parent_comment_id', 'TEXT'],
  ['target_group_id', 'TEXT'],
  ['target_group_seq', 'INTEGER'],
  ['target_group_message_id', 'TEXT'],
  ['target_repo_full_name', 'TEXT'],
  ['target_user_login', 'TEXT'],
  ['snippet', 'TEXT'],
  ['metadata_json', 'TEXT'],
  ['dedupe_key', 'TEXT'],
  ['group_key', 'TEXT'],
  ['updated_at', 'TEXT'],
];

const schemaReady = new WeakSet<object>();

/** Idempotent runtime schema for migration 0015 (D1 + test databases). */
export async function ensureNotificationSchema(db: D1Database | undefined): Promise<void> {
  if (!db || schemaReady.has(db as unknown as object)) return;
  try {
    await db.prepare(`CREATE TABLE IF NOT EXISTS notifications (
      id TEXT PRIMARY KEY, recipient_id TEXT NOT NULL, actor_id TEXT,
      type TEXT NOT NULL DEFAULT 'mention', post_id TEXT, comment_id TEXT,
      excerpt TEXT, read_at TEXT, created_at TEXT NOT NULL)`).run();
    for (const [name, type] of NOTIFICATION_COLUMNS) {
      try { await db.prepare(`ALTER TABLE notifications ADD COLUMN ${name} ${type}`).run(); } catch { /* exists */ }
    }
    await db.prepare('CREATE INDEX IF NOT EXISTS idx_notif_recipient ON notifications(recipient_id, created_at DESC)').run();
    await db.prepare('CREATE INDEX IF NOT EXISTS idx_notif_recipient_read ON notifications(recipient_id, read_at, created_at DESC)').run();
    await db.prepare('CREATE INDEX IF NOT EXISTS idx_notif_recipient_event ON notifications(recipient_id, event_type, created_at DESC)').run();
    await db.prepare('CREATE INDEX IF NOT EXISTS idx_notif_actor ON notifications(actor_id, created_at DESC)').run();
    try {
      await db.prepare('CREATE UNIQUE INDEX IF NOT EXISTS idx_notif_dedupe ON notifications(dedupe_key) WHERE dedupe_key IS NOT NULL').run();
    } catch { /* existing duplicate keys: app-level dedupe still applies */ }
  } catch { /* DB without DDL rights: migration 0015 covers prod */ }
  for (const table of ['comments', 'post_comments']) {
    try { await db.prepare(`ALTER TABLE ${table} ADD COLUMN parent_comment_id TEXT`).run(); } catch { /* exists */ }
  }
  try {
    await db.prepare(`CREATE TABLE IF NOT EXISTS notification_mutes (
      user_id TEXT NOT NULL, target_type TEXT NOT NULL,
      target_id TEXT NOT NULL DEFAULT '*', muted_until TEXT,
      created_at TEXT NOT NULL, PRIMARY KEY (user_id, target_type, target_id))`).run();
    await db.prepare('CREATE INDEX IF NOT EXISTS idx_notification_mutes_user ON notification_mutes(user_id, target_type)').run();
    await db.prepare(`CREATE TABLE IF NOT EXISTS github_sync_state (
      user_id TEXT PRIMARY KEY, activity_etag TEXT, activity_snapshot TEXT,
      stars_etag TEXT, stars_snapshot TEXT, last_sync_at TEXT,
      updated_at TEXT NOT NULL)`).run();
  } catch { /* migration 0015 covers prod */ }
  schemaReady.add(db as unknown as object);
}

export interface NotificationInput {
  recipientId: string;
  actorId?: string | null;
  actorUsername?: string | null;
  eventType: string;
  legacyType?: string;
  postId?: string | null;
  commentId?: string | null;
  parentCommentId?: string | null;
  groupId?: string | null;
  groupSeq?: number | null;
  groupMessageId?: string | null;
  repoFullName?: string | null;
  userLogin?: string | null;
  targetType?: string | null;
  targetId?: string | null;
  snippet?: string | null;
  metadata?: Record<string, unknown> | null;
  dedupeKey?: string | null;
  groupKey?: string | null;
  createdAt?: string | number | Date;
  /** Bypass self/block checks only for trusted system tests. */
  allowSelf?: boolean;
}

export function legacyTypeFor(eventType: string): string {
  switch (eventType) {
    case 'post_mention':
    case 'comment_mention':
    case 'group_mention':
      return 'mention';
    case 'post_like':
      return 'like';
    case 'post_comment':
      return 'comment';
    case 'comment_reply':
      return 'reply';
    case 'follow':
      return 'follow';
    case 'group_reply':
      return 'reply';
    case 'github_star':
      return 'star';
    default:
      return eventType || 'mention';
  }
}

function isoCreatedAt(raw: NotificationInput['createdAt']): string {
  if (raw == null) return new Date().toISOString();
  if (raw instanceof Date) return raw.toISOString();
  if (typeof raw === 'number') {
    const ms = raw < 10_000_000_000 ? raw * 1000 : raw;
    return new Date(ms).toISOString();
  }
  const parsed = Date.parse(String(raw));
  return Number.isFinite(parsed) ? new Date(parsed).toISOString() : new Date().toISOString();
}

async function isBlockedPair(db: D1Database, actorId: string, recipientId: string): Promise<boolean> {
  try {
    const row = await db.prepare(
      'SELECT 1 AS x FROM user_blocks WHERE (blocker_id = ? AND blocked_id = ?) OR (blocker_id = ? AND blocked_id = ?) LIMIT 1',
    ).bind(actorId, recipientId, recipientId, actorId).first();
    return !!row;
  } catch { return false; }
}

async function isMuted(db: D1Database, input: NotificationInput): Promise<boolean> {
  try {
    const candidates: Array<[string, string]> = [
      ['all', '*'],
      ['event', input.eventType],
    ];
    if (input.actorId) candidates.push(['actor', String(input.actorId)]);
    if (input.postId) candidates.push(['post', String(input.postId)]);
    if (input.groupId) candidates.push(['group', String(input.groupId)]);
    if (input.repoFullName) candidates.push(['repo', String(input.repoFullName)]);
    if (input.groupKey) candidates.push(['thread', String(input.groupKey)]);
    const nowIso = new Date().toISOString();
    for (const [type, id] of candidates) {
      const row = await db.prepare(
        'SELECT muted_until FROM notification_mutes WHERE user_id = ? AND target_type = ? AND target_id = ? LIMIT 1',
      ).bind(input.recipientId, type, id).first<any>();
      if (!row) continue;
      if (!row.muted_until || String(row.muted_until) > nowIso) return true;
    }
  } catch { /* pre-0015 DB: no mutes */ }
  return false;
}

/** Insert one notification with self/block/mute/dedupe guards. */
export async function createNotification(
  db: D1Database | undefined,
  input: NotificationInput,
): Promise<Record<string, any> | null> {
  if (!db || !input.recipientId || !input.eventType) return null;
  await ensureNotificationSchema(db);
  if (!input.allowSelf && input.actorId && String(input.actorId) === String(input.recipientId)) return null;
  if (input.actorId && String(input.actorId) !== String(input.recipientId)) {
    if (await isBlockedPair(db, String(input.actorId), String(input.recipientId))) return null;
  }
  if (await isMuted(db, input)) return null;
  const createdAt = isoCreatedAt(input.createdAt);
  const eventType = input.eventType;
  const legacyType = input.legacyType ?? legacyTypeFor(eventType);
  const postId = input.postId ?? input.targetId ?? null;
  const snippet = String(input.snippet ?? input.metadata?.snippet ?? '').replace(/\s+/g, ' ').trim().slice(0, 280);
  const targetType = input.targetType ?? (
    eventType.startsWith('group') ? 'group_message'
      : eventType === 'follow' ? 'profile'
        : eventType.startsWith('github') ? 'repo'
          : 'post'
  );
  const targetId = input.targetId ?? (
    eventType.startsWith('group') ? input.groupMessageId ?? null
      : eventType === 'follow' ? input.recipientId
        : eventType.startsWith('github') ? input.repoFullName ?? null
          : eventType === 'post_like' ? postId
            : input.commentId ?? postId ?? null
  );
  const dedupeKey = input.dedupeKey ?? null;
  if (dedupeKey) {
    try {
      const existing = await db.prepare(
        'SELECT id, recipient_id FROM notifications WHERE dedupe_key = ? LIMIT 1',
      ).bind(dedupeKey).first<any>();
      if (existing) return { id: String(existing.id), deduped: true, recipient_id: existing.recipient_id };
    } catch { /* column/index missing: insert below */ }
  }
  const id = crypto.randomUUID();
  const metadataObj: Record<string, unknown> = { ...(input.metadata ?? {}) };
  if (input.actorUsername && !metadataObj.actor_login) metadataObj.actor_login = input.actorUsername;
  const metadataJson = Object.keys(metadataObj).length ? JSON.stringify(metadataObj) : null;
  try {
    await db.prepare(
      `INSERT INTO notifications (
        id, recipient_id, actor_id, type, post_id, comment_id, excerpt, read_at, created_at,
        event_type, target_type, target_id, target_post_id, target_comment_id,
        target_parent_comment_id, target_group_id, target_group_seq,
        target_group_message_id, target_repo_full_name, target_user_login,
        snippet, metadata_json, dedupe_key, group_key, updated_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?, NULL, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
    ).bind(
      id, input.recipientId, input.actorId ?? null, legacyType,
      input.postId ?? (targetType === 'post' ? targetId : null),
      input.commentId ?? null, snippet, createdAt,
      eventType, targetType, targetId,
      input.postId ?? null, input.commentId ?? null, input.parentCommentId ?? null,
      input.groupId ?? null, input.groupSeq ?? null,
      input.groupMessageId ?? null, input.repoFullName ?? null, input.userLogin ?? null,
      snippet, metadataJson, dedupeKey, input.groupKey ?? null, createdAt,
    ).run();
    return { id, recipient_id: input.recipientId, event_type: eventType, created_at: createdAt };
  } catch (err) {
    if (dedupeKey) {
      try {
        const existing = await db.prepare(
          'SELECT id, recipient_id FROM notifications WHERE dedupe_key = ? LIMIT 1',
        ).bind(dedupeKey).first<any>();
        if (existing) return { id: String(existing.id), deduped: true, recipient_id: existing.recipient_id };
      } catch { /* fall through */ }
    }
    // Pre-0015 schema: preserve legacy insert so core events still store.
    try {
      await db.prepare(
        'INSERT INTO notifications (id, recipient_id, actor_id, type, post_id, comment_id, excerpt, read_at, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, NULL, ?)',
      ).bind(id, input.recipientId, input.actorId ?? null, legacyType, input.postId ?? null,
        input.commentId ?? null, snippet, createdAt).run();
      return { id, recipient_id: input.recipientId, event_type: eventType, created_at: createdAt };
    } catch { return null; }
  }
}

export function notificationView(n: any): Record<string, unknown> {
  const eventType = String(n.event_type ?? n.type ?? 'mention');
  const postId = n.target_post_id ?? n.post_id ?? null;
  const commentId = n.target_comment_id ?? n.comment_id ?? null;
  const parentCommentId = n.target_parent_comment_id ?? null;
  const groupId = n.target_group_id ?? null;
  const groupSeq = n.target_group_seq != null ? Number(n.target_group_seq) : null;
  const groupMessageId = n.target_group_message_id ?? null;
  const repoFullName = n.target_repo_full_name ?? null;
  const userLogin = n.target_user_login ?? null;
  const targetType = n.target_type ?? (groupId ? 'group_message' : eventType === 'follow' ? 'profile' : repoFullName ? 'repo' : 'post');
  const targetId = n.target_id ?? groupMessageId ?? repoFullName ?? userLogin ?? commentId ?? postId ?? null;
  const snippet = n.snippet ?? n.excerpt ?? '';
  let metadata: unknown = null;
  try {
    metadata = n.metadata_json ? JSON.parse(String(n.metadata_json)) : null;
  } catch { metadata = null; }
  const isRead = n.read_at != null;
  const metaObj = (metadata && typeof metadata === 'object') ? metadata as Record<string, unknown> : {};
  const actorLogin = String(n.actor_username ?? n.actor_login ?? metaObj.actor_login ?? '');
  const actorAvatar = String(n.actor_avatar ?? n.actor_avatar_url ?? metaObj.actor_avatar ?? '');
  const target = {
    type: targetType,
    id: targetId,
    post_id: postId,
    postId,
    comment_id: commentId,
    commentId,
    parent_comment_id: parentCommentId,
    parentCommentId,
    group_id: groupId,
    groupId,
    group_seq: groupSeq,
    groupSeq,
    message_id: groupMessageId,
    messageId: groupMessageId,
    repo_full_name: repoFullName,
    repoFullName,
    user_login: userLogin,
    userLogin,
  };
  return {
    id: n.id,
    recipient_id: n.recipient_id,
    actor_id: n.actor_id ?? null,
    actor_username: actorLogin,
    actor_login: actorLogin,
    actor_avatar: actorAvatar,
    type: n.type ?? legacyTypeFor(eventType),
    event_type: eventType,
    eventType,
    post_id: postId,
    postId,
    comment_id: commentId,
    commentId,
    parent_comment_id: parentCommentId,
    parentCommentId,
    group_id: groupId,
    groupId,
    group_seq: groupSeq,
    groupSeq,
    group_message_id: groupMessageId,
    groupMessageId,
    target_type: targetType,
    targetType,
    target_id: targetId,
    targetId,
    target_post_id: postId,
    target_comment_id: commentId,
    target_parent_comment_id: parentCommentId,
    target_group_id: groupId,
    target_group_seq: groupSeq,
    target_group_message_id: groupMessageId,
    target_repo_full_name: repoFullName,
    target_user_login: userLogin,
    target,
    excerpt: snippet,
    snippet,
    metadata,
    group_key: n.group_key ?? null,
    groupKey: n.group_key ?? null,
    read_at: n.read_at ?? null,
    is_read: isRead,
    isRead,
    created_at: n.created_at,
    createdAt: n.created_at,
  };
}

const NOTIFICATION_SELECT = `
  SELECT n.*, u.username AS actor_username, u.avatar_url AS actor_avatar
    FROM notifications n
    LEFT JOIN users u ON u.id = n.actor_id`;

/** Build WHERE fragments for notification filters (recipient-scoped). */
export function notificationFilterClause(filterRaw: string, recipientId: string): { sql: string; args: any[] } {
  const filter = String(filterRaw || 'all').toLowerCase();
  const r = String(recipientId);
  switch (filter) {
    case '':
    case 'all':
      return { sql: '', args: [] };
    case 'following':
    case 'following_only':
      return {
        sql: `AND (
          (n.actor_id IS NOT NULL AND n.actor_id IN (SELECT followee_id FROM follows WHERE follower_id = ?))
          OR (n.event_type = 'github_star' AND COALESCE(n.metadata_json, '') LIKE '%"following":true%')
        )`,
        args: [r],
      };
    case 'mentions':
    case 'mention':
      return {
        sql: `AND (n.event_type IN ('post_mention','comment_mention','group_mention') OR n.type = 'mention')`,
        args: [],
      };
    case 'comments':
    case 'comment':
      return {
        sql: `AND n.event_type IN ('post_comment','comment_reply','comment_mention','group_reply')`,
        args: [],
      };
    case 'likes':
    case 'like':
      return { sql: `AND n.event_type = 'post_like'`, args: [] };
    case 'follows':
    case 'follow':
      return { sql: `AND n.event_type = 'follow'`, args: [] };
    case 'github':
    case 'repos':
    case 'repo':
      return {
        sql: `AND (n.event_type LIKE 'github%' OR n.target_type = 'repo' OR n.target_repo_full_name IS NOT NULL)`,
        args: [],
      };
    case 'groups':
    case 'group':
      return {
        sql: `AND (n.target_group_id IS NOT NULL OR n.event_type LIKE 'group_%')`,
        args: [],
      };
    case 'unread':
      return { sql: 'AND n.read_at IS NULL', args: [] };
    default:
      return { sql: '', args: [] };
  }
}

export async function queryNotifications(
  db: D1Database,
  recipientId: string,
  opts: { filter?: string; limit?: number; before?: string | null; beforeId?: string | null; offset?: number } = {},
): Promise<{ notifications: Record<string, unknown>[]; total: number; unreadCount: number; nextCursor: string | null }> {
  await ensureNotificationSchema(db);
  const limit = Math.min(100, Math.max(1, Number.isFinite(Number(opts.limit)) ? Math.floor(Number(opts.limit)) : 50));
  const offset = Math.max(0, Number.isFinite(Number(opts.offset)) ? Math.floor(Number(opts.offset ?? 0)) : 0);
  const clause = notificationFilterClause(opts.filter ?? 'all', recipientId);
  let where = `WHERE n.recipient_id = ? ${clause.sql}`;
  const args: any[] = [String(recipientId), ...clause.args];
  let cursorSql = '';
  const cursorArgs: any[] = [];
  if (opts.before) {
    // Accept either ISO timestamp or `created_at|id` cursor.
    const raw = String(opts.before);
    const [beforeTs, beforeIdPart] = raw.includes('|') ? raw.split('|', 2) : [raw, opts.beforeId ?? null];
    if (beforeIdPart) {
      cursorSql = ' AND (n.created_at < ? OR (n.created_at = ? AND n.id < ?))';
      cursorArgs.push(beforeTs, beforeTs, beforeIdPart);
    } else {
      cursorSql = ' AND n.created_at < ?';
      cursorArgs.push(beforeTs);
    }
  }
  const listArgs = [...args, ...cursorArgs, limit + 1, offset];
  const rowsRes = await db.prepare(
    `${NOTIFICATION_SELECT} ${where}${cursorSql} ORDER BY n.created_at DESC, n.rowid DESC LIMIT ? OFFSET ?`,
  ).bind(...listArgs).all<any>();
  const rowsAll = (rowsRes as any).results ?? [];
  const hasMore = rowsAll.length > limit;
  const rows = hasMore ? rowsAll.slice(0, limit) : rowsAll;
  const notifications = rows.map(notificationView);
  let total = notifications.length;
  try {
    const countRow = await db.prepare(
      `SELECT COUNT(*) AS n FROM notifications n WHERE n.recipient_id = ? ${clause.sql}`,
    ).bind(...args).first<any>();
    total = Number(countRow?.n ?? notifications.length);
  } catch { /* keep page length */ }
  let unreadCount = 0;
  try {
    const unreadRow = await db.prepare(
      'SELECT COUNT(*) AS n FROM notifications WHERE recipient_id = ? AND read_at IS NULL',
    ).bind(String(recipientId)).first<any>();
    unreadCount = Number(unreadRow?.n ?? 0);
  } catch { unreadCount = notifications.filter((n: any) => !n.is_read).length; }
  const last: any = notifications[notifications.length - 1];
  const nextCursor = hasMore && last
    ? `${String(last.created_at)}|${String(last.id)}`
    : null;
  return { notifications, total, unreadCount, nextCursor };
}

export async function unreadNotificationCount(db: D1Database | undefined, recipientId: string): Promise<number> {
  if (!db || !recipientId) return 0;
  await ensureNotificationSchema(db);
  try {
    const row = await db.prepare(
      'SELECT COUNT(*) AS n FROM notifications WHERE recipient_id = ? AND read_at IS NULL',
    ).bind(String(recipientId)).first<any>();
    return Number(row?.n ?? 0);
  } catch { return 0; }
}

export function eventPushPayload(input: NotificationInput, id?: string): Record<string, unknown> {
  const eventType = input.eventType;
  const pushType = eventType === 'post_mention' || eventType === 'comment_mention' || eventType === 'group_mention'
    ? 'mention'
    : 'notification';
  return {
    type: pushType,
    event_type: eventType,
    notificationId: id ?? '',
    actorLogin: input.actorUsername ?? '',
    actorAvatar: '',
    body: input.snippet ?? '',
    preview: input.snippet ?? '',
    postId: input.postId ?? '',
    commentId: input.commentId ?? '',
    parentCommentId: input.parentCommentId ?? '',
    groupId: input.groupId ?? '',
    groupSeq: input.groupSeq ?? '',
    messageId: input.groupMessageId ?? '',
    repoFullName: input.repoFullName ?? '',
    userLogin: input.userLogin ?? '',
  };
}
