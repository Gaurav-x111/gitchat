// apps/client/lib/features/explore/screens/post_detail_page.dart
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/dio_client.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/github_avatar.dart';
import '../../../core/widgets/suggestion_field.dart';
import '../../di/providers.dart';
import '../widgets/post_card.dart';

class PostDetailPage extends ConsumerStatefulWidget {
  const PostDetailPage({
    required this.postId,
    required this.authorUsername,
    super.key,
  });

  final String postId;
  final String authorUsername;

  @override
  ConsumerState<PostDetailPage> createState() => _PostDetailPageState();
}

class _PostDetailPageState extends ConsumerState<PostDetailPage> {
  final _comment = TextEditingController();
  final _scrollController = ScrollController();
  bool _submitting = false;

  /// Server-created comments shown immediately (deduped against the
  /// refetched list by id) so a slow refresh never hides what was posted.
  final List<PostComment> _pendingComments = [];

  @override
  void dispose() {
    _comment.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _editComment(PostComment comment) async {
    final edited = await showTextEditDialog(
      context,
      title: 'Edit comment',
      initial: comment.content,
      hint: 'Comment',
    );
    if (edited == null || !mounted) return;
    try {
      await ref
          .read(exploreFeedNotifierProvider.notifier)
          .editComment(widget.postId, comment.id, edited);
      if (mounted) _scrollToComments();
    } on Object catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not edit comment: $e')),
        );
      }
    }
  }

  Future<void> _deleteComment(PostComment comment) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete comment?'),
        content: const Text('This permanently deletes your comment.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _pendingComments.removeWhere((c) => c.id == comment.id));
    try {
      await ref
          .read(exploreFeedNotifierProvider.notifier)
          .deleteComment(widget.postId, comment.id);
    } on Object catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not delete comment: $e')),
        );
      }
    }
  }

  void _scrollToComments() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      _scrollController.animateTo(
        _scrollController.position.maxScrollExtent,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
      );
    });
  }

  Future<void> _submitComment() async {
    final text = _comment.text.trim();
    if (text.isEmpty || _submitting) return;
    setState(() => _submitting = true);
    try {
      final created = await ref
          .read(exploreFeedNotifierProvider.notifier)
          .addComment(widget.postId, text);
      if (mounted) {
        _comment.clear();
        if (created != null &&
            !_pendingComments.any((c) => c.id == created.id)) {
          setState(() => _pendingComments.add(created));
        }
        // Bring the new comment into view (it sits below the post card).
        _scrollToComments();
        Future<void>.delayed(const Duration(milliseconds: 450)).then((_) {
          if (mounted) _scrollToComments();
        });
      }
    } on Object catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not post comment: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    final postAsync = ref.watch(postDetailProvider(widget.postId));
    final commentsAsync = ref.watch(postCommentsProvider(widget.postId));
    final feed = ref.watch(exploreFeedNotifierProvider);

    final localPost = feed.posts
        .where((p) => p.id == widget.postId)
        .cast<ExplorePost?>()
        .firstOrNull;

    return Scaffold(
      backgroundColor: colors.bgCanvas,
      appBar: AppBar(
        title: const Text('Post'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          tooltip: 'Back',
          onPressed: () => context.pop(),
        ),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: AppSpacing.feedMaxWidth),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: pagePadding(context),
              vertical: AppSpacing.lg,
            ),
            // Render instantly from the in-memory feed post when available;
            // only block on the network when the post isn't cached locally.
            child: (() {
              final post = localPost ?? postAsync.valueOrNull;
              if (post == null) {
                return postAsync.when(
                  loading: () =>
                      const Center(child: CircularProgressIndicator()),
                  error: (error, stack) =>
                      _ErrorState(message: error.toString()),
                  data: (_) =>
                      const _ErrorState(message: 'This post was not found.'),
                );
              }
              return Column(
                  children: [
                    Expanded(
                      child: ListView(
                        controller: _scrollController,
                        children: [
                          PostCard(
                            post: post,
                            expanded: true,
                            onLike: () => ref
                                .read(exploreFeedNotifierProvider.notifier)
                                .toggleLike(post.id),
                            onComment: () {},
                            onSave: () async {
                              await toggleSavePost(context, ref, post.id);
                              ref.invalidate(postDetailProvider(widget.postId));
                            },
                            onEdit: post.isAuthoredBy(
                                    userId: ref
                                        .read(authNotifierProvider)
                                        .user
                                        ?.githubId
                                        .toString(),
                                    login: ref
                                            .read(authNotifierProvider)
                                            .user
                                            ?.username ??
                                        '')
                                ? () => promptEditPost(context, ref, post)
                                : null,
                            onDelete: post.isAuthoredBy(
                                    userId: ref
                                        .read(authNotifierProvider)
                                        .user
                                        ?.githubId
                                        .toString(),
                                    login: ref
                                            .read(authNotifierProvider)
                                            .user
                                            ?.username ??
                                        '')
                                ? () async {
                                    try {
                                      await ref
                                          .read(exploreFeedNotifierProvider.notifier)
                                          .deletePost(post.id);
                                      if (context.mounted) context.pop();
                                    } on Object catch (e) {
                                      if (context.mounted) {
                                        ScaffoldMessenger.of(context)
                                            .showSnackBar(
                                          SnackBar(
                                              content: Text(
                                                  'Could not delete post: ${describeApiError(e)}')),
                                        );
                                      }
                                    }
                                  }
                                : null,
                          ),
                          const SizedBox(height: AppSpacing.lg),
                          Text(
                            'Comments',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: AppSpacing.md),
                          // Never blank the list while refreshing: keep
                          // showing loaded comments (+ just-posted ones)
                          // until the refetch lands.
                          Builder(builder: (context) {
                            final serverComments =
                                commentsAsync.valueOrNull ??
                                    const <PostComment>[];
                            final merged = <PostComment>[
                              ...serverComments,
                              for (final pending in _pendingComments)
                                if (!serverComments
                                    .any((c) => c.id == pending.id))
                                  pending,
                            ];
                            if (merged.isEmpty &&
                                commentsAsync.isLoading) {
                              return const Padding(
                                padding: EdgeInsets.all(AppSpacing.xl),
                                child: Center(
                                    child: CircularProgressIndicator()),
                              );
                            }
                            if (merged.isEmpty && commentsAsync.hasError) {
                              return _ErrorState(
                                  message:
                                      commentsAsync.error.toString());
                            }
                            if (merged.isEmpty) {
                              return _EmptyComments(colors: colors);
                            }
                            final currentUsername =
                                ref.read(authNotifierProvider).user?.username ?? '';
                            return Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                for (final comment in merged)
                                  _CommentTile(
                                    comment: comment,
                                    colors: colors,
                                    isOwn:
                                        comment.authorUsername == currentUsername,
                                    onEdit: comment.authorUsername ==
                                            currentUsername
                                        ? () => _editComment(comment)
                                        : null,
                                    onDelete: comment.authorUsername ==
                                            currentUsername
                                        ? () => _deleteComment(comment)
                                        : null,
                                  ),
                              ],
                            );
                          }),
                        ],
                      ),
                    ),
                    const SizedBox(height: AppSpacing.md),
                    _CommentComposer(
                      controller: _comment,
                      submitting: _submitting,
                      onSend: _submitComment,
                      colors: colors,
                    ),
                  ],
                );
            })(),
          ),
        ),
      ),
    );
  }
}

