// Actor avatar with a bottom-right cutout-ring event badge.
import 'package:material_ui/material_ui.dart';

import '../../../core/widgets/github_avatar.dart';
import '../notifications_providers.dart';

class BadgedActorAvatar extends StatelessWidget {
  const BadgedActorAvatar({
    super.key,
    this.eventType = '',
    this.username = '',
    this.actorLogin = '',
    this.avatarUrl,
    this.actorAvatar,
    this.size = 34,
    this.badgeSize = 16,
    this.backgroundColor,
    this.cutoutColor = NotificationColors.bg,
  });

  final String eventType;
  final String username;
  final String actorLogin;
  final String? avatarUrl;
  final String? actorAvatar;

  /// Avatar diameter in logical pixels (default 34).
  final double size;

  /// Badge diameter in logical pixels (default 16).
  final double badgeSize;
  final Color? backgroundColor;
  final Color cutoutColor;

  String get _login =>
      username.trim().isNotEmpty ? username.trim() : actorLogin.trim();

  String? get _avatar {
    final url = avatarUrl ?? actorAvatar;
    return (url == null || url.trim().isEmpty) ? null : url.trim();
  }

  static String _normalize(String raw) => raw.trim().toLowerCase();

  static bool isStarEvent(String eventType) {
    switch (_normalize(eventType)) {
      case 'repo_star_mine':
      case 'github_star':
      case 'following_starred_repo':
      case 'repo_star':
      case 'star':
        return true;
      default:
        return false;
    }
  }

  static bool isFollowEvent(String eventType) {
    switch (_normalize(eventType)) {
      case 'follow_me':
      case 'following_followed_user':
      case 'follow':
        return true;
      default:
        return false;
    }
  }

  static bool isLikeEvent(String eventType) {
    final e = _normalize(eventType);
    return e == 'post_like' || e == 'like';
  }

  static bool isCommentEvent(String eventType) {
    switch (_normalize(eventType)) {
      case 'post_comment':
      case 'comment_reply':
      case 'group_reply':
        return true;
      default:
        return false;
    }
  }

  static bool isMentionEvent(String eventType) {
    switch (_normalize(eventType)) {
      case 'post_mention':
      case 'comment_mention':
      case 'group_mention':
      case 'mention':
        return true;
      default:
        return false;
    }
  }

  static Color badgeColorFor(String eventType) {
    if (isStarEvent(eventType)) return NotificationColors.starGold;
    if (isFollowEvent(eventType)) return NotificationColors.mention;
    if (isLikeEvent(eventType)) return NotificationColors.rose;
    if (isCommentEvent(eventType)) return NotificationColors.green;
    if (isMentionEvent(eventType)) return NotificationColors.purple;
    return NotificationColors.textMuted;
  }

  static IconData? badgeIconFor(String eventType) {
    if (isStarEvent(eventType)) return Icons.star_rounded;
    if (isFollowEvent(eventType)) return Icons.person_rounded;
    if (isLikeEvent(eventType)) return Icons.favorite_rounded;
    if (isCommentEvent(eventType)) return Icons.mode_comment_rounded;
    return null;
  }

  static String badgeTextFor(String eventType) {
    if (isMentionEvent(eventType)) return '@';
    return '';
  }

  @override
  Widget build(BuildContext context) {
    final diameter = size <= 0 ? 34.0 : size;
    final badge = badgeSize <= 0 ? 16.0 : badgeSize;
    const ring = 2.0;
    final outer = badge + ring * 2;
    final badgeColor = badgeColorFor(eventType);
    final icon = badgeIconFor(eventType);
    final avatarRadius = diameter / 2;

    final displayLogin =
        _login.startsWith('@') ? _login : '@$_login';

    final badgeBody = Container(
      width: badge,
      height: badge,
      decoration: BoxDecoration(
        color: badgeColor,
        shape: BoxShape.circle,
      ),
      alignment: Alignment.center,
      child: icon != null
          ? Icon(icon, size: badge * 0.72, color: NotificationColors.bg)
          : Text(
              displayLogin,
              style: TextStyle(
                color: NotificationColors.bg,
                fontSize: badge * 0.74,
                fontWeight: FontWeight.w800,
                height: 1,
              ),
            ),
    );

    return Semantics(
      label: _login.isEmpty
          ? 'Actor avatar'
          : displayLogin,
      image: true,
      child: SizedBox(
        width: diameter,
        height: diameter,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            GithubAvatar(
              username: _login,
              url: _avatar,
              radius: avatarRadius,
              backgroundColor:
                  backgroundColor ?? const Color(0xFF21262D),
            ),
            Positioned(
              right: -3,
              bottom: -3,
              child: Container(
                width: outer,
                height: outer,
                padding: const EdgeInsets.all(ring),
                decoration: BoxDecoration(
                  color: cutoutColor,
                  shape: BoxShape.circle,
                ),
                child: badgeBody,
              ),
            ),
          ],
        ),
      ),
    );
  }
}