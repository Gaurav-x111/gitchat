// Group message/member models + deterministic ordering helpers.
// Ordering is by server-allocated groupSeq (never phone clocks); optimistic
// messages (no seq yet) sort after confirmed ones until the server replies.
library;

import 'dart:convert' as json_lib;

DateTime? parseGroupTimestamp(Object? raw) {
  if (raw == null) return null;
  if (raw is num) {
    final v = raw.toInt();
    if (v == 0) return null;
    // Server mixes epoch ms (legacy) and ISO strings; tolerate µs too.
    if (v > 1000000000000000) return DateTime.fromMicrosecondsSinceEpoch(v);
    return DateTime.fromMillisecondsSinceEpoch(v);
  }
  if (raw is String && raw.isNotEmpty) {
    var iso = raw.trim().replaceFirst(' ', 'T');
    if (!RegExp(r'(Z|[+-]\d{2}:?\d{2})$').hasMatch(iso)) iso = '${iso}Z';
    return DateTime.tryParse(iso)?.toLocal();
  }
  return null;
}

class GroupReaction {
  const GroupReaction({
    required this.emoji,
    required this.count,
    this.users = const [],
    this.reactedByMe = false,
  });

  final String emoji;
  final int count;
  final List<String> users;
  final bool reactedByMe;

  factory GroupReaction.fromJson(Map<String, dynamic> j) => GroupReaction(
        emoji: j['emoji']?.toString() ?? '',
        count: (j['count'] as num?)?.toInt() ?? (j['users'] as List?)?.length ?? 0,
        users: ((j['users'] as List?) ?? const [])
            .map((e) => e.toString())
            .toList(),
        reactedByMe: j['reactedByMe'] == true || j['reacted_by_me'] == true,
      );

  Map<String, dynamic> toJson() => {
        'emoji': emoji,
        'count': count,
        'users': users,
        if (reactedByMe) 'reactedByMe': true,
      };
}

class GroupMessage {
  const GroupMessage({
    required this.id,
    this.clientTempId,
    this.groupSeq,
    this.senderId = '',
    this.senderUsername = '',
    this.text = '',
    this.msgType = 'text',
    this.attachment,
    this.replyToId,
    this.replyToSender,
    this.replyToPreview,
    this.createdAt,
    this.editedAt,
    this.deletedAt,
    this.status = 'sent',
    this.reactions = const [],
  });

  final String id;
  final String? clientTempId;
  final int? groupSeq;
  final String senderId;
  final String senderUsername;
  final String text;
  final String msgType;
  final Map<String, dynamic>? attachment;
  final String? replyToId;
  final String? replyToSender;
  final String? replyToPreview;
  final DateTime? createdAt;
  final DateTime? editedAt;
  final DateTime? deletedAt;

  /// Local delivery state: `sending` | `sent` | `failed`.
  final String status;
  final List<GroupReaction> reactions;

  bool get isSystem => msgType == 'system';
  bool get isDeleted => deletedAt != null;
  bool get isOptimistic => groupSeq == null && id.startsWith('local-');