class _EmptyComments extends StatelessWidget {
  const _EmptyComments({required this.colors});
  final AppColors colors;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.xl),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.chat_outlined, size: 40, color: colors.borderSubtle),
              const SizedBox(height: AppSpacing.md),
              Text('No comments yet',
                  style: Theme.of(context).textTheme.bodyMedium),
              const SizedBox(height: AppSpacing.xs),
              Text('Start the conversation below.',
                  style: Theme.of(context).textTheme.bodySmall),
            ],
          ),
        ),
      );
}
class _CommentTile extends StatelessWidget {
  const _CommentTile({
    required this.comment,
    required this.colors,
    this.isOwn = false,
    this.onEdit,
    this.onDelete,
  });

  final PostComment comment;
  final AppColors colors;
  final bool isOwn;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(bottom: AppSpacing.sm),
        padding: const EdgeInsets.all(AppSpacing.md),
        decoration: BoxDecoration(
          color: colors.bgSurface,
          borderRadius: BorderRadius.circular(AppSpacing.inputRadius),
          border: Border.all(color: colors.borderSubtle),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            GithubAvatar(
              username: comment.authorUsername,
              radius: 16,
              backgroundColor: colors.bgElevated,
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text('@${comment.authorUsername}',
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.titleSmall),
                      ),
                      Text(
                        '${DateTime.now().difference(comment.createdAt).inMinutes}m',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      if (onEdit != null)
                        IconButton(
                          tooltip: 'Edit comment',
                          icon: Icon(Icons.edit_outlined,
                              size: 16, color: colors.textSecondary),
                          onPressed: onEdit,
                        ),
                      if (onDelete != null)
                        IconButton(
                          tooltip: 'Delete comment',
                          icon: Icon(Icons.delete_outline,
                              size: 16, color: colors.dangerRed),
                          onPressed: onDelete,
                        ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  MentionText(
                    key: ValueKey('${comment.id}:${comment.content}'),
                    content: comment.content,
                    mentionColor: colors.accentBlue,
                    style: Theme.of(context).textTheme.bodyMedium,
                    onMentionTap: (username) => context.go(
                        '/messages/chat/${Uri.encodeComponent(username)}'),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
}

class _CommentComposer extends StatelessWidget {
  const _CommentComposer({
    required this.controller,
    required this.submitting,
    required this.onSend,
    required this.colors,
  });

  final TextEditingController controller;
  final bool submitting;
  final VoidCallback onSend;
  final AppColors colors;

  @override
  Widget build(BuildContext context) => Container(
        decoration: BoxDecoration(
          color: colors.bgSurface,
          borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
          border: Border.all(color: colors.borderSubtle),
        ),
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: SuggestionField(
                controller: controller,
                minLines: 1,
                maxLines: 4,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => onSend(),
                decoration: const InputDecoration(
                  hintText: 'Add a comment... @mention',
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            IconButton.filled(
              tooltip: 'Post comment',
              icon: submitting
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.send, size: 18),
              onPressed: submitting ? null : onSend,
            ),
          ],
        ),
      );
}

class _ErrorState extends StatelessWidget {
  const _ErrorState({required this.message});
  final String message;

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: Text(
            message,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium,
          ),
        ),
      );
}
