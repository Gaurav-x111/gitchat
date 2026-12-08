// apps/client/lib/features/explore/screens/post_detail_page.dart
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/github_avatar.dart';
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
  bool _submitting = false;

  @override
  void dispose() {
    _comment.dispose();
    super.dispose();
  }

  Future<void> _submitComment() async {
    final text = _comment.text.trim();
    if (text.isEmpty || _submitting) return;
    setState(() => _submitting = true);
    try {
      await ref
          .read(exploreFeedNotifierProvider.notifier)
          .addComment(widget.postId, text);
      if (mounted) {
        _comment.clear();
        ref.invalidate(postCommentsProvider(widget.postId));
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
            child: postAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (error, stack) => _ErrorState(message: error.toString()),
              data: (remotePost) {
                final post = localPost ?? remotePost;
                if (post == null) {
                  return const _ErrorState(message: 'This post was not found.');
                }
                return Column(
                  children: [
                    Expanded(
                      child: ListView(
                        children: [
                          PostCard(
                            post: post,
                            expanded: true,
                            onLike: () => ref
                                .read(exploreFeedNotifierProvider.notifier)
                                .toggleLike(post.id),
                            onComment: () {},
                          ),
                          const SizedBox(height: AppSpacing.lg),
                          Text(
                            'Comments',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: AppSpacing.md),
                          commentsAsync.when(
                            loading: () => const Padding(
                              padding: EdgeInsets.all(AppSpacing.xl),
                              child: Center(
                                  child: CircularProgressIndicator()),
                            ),
                            error: (error, stack) => _ErrorState(
                                message: error.toString()),
                            data: (comments) => comments.isEmpty
                                ? _EmptyComments(colors: colors)
                                : Column(
                                    children: [
                                      for (final comment in comments)
                                        _CommentTile(
                                            comment: comment, colors: colors),
                                    ],
                                  ),
                          ),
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
              },
            ),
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
  const _CommentTile({required this.comment, required this.colors});
  final PostComment comment;
  final AppColors colors;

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
                    ],
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  Text(comment.content,
                      style: Theme.of(context).textTheme.bodyMedium),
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
              child: TextField(
                controller: controller,
                minLines: 1,
                maxLines: 4,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => onSend(),
                decoration: const InputDecoration(
                  hintText: 'Add a comment...',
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
