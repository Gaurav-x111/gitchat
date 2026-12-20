// Follow activity card: header above a bordered profile summary with a
// full-width optimistic + FOLLOW ↔ FOLLOWING toggle (rollback + snackbar).
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../core/widgets/github_avatar.dart';
import '../notifications_providers.dart';

typedef FollowToggleCallback = FutureOr<void> Function(bool following);

class FollowActivityCard extends StatefulWidget {
  const FollowActivityCard({
    super.key,
    this.notification,
    this.eventType,
    this.actorLogin = '',
    this.actorAvatar = '',
    this.targetLogin = '',
    this.targetDisplayName = '',
    this.targetAvatar,
    this.repoCount,
    this.followerCount,
    this.isFollowing = false,
    this.followsYou,
    this.currentUserLogin = '',
    this.createdAt,
    this.onToggleFollow,
    this.onTap,
    this.onLongPress,
    this.now,
  });

  final AppNotification? notification;
  final String? eventType;
  final String actorLogin;
  final String actorAvatar;

  /// Target profile login shown on the card (also the followed account).
  final String targetLogin;
  final String targetDisplayName;
  final String? targetAvatar;
  final int? repoCount;
  final int? followerCount;
  final bool isFollowing;

  /// Forces the `"followed you"` header treatment when true.
  final bool? followsYou;

  /// When the resolved target equals this login, the card is hidden.
  final String currentUserLogin;
  final DateTime? createdAt;
  final FollowToggleCallback? onToggleFollow;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final DateTime? now;

  @override
  State<FollowActivityCard> createState() => _FollowActivityCardState();
}

class _FollowActivityCardState extends State<FollowActivityCard> {
  late bool _following;
  bool _busy = false;

  Map<String, dynamic> get _meta =>
      widget.notification?.metadata ?? const <String, dynamic>{};

  String get _eventType =>
      (widget.eventType ?? widget.notification?.eventType ?? 'follow_me')
          .trim()
          .toLowerCase();

  String get _actor {
    if (widget.actorLogin.trim().isNotEmpty) {
      return widget.actorLogin.trim().replaceFirst(RegExp(r'^@'), '');
    }
    return (widget.notification?.actorLogin ?? '')
        .trim()
        .replaceFirst(RegExp(r'^@'), '');
  }

  String get _target {
    final raw = widget.targetLogin.trim().isNotEmpty
        ? widget.targetLogin.trim()
        : (widget.notification?.targetUserLogin ?? '').trim();
    final clean = raw.replaceFirst(RegExp(r'^@'), '');
    return clean.isNotEmpty ? clean : _actor;
  }

  String get _displayName {
    if (widget.targetDisplayName.trim().isNotEmpty) {
      return widget.targetDisplayName.trim();
    }
    for (final key in const [
      'target_name',
      'display_name',
      'target_display_name',
      'name',
    ]) {
      final v = _meta[key];
      if (v != null && v.toString().trim().isNotEmpty) return v.toString().trim();
    }
    return _target;
  }

  bool get _followsYou {
    if (widget.followsYou != null) return widget.followsYou!;
    if (_eventType == 'follow_me' || _eventType == 'follow') return true;
    final excerpt = (widget.notification?.excerpt ?? '').toLowerCase();
    return excerpt.contains('followed you');
  }

  int _metaInt(List<String> keys) {
    for (final key in keys) {
      final v = _meta[key];
      if (v is num) return v.toInt();
      if (v is String) {
        final parsed = int.tryParse(v.trim());
        if (parsed != null) return parsed;
      }
    }
    return 0;
  }

  bool get _initialFollowing {
    if (widget.isFollowing) return true;
    return _meta['viewer_following'] == true ||
        _meta['viewerFollowing'] == true ||
        _meta['is_following'] == true ||
        _meta['isFollowing'] == true ||
        _meta['following_back'] == true ||
        _meta['followingBack'] == true;
  }

  @override
  void initState() {
    super.initState();
    _following = _initialFollowing;
  }

