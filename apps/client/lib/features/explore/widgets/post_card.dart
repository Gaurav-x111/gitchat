// apps/client/lib/features/explore/widgets/post_card.dart
import 'dart:async';

import '../../../core/utils/chat_links.dart';

import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/github_avatar.dart';
import '../../../core/widgets/edit_text_dialog.dart';
import '../../../core/widgets/local_media_image.dart';
import 'post_media_view.dart';
import '../../di/providers.dart';
import '../../profile/widgets/user_profile_sheet.dart';

/// Prefilled text-edit dialog shared by post/comment editing.
/// Returns the trimmed text, or null when cancelled/empty.
Future<String?> showTextEditDialog(
  BuildContext context, {
  required String title,
  required String initial,
  String hint = '',
}) =>
    showEditTextDialog(context, title: title, initial: initial, hint: hint);

/// Bookmark toggle with optimistic UI (rollback handled by notifier).
Future<void> toggleSavePost(
  BuildContext context,
  WidgetRef ref,
  String postId,
) async {
  try {
    await ref.read(exploreFeedNotifierProvider.notifier).toggleSave(postId);
  } on Object catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not update saved post: $e')),
      );
    }
  }
}

/// "Liked by" sheet: everyone who liked [postId]; row tap opens profile.
void showLikedBySheet(BuildContext context, WidgetRef ref, String postId) {
  showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) => Consumer(
      builder: (sheetCtx, sheetRef, _) {
        final likes = sheetRef.watch(postLikesProvider(postId));
        final colors = Theme.of(sheetCtx).brightness == Brightness.dark
            ? AppColors.dark
            : AppColors.light;
        return ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetCtx).height * 0.7,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const ListTile(title: Text('Liked by')),
              Flexible(
                child: likes.when(
                  loading: () =>
                      const Center(child: CircularProgressIndicator()),
                  error: (e, _) => Padding(
                    padding: const EdgeInsets.all(AppSpacing.lg),
                    child: Text('Could not load likes: $e',
                        style: TextStyle(color: colors.textSecondary)),
                  ),
                  data: (items) => items.isEmpty
                      ? Padding(
                          padding: const EdgeInsets.all(AppSpacing.lg),
                          child: Text('No likes yet',
                              style: TextStyle(color: colors.textSecondary)),
                        )
                      : ListView(
                          shrinkWrap: true,
                          children: [
                            for (final like in items)
                              ListTile(
                                leading: GithubAvatar(
                                  username: like.login,
                                  url: like.avatarUrl,
                                  radius: 18,
                                  backgroundColor: colors.bgElevated,
                                ),
                                title: Text('@${like.login}'),
                                subtitle: like.name.isNotEmpty &&
                                        like.name != like.login
                                    ? Text(like.name)
                                    : null,
                                onTap: () {
                                  final login = like.login;
                                  Navigator.of(sheetCtx).pop();
                                  showUserProfile(context, ref, login);
                                },
                              ),
                          ],
                        ),
                ),
              ),
            ],
          ),
        );
      },
    ),
  );
}

/// Edit-post dialog + PATCH via the feed notifier (used by feed + detail).
Future<void> promptEditPost(
  BuildContext context,
  WidgetRef ref,
  ExplorePost post,
) async {
  final edited = await showTextEditDialog(
    context,
    title: 'Edit post',
    initial: post.content,
    hint: 'Post text',
  );
  if (edited == null || !context.mounted) return;
  try {
    await ref
        .read(exploreFeedNotifierProvider.notifier)
        .editPost(post.id, edited);
  } on Object catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not edit post: $e')),
      );
    }
  }
}

class PostCard extends ConsumerWidget {
  const PostCard({
    super.key,
    required this.post,
    this.onTap,
    this.onLike,
    this.onComment,
    this.onDelete,
    this.onEdit,
    this.onSave,
    this.expanded = false,
    this.highlightPost = false,
  });

  final ExplorePost post;

  /// Notification deep-link pulse: `#5CAEFF` border while true.
  final bool highlightPost;
  final VoidCallback? onTap;
  final VoidCallback? onLike;
  final VoidCallback? onComment;