  factory GroupMessage.fromJson(Map<String, dynamic> j) {
    final attachmentRaw = j['attachment'] ?? j['attachment_json'];
    Map<String, dynamic>? attachment;
    if (attachmentRaw is Map) {
      attachment = attachmentRaw.cast<String, dynamic>();
    } else if (attachmentRaw is String && attachmentRaw.isNotEmpty) {
      try {
        final decoded = attachmentRaw;
        // Stored JSON string: decode conservatively.
        attachment = _tryParseMap(decoded);
      } catch (_) {
        attachment = null;
      }
    }
    final reactionsRaw = j['reactions'];
    return GroupMessage(
      id: j['id']?.toString() ?? '',
      clientTempId:
          (j['client_temp_id'] ?? j['clientTempId'] ?? j['client_message_id'])
              ?.toString(),
      groupSeq: (j['group_seq'] ?? j['groupSeq']) is num
          ? (j['group_seq'] ?? j['groupSeq'] as num).toInt()
          : int.tryParse('${j['group_seq'] ?? j['groupSeq'] ?? ''}'),
      senderId: (j['sender_id'] ?? j['senderId'])?.toString() ?? '',
      senderUsername:
          (j['sender_username'] ?? j['senderUsername'] ?? j['sender_login'] ?? '')
              .toString(),
      text: (j['ciphertext'] ?? j['text'] ?? j['body'] ?? '').toString(),
      msgType: (j['msg_type'] ?? j['msgType'] ?? 'text').toString(),
      attachment: attachment,
      replyToId: (j['reply_to_id'] ?? j['replyToId'])?.toString(),
      replyToSender: (j['reply_to_sender'] ?? j['replyToSender'])?.toString(),
      replyToPreview:
          (j['reply_to_preview'] ?? j['replyToPreview'])?.toString(),
      createdAt: parseGroupTimestamp(j['created_at'] ?? j['createdAt']),
      editedAt: parseGroupTimestamp(j['edited_at'] ?? j['editedAt']),
      deletedAt: parseGroupTimestamp(j['deleted_at'] ?? j['deletedAt']),
      status: (j['status'] ?? 'sent').toString(),
      reactions: reactionsRaw is List
          ? reactionsRaw
              .whereType<Map>()
              .map((e) => GroupReaction.fromJson(e.cast<String, dynamic>()))
              .toList()
          : const [],
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        if (clientTempId != null) 'client_temp_id': clientTempId,
        if (groupSeq != null) 'group_seq': groupSeq,
        'sender_id': senderId,
        'sender_username': senderUsername,
        'ciphertext': text,
        'msg_type': msgType,
        if (attachment != null) 'attachment': attachment,
        if (replyToId != null) 'reply_to_id': replyToId,
        if (replyToSender != null) 'reply_to_sender': replyToSender,
        if (replyToPreview != null) 'reply_to_preview': replyToPreview,
        if (createdAt != null)
          'created_at': createdAt!.toIso8601String(),
        if (editedAt != null) 'edited_at': editedAt!.toIso8601String(),
        'status': status,
        'reactions': reactions.map((r) => r.toJson()).toList(),
      };

  GroupMessage copyWith({
    String? id,
    int? groupSeq,
    String? status,
    List<GroupReaction>? reactions,
    String? text,
    DateTime? editedAt,
    DateTime? deletedAt,
  }) =>
      GroupMessage(
        id: id ?? this.id,
        clientTempId: clientTempId,
        groupSeq: groupSeq ?? this.groupSeq,
        senderId: senderId,
        senderUsername: senderUsername,
        text: text ?? this.text,
        msgType: msgType,
        attachment: attachment,
        replyToId: replyToId,
        replyToSender: replyToSender,
        replyToPreview: replyToPreview,
        createdAt: createdAt,
        editedAt: editedAt ?? this.editedAt,
        deletedAt: deletedAt ?? this.deletedAt,
        status: status ?? this.status,
        reactions: reactions ?? this.reactions,
      );
}

Map<String, dynamic>? _tryParseMap(String raw) {
  try {
    final decoded = json_lib.jsonDecode(raw);
    return decoded is Map ? decoded.cast<String, dynamic>() : null;
  } catch (_) {
    return null;
  }
}

class GroupMember {
  const GroupMember({
    required this.userId,
    this.username = '',
    this.avatarUrl,
    this.role = 'member',
    this.lastReadSeq = 0,
    this.lastReadAt,
    this.lastSeen,
    this.joinedAt,
  });

  final String userId;
  final String username;
  final String? avatarUrl;
  final String role;
  final int lastReadSeq;
  final DateTime? lastReadAt;
  final DateTime? lastSeen;
  final int? joinedAt;

  bool get isAdmin => role == 'owner' || role == 'admin';
  String get displayName => username.isNotEmpty ? username : userId;

  factory GroupMember.fromJson(Map<String, dynamic> j) => GroupMember(
        userId: (j['user_id'] ?? j['userId'] ?? j['id'] ?? '').toString(),
        username: (j['username'] ?? j['login'] ?? '').toString(),
        avatarUrl: (j['avatar_url'] ?? j['avatarUrl'])?.toString(),
        role: (j['role'] ?? 'member').toString(),
        lastReadSeq: ((j['last_read_seq'] ?? j['lastReadSeq']) as num?)?.toInt() ?? 0,
        lastReadAt: parseGroupTimestamp(j['last_read_at'] ?? j['lastReadAt']),
        lastSeen: parseGroupTimestamp(j['last_seen'] ?? j['lastSeen']),
        joinedAt: (j['joined_at'] ?? j['joinedAt']) is num
            ? (j['joined_at'] ?? j['joinedAt'] as num).toInt()
            : int.tryParse('${j['joined_at'] ?? j['joinedAt'] ?? ''}'),
      );

  Map<String, dynamic> toJson() => {
        'user_id': userId,
        'username': username,
        if (avatarUrl != null) 'avatar_url': avatarUrl,
        'role': role,
        'last_read_seq': lastReadSeq,
        if (lastReadAt != null) 'last_read_at': lastReadAt!.toIso8601String(),
      };
}

class GroupInfoData {
  const GroupInfoData({
    required this.id,
    this.name = '',
    this.avatarUrl,
    this.description,
    this.statusText,
    this.statusUpdatedBy,
    this.statusUpdatedByUsername,
    this.statusUpdatedAt,
    this.settings = const {},
    this.memberCount = 0,
    this.myRole,
    this.pinnedMessageId,
    this.inviteCode,
    this.updatedAt,
  });

