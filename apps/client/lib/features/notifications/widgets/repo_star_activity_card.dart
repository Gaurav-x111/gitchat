// Repository star activity card: actor header above a bordered repo summary
// with an optimistic, rollback-safe STAR ↔ STARRED toggle.
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../notifications_providers.dart';

typedef StarToggleCallback = FutureOr<void> Function(bool starred);

String _compactNumber(int value) {
  if (value < 1000) return '$value';
  if (value < 1000000) {
    final k = value / 1000;
    return '${k.toStringAsFixed(k >= 10 ? 0 : 1).replaceFirst(RegExp(r'\.0$'), '')}k';
  }
  final m = value / 1000000;
  return '${m.toStringAsFixed(m >= 10 ? 0 : 1).replaceFirst(RegExp(r'\.0$'), '')}m';
}

Color languageDotColor(String? language) {
  switch ((language ?? '').trim().toLowerCase()) {
    case 'dart':
      return const Color(0xFF00B4AB);
    case 'swift':
      return const Color(0xFFF05138);
    case 'kotlin':
      return const Color(0xFFA97BFF);
    case 'javascript':
    case 'js':
      return const Color(0xFFF1E05A);
    case 'typescript':
    case 'ts':
      return const Color(0xFF3178C6);
    case 'python':
      return const Color(0xFF3572A5);
    case 'go':
    case 'golang':
      return const Color(0xFF00ADD8);
    case 'rust':
      return const Color(0xFFDEA584);
    case 'ruby':
      return const Color(0xFF701516);
    case 'java':
      return const Color(0xFFB07219);
    case 'c':
    case 'c++':
    case 'cpp':
      return const Color(0xFFF34B7D);
    case 'c#':
    case 'csharp':
      return const Color(0xFF178600);
    case 'html':
      return const Color(0xFFE34C26);
    case 'css':
      return const Color(0xFF563D7C);
    case 'shell':
    case 'bash':
      return const Color(0xFF89E051);
    case 'php':
      return const Color(0xFF4F5D95);
    case 'vue':
      return const Color(0xFF41B883);
    case 'scala':
      return const Color(0xFFC22D40);
    case 'elixir':
      return const Color(0xFF6E4A7E);
    case 'haskell':
      return const Color(0xFF5E5086);
    default:
      return NotificationColors.textMuted;
  }
}

class RepoStarActivityCard extends StatefulWidget {
  const RepoStarActivityCard({
    super.key,
    this.notification,
    this.eventType,
    this.actorLogin = '',
    this.actorAvatar = '',
    this.actors = const <String>[],
    this.actorCount = 1,
    this.repoFullName = '',
    this.description = '',
    this.language,
    this.languageColor,
    this.starsCount,
    this.contributorsCount,
    this.isStarred = false,
    this.isYourRepo,
    this.createdAt,
    this.onToggleStar,
    this.onTap,
    this.onLongPress,
    this.now,
  });

  final AppNotification? notification;
  final String? eventType;

  /// Name of the actor shown in the header.
  final String actorLogin;
  final String actorAvatar;

  /// Optional grouped actor list; when present the header uses
  /// `"<first> and N others"`.
  final List<String> actors;
  final int actorCount;

  /// `owner/repo`.
  final String repoFullName;
  final String description;
  final String? language;
  final Color? languageColor;
  final int? starsCount;
  final int? contributorsCount;
  final bool isStarred;

  /// True for `repo_star_mine` / metadata indicating the viewer owns the repo.
  final bool? isYourRepo;
  final DateTime? createdAt;
  final StarToggleCallback? onToggleStar;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final DateTime? now;

  @override
  State<RepoStarActivityCard> createState() => _RepoStarActivityCardState();
}

class _RepoStarActivityCardState extends State<RepoStarActivityCard> {
  late bool _starred;
  bool _busy = false;

  Map<String, dynamic> get _meta =>
      widget.notification?.metadata ?? const <String, dynamic>{};

