// Shared in-app + push notification tap handler. Routes each unified event
// type to the right destination with safe context fetching, scroll/highlight,
// graceful missing-target fallback, and https-only external link validation.
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/api/dio_client.dart';
import '../../core/deep_links/github_deep_links.dart';
import '../di/providers.dart';
import '../explore/screens/post_detail_page.dart';
import '../group_chat/screens/group_chat_screen.dart';
import 'notifications_providers.dart';

class NotificationNavigator {
  const NotificationNavigator._();

  static const String unavailableMessage =
      'This post or comment is no longer available';
  static const String unsafeLinkMessage =
      'Only secure https:// GitHub links can be opened.';

  /// Testable seam for external link launches; defaults to url_launcher.
  static Future<bool> Function(Uri uri)? externalLauncher;

  /// Only https:// GitHub URLs may ever be handed to the OS browser.
  static bool isAllowedExternalUrl(String raw) {
    final uri = Uri.tryParse(raw.trim());
    if (uri == null) return false;
    return _isAllowedUri(uri);
  }

  static bool _isAllowedUri(Uri uri) {
    if (uri.scheme != 'https') return false;
    final host = uri.host.toLowerCase();
    return host == 'github.com' || host.endsWith('.github.com');
  }

  /// Shared in-app / push tap entry point. Accepts an [AppNotification] or
  /// a raw notification/push payload map.
  static Future<void> open(
    BuildContext context,
    WidgetRef ref,
    Object notification,
  ) async {
    final n = _normalize(notification);
    if (n == null) return;
    final event = n.eventType.trim().toLowerCase();
    final legacy = n.legacyType.trim().toLowerCase();

    switch (event) {
      case 'post_like':
      case 'like':
      case 'post_mention':
        await _openPost(context, ref, n);
        return;
      case 'post_comment':
      case 'comment_reply':
      case 'comment_mention':
        await _openComment(context, ref, n);
        return;
      case 'group_mention':
      case 'group_reply':
        await _openGroup(context, ref, n);
        return;
      case 'repo_star_mine':
      case 'github_star':
      case 'following_starred_repo':
      case 'repo_star':
      case 'star':
        await _openRepoStar(context, ref, n);
        return;
      case 'follow':
      case 'follow_me':
      case 'following_followed_user':
        await _openFollow(context, ref, n);
        return;
      case 'mention':
        if ((n.groupId ?? '').isNotEmpty) {
          await _openGroup(context, ref, n);
        } else if ((n.commentId ?? '').isNotEmpty) {
          await _openComment(context, ref, n);
        } else {
          await _openPost(context, ref, n);
        }
        return;
      default:
        // Fall back on explicit target fields for legacy/custom event names.
        if ((n.groupId ?? '').isNotEmpty || event.startsWith('group_')) {
          await _openGroup(context, ref, n);
        } else if (event.contains('comment') ||
            event.contains('reply') ||
            legacy == 'comment' ||
            legacy == 'reply' ||
            (n.commentId ?? '').isNotEmpty) {
          await _openComment(context, ref, n);
        } else if (event.contains('star') || event.startsWith('repo_')) {
          await _openRepoStar(context, ref, n);
        } else if (event.contains('follow')) {
          await _openFollow(context, ref, n);
        } else if ((n.postId ?? '').isNotEmpty) {
          await _openPost(context, ref, n);
        } else if ((n.targetUserLogin ?? '').isNotEmpty ||
            (n.actorLogin).isNotEmpty) {
          await _openFollow(context, ref, n);
        }
        return;
    }
  }

  static Future<void> openNotification(
    BuildContext context,
    WidgetRef ref,
    AppNotification notification,
  ) =>
      open(context, ref, notification);

  /// Push payload entry point (FCM/socket notification taps).
  static Future<void> openPushPayload(
    BuildContext context,
    WidgetRef ref,
    Map<dynamic, dynamic> payload,
  ) async {
    final map = <String, dynamic>{
      for (final entry in payload.entries)
        entry.key.toString(): entry.value,
    };
    await open(context, ref, map);
  }

  static AppNotification? _normalize(Object notification) {
    if (notification is AppNotification) return notification;
    if (notification is Map) {
      final map = <String, dynamic>{
        for (final entry in notification.entries)
          entry.key.toString():
              entry.value is Map ? _deepStringKeyMap(entry.value) : entry.value,
      };
      return AppNotification.fromJson(map);
    }
    return null;
  }

  static Object? _deepStringKeyMap(Object? raw) {
    if (raw is Map) {
      return <String, dynamic>{
        for (final entry in raw.entries)
          entry.key.toString(): _deepStringKeyMap(entry.value),
      };
    }
    if (raw is List) return raw.map(_deepStringKeyMap).toList();
    return raw;
  }

  static String _authorFor(AppNotification n, WidgetRef ref) {
    final meta = n.metadata;
    final explicit = (meta['author_username'] ??
            meta['post_author'] ??
            meta['author_login'] ??
            '')
        .toString()
        .trim();
    if (explicit.isNotEmpty) return explicit;
    final event = n.eventType.toLowerCase();
    if (event == 'post_mention' || event == 'comment_mention') {
      if (n.actorLogin.trim().isNotEmpty) return n.actorLogin.trim();
    }
    try {
      return ref.read(authNotifierProvider).user?.username ?? '';
    } catch (_) {
      return '';
    }
  }

  static Future<void> _openPost(
    BuildContext context,
    WidgetRef ref,
    AppNotification n,
  ) async {
    if (!context.mounted) return;
    final postId = (n.postId ?? '').trim();
    if (postId.isEmpty) {
      _show(context, unavailableMessage);
      return;
    }
    await _openPostPage(
      context,
      postId: postId,
      author: _authorFor(n, ref),
      highlightPost: true,
    );
  }

  static Future<void> _openComment(
    BuildContext context,
    WidgetRef ref,
    AppNotification n,
  ) async {
    if (!context.mounted) return;
    final postId = (n.postId ?? '').trim();
    final commentId = (n.commentId ?? '').trim();
    if (postId.isEmpty) {
      _show(context, unavailableMessage);
      return;
    }
    if (commentId.isEmpty) {
      await _openPostPage(
        context,
        postId: postId,
        author: _authorFor(n, ref),
        highlightPost: true,
      );
      return;
    }
    try {
      final response =
          await ref.read(dioClientProvider).get<Map<String, dynamic>>(
                '/posts/${Uri.encodeComponent(postId)}/context',
                queryParameters: {'commentId': commentId},
              );
      final raw = response.data;
      if (raw == null) {
        if (!context.mounted) return;
        _show(context, unavailableMessage);
        return;
      }
      final data = PostContextData.fromJson(raw);
      if (data.unavailable || data.post == null || data.comment == null) {
        if (!context.mounted) return;
        _show(context, unavailableMessage);
        return;
      }
      if (!context.mounted) return;
      await _openPostPage(
        context,
        postId: postId,
        author: data.post!.authorUsername.isNotEmpty
            ? data.post!.authorUsername
            : _authorFor(n, ref),
        commentId: commentId,
        contextData: data,
      );
    } on DioException catch (e) {
      if (!context.mounted) return;
      final status = e.response?.statusCode;
      if (status == 404 || status == 403) {
        _show(context, unavailableMessage);
      } else {
        _show(context, 'Could not open notification: ${describeApiError(e)}');
      }
    } on Object catch (_) {
      if (!context.mounted) return;
      _show(context, unavailableMessage);
    }
  }

  static Future<void> _openGroup(
    BuildContext context,
    WidgetRef ref,
    AppNotification n,
  ) async {
    if (!context.mounted) return;
    final meta = n.metadata;
    final groupId = (n.groupId ??
            meta['group_id'] ??
            meta['groupId'] ??
            '')
        .toString()
        .trim();
    final msgId = (n.groupMessageId ??
            meta['message_id'] ??
            meta['messageId'] ??
            (n.targetType == 'group_message' ? n.targetId : null) ??
            '')
        .toString()
        .trim();
    int? seq = n.groupSeq;
    if (seq == null) {
      final parsed = int.tryParse(
        '${meta['group_seq'] ?? meta['groupSeq'] ?? ''}',
      );
      seq = parsed;
    }
    if (groupId.isEmpty) {
      _show(context, unavailableMessage);
      return;
    }
    if (seq == null && msgId.isNotEmpty) {
      try {
        final response =
            await ref.read(dioClientProvider).get<Map<String, dynamic>>(
                  '/groups/${Uri.encodeComponent(groupId)}/messages/'
                  '${Uri.encodeComponent(msgId)}/context',
                );
        final data = response.data;
        final target = data?['target'];
        if (data != null) {
          final rawSeq = data['group_seq'] ??
              data['groupSeq'] ??
              (target is Map ? (target['group_seq'] ?? target['groupSeq']) : null) ??
              (data['message'] is Map
                  ? (data['message'] as Map)['group_seq']
                  : null);
          if (rawSeq is num) seq = rawSeq.toInt();
          if (rawSeq is String) seq = int.tryParse(rawSeq);
        }
      } on Object catch (_) {
        // GroupChatScreen will still try to resolve the message id remotely.
      }
      if (!context.mounted) return;
    }
    final uri = Uri(
      path: '/messages/group/${Uri.encodeComponent(groupId)}',
      queryParameters: {
        if (seq != null) 'seq': '$seq',
        if (msgId.isNotEmpty) 'messageId': msgId,
      },
    );
    if (GoRouter.maybeOf(context) != null) {
      GoRouter.of(context).push(uri.toString());
      return;
    }
    String currentUsername = '';
    try {
      currentUsername = ref.read(authNotifierProvider).user?.username ?? '';
    } catch (_) {}
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => GroupChatScreen(
          groupId: groupId,
          initialJumpToSeq: seq,
          initialHighlightMessageId: msgId.isEmpty ? null : msgId,
          currentUsername: currentUsername,
        ),
      ),
    );
  }

  static String? _explicitRepoUrl(AppNotification n) {
    final meta = n.metadata;
    final repoMeta =
        meta['repo'] is Map ? (meta['repo'] as Map) : const <dynamic, dynamic>{};
    for (final key in const [
      'html_url',
      'htmlUrl',
      'repo_url',
      'repoUrl',
      'github_url',
      'githubUrl',
      'url',
    ]) {
      final raw = meta[key] ?? repoMeta[key];
      if (raw != null && raw.toString().trim().isNotEmpty) {
        return raw.toString().trim();
      }
    }
    return null;
  }

  static String _repoFullNameFor(AppNotification n) {
    final meta = n.metadata;
    final repoMeta = meta['repo'] is Map ? (meta['repo'] as Map) : const {};
    final raw = n.repoFullName ??
        meta['repo_full_name'] ??
        meta['full_name'] ??
        repoMeta['full_name'] ??
        repoMeta['fullName'];
    final value = (raw ?? '').toString().trim();
    if (value.contains('/')) return value;
    final match = RegExp(r'starred\s+([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)')
        .firstMatch(n.excerpt);
    return match?.group(1) ?? '';
  }

  static Future<void> _openRepoStar(
    BuildContext context,
    WidgetRef ref,
    AppNotification n,
  ) async {
    final explicit = _explicitRepoUrl(n);
    if (explicit != null) {
      if (!isAllowedExternalUrl(explicit)) {
        _show(context, unsafeLinkMessage);
        return;
      }
      await _launchExternal(context, explicit);
      return;
    }
    final repo = _repoFullNameFor(n);
    if (repo.contains('/')) {
      final url = Uri(
        scheme: 'https',
        host: 'github.com',
        path: '/$repo',
      ).toString();
      await _launchExternal(context, url);
      return;
    }
    // No repository URL: fall back to the actor's profile when available.
    final profile = (n.targetUserLogin ?? n.actorLogin).trim();
    if (profile.isNotEmpty) {
      await _openProfile(context, ref, profile);
    }
  }

  static Future<void> _openFollow(
    BuildContext context,
    WidgetRef ref,
    AppNotification n,
  ) async {
    final meta = n.metadata;
    final login = (n.targetUserLogin ??
            meta['target_user_login'] ??
            meta['target_login'] ??
            n.actorLogin)
        .trim()
        .replaceFirst(RegExp(r'^@'), '');
    if (login.isEmpty) return;
    await _openProfile(context, ref, login);
  }

  static Future<void> _openProfile(
    BuildContext context,
    WidgetRef ref,
    String login,
  ) async {
    final clean = login.trim().replaceFirst(RegExp(r'^@'), '');
    if (clean.isEmpty) return;
    final path = '/github-user/${Uri.encodeComponent(clean)}';
    if (GoRouter.maybeOf(context) != null) {
      GoRouter.of(context).push(path);
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => GithubUserPage(username: clean),
      ),
    );
  }

  static Future<bool> _launchExternal(
    BuildContext context,
    String raw,
  ) async {
    if (!isAllowedExternalUrl(raw)) {
      _show(context, unsafeLinkMessage);
      return false;
    }
    final uri = Uri.parse(raw.trim());
    try {
      final launcher = externalLauncher;
      final launched = launcher != null
          ? await launcher(uri)
          : await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!launched && context.mounted) {
        _show(context, 'Could not open this GitHub link.');
      }
      return launched;
    } on Object catch (_) {
      if (context.mounted) _show(context, 'Could not open this GitHub link.');
      return false;
    }
  }

  static Future<void> _openPostPage(
    BuildContext context, {
    required String postId,
    String author = '',
    String? commentId,
    PostContextData? contextData,
    bool highlightPost = false,
  }) async {
    final uri = Uri(
      path: '/explore/post/${Uri.encodeComponent(postId)}',
      queryParameters: {
        if (author.isNotEmpty) 'author': author,
        if (commentId != null && commentId.isNotEmpty) 'commentId': commentId,
        if (highlightPost) 'highlight': 'post',
      },
    );
    if (GoRouter.maybeOf(context) != null) {
      GoRouter.of(context).push(uri.toString(), extra: contextData);
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PostDetailPage(
          postId: postId,
          authorUsername: author,
          initialCommentId: commentId,
          highlightPost: highlightPost,
          contextData: contextData,
        ),
      ),
    );
  }

  static void _show(BuildContext context, String message) {
    if (!context.mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }
}
