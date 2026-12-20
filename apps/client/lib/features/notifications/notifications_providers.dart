// Server-backed unified notifications (`GET /notifications`) + unread
// count driving the Notifications nav dot. The model mirrors the server
// `notificationView` payload (snake_case + camelCase aliases).
library;

import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../di/feature_providers.dart';
import '../di/providers.dart';

/// Exact GitHub-dark notification palette.
abstract final class NotificationColors {
  static const Color bg = Color(0xFF0E131B);
  static const Color card = Color(0xFF161B22);
  static const Color border = Color(0xFF30363D);
  static const Color textPrimary = Color(0xFFE6EDF3);
  static const Color textMuted = Color(0xFF8B949E);
  static const Color mention = Color(0xFF5CAEFF);
  static const Color starGold = Color(0xFFF2CC60);
  static const Color actionButton = Color(0xFF21262D);
  static const Color rose = Color(0xFFFB7185);
  static const Color green = Color(0xFF3FB950);
  static const Color purple = Color(0xFFBC8CFF);
}

/// Alias used by widgets/tests that refer to the palette as a palette.
typedef NotificationPalette = NotificationColors;

/// Compact relative timestamp for notification headers (`now`, `5m`, `3h`, …).
String compactRelativeTime(DateTime? time, {DateTime? now}) {
  if (time == null) return '';
  final ref = now ?? DateTime.now();
  var diff = ref.difference(time.toLocal());
  if (diff.isNegative) diff = Duration.zero;
  final seconds = diff.inSeconds;
  if (seconds < 45) return 'now';
  final minutes = diff.inMinutes;
  if (minutes < 60) return '${minutes < 1 ? 1 : minutes}m';
  final hours = diff.inHours;
  if (hours < 24) return '${hours}h';
  final days = diff.inDays;
  if (days < 7) return '${days}d';
  if (days < 30) return '${(days / 7).floor()}w';
  if (days < 365) return '${(days / 30).floor()}mo';
  return '${(days / 365).floor()}y';
}

/// Full relative-time alias used by notification widgets.
String notificationRelativeTime(DateTime? time, {DateTime? now}) =>
    compactRelativeTime(time, now: now);

Map<String, dynamic> _asMap(Object? raw) {
  if (raw is Map) return raw.cast<String, dynamic>();
  if (raw is String && raw.trim().isNotEmpty) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) return decoded.cast<String, dynamic>();
    } catch (_) {
      return const <String, dynamic>{};
    }
  }
  return const <String, dynamic>{};
}

int? _asInt(Object? value) {
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value.trim());
  return null;
}

String? _asStringOrNull(Object? value) {
  if (value == null) return null;
  final s = value.toString().trim();
  return s.isEmpty ? null : s;
}

DateTime? _parseDate(Object? raw) {
  if (raw is String && raw.isNotEmpty) {
    var iso = raw.trim().replaceFirst(' ', 'T');
    if (!RegExp(r'(Z|[+-]\d{2}:?\d{2})$').hasMatch(iso)) iso = '${iso}Z';
    return DateTime.tryParse(iso);
  }
  if (raw is num) {
    final n = raw.toInt();
    if (n > 1000000000000000) {
      return DateTime.fromMicrosecondsSinceEpoch(n);
    }
    if (n < 1000000000000) {
      return DateTime.fromMillisecondsSinceEpoch(n * 1000);
    }
    return DateTime.fromMillisecondsSinceEpoch(n);
  }
  return null;
}

String? _firstString(
    Map<String, dynamic> a, Map<String, dynamic> b, List<String> keys) {
  for (final key in keys) {
    final value = _asStringOrNull(a[key] ?? b[key]);
    if (value != null) return value;
  }
  return null;
}

/// Unified server-backed notification model.
class AppNotification {
  const AppNotification({
    required this.id,
    required this.actorLogin,
    this.actorId,
    this.actorAvatar = '',
    this.excerpt = '',
    this.postId,
    this.commentId,
    this.parentCommentId,
    this.eventType = 'post_mention',
    this.legacyType = 'mention',
    this.targetType,
    this.targetId,
    this.groupId,
    this.groupSeq,
    this.groupMessageId,
    this.repoFullName,
    this.targetUserLogin,
    this.metadata = const <String, dynamic>{},
    this.isRead = false,
    this.createdAt,
  });

  final String id;
  final String actorLogin;
  final String? actorId;
  final String actorAvatar;
  final String excerpt;
  final String? postId;
  final String? commentId;
  final String? parentCommentId;
  final String eventType;
  final String legacyType;
  final String? targetType;
  final String? targetId;
  final String? groupId;
  final int? groupSeq;
  final String? groupMessageId;
  final String? repoFullName;
  final String? targetUserLogin;
  final Map<String, dynamic> metadata;
  final bool isRead;
  final DateTime? createdAt;

