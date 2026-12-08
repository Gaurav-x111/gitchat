// apps/client/lib/features/explore/widgets/post_card.dart
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/github_avatar.dart';
import '../../../core/widgets/local_media_image.dart';
import '../../di/providers.dart';
import '../../profile/widgets/user_profile_sheet.dart';

class PostCard extends ConsumerWidget {
  const PostCard({
    super.key,
    required this.post,
    this.onTap,
    this.onLike,
    this.onComment,
    this.expanded = false,
  });

  final ExplorePost post;
  final VoidCallback? onTap;
  final VoidCallback? onLike;
  final VoidCallback? onComment;
  final bool expanded;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;

    return MouseRegion(
      cursor: onTap == null ? SystemMouseCursors.basic : SystemMouseCursors.click,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        margin: const EdgeInsets.only(bottom: AppSpacing.md),
        decoration: BoxDecoration(
          color: colors.bgSurface,
          borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
          border: Border.all(color: colors.borderSubtle),
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
            hoverColor: colors.bgElevated,
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.lg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _header(context, ref, colors),
                  const SizedBox(height: AppSpacing.md),
                  _content(context, colors),
                  if (post.imageUrl != null) ...[
                    const SizedBox(height: AppSpacing.md),
                    _RemoteMedia(url: post.imageUrl!, colors: colors),
                  ],
                  if (post.gifUrl != null) ...[
                    const SizedBox(height: AppSpacing.md),
                    _RemoteMedia(url: post.gifUrl!, colors: colors, isGif: true),
                  ],
                  if (post.linkMeta != null) ...[
                    const SizedBox(height: AppSpacing.md),
                    _LinkPreview(meta: post.linkMeta!, colors: colors),
                  ],
                  const SizedBox(height: AppSpacing.md),
                  _actions(context, colors),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _header(BuildContext context, WidgetRef ref, AppColors c) => Row(
        children: [
          GestureDetector(
            onTap: () => showUserProfile(context, ref, post.authorUsername),
            child: GithubAvatar(
              username: post.authorUsername,
              radius: 20,
              backgroundColor: c.bgElevated,
            ),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '@${post.authorUsername}',
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 2),
                Text(_timeAgo(post.createdAt),
                    style: Theme.of(context).textTheme.bodySmall),
              ],
            ),
          ),
        ],
      );

  Widget _content(BuildContext context, AppColors c) => _MentionText(
        key: ValueKey(post.content),
        content: post.content,
        mentionColor: c.accentBlue,
        style: Theme.of(context).textTheme.bodyLarge?.copyWith(height: 1.5),
        onMentionTap: (username) => context.go('/messages/chat/$username'),
      );

  Widget _actions(BuildContext context, AppColors c) => Row(
        children: [
          _ActionButton(
            icon: post.isLiked ? Icons.favorite : Icons.favorite_border,
            count: post.likesCount,
            color: post.isLiked ? c.dangerRed : c.textSecondary,
            label: 'Like',
            onTap: onLike,
          ),
          const SizedBox(width: AppSpacing.lg),
          _ActionButton(
            icon: Icons.chat_bubble_outlined,
            count: post.commentsCount,
            color: c.textSecondary,
            label: 'Comment',
            onTap: onComment,
          ),
        ],
      );

  static String _timeAgo(DateTime time) {
    final diff = DateTime.now().difference(time);
    if (diff.inMinutes < 1) return 'just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    return '${diff.inDays}d ago';
  }
}

class _MentionText extends StatefulWidget {
  const _MentionText({
    super.key,
    required this.content,
    required this.mentionColor,
    required this.style,
    required this.onMentionTap,
  });

  final String content;
  final Color mentionColor;
  final TextStyle? style;
  final ValueChanged<String> onMentionTap;

  @override
  State<_MentionText> createState() => _MentionTextState();
}

class _MentionTextState extends State<_MentionText> {
  static final RegExp _mentionPattern = RegExp(r'@[A-Za-z0-9_-]+');

  late final List<TapGestureRecognizer> _recognizers;

  @override
  void initState() {
    super.initState();
    _recognizers = [
      for (final match in _mentionPattern.allMatches(widget.content))
        TapGestureRecognizer()
          ..onTap = () => widget.onMentionTap(match.group(0)!.substring(1)),
    ];
  }

  @override
  void dispose() {
    for (final recognizer in _recognizers) {
      recognizer.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final spans = <InlineSpan>[];
    var start = 0;
    var index = 0;
    for (final match in _mentionPattern.allMatches(widget.content)) {
      if (match.start > start) {
        spans.add(TextSpan(text: widget.content.substring(start, match.start)));
      }
      spans.add(TextSpan(
        text: match.group(0),
        style: TextStyle(
          color: widget.mentionColor,
          fontWeight: FontWeight.w500,
        ),
        recognizer: _recognizers[index++],
        mouseCursor: SystemMouseCursors.click,
      ));
      start = match.end;
    }
    if (start < widget.content.length) {
      spans.add(TextSpan(text: widget.content.substring(start)));
    }
    return Text.rich(TextSpan(style: widget.style, children: spans));
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.icon,
    required this.count,
    required this.color,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final int count;
  final Color color;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppSpacing.sm),
        child: Padding(
          padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.sm, vertical: AppSpacing.xs),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 18, color: color),
              const SizedBox(width: AppSpacing.xs),
              Text('$count',
                  style: TextStyle(fontSize: 13, color: color)),
            ],
          ),
        ),
      );
}

class _RemoteMedia extends StatelessWidget {
  const _RemoteMedia({
    required this.url,
    required this.colors,
    this.isGif = false,
  });

  final String url;
  final AppColors colors;
  final bool isGif;

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(AppSpacing.inputRadius),
        child: Container(
          color: colors.bgElevated,
          constraints: const BoxConstraints(maxHeight: 360),
          child: LocalMediaImage(
            source: url,
            width: double.infinity,
            height: 240,
            fit: BoxFit.cover,
          ),
        ),
      );
}

class _LinkPreview extends StatelessWidget {
  const _LinkPreview({required this.meta, required this.colors});

  final LinkMeta meta;
  final AppColors colors;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(AppSpacing.md),
        decoration: BoxDecoration(
          color: colors.bgElevated,
          borderRadius: BorderRadius.circular(AppSpacing.inputRadius),
          border: Border.all(color: colors.borderSubtle),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              meta.title.isNotEmpty ? meta.title : meta.url,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleSmall,
            ),
            if (meta.description != null && meta.description!.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.xs),
              Text(
                meta.description!,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ],
        ),
      );
}