// Server-backed mention notifications (`GET /notifications`, migration
// 0011) + unread count driving the Notifications nav dot.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../di/providers.dart';

class AppNotification {
  const AppNotification({
    required this.id,
    required this.actorLogin,
    this.actorAvatar = '',
    this.excerpt = '',
    this.postId,
    this.commentId,
    this.isRead = false,
    this.createdAt,
  });

  final String id;
  final String actorLogin;
  final String actorAvatar;
  final String excerpt;
  final String? postId;
  final String? commentId;
  final bool isRead;
  final DateTime? createdAt;

  factory AppNotification.fromJson(Map<String, dynamic> json) {
    final rawDate = json['created_at'] ?? json['createdAt'];
    DateTime? parsed;
    if (rawDate is String && rawDate.isNotEmpty) {
      var iso = rawDate.trim().replaceFirst(' ', 'T');
      if (!RegExp(r'(Z|[+-]\d{2}:?\d{2})$').hasMatch(iso)) iso = '${iso}Z';
      parsed = DateTime.tryParse(iso);
    } else if (rawDate is num) {
      parsed = DateTime.fromMillisecondsSinceEpoch(rawDate.toInt());
    }
    return AppNotification(
      id: json['id']?.toString() ?? '',
      actorLogin: (json['actor_username'] ?? json['actor_login'] ?? '') as String? ?? '',
      actorAvatar: (json['actor_avatar'] ?? '') as String? ?? '',
      excerpt: (json['excerpt'] ?? '') as String? ?? '',
      postId: (json['post_id'] ?? json['postId']) as String?,
      commentId: (json['comment_id'] ?? json['commentId']) as String?,
      isRead: json['is_read'] == true || json['read_at'] != null,
      createdAt: parsed,
    );
  }

  AppNotification copyWith({bool? isRead}) => AppNotification(
        id: id,
        actorLogin: actorLogin,
        actorAvatar: actorAvatar,
        excerpt: excerpt,
        postId: postId,
        commentId: commentId,
        isRead: isRead ?? this.isRead,
        createdAt: createdAt,
      );
}

class NotificationsState {
  const NotificationsState({
    this.items = const <AppNotification>[],
    this.isLoading = false,
    this.error,
  });

  final List<AppNotification> items;
  final bool isLoading;
  final String? error;

  int get unreadCount => items.where((n) => !n.isRead).length;

  NotificationsState copyWith({
    List<AppNotification>? items,
    bool? isLoading,
    String? error,
    bool clearError = false,
  }) =>
      NotificationsState(
        items: items ?? this.items,
        isLoading: isLoading ?? this.isLoading,
        error: clearError ? null : (error ?? this.error),
      );
}

class NotificationsNotifier extends StateNotifier<NotificationsState> {
  NotificationsNotifier(this._ref) : super(const NotificationsState());

  // ignore: unused_field
  final Ref _ref;

  Future<void> fetch() async {
    if (state.isLoading) return;
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final response = await _ref.read(dioClientProvider).get<Map<String, dynamic>>(
            '/notifications',
          );
      final raw = (response.data?['notifications'] as List?) ?? const [];
      state = state.copyWith(
        isLoading: false,
        items: raw
            .whereType<Map>()
            .map((e) => AppNotification.fromJson(e.cast<String, dynamic>()))
            .toList(),
      );
    } on Object catch (e) {
      state = state.copyWith(isLoading: false, error: e.toString());
    }
  }

  Future<void> markRead(String id) async {
    state = state.copyWith(
      items: [
        for (final n in state.items) n.id == id ? n.copyWith(isRead: true) : n,
      ],
    );
    try {
      await _ref.read(dioClientProvider).post<dynamic>('/notifications/$id/read');
    } on Object catch (_) {
      // Optimistic mark-read stands; next fetch reconciles.
    }
  }

  Future<void> markAllRead() async {
    state = state.copyWith(
      items: [for (final n in state.items) n.copyWith(isRead: true)],
    );
    try {
      await _ref.read(dioClientProvider).post<dynamic>('/notifications/read-all');
    } on Object catch (_) {}
  }
}

final notificationsProvider =
    StateNotifierProvider<NotificationsNotifier, NotificationsState>(
        (ref) => NotificationsNotifier(ref));

/// Unread mention count for the Notifications nav blue dot.
final notificationsUnreadProvider = Provider<int>(
    (ref) => ref.watch(notificationsProvider).unreadCount);