  String get actorUsername => actorLogin;
  String get type => legacyType;
  String get snippet => excerpt;
  String? get userLogin => targetUserLogin;
  String? get targetRepoFullName => repoFullName;
  String? get targetCommentId => commentId;
  String? get targetPostId => postId;
  String? get messageId => groupMessageId;

  factory AppNotification.fromJson(Map<String, dynamic> json) {
    final target = _asMap(json['target']);
    final metadata = _asMap(json['metadata'] ?? json['metadata_json']);
    final rawType = _asStringOrNull(json['type']);
    final postId = _firstString(json, target,
        const ['post_id', 'postId', 'target_post_id', 'targetPostId']);
    final commentId = _firstString(json, target, const [
      'comment_id',
      'commentId',
      'target_comment_id',
      'targetCommentId'
    ]);
    final rawEvent =
        _firstString(json, target, const ['event_type', 'eventType']) ??
            _asStringOrNull(metadata['event_type']);
    final eventType = rawEvent ?? _inferEventType(rawType, commentId, json);
    final groupSeq = _asInt(_firstString(json, target, const [
          'group_seq',
          'groupSeq',
          'target_group_seq',
          'targetGroupSeq'
        ]) ??
        json['group_seq'] ??
        target['group_seq']);
    final rawRead = json['is_read'] ?? json['isRead'];

    return AppNotification(
      id: (json['id'] ??
              json['notificationId'] ??
              json['notification_id'] ??
              '')
          .toString(),
      actorId: _asStringOrNull(json['actor_id'] ?? json['actorId']),
      actorLogin: (json['actor_username'] ??
              json['actor_login'] ??
              json['actorLogin'] ??
              metadata['actor_login'] ??
              '')
          .toString(),
      actorAvatar: (json['actor_avatar'] ??
              json['actor_avatar_url'] ??
              json['actorAvatar'] ??
              metadata['actor_avatar'] ??
              '')
          .toString(),
      excerpt: (json['excerpt'] ??
              json['snippet'] ??
              json['body'] ??
              json['preview'] ??
              '')
          .toString(),
      postId: postId,
      commentId: commentId,
      parentCommentId: _firstString(json, target, const [
        'parent_comment_id',
        'parentCommentId',
        'target_parent_comment_id',
        'targetParentCommentId'
      ]),
      eventType: eventType,
      legacyType: rawType ?? _legacyTypeFor(eventType),
      targetType: _firstString(
          json, target, const ['target_type', 'targetType', 'type']),
      targetId:
          _firstString(json, target, const ['target_id', 'targetId', 'id']),
      groupId: _firstString(json, target,
          const ['group_id', 'groupId', 'target_group_id', 'targetGroupId']),
      groupSeq: groupSeq,
      groupMessageId: _firstString(json, target, const [
        'group_message_id',
        'groupMessageId',
        'message_id',
        'messageId',
        'target_group_message_id',
        'targetGroupMessageId'
      ]),
      repoFullName: _firstString(json, target, const [
            'repo_full_name',
            'repoFullName',
            'target_repo_full_name',
            'targetRepoFullName',
            'repository'
          ]) ??
          _asStringOrNull(metadata['repo_full_name']),
      targetUserLogin: _firstString(json, target, const [
            'target_user_login',
            'targetUserLogin',
            'user_login',
            'userLogin'
          ]) ??
          _asStringOrNull(metadata['target_user_login']),
      metadata: metadata,
      isRead: rawRead == true ||
          rawRead == 1 ||
          rawRead == 'true' ||
          json['read_at'] != null ||
          json['readAt'] != null,
      createdAt: _parseDate(
          json['created_at'] ?? json['createdAt'] ?? json['created']),
    );
  }

  static String _inferEventType(
      String? legacyType, String? commentId, Map<String, dynamic> json) {
    final groupId = json['group_id'] ??
        json['groupId'] ??
        (json['target'] is Map ? (json['target'] as Map)['group_id'] : null);
    switch ((legacyType ?? '').toLowerCase()) {
      case 'like':
        return 'post_like';
      case 'comment':
        return 'post_comment';
      case 'reply':
        return groupId != null
            ? 'group_reply'
            : (commentId != null ? 'comment_reply' : 'post_comment');
      case 'follow':
        return 'follow_me';
      case 'star':
      case 'github_star':
        return 'github_star';
      case 'mention':
        return groupId != null
            ? 'group_mention'
            : (commentId != null ? 'comment_mention' : 'post_mention');
      default:
        return legacyType?.isNotEmpty == true ? legacyType! : 'post_mention';
    }
  }

  static String _legacyTypeFor(String eventType) {
    switch (eventType) {
      case 'post_like':
        return 'like';
      case 'post_mention':
      case 'comment_mention':
      case 'group_mention':
        return 'mention';
      case 'post_comment':
        return 'comment';
      case 'comment_reply':
      case 'group_reply':
        return 'reply';
      case 'follow':
      case 'follow_me':
      case 'following_followed_user':
        return 'follow';
      case 'github_star':
      case 'repo_star_mine':
      case 'following_starred_repo':
      case 'repo_star':
      case 'star':
        return 'star';
      default:
        return eventType.isEmpty ? 'mention' : eventType;
    }
  }

  AppNotification copyWith({bool? isRead, Map<String, dynamic>? metadata}) =>
      AppNotification(
        id: id,
        actorId: actorId,
        actorLogin: actorLogin,
        actorAvatar: actorAvatar,
        excerpt: excerpt,
        postId: postId,
        commentId: commentId,
        parentCommentId: parentCommentId,
        eventType: eventType,
        legacyType: legacyType,
        targetType: targetType,
        targetId: targetId,
        groupId: groupId,
        groupSeq: groupSeq,
        groupMessageId: groupMessageId,
        repoFullName: repoFullName,
        targetUserLogin: targetUserLogin,
        metadata: metadata ?? this.metadata,
        isRead: isRead ?? this.isRead,
        createdAt: createdAt,
      );

  Map<String, dynamic> toJson() {
    final map = <String, dynamic>{
      'id': id,
      'actor_username': actorLogin,
      'actor_avatar': actorAvatar,
      'excerpt': excerpt,
      'snippet': excerpt,
      'event_type': eventType,
      'eventType': eventType,
      'type': legacyType,
      'metadata': metadata,
      'is_read': isRead,
      'isRead': isRead,
    };
    if (actorId != null) map['actor_id'] = actorId;
    if (postId != null) map['post_id'] = postId;
    if (commentId != null) map['comment_id'] = commentId;
    if (parentCommentId != null) {
      map['parent_comment_id'] = parentCommentId;
    }
    if (targetType != null) map['target_type'] = targetType;
    if (targetId != null) map['target_id'] = targetId;
    if (groupId != null) map['group_id'] = groupId;
    if (groupSeq != null) map['group_seq'] = groupSeq;
    if (groupMessageId != null) map['group_message_id'] = groupMessageId;
    if (repoFullName != null) map['repo_full_name'] = repoFullName;
    if (targetUserLogin != null) map['target_user_login'] = targetUserLogin;
    if (createdAt != null) map['created_at'] = createdAt!.toIso8601String();
    return map;
  }
}

/// Filter for narrowing notification lists. [queryValue] is the server
/// `filter=` parameter; [matches] applies the client-side refinement
/// (notably for Inbox, which the server serves as `all`).
class NotificationsFilter {
  const NotificationsFilter._(this.label, this.queryValue);

  final String label;
  final String queryValue;

  static const all = NotificationsFilter._('All', 'all');
  static const inbox = NotificationsFilter._('Inbox', 'all');
  static const mentions = NotificationsFilter._('Mentions', 'mentions');
  static const activity = NotificationsFilter._('Activity', 'following');
  static const stars = NotificationsFilter._('Stars', 'github');
  static const unread = NotificationsFilter._('Unread', 'unread');

  static const values = <NotificationsFilter>[
    all,
    inbox,
    mentions,
    activity,
    stars,
    unread,
  ];

  static bool isStarEvent(String event) =>
      event == 'github_star' ||
      event == 'repo_star_mine' ||
      event == 'following_starred_repo' ||
      event == 'repo_star' ||
      event == 'star';

  bool matches(AppNotification n) {
    final event = n.eventType.toLowerCase();
    final legacy = n.legacyType.toLowerCase();
    if (identical(this, inbox)) {
      return !isStarEvent(event) && !event.startsWith('following_');
    }
    if (identical(this, mentions)) {
      return event.contains('mention') || legacy == 'mention';
    }
    if (identical(this, activity)) {
      return event == 'follow' ||
          event == 'follow_me' ||
          event == 'following_followed_user' ||
          event == 'following_starred_repo' ||
          isStarEvent(event);
    }
    if (identical(this, stars)) {
      return isStarEvent(event) ||
          n.targetType == 'repo' ||
          (n.repoFullName ?? '').isNotEmpty;
    }
    if (identical(this, unread)) return !n.isRead;
    return true;
  }
}

/// State holding the notification list and its server cursor.
class NotificationsState {
  const NotificationsState({
    this.items = const <AppNotification>[],
    this.isLoading = false,
    this.isRefreshing = false,
    this.isLoadingMore = false,
    this.error,
    this.filter = NotificationsFilter.all,
    this.nextCursor,
    this.hasMore = false,
    this.unreadTotal,
  });

  final List<AppNotification> items;
  final bool isLoading;
  final bool isRefreshing;
  final bool isLoadingMore;
  final String? error;
  final NotificationsFilter filter;
  final String? nextCursor;
  final bool hasMore;
  final int? unreadTotal;

  int get unreadCount => unreadTotal ?? items.where((n) => !n.isRead).length;

  List<AppNotification> get visibleItems =>
      items.where(filter.matches).toList(growable: false);

  NotificationsState copyWith({
    List<AppNotification>? items,
    bool? isLoading,
    bool? isRefreshing,
    bool? isLoadingMore,
    String? error,
    bool clearError = false,
    NotificationsFilter? filter,
    String? nextCursor,
    bool clearNextCursor = false,
    bool? hasMore,
    int? unreadTotal,
  }) =>
      NotificationsState(
        items: items ?? this.items,
        isLoading: isLoading ?? this.isLoading,
        isRefreshing: isRefreshing ?? this.isRefreshing,
        isLoadingMore: isLoadingMore ?? this.isLoadingMore,
        error: clearError ? null : (error ?? this.error),
        filter: filter ?? this.filter,
        nextCursor: clearNextCursor ? null : (nextCursor ?? this.nextCursor),
        hasMore: hasMore ?? this.hasMore,
        unreadTotal: unreadTotal ?? this.unreadTotal,
      );
}

/// Notifications notifier: fetch/refresh/loadMore with cursor pagination,
/// optimistic read-state + star/follow toggles, and target muting.
class NotificationsNotifier extends StateNotifier<NotificationsState> {
  NotificationsNotifier(this._ref) : super(const NotificationsState());

  final Ref _ref;

  static const int _pageSize = 30;

  Future<void> fetch() => refresh();

  Future<void> refresh() async {
    if (state.isLoading) return;
    if (_ref.read(rateLimitBreakerProvider).isOpen) return;
    final isRefresh = state.items.isNotEmpty;
    state = state.copyWith(
      isLoading: !isRefresh,
      isRefreshing: isRefresh,
      clearError: true,
      clearNextCursor: true,
    );
    try {
      final data = await _fetchPage();
      state = state.copyWith(
        isLoading: false,
        isRefreshing: false,
        items: data.items,
        nextCursor: data.nextCursor,
        hasMore: data.hasMore,
        unreadTotal: data.unreadTotal,
      );
    } on Object catch (e) {
      state = state.copyWith(
        isLoading: false,
        isRefreshing: false,
        error: e.toString(),
      );
    }
  }

  Future<void> loadMore() async {
    if (!state.hasMore || state.isLoadingMore || state.isLoading) return;
    if (_ref.read(rateLimitBreakerProvider).isOpen) return;
    state = state.copyWith(isLoadingMore: true);
    try {
      final data = await _fetchPage(cursor: state.nextCursor);
      final seen = state.items.map((n) => n.id).toSet();
      state = state.copyWith(
        isLoadingMore: false,
        items: [
          ...state.items,
          for (final n in data.items)
            if (seen.add(n.id)) n,
        ],
        nextCursor: data.nextCursor,
        hasMore: data.hasMore,
        unreadTotal: data.unreadTotal ?? state.unreadTotal,
      );
    } on Object catch (_) {
      state = state.copyWith(isLoadingMore: false);
    }
  }

  Future<void> setFilter(NotificationsFilter filter) async {
    if (identical(state.filter, filter)) return;
    state = state.copyWith(filter: filter);
    await refresh();
  }

  Future<
      ({
        List<AppNotification> items,
        String? nextCursor,
        bool hasMore,
        int? unreadTotal
      })> _fetchPage({String? cursor}) async {
    final response =
        await _ref.read(dioClientProvider).get<Map<String, dynamic>>(
      '/notifications',
      queryParameters: {
        'filter': state.filter.queryValue,
        'limit': _pageSize,
        if (cursor != null && cursor.isNotEmpty) 'before': cursor,
      },
    );
    final data = response.data ?? const <String, dynamic>{};
    final raw = (data['notifications'] ?? data['items']) as List? ?? const [];
    final items = raw
        .whereType<Map>()
        .map((e) => AppNotification.fromJson(e.cast<String, dynamic>()))
        .toList();
    final nextCursor =
        _asStringOrNull(data['next_cursor'] ?? data['nextCursor']);
    final unread = _asInt(data['unreadCount'] ?? data['unread_count']);
    return (
      items: items,
      nextCursor: nextCursor,
      hasMore: nextCursor != null && nextCursor.isNotEmpty,
      unreadTotal: unread,
    );
  }