  /// When non-null (post author), a Delete button with confirmation is shown.
  final VoidCallback? onDelete;

  /// When non-null (post author), an Edit button is shown in the header.
  final VoidCallback? onEdit;

  /// Bookmark toggle (🔖); filled icon when saved.
  final VoidCallback? onSave;
  final bool expanded;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;

    return MouseRegion(
      cursor:
          onTap == null ? SystemMouseCursors.basic : SystemMouseCursors.click,
      child: AnimatedContainer(
        duration: highlightPost
            ? const Duration(milliseconds: 1500)
            : const Duration(milliseconds: 150),
        margin: const EdgeInsets.only(bottom: AppSpacing.md),
        decoration: BoxDecoration(
          color: highlightPost
              ? const Color(0xFF5CAEFF).withValues(alpha: 0.08)
              : colors.bgSurface,
          borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
          border: Border.all(
            color:
                highlightPost ? const Color(0xFF5CAEFF) : colors.borderSubtle,
            width: highlightPost ? 1.5 : 1,
          ),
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
                // min/stretch: card sizes organically to content in both
                // Timeline (unbounded) and Masonry (bounded-column) layouts;
                // never claims more height than its children need.
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _header(context, ref, colors),
                  const SizedBox(height: AppSpacing.md),
                  _content(context, colors),
                  if (post.media.isNotEmpty) ...[
                    const SizedBox(height: AppSpacing.md),
                    PostMediaCarousel(media: post.media),
                  ] else ...[
                    if (post.imageUrl != null) ...[
                      const SizedBox(height: AppSpacing.md),
                      _RemoteMedia(url: post.imageUrl!, colors: colors),
                    ],
                    if (post.gifUrl != null) ...[
                      const SizedBox(height: AppSpacing.md),
                      _RemoteMedia(
                          url: post.gifUrl!, colors: colors, isGif: true),
                    ],
                  ],
                  if (post.linkMeta != null) ...[
                    const SizedBox(height: AppSpacing.md),
                    _LinkPreview(meta: post.linkMeta!, colors: colors),
                  ],
                  const SizedBox(height: AppSpacing.md),
                  _actions(context, ref, colors),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _confirmDelete(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete post?'),
        content: const Text(
          'This permanently deletes the post, its likes and comments.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
            ),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed == true) onDelete?.call();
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
          if (onEdit != null)
            Semantics(
              button: true,
              label: 'Edit post',
              child: IconButton(
                tooltip: 'Edit post',
                icon: Icon(Icons.edit_outlined, color: c.textSecondary),
                onPressed: onEdit,
              ),
            ),
          if (onDelete != null)
            Semantics(
              button: true,
              label: 'Delete post',
              child: IconButton(
                tooltip: 'Delete post',
                icon: Icon(Icons.delete_outline, color: c.dangerRed),
                onPressed: () => _confirmDelete(context),
              ),
            ),
        ],
      );

  Widget _content(BuildContext context, AppColors c) => MentionText(
        key: ValueKey(post.content),
        content: post.content,
        mentionColor: c.accentBlue,
        style: Theme.of(context).textTheme.bodyLarge?.copyWith(height: 1.5),
        onMentionTap: (username) =>
            context.go('/messages/chat/${Uri.encodeComponent(username)}'),
      );

  Widget _actions(BuildContext context, WidgetRef ref, AppColors c) => Row(
        children: [
          _ActionButton(
            icon: post.isLiked ? Icons.favorite : Icons.favorite_border,
            count: post.likesCount,
            color: post.isLiked ? c.dangerRed : c.textSecondary,
            label: 'Like',
            onTap: onLike,
            onCountTap: () => showLikedBySheet(context, ref, post.id),
          ),
          const SizedBox(width: AppSpacing.lg),
          _ActionButton(
            icon: Icons.chat_bubble_outlined,
            count: post.commentsCount,
            color: c.textSecondary,
            label: 'Comment',
            onTap: onComment,
          ),
          const Spacer(),
          if (onSave != null)
            IconButton(
              tooltip: post.savedByMe ? 'Saved' : 'Save post',
              icon: Icon(
                post.savedByMe ? Icons.bookmark : Icons.bookmark_border,
                size: 19,
                color: post.savedByMe ? c.accentBlue : c.textSecondary,
              ),
              onPressed: onSave,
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

/// Rich text with tappable @mentions and links (posts + comments).
class MentionText extends StatefulWidget {
  const MentionText({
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
  State<MentionText> createState() => _MentionTextState();
}

class _MentionTextState extends State<MentionText> {
  static final RegExp _mentionPattern = RegExp(r'@[A-Za-z0-9_-]+');

  late final List<TapGestureRecognizer> _recognizers;

  /// Merged mention + URL spans, in order. URLs win over mentions inside
  /// them (a github.com URL contains no @mention targets).
  late final List<({int start, int end, String value, bool isUrl})> _events;

  @override
  void initState() {
    super.initState();
    final urls = findChatUrls(widget.content);
    bool insideUrl(int at) => urls.any((u) => at >= u.start && at < u.end);
    _events = [
      for (final m in _mentionPattern.allMatches(widget.content))
        if (!insideUrl(m.start))
          (start: m.start, end: m.end, value: m.group(0)!, isUrl: false),
      for (final u in urls)
        (start: u.start, end: u.end, value: u.url, isUrl: true),
    ]..sort((a, b) => a.start.compareTo(b.start));
    _recognizers = [
      for (final e in _events)
        TapGestureRecognizer()
          ..onTap = () {
            if (!mounted) return;
            if (e.isUrl) {
              openChatUrl(context, e.value);
            } else {
              widget.onMentionTap(e.value.substring(1));
            }
          },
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
    for (final e in _events) {
      if (e.start > start) {
        spans.add(TextSpan(text: widget.content.substring(start, e.start)));
      }
      spans.add(TextSpan(
        text: e.value,
        style: e.isUrl
            ? TextStyle(
                color: widget.mentionColor,
                decoration: TextDecoration.underline,
              )
            : TextStyle(
                color: widget.mentionColor,
                fontWeight: FontWeight.w500,
              ),
        recognizer: _recognizers[index++],
        mouseCursor: SystemMouseCursors.click,
      ));
      start = e.end;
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
    this.onCountTap,
  });

  final IconData icon;
  final int count;
  final Color color;
  final String label;
  final VoidCallback? onTap;

  /// Tapping the count itself (distinct from the icon's onTap).
  final VoidCallback? onCountTap;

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
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onCountTap,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: Text('$count',
                      style: TextStyle(fontSize: 13, color: color)),
                ),
              ),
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
          // Cap media height so a tall image cannot push a Masonry card
          // past its column (the 213px bottom-overflow bug).
          constraints: const BoxConstraints(maxHeight: 260),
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

  void _openLink() {
    final uri = Uri.tryParse(meta.url);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) return;
    unawaited(launchUrl(uri, mode: LaunchMode.externalApplication));
  }

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: 'Open link ${meta.url}',
        child: InkWell(
          onTap: _openLink,
          borderRadius: BorderRadius.circular(AppSpacing.inputRadius),
          child: Container(
            padding: const EdgeInsets.all(AppSpacing.md),
            decoration: BoxDecoration(
              color: colors.bgElevated,
              borderRadius: BorderRadius.circular(AppSpacing.inputRadius),
              border: Border.all(color: colors.borderSubtle),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.link, size: 16, color: colors.accentBlue),
                    const SizedBox(width: AppSpacing.xs),
                    Expanded(
                      child: Text(
                        meta.title.isNotEmpty ? meta.title : meta.url,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                    ),
                    Icon(Icons.open_in_new,
                        size: 16, color: colors.textSecondary),
                  ],
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  meta.url,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context)
                      .textTheme
                      .bodySmall
                      ?.copyWith(color: colors.accentBlue),
                ),
                if (meta.description != null &&
                    meta.description!.isNotEmpty) ...[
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
          ),
        ),
      );
}