  @override
  void didUpdateWidget(covariant FollowActivityCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_busy &&
        oldWidget.notification?.id != widget.notification?.id &&
        oldWidget.isFollowing != widget.isFollowing) {
      _following = _initialFollowing;
    }
  }

  Future<void> _toggle() async {
    if (_busy) return;
    final previous = _following;
    final next = !previous;
    setState(() {
      _following = next;
      _busy = true;
    });
    try {
      final callback = widget.onToggleFollow;
      if (callback != null) await callback(next);
    } on Object catch (_) {
      if (!mounted) return;
      setState(() => _following = previous);
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(
          content: Text('Could not update follow. Please try again.'),
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final target = _target;
    final me = widget.currentUserLogin.trim().replaceFirst(RegExp(r'^@'), '');
    if (target.isNotEmpty &&
        me.isNotEmpty &&
        target.toLowerCase() == me.toLowerCase()) {
      return const SizedBox.shrink();
    }

    final n = widget.notification;
    final actor = _actor.isEmpty ? 'Someone' : _actor;
    final displayName = _displayName.isEmpty ? target : _displayName;
    final avatar = widget.targetAvatar ?? n?.actorAvatar;
    final createdAt = widget.createdAt ?? n?.createdAt;
    final repos = widget.repoCount ??
        _metaInt(['public_repos', 'repo_count', 'repos_count', 'repos']);
    final followers = widget.followerCount ??
        _metaInt(['followers', 'follower_count', 'followers_count']);
    final followsYou = _followsYou;

    final header = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: actor,
                  style: const TextStyle(
                    color: NotificationColors.textPrimary,
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                  ),
                ),
                const TextSpan(
                  text: ' followed ',
                  style: TextStyle(
                    color: NotificationColors.textMuted,
                    fontSize: 14,
                  ),
                ),
                TextSpan(
                  text: followsYou ? 'you' : (target.isEmpty ? 'a user' : target),
                  style: TextStyle(
                    color: followsYou
                        ? NotificationColors.textMuted
                        : NotificationColors.textPrimary,
                    fontWeight:
                        followsYou ? FontWeight.w400 : FontWeight.w700,
                    fontSize: 14,
                  ),
                ),
              ],
            ),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        const SizedBox(width: 8),
        Text(
          compactRelativeTime(createdAt, now: widget.now),
          style: const TextStyle(
            color: NotificationColors.textMuted,
            fontSize: 12,
          ),
        ),
      ],
    );

    final card = Container(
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
          onTap: widget.onTap,
          onLongPress: widget.onLongPress,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    SizedBox(
                      width: 48,
                      height: 48,
                      child: GithubAvatar(
                        username: target,
                        url: (avatar ?? '').trim().isEmpty ? null : avatar,
                        radius: 24,
                        backgroundColor: NotificationColors.actionButton,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '@$target',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: NotificationColors.textMuted,
                              fontSize: 12,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: NotificationColors.textPrimary,
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 5),
                          Wrap(
                            spacing: 12,
                            runSpacing: 2,
                            children: [
                              Text.rich(
                                TextSpan(
                                  children: [
                                    TextSpan(
                                      text: '$repos',
                                      style: const TextStyle(
                                        color: NotificationColors.textPrimary,
                                        fontWeight: FontWeight.w700,
                                        fontSize: 12,
                                      ),
                                    ),
                                    const TextSpan(
                                      text: ' repos',
                                      style: TextStyle(
                                        color: NotificationColors.textMuted,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Text.rich(
                                TextSpan(
                                  children: [
                                    TextSpan(
                                      text: '$followers',
                                      style: const TextStyle(
                                        color: NotificationColors.textPrimary,
                                        fontWeight: FontWeight.w700,
                                        fontSize: 12,
                                      ),
                                    ),
                                    const TextSpan(
                                      text: ' followers',
                                      style: TextStyle(
                                        color: NotificationColors.textMuted,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  height: 38,
                  child: TextButton(
                    key: const ValueKey('follow-toggle'),
                    onPressed: _busy ? null : _toggle,
                    style: TextButton.styleFrom(
                      backgroundColor: NotificationColors.actionButton,
                      foregroundColor: NotificationColors.textPrimary,
                      disabledBackgroundColor: NotificationColors.actionButton,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                        side: const BorderSide(
                          color: NotificationColors.border,
                        ),
                      ),
                    ),
                    child: Text(
                      _following ? 'FOLLOWING' : '+ FOLLOW',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.5,
                        color: NotificationColors.textPrimary,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: header,
          ),
          const SizedBox(height: 8),
          card,
        ],
      ),
    );
  }
}