  void _setRead(String id, bool read) {
    state = state.copyWith(items: [
      for (final n in state.items) n.id == id ? n.copyWith(isRead: read) : n,
    ]);
  }

  Future<void> markRead(String id) async {
    _setRead(id, true);
    try {
      await _ref
          .read(dioClientProvider)
          .post<dynamic>('/notifications/${Uri.encodeComponent(id)}/read');
    } on Object catch (_) {
      // Optimistic update stands; next refresh reconciles.
    }
  }

  Future<void> markUnread(String id) async {
    _setRead(id, false);
    try {
      await _ref
          .read(dioClientProvider)
          .post<dynamic>('/notifications/${Uri.encodeComponent(id)}/unread');
    } on Object catch (_) {
      // Optimistic update stands; next refresh reconciles.
    }
  }

  Future<void> markAllRead() async {
    state = state.copyWith(
      items: [for (final n in state.items) n.copyWith(isRead: true)],
      unreadTotal: 0,
    );
    try {
      await _ref
          .read(dioClientProvider)
          .post<dynamic>('/notifications/read-all');
    } on Object catch (_) {}
  }

  /// Mutes [n]'s dominant target (actor > repo > group > post > event)
  /// and drops matching rows locally.
  Future<void> muteTarget(AppNotification n) async {
    final (type, id) = _muteTargetOf(n);
    if (type == null || id.isEmpty) return;
    state = state.copyWith(items: [
      for (final item in state.items)
        if (!_sameMuteTarget(item, type, id)) item,
    ]);
    try {
      await _ref.read(dioClientProvider).post<dynamic>(
        '/notifications/mute',
        data: {'target_type': type, 'target_id': id},
      );
    } on Object catch (_) {}
  }

  (String?, String) _muteTargetOf(AppNotification n) {
    final repo = (n.repoFullName ?? '').trim();
    if (repo.isNotEmpty) return ('repo', repo);
    if ((n.groupId ?? '').isNotEmpty) return ('group', n.groupId!);
    if ((n.postId ?? '').isNotEmpty) return ('post', n.postId!);
    final actor = (n.targetUserLogin ?? '').trim().isNotEmpty
        ? n.targetUserLogin!.trim()
        : n.actorLogin.trim();
    if (actor.isNotEmpty) return ('actor', actor);
    return ('event', n.eventType);
  }

  bool _sameMuteTarget(AppNotification n, String type, String id) {
    final (t, i) = _muteTargetOf(n);
    return t == type && i == id;
  }

  /// Optimistic GitHub star toggle; throws on failure so the card can
  /// roll back (the card also keeps its own optimistic state).
  Future<void> toggleRepoStarred(String repoFullName, bool starred) async {
    final parts = repoFullName.trim().split('/');
    if (parts.length < 2 || parts.first.isEmpty) {
      throw StateError('Invalid repository name');
    }
    final path = '/github/repos/${Uri.encodeComponent(parts.first)}/'
        '${Uri.encodeComponent(parts.sublist(1).join('/'))}/star';
    final client = _ref.read(dioClientProvider);
    if (starred) {
      await client.put<dynamic>(path);
    } else {
      await client.delete<dynamic>(path);
    }
  }

  /// Optimistic follow toggle; throws on failure for card rollback.
  Future<void> toggleFollowing(String login, bool following) async {
    final clean = login.trim().replaceFirst(RegExp(r'^@'), '');
    if (clean.isEmpty) throw StateError('Invalid user login');
    final client = _ref.read(dioClientProvider);
    final path = '/users/${Uri.encodeComponent(clean)}/follow';
    if (following) {
      await client.post<dynamic>(path);
    } else {
      await client.delete<dynamic>(path);
    }
  }
}

/// Unread notification count for the Notifications nav blue dot.
final notificationsUnreadProvider =
    Provider<int>((ref) => ref.watch(notificationsProvider).unreadCount);

final notificationsProvider =
    StateNotifierProvider<NotificationsNotifier, NotificationsState>(
        (ref) => NotificationsNotifier(ref));