  Map<String, dynamic> get _repoMeta =>
      _meta['repo'] is Map ? (_meta['repo'] as Map).cast<String, dynamic>() : const {};

  String get _eventType =>
      (widget.eventType ?? widget.notification?.eventType ?? 'repo_star_mine')
          .trim()
          .toLowerCase();

  String get _actorLogin {
    if (widget.actorLogin.trim().isNotEmpty) return widget.actorLogin.trim();
    return (widget.notification?.actorLogin ?? '').trim();
  }

  String get _repoFullName {
    if (widget.repoFullName.trim().isNotEmpty) return widget.repoFullName.trim();
    final n = widget.notification;
    final fromNotification = n?.repoFullName?.trim() ?? '';
    if (fromNotification.isNotEmpty) return fromNotification;
    final fromMeta = _meta['repo_full_name'] ??
        _meta['repoFullName'] ??
        _meta['full_name'] ??
        _repoMeta['full_name'] ??
        _repoMeta['fullName'] ??
        '';
    final value = fromMeta.toString().trim();
    if (value.isNotEmpty) return value;
    final snippet = n?.excerpt ?? '';
    final match = RegExp(r'starred\s+([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)')
        .firstMatch(snippet);
    return match?.group(1) ?? '';
  }

  bool get _yourRepo {
    if (widget.isYourRepo != null) return widget.isYourRepo!;
    if (_eventType == 'repo_star_mine') return true;
    return _meta['is_own_repo'] == true ||
        _meta['your_repo'] == true ||
        _meta['is_your_repo'] == true;
  }

  String _metaString(List<String> keys) {
    for (final key in keys) {
      final v = _meta[key] ?? _repoMeta[key];
      if (v != null && v.toString().trim().isNotEmpty) return v.toString();
    }
    return '';
  }

  int _metaInt(List<String> keys) {
    for (final key in keys) {
      final v = _meta[key] ?? _repoMeta[key];
      if (v is num) return v.toInt();
      if (v is String) {
        final parsed = int.tryParse(v.trim());
        if (parsed != null) return parsed;
      }
    }
    return 0;
  }

  bool get _initialStarred {
    if (widget.isStarred) return true;
    return _meta['starred'] == true ||
        _meta['is_starred'] == true ||
        _meta['viewer_starred'] == true ||
        _meta['viewer_has_starred'] == true;
  }

  @override
  void initState() {
    super.initState();
    _starred = _initialStarred;
  }

  @override
  void didUpdateWidget(covariant RepoStarActivityCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_busy &&
        oldWidget.notification?.id != widget.notification?.id &&
        oldWidget.isStarred != widget.isStarred) {
      _starred = _initialStarred;
    }
  }

  Future<void> _toggle() async {
    if (_busy) return;
    final previous = _starred;
    final next = !previous;
    setState(() {
      _starred = next;
      _busy = true;
    });
    try {
      final callback = widget.onToggleStar;
      if (callback != null) {
        await callback(next);
      }
    } on Object catch (_) {
      if (!mounted) return;
      setState(() => _starred = previous);
      final messenger = ScaffoldMessenger.maybeOf(context);
      messenger?.showSnackBar(
        const SnackBar(
          content: Text('Could not update star. Please try again.'),
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String get _actorLabel {
    final actors = widget.actors
        .map((e) => e.trim().replaceFirst(RegExp(r'^@'), ''))
        .where((e) => e.isNotEmpty)
        .toList();
    if (actors.length > 1) {
      final others = actors.length - 1;
      return '${actors.first} and $others ${others == 1 ? 'other' : 'others'}';
    }
    final metaActors = _meta['actors'] ?? _meta['other_actors'];
    if (metaActors is List) {
      final list = metaActors
          .map((e) => e.toString().trim().replaceFirst(RegExp(r'^@'), ''))
          .where((e) => e.isNotEmpty)
          .toList();
      if (list.length > 1) {
        final others = list.length - 1;
        return '${list.first} and $others ${others == 1 ? 'other' : 'others'}';
      }
    }
    final first = actors.isNotEmpty ? actors.first : _actorLogin;
    final count = widget.actorCount > 1
        ? widget.actorCount
        : (_meta['actor_count'] is num
            ? (_meta['actor_count'] as num).toInt()
            : 1);
    if (count > 1) {
      final others = count - 1;
      return '${first.isEmpty ? 'Someone' : first} and $others '
          '${others == 1 ? 'other' : 'others'}';
    }
    return first.isEmpty ? 'Someone' : first;
  }

  @override
  Widget build(BuildContext context) {
    final n = widget.notification;
    final description = widget.description.trim().isNotEmpty
        ? widget.description.trim()
        : _metaString(['description']).ifEmpty('No description provided.');
    final language = (widget.language ?? '').trim().isNotEmpty
        ? widget.language
        : (_metaString(['language']).isNotEmpty
            ? _metaString(['language'])
            : null);
    final stars = widget.starsCount ?? _metaInt(['stargazers_count', 'stars', 'stars_count', 'star_count']);
    final contributors = widget.contributorsCount ??
        _metaInt(['contributors_count', 'contributors', 'contributor_count']);
    final createdAt = widget.createdAt ?? n?.createdAt;
    final repoFullName = _repoFullName;
    final parts = repoFullName.split('/');
    final owner = parts.length > 1 ? parts.first : '';
    final repoName = parts.length > 1 ? parts.sublist(1).join('/') : repoFullName;

    final header = Row(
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
                  text: _yourRepo
                      ? ' starred your repository'
                      : ' starred a repository',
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
                    const Icon(
                      Icons.book_outlined,
                      size: 16,
                      color: NotificationColors.textMuted,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text.rich(
                        TextSpan(
                          children: [
                            if (owner.isNotEmpty) ...[
                              TextSpan(
                                text: owner,
                                style: const TextStyle(
                                  color: NotificationColors.textMuted,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              const TextSpan(
                                text: ' / ',
                                style: TextStyle(
                                  color: NotificationColors.textMuted,
                                  fontSize: 14,
                                ),
                              ),
                            ],
                            TextSpan(
                              text: repoName.isEmpty ? 'repository' : repoName,
                              style: const TextStyle(
                                color: NotificationColors.textPrimary,
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  description,
                  maxLines: 5,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: NotificationColors.textMuted,
                    fontSize: 13,
                    height: 1.35,
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 14,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    _StatItem(
                      icon: Icons.star_border_rounded,
                      label: _compactNumber(stars),
                    ),
                    if (language != null && language.trim().isNotEmpty)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              color: widget.languageColor ??
                                  languageDotColor(language),
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 5),
                          Text(
                            language,
                            style: const TextStyle(
                              color: NotificationColors.textMuted,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    _StatItem(
                      icon: Icons.group_outlined,
                      label:
                          '$contributors ${contributors == 1 ? 'contributor' : 'contributors'}',
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  height: 38,
                  child: TextButton(
                    key: const ValueKey('repo-star-toggle'),
                    onPressed: _busy ? null : _toggle,
                    style: TextButton.styleFrom(
                      backgroundColor: NotificationColors.actionButton,
                      foregroundColor: _starred
                          ? NotificationColors.starGold
                          : NotificationColors.textPrimary,
                      disabledBackgroundColor: NotificationColors.actionButton,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                        side: const BorderSide(
                          color: NotificationColors.border,
                        ),
                      ),
                    ),
                    child: Text(
                      _starred ? '★ STARRED' : '☆ STAR',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.5,
                        color: _starred
                            ? NotificationColors.starGold
                            : NotificationColors.textPrimary,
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

class _StatItem extends StatelessWidget {
  const _StatItem({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: NotificationColors.textMuted),
          const SizedBox(width: 4),
          Text(
            label,
            style: const TextStyle(
              color: NotificationColors.textMuted,
              fontSize: 12,
            ),
          ),
        ],
      );
}

extension on String {
  String ifEmpty(String fallback) => isEmpty ? fallback : this;
}