  final String id;
  final String name;
  final String? avatarUrl;
  final String? description;
  final String? statusText;
  final String? statusUpdatedBy;
  final String? statusUpdatedByUsername;
  final DateTime? statusUpdatedAt;
  final Map<String, dynamic> settings;
  final int memberCount;
  final String? myRole;
  final String? pinnedMessageId;
  final String? inviteCode;
  final DateTime? updatedAt;

  bool get isAdmin => myRole == 'owner' || myRole == 'admin';
  bool get onlyAdminsEditInfo => settings['onlyAdminsEditInfo'] == true;

  factory GroupInfoData.fromJson(Map<String, dynamic> j) {
    final settingsRaw = j['settings'];
    return GroupInfoData(
      id: (j['id'] ?? j['group_id'] ?? '').toString(),
      name: (j['name'] ?? '').toString(),
      avatarUrl: (j['avatar_url'] ?? j['avatarUrl'])?.toString(),
      description: j['description']?.toString(),
      statusText: (j['status_text'] ?? j['statusText'])?.toString(),
      statusUpdatedBy:
          (j['status_updated_by'] ?? j['statusUpdatedBy'])?.toString(),
      statusUpdatedByUsername:
          (j['status_updated_by_username'] ?? j['updated_by_username'])
              ?.toString(),
      statusUpdatedAt:
          parseGroupTimestamp(j['status_updated_at'] ?? j['statusUpdatedAt']),
      settings: settingsRaw is Map
          ? settingsRaw.cast<String, dynamic>()
          : const {},
      memberCount:
          ((j['member_count'] ?? j['memberCount']) as num?)?.toInt() ?? 0,
      myRole: (j['my_role'] ?? j['myRole'])?.toString(),
      pinnedMessageId:
          (j['pinned_message_id'] ?? j['pinnedMessageId'])?.toString(),
      inviteCode: (j['invite_code'] ?? j['inviteCode'])?.toString(),
      updatedAt: parseGroupTimestamp(j['updated_at'] ?? j['updatedAt']),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        if (avatarUrl != null) 'avatar_url': avatarUrl,
        if (description != null) 'description': description,
        if (statusText != null) 'status_text': statusText,
        if (statusUpdatedBy != null) 'status_updated_by': statusUpdatedBy,
        if (statusUpdatedAt != null)
          'status_updated_at': statusUpdatedAt!.toIso8601String(),
        'settings': settings,
        'member_count': memberCount,
        if (myRole != null) 'my_role': myRole,
        if (pinnedMessageId != null) 'pinned_message_id': pinnedMessageId,
        if (inviteCode != null) 'invite_code': inviteCode,
      };
}

/// Deterministic total order: `(groupSeq ?? ∞, createdAt, id)`.
int compareGroupMessages(GroupMessage a, GroupMessage b) {
  const inf = 1 << 62;
  final bySeq = (a.groupSeq ?? inf).compareTo(b.groupSeq ?? inf);
  if (bySeq != 0) return bySeq;
  final at = a.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
  final bt = b.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
  final byTime = at.compareTo(bt);
  if (byTime != 0) return byTime;
  return a.id.compareTo(b.id);
}

/// Deduplicate by `id` and by `clientTempId` (server-confirmed rows win over
/// optimistic locals), then sort by the deterministic total order.
List<GroupMessage> sortAndDedupeGroupMessages(List<GroupMessage> input) {
  final byId = <String, GroupMessage>{};
  final byTemp = <String, String>{}; // tempId -> winning id
  bool confirmed(GroupMessage m) => m.groupSeq != null && m.id.isNotEmpty && !m.id.startsWith('local-');
  for (final m in input) {
    final temp = m.clientTempId;
    final existingByTemp = temp != null && temp.isNotEmpty ? byId[byTemp[temp]] : null;
    final existingById = m.id.isNotEmpty ? byId[m.id] : null;
    final existing = existingByTemp ?? existingById;
    if (existing != null) {
      final winner = confirmed(m) && !confirmed(existing)
          ? m
          : (confirmed(existing) ? existing : m);
      if (winner.id.isNotEmpty) byId[winner.id] = winner;
      // Drop the loser's id slot if it differs.
      if (existing.id.isNotEmpty && existing.id != winner.id) byId.remove(existing.id);
      if (temp != null && temp.isNotEmpty) byTemp[temp] = winner.id;
      continue;
    }
    if (m.id.isNotEmpty) byId[m.id] = m;
    if (temp != null && temp.isNotEmpty && m.id.isNotEmpty) byTemp[temp] = m.id;
  }
  final out = byId.values.toList()..sort(compareGroupMessages);
  return out;
}
