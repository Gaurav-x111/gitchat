// apps/client/lib/features/explore/screens/explore_screen.dart
// apps/client/lib/features/explore/screens/explore_screen.dart
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_theme.dart';
import '../state/explore_extras_providers.dart';
import '../../di/providers.dart';
import '../widgets/post_card.dart';

enum _ExploreSection { activity, feed, mentions }

class _DiscoverCard extends StatelessWidget {
  const _DiscoverCard();

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    return Container(
      decoration: BoxDecoration(
        color: colors.bgElevated,
        borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
        border: Border.all(color: colors.borderSubtle),
      ),
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.trending_up, size: 20, color: Colors.amber),
              const SizedBox(width: AppSpacing.sm),
              const Text(
                'Trending Repositories',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                ),
              ),
              const Spacer(),
              _ActionButton(
                icon: Icons.star_border,
                label: 'Star',
                color: colors.textSecondary,
                onTap: () {},
              ),
              const SizedBox(width: AppSpacing.sm),
              _ActionButton(
                icon: Icons.share_outlined,
                label: 'Share',
                color: colors.textSecondary,
                onTap: () {},
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          _ActionButton(
            icon: Icons.folder_open,
            label: 'View',
            color: colors.accentBlue,
            onTap: () => context.push('/explore/repos'),
          ),
        ],
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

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
              Icon(icon, size: 16, color: color),
              const SizedBox(width: AppSpacing.xs),
              Text(label,
                  style: TextStyle(
                      fontSize: 11, color: color, fontWeight: FontWeight.w500)),
            ],
          ),
        ),
      );
}

class ExploreScreen extends ConsumerStatefulWidget {
  const ExploreScreen({super.key});

  @override
  ConsumerState<ExploreScreen> createState() => _ExploreScreenState();
}

class _ExploreScreenState extends ConsumerState<ExploreScreen> {
  _ExploreSection _section = _ExploreSection.feed;
  bool _isMasonry = false;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    final wide = MediaQuery.sizeOf(context).width >=
        AppSpacing.mobileBreakpoint;

