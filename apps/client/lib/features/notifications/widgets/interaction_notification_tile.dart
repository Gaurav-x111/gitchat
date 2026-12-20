// Interaction notification tile (likes/comments/mentions/replies) with a
// badged actor avatar, unread dot, relative time, and a rounded quote excerpt
// that highlights `@<me>` in the notification accent color.
import 'package:material_ui/material_ui.dart';

import '../notifications_providers.dart';
import 'badged_actor_avatar.dart';

String defaultNotificationVerb(String eventType) {
  switch (eventType.trim().toLowerCase()) {
    case 'post_like':
    case 'like':
      return 'liked your post';
    case 'post_comment':
      return 'commented on your post';
    case 'comment_reply':
      return 'replied to your comment';
    case 'post_mention':
      return 'mentioned you in a post';
    case 'comment_mention':
      return 'mentioned you in a comment';
    case 'group_mention':
      return 'mentioned you in a group';
    case 'group_reply':
      return 'replied to your message';
    case 'follow':
    case 'follow_me':
    case 'following_followed_user':
      return 'followed you';
    case 'github_star':
    case 'repo_star_mine':
    case 'following_starred_repo':
    case 'repo_star':
    case 'star':
      return 'starred your repository';
    default:
      return 'interacted with your post';
  }
}

/// Splits [text] into spans so every exact `@<me>` token is painted with
/// [highlightColor] while the rest stays muted.
List<InlineSpan> buildMentionHighlightedSpans(
  String text, {
  required String me,
  Color highlightColor = NotificationColors.mention,
  Color baseColor = NotificationColors.textMuted,
  double fontSize = 13,
}) {
  final cleanMe = me.trim().replaceFirst(RegExp(r'^@'), '');
  final base = TextStyle(color: baseColor, fontSize: fontSize, height: 1.35);
  if (text.isEmpty) return const <InlineSpan>[];
  if (cleanMe.isEmpty) return <InlineSpan>[TextSpan(text: text, style: base)];

  final pattern = RegExp(
    '@${RegExp.escape(cleanMe)}(?![A-Za-z0-9_])',
    caseSensitive: false,
  );
  final spans = <InlineSpan>[];
  var cursor = 0;
  for (final match in pattern.allMatches(text)) {
    if (match.start > cursor) {
      spans.add(TextSpan(text: text.substring(cursor, match.start), style: base));
    }
    spans.add(TextSpan(
      text: match.group(0),
      style: base.copyWith(
        color: highlightColor,
        fontWeight: FontWeight.w600,
      ),
    ));
    cursor = match.end;
  }
  if (cursor < text.length) {
    spans.add(TextSpan(text: text.substring(cursor), style: base));
  }
  return spans;
}

class InteractionNotificationTile extends StatelessWidget {
  const InteractionNotificationTile({
    super.key,
    this.notification,
    this.eventType,
    this.actorLogin = '',
    this.actorAvatar = '',
    this.actors = const <String>[],
    this.verb,
    this.excerpt = '',
    this.currentUsername = '',
    this.meLogin = '',
    this.createdAt,
    this.isRead = false,
    this.onTap,
    this.onLongPress,
    this.now,
  });

  final AppNotification? notification;
  final String? eventType;
  final String actorLogin;
  final String actorAvatar;
  final List<String> actors;
  final String? verb;
  final String excerpt;
  final String currentUsername;
  final String meLogin;
  final DateTime? createdAt;
  final bool isRead;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final DateTime? now;

  String get _event {
    final fromNotification = notification?.eventType ?? '';
    return (eventType ?? fromNotification).trim();
  }

  String get _me {
    for (final candidate in [currentUsername, meLogin]) {
      if (candidate.trim().isNotEmpty) {
        return candidate.trim().replaceFirst(RegExp(r'^@'), '');
      }
    }
    return '';
  }

  String get _actor {
    if (actorLogin.trim().isNotEmpty) {
      return actorLogin.trim().replaceFirst(RegExp(r'^@'), '');
    }
    return (notification?.actorLogin ?? '')
        .trim()
        .replaceFirst(RegExp(r'^@'), '');
  }

  String get _actorLabel {
    final list = actors
        .map((e) => e.trim().replaceFirst(RegExp(r'^@'), ''))
        .where((e) => e.isNotEmpty)
        .toList();
    if (list.length > 1) {
      final others = list.length - 1;
      return '${list.first} and $others ${others == 1 ? 'other' : 'others'}';
    }
    if (list.length == 1) return list.first;
    final metaActors = notification?.metadata['actors'];
    if (metaActors is List) {
      final metaList = metaActors
          .map((e) => e.toString().trim().replaceFirst(RegExp(r'^@'), ''))
          .where((e) => e.isNotEmpty)
          .toList();
      if (metaList.length > 1) {
        final others = metaList.length - 1;
        return '${metaList.first} and $others '
            '${others == 1 ? 'other' : 'others'}';
      }
    }
    final single = _actor;
    return single.isEmpty ? 'Someone' : single;
  }

  @override
  Widget build(BuildContext context) {
    final n = notification;
    final event = _event;
    final login = _actor;
    final avatar = actorAvatar.trim().isNotEmpty
        ? actorAvatar.trim()
        : (n?.actorAvatar ?? '');
    final quote = excerpt.trim().isNotEmpty ? excerpt : (n?.excerpt ?? '');
    final read = isRead || (n?.isRead ?? false);
    final timestamp = createdAt ?? n?.createdAt;
    final verbText =
        (verb ?? '').trim().isNotEmpty ? verb!.trim() : defaultNotificationVerb(event);
    final me = _me;

    Widget content = Container(
      decoration: BoxDecoration(
        color: NotificationColors.card,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: NotificationColors.border),
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          onLongPress: onLongPress,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                BadgedActorAvatar(
                  eventType: event,
                  username: login,
                  avatarUrl: avatar,
                  size: 34,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Text.rich(
                              TextSpan(
                                children: [
                                  TextSpan(
                                    text: _actorLabel,
                                    style: const TextStyle(
                                      color: NotificationColors.textPrimary,
                                      fontWeight: FontWeight.w700,
                                      fontSize: 14,
                                    ),
                                  ),
                                  TextSpan(
                                    text: ' $verbText',
                                    style: const TextStyle(
                                      color: NotificationColors.textMuted,
                                      fontSize: 14,
                                    ),
                                  ),
                                ],
                              ),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (!read) ...[
                            const SizedBox(width: 6),
                            Padding(
                              padding: const EdgeInsets.only(top: 5),
                              child: Container(
                                key: ValueKey('unread-dot-${n?.id ?? login}'),
                                width: 8,
                                height: 8,
                                decoration: const BoxDecoration(
                                  color: NotificationColors.mention,
                                  shape: BoxShape.circle,
                                ),
                              ),
                            ),
                          ],
                          const SizedBox(width: 6),
                          Padding(
                            padding: const EdgeInsets.only(top: 1),
                            child: Text(
                              compactRelativeTime(timestamp, now: now),
                              style: const TextStyle(
                                color: NotificationColors.textMuted,
                                fontSize: 12,
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (quote.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: NotificationColors.bg,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: NotificationColors.border,
                            ),
                          ),
                          child: Text.rich(
                            key: ValueKey('notification-excerpt-${n?.id ?? ''}'),
                            TextSpan(
                              children: buildMentionHighlightedSpans(
                                quote,
                                me: me,
                              ),
                            ),
                            maxLines: 4,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    content = Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: content,
    );
    return content;
  }
}