    return Scaffold(
      backgroundColor: colors.bgCanvas,
      appBar: AppBar(
        title: const Text('Explore'),
        actions: [
          if (wide)
            IconButton(
              tooltip: 'Create post',
              icon: const Icon(Icons.add_outlined),
              onPressed: () => context.push('/explore/create'),
            ),
        ],
      ),
      floatingActionButton: wide
          ? null
          : FloatingActionButton(
              tooltip: 'Create post',
              onPressed: () => context.push('/explore/create'),
              child: const Icon(Icons.add),
            ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: AppSpacing.feedMaxWidth),
          child: Column(
            children: [
              const _DiscoverCard(),
              const SizedBox(height: AppSpacing.sm),
              SegmentedButton<_ExploreSection>(
                segments: const [
                  ButtonSegment(
                    value: _ExploreSection.activity,
                    icon: Icon(Icons.remove, size: 18),
                    label: Text('Activity'),
                  ),
                  ButtonSegment(
                    value: _ExploreSection.feed,
                    icon: Icon(Icons.public_outlined, size: 18),
                    label: Text('Feed'),
                  ),
                  ButtonSegment(
                    value: _ExploreSection.mentions,
                    icon: Icon(Icons.alternate_email, size: 18),
                    label: Text('Mentions'),
                  ),
                ],
                selected: {_section},
                onSelectionChanged: (selection) {
                  setState(() => _section = selection.first);
                  if (_section == _ExploreSection.mentions) {
                    ref.read(mentionsProvider.notifier).fetch();
                  }
                },
              ),
              const SizedBox(height: AppSpacing.sm),
              _masonryToggle(colors),
              const SizedBox(height: AppSpacing.sm),
              Expanded(
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: pagePadding(context),
                    vertical: AppSpacing.lg,
                  ),
                  child: _buildBody(colors),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _masonryToggle(AppColors c) => SegmentedButton<bool>(
        segments: const [
          ButtonSegment(
            value: false,
            icon: Icon(Icons.list_outlined, size: 18),
            label: Text('Timeline'),
          ),
          ButtonSegment(
            value: true,
            icon: Icon(Icons.grid_on, size: 18),
            label: Text('Masonry'),
          ),
        ],
        selected: {_isMasonry},
        onSelectionChanged: (selection) {
          setState(() => _isMasonry = selection.first);
        },
      );

  Widget _buildBody(AppColors c) {
    switch (_section) {
      case _ExploreSection.activity:
        return _ActivityFeed(colors: c, ref: ref);
      case _ExploreSection.feed:
        return _isMasonry
            ? _MasonryFeed(colors: c, ref: ref)
            : _Feed(feed: ref.watch(exploreFeedNotifierProvider), colors: c, ref: ref);
      case _ExploreSection.mentions:
        return _MentionsList(colors: c, ref: ref);
    }
  }
}

class _Feed extends StatelessWidget {
  const _Feed({
    required this.feed,
    required this.colors,
    required this.ref,
  });

  final ExploreFeedState feed;
  final AppColors colors;
  final WidgetRef ref;

  @override
  Widget build(BuildContext context) {
    if (feed.isLoading && feed.posts.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (feed.error != null && feed.posts.isEmpty) {
      return _Message(
        icon: Icons.cloud_off_outlined,
        title: 'Could not load the feed',
        detail: feed.error!,
        actionLabel: 'Retry',
        onAction: () =>
            ref.read(exploreFeedNotifierProvider.notifier).fetchFeed(refresh: true),
        colors: colors,
      );
    }
    if (feed.posts.isEmpty) {
      return _Message(
        icon: Icons.public_outlined,
        title: 'Nothing here yet',
        detail: 'Be the first developer to share something.',
        actionLabel: 'Create a post',
        onAction: () => context.go('/explore/create'),
        colors: colors,
      );
    }

    return RefreshIndicator(
      onRefresh: () =>
          ref.read(exploreFeedNotifierProvider.notifier).fetchFeed(refresh: true),
      child: ListView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        itemCount: feed.posts.length + (feed.hasMore ? 1 : 0),
        itemBuilder: (context, index) {
          if (index == feed.posts.length) {
            return Padding(
              padding: const EdgeInsets.all(AppSpacing.lg),
              child: OutlinedButton(
                onPressed: () =>
                    ref.read(exploreFeedNotifierProvider.notifier).fetchFeed(),
                child: const Text('Load more'),
              ),
            );
          }
          final post = feed.posts[index];
          return PostCard(
            post: post,
            onTap: () => context.push('/explore/post/${post.id}?author=${post.authorUsername}'),
            onLike: () =>
                ref.read(exploreFeedNotifierProvider.notifier).toggleLike(post.id),
            onComment: () => context
                .push('/explore/post/${post.id}?author=${post.authorUsername}'),
          );
        },
      ),
    );
  }
}

class _MentionsList extends StatelessWidget {
  const _MentionsList({required this.colors, required this.ref});

  final AppColors colors;
  final WidgetRef ref;

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(mentionsProvider);
    if (state.isLoading && state.mentions.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (state.error != null && state.mentions.isEmpty) {
      return _Message(
        icon: Icons.cloud_off_outlined,
        title: 'Could not load mentions',
        detail: state.error!,
        actionLabel: 'Retry',
        onAction: () => ref.read(mentionsProvider.notifier).fetch(),
        colors: colors,
      );
    }
    if (state.mentions.isEmpty) {
      return _Message(
        icon: Icons.alternate_email,
        title: 'No mentions yet',
        detail: 'You will see posts that @mention you here.',
        actionLabel: 'Refresh',
        onAction: () => ref.read(mentionsProvider.notifier).fetch(),
        colors: colors,
      );
    }

    return RefreshIndicator(
      onRefresh: () => ref.read(mentionsProvider.notifier).fetch(refresh: true),
      child: ListView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        itemCount: state.mentions.length,
        itemBuilder: (context, index) {
          final mention = state.mentions[index];
          return MouseRegion(
            cursor: SystemMouseCursors.click,
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: () => context.go('/explore/post/${mention.postId}'),
                borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
                hoverColor: colors.bgElevated,
                child: Container(
                  margin: const EdgeInsets.only(bottom: AppSpacing.md),
                  padding: const EdgeInsets.all(AppSpacing.lg),
                  decoration: BoxDecoration(
                    color: colors.bgSurface,
                    borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
                    border: Border.all(color: colors.borderSubtle),
                  ),
                  child: Row(
                    children: [
                      CircleAvatar(
                        radius: 18,
                        backgroundColor: colors.bgElevated,
                        child: Icon(Icons.alternate_email,
                            size: 18, color: colors.accentBlue),
                      ),
                      const SizedBox(width: AppSpacing.md),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    '@${mention.authorUsername} mentioned you',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style:
                                        Theme.of(context).textTheme.titleSmall,
                                  ),
                                ),
                                if (!mention.isRead) ...[
                                  const SizedBox(width: AppSpacing.xs),
                                  Container(
                                    width: 8,
                                    height: 8,
                                    decoration: BoxDecoration(
                                      color: colors.accentBlue,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            const SizedBox(height: AppSpacing.xs),
                            Text(
                              'Post ${mention.postId}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                            const SizedBox(height: AppSpacing.xs),
                            Text(_timeAgo(mention.createdAt),
                                style: Theme.of(context).textTheme.bodySmall),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  static String _timeAgo(DateTime time) {
    final diff = DateTime.now().difference(time);
    if (diff.inMinutes < 1) return 'just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    return '${diff.inDays}d ago';
  }
}

class _Message extends StatelessWidget {
  const _Message({
    required this.icon,
    required this.title,
    required this.detail,
    required this.actionLabel,
    required this.onAction,
    required this.colors,
  });

  final IconData icon;
  final String title;
  final String detail;
  final String actionLabel;
  final VoidCallback onAction;
  final AppColors colors;

  @override
  Widget build(BuildContext context) => Center(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 64, color: colors.borderSubtle),
              const SizedBox(height: AppSpacing.lg),
              Text(title, style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: AppSpacing.sm),
              Text(
                detail,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: AppSpacing.xl),
              FilledButton(onPressed: onAction, child: Text(actionLabel)),
            ],
          ),
        ),
      );
}

class _ActivityFeed extends StatelessWidget {
  const _ActivityFeed({required this.colors, required this.ref});

  final AppColors colors;
  final WidgetRef ref;

  @override
  Widget build(BuildContext context) => const Center(child: CircularProgressIndicator());
}

class _MasonryFeed extends StatelessWidget {
  const _MasonryFeed({required this.colors, required this.ref});

  final AppColors colors;
  final WidgetRef ref;

  @override
  Widget build(BuildContext context) {
    final feed = ref.watch(exploreFeedNotifierProvider);
    if (feed.isLoading && feed.posts.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (feed.error != null && feed.posts.isEmpty) {
      return _Message(
        icon: Icons.cloud_off_outlined,
        title: 'Could not load the feed',
        detail: feed.error!,
        actionLabel: 'Retry',
        onAction: () =>
            ref.read(exploreFeedNotifierProvider.notifier).fetchFeed(refresh: true),
        colors: colors,
      );
    }
    if (feed.posts.isEmpty) {
      return _Message(
        icon: Icons.public_outlined,
        title: 'Nothing here yet',
        detail: 'Be the first developer to share something.',
        actionLabel: 'Create a post',
        onAction: () => context.go('/explore/create'),
        colors: colors,
      );
    }

    return GridView.builder(
      physics: const AlwaysScrollableScrollPhysics(),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        crossAxisSpacing: AppSpacing.md,
        mainAxisSpacing: AppSpacing.md,
      ),
      itemCount: feed.posts.length,
      itemBuilder: (context, index) {
        final post = feed.posts[index];
        return PostCard(
          post: post,
          onTap: () => context.push('/explore/post/${post.id}?author=${post.authorUsername}'),
          onLike: () =>
              ref.read(exploreFeedNotifierProvider.notifier).toggleLike(post.id),
          onComment: () => context
              .push('/explore/post/${post.id}?author=${post.authorUsername}'),
        );
      },
    );
  }
}