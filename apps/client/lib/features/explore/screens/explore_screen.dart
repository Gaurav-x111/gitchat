// apps/client/lib/features/explore/screens/explore_screen.dart
// apps/client/lib/features/explore/screens/explore_screen.dart
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/dio_client.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/github_avatar.dart';
import '../../code/screens/repo_browser_screen.dart';
import '../state/explore_extras_providers.dart';
import '../state/github_activity_providers.dart';
import '../../di/providers.dart';
import '../widgets/post_card.dart';
import '../widgets/star_button.dart';

enum _ExploreSection { activity, feed, mentions, saved }

/// Prominent social composer bar opening the full Create Post screen.
class _ComposerBar extends StatelessWidget {
  const _ComposerBar({required this.colors, required this.onTap});

  final AppColors colors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: 'Share code, images, GIFs, or updates',
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
          child: Container(
            padding: const EdgeInsets.all(AppSpacing.md),
            decoration: BoxDecoration(
              color: colors.bgElevated,
              borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
              border: Border.all(color: colors.borderSubtle),
            ),
            child: Row(
              children: [
                Icon(Icons.edit_outlined, color: colors.accentBlue, size: 18),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(
                    'Share code, images, GIFs, or updates...',
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: colors.textSecondary),
                  ),
                ),
                Icon(Icons.image_outlined,
                    color: colors.textSecondary, size: 18),
                const SizedBox(width: AppSpacing.sm),
                Icon(Icons.gif_box_outlined,
                    color: colors.textSecondary, size: 18),
                const SizedBox(width: AppSpacing.sm),
                Icon(Icons.link, color: colors.textSecondary, size: 18),
              ],
            ),
          ),
        ),
      );
}

class _DiscoverCard extends StatelessWidget {
  const _DiscoverCard();

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    return InkWell(
      borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
      onTap: () => context.push('/explore/repos'),
      child: Container(
        decoration: BoxDecoration(
          color: colors.bgElevated,
          borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
          border: Border.all(color: colors.borderSubtle),
        ),
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Row(
          children: [
            const Icon(Icons.trending_up, size: 20, color: Colors.amber),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Text(
                'Trending Repositories',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: colors.textPrimary,
                ),
              ),
            ),
            Icon(Icons.chevron_right, color: colors.textSecondary),
          ],
        ),
      ),
    );
  }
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
              _ComposerBar(
                colors: colors,
                onTap: () => context.push('/explore/create'),
              ),
              const SizedBox(height: AppSpacing.sm),
              SegmentedButton<_ExploreSection>(
                segments: const [
                  ButtonSegment(
                    value: _ExploreSection.activity,
                    icon: Icon(Icons.remove, size: 18),
                    label: Text('Activity', maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5)),
                  ),
                  ButtonSegment(
                    value: _ExploreSection.feed,
                    icon: Icon(Icons.public_outlined, size: 18),
                    label: Text('Feed', maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5)),
                  ),
                  ButtonSegment(
                    value: _ExploreSection.mentions,
                    icon: Icon(Icons.alternate_email, size: 18),
                    label: Text('Mentions', maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5)),
                  ),
                  ButtonSegment(
                    value: _ExploreSection.saved,
                    icon: Icon(Icons.bookmark_border, size: 18),
                    label: Text('Saved', maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5)),
                  ),
                ],
                style: const ButtonStyle(
                  padding: WidgetStatePropertyAll(
                      EdgeInsets.symmetric(horizontal: 6)),
                  visualDensity: VisualDensity.compact,
                ),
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
            label: Text('Timeline', maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5)),
          ),
          ButtonSegment(
            value: true,
            icon: Icon(Icons.grid_on, size: 18),
            label: Text('Masonry', maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5)),
          ),
        ],
        style: const ButtonStyle(
          padding: WidgetStatePropertyAll(
              EdgeInsets.symmetric(horizontal: 6)),
          visualDensity: VisualDensity.compact,
        ),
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
      case _ExploreSection.saved:
        return _SavedFeed(colors: c, ref: ref);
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
        onAction: () => context.push('/explore/create'),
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
          final isAuthored = post.isAuthoredBy(
            userId: ref.read(authNotifierProvider).user?.githubId.toString(),
            login: ref.read(authNotifierProvider).user?.username ?? '',
          );
          return PostCard(
            onEdit: isAuthored ? () => promptEditPost(context, ref, post) : null,
            onSave: () => toggleSavePost(context, ref, post.id),
            post: post,
            onTap: () => context.push('/explore/post/${post.id}?author=${post.authorUsername}'),
            onLike: () =>
                ref.read(exploreFeedNotifierProvider.notifier).toggleLike(post.id),
            onComment: () => context
                .push('/explore/post/${post.id}?author=${post.authorUsername}'),
            onDelete: isAuthored
                ? () async {
                    try {
                      await ref
                          .read(exploreFeedNotifierProvider.notifier)
                          .deletePost(post.id);
                    } on Object catch (e) {
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                              content: Text(
                                  'Could not delete post: ${describeApiError(e)}')),
                        );
                      }
                    }
                  }
                : null,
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
                onTap: () => context.push('/explore/post/${mention.postId}'),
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

/// Nested dark repository card used by Activity events + Recommended.
class _RepoMiniCard extends StatelessWidget {
  const _RepoMiniCard({required this.repo, required this.colors});

  final GithubRepo repo;
  final AppColors colors;

  @override
  Widget build(BuildContext context) {
    final owner = repo.owner;
    return Container(
      decoration: BoxDecoration(
        color: colors.bgSurface,
        borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
        border: Border.all(color: colors.borderSubtle),
      ),
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            onTap: () => openRepoBrowser(context, repo),
            child: Row(
              children: [
                GithubAvatar(
                  username: owner,
                  url: repo.ownerAvatarUrl,
                  radius: 14,
                  backgroundColor: colors.bgElevated,
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(
                    repo.fullName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: colors.accentBlue,
                      fontWeight: FontWeight.w600,
                      fontSize: 14,
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (repo.description.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(
              repo.description,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: colors.textSecondary, fontSize: 13),
            ),
          ],
          const SizedBox(height: AppSpacing.sm),
          Row(
            children: [
              const Icon(Icons.star, size: 13, color: Colors.amber),
              const SizedBox(width: 4),
              Text('${repo.stars}',
                  style: TextStyle(color: colors.textSecondary, fontSize: 12)),
              if (repo.language != null) ...[
                const SizedBox(width: AppSpacing.md),
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: colors.accentPurple,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 4),
                Text(repo.language!,
                    style:
                        TextStyle(color: colors.textSecondary, fontSize: 12)),
              ],
              const Spacer(),
              StarButton(fullName: repo.fullName, compact: true),
            ],
          ),
        ],
      ),
    );
  }
}

class _ActivityFeed extends StatelessWidget {
  const _ActivityFeed({required this.colors, required this.ref});

  final AppColors colors;
  final WidgetRef ref;

  Widget _sectionHeader(String title) => Padding(
        padding: const EdgeInsets.only(bottom: AppSpacing.sm),
        child: Text(
          title,
          style: TextStyle(
            color: colors.textPrimary,
            fontSize: 16,
            fontWeight: FontWeight.w700,
          ),
        ),
      );

  Widget _discoverCard(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) =>
      InkWell(
        borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
        onTap: onTap,
        child: Container(
          decoration: BoxDecoration(
            color: colors.bgElevated,
            borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
            border: Border.all(color: colors.borderSubtle),
          ),
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Row(
            children: [
              Icon(icon, color: colors.accentBlue, size: 22),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(title,
                        style: TextStyle(
                          color: colors.textPrimary,
                          fontWeight: FontWeight.w600,
                          fontSize: 14,
                        )),
                    Text(subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            color: colors.textSecondary, fontSize: 12)),
                  ],
                ),
              ),
              Icon(Icons.chevron_right, color: colors.textSecondary),
            ],
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final activity = ref.watch(githubActivityProvider);
    return activity.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, _) => _Message(
        icon: Icons.cloud_off_outlined,
        title: 'Could not load activity',
        detail: describeApiError(error),
        actionLabel: 'Retry',
        onAction: () => ref.invalidate(githubActivityProvider),
        colors: colors,
      ),
      data: (data) => RefreshIndicator(
        onRefresh: () async => ref.invalidate(githubActivityProvider),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            _sectionHeader('Discover'),
            _discoverCard(
              context,
              icon: Icons.trending_up,
              title: 'Trending Repositories',
              subtitle: 'Popular repositories right now',
              onTap: () => context.push('/explore/repos'),
            ),
            const SizedBox(height: AppSpacing.sm),
            _discoverCard(
              context,
              icon: Icons.list_alt,
              title: 'Awesome Lists',
              subtitle: 'Curated awesome-list repositories',
              onTap: () => context.push('/explore/repos?q=awesome'),
            ),
            const SizedBox(height: AppSpacing.lg),
            _sectionHeader('Activity'),
            if (data.events.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.lg),
                child: Text(
                  'No activity from people you follow yet.',
                  style: TextStyle(color: colors.textSecondary),
                ),
              ),
            for (final event in data.events) ...[
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  GithubAvatar(
                    username: event.actorLogin,
                    url: event.actorAvatarUrl,
                    radius: 16,
                    backgroundColor: colors.bgElevated,
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Text(
                      event.timeLabel.isEmpty
                          ? event.text
                          : '${event.text} · ${event.timeLabel}',
                      style: TextStyle(color: colors.textPrimary, fontSize: 13),
                    ),
                  ),
                ],
              ),
              if (event.repo != null) ...[
                const SizedBox(height: AppSpacing.sm),
                _RepoMiniCard(repo: event.repo!, colors: colors),
              ],
              const SizedBox(height: AppSpacing.md),
            ],
            if (data.recommended.isNotEmpty) ...[
              _sectionHeader('Recommended for you'),
              for (final repo in data.recommended) ...[
                _RepoMiniCard(repo: repo, colors: colors),
                const SizedBox(height: AppSpacing.sm),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

class _SavedFeed extends StatelessWidget {
  const _SavedFeed({required this.colors, required this.ref});

  final AppColors colors;
  final WidgetRef ref;

  @override
  Widget build(BuildContext context) {
    final saved = ref.watch(savedPostsProvider);
    return saved.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, _) => _Message(
        icon: Icons.cloud_off_outlined,
        title: 'Could not load saved posts',
        detail: describeApiError(error),
        actionLabel: 'Retry',
        onAction: () => ref.invalidate(savedPostsProvider),
        colors: colors,
      ),
      data: (posts) {
        if (posts.isEmpty) {
          return _Message(
            icon: Icons.bookmark_border,
            title: 'No saved posts yet — tap 🔖 on any post to bookmark it',
            detail: 'Saved posts show up here for quick access.',
            actionLabel: 'Refresh',
            onAction: () => ref.invalidate(savedPostsProvider),
            colors: colors,
          );
        }
        return RefreshIndicator(
          onRefresh: () async => ref.invalidate(savedPostsProvider),
          child: ListView.builder(
            physics: const AlwaysScrollableScrollPhysics(),
            itemCount: posts.length,
            itemBuilder: (context, index) {
              final post = posts[index];
              return PostCard(
                post: post,
                onTap: () => context.push(
                    '/explore/post/${post.id}?author=${post.authorUsername}'),
                onLike: () => ref
                    .read(exploreFeedNotifierProvider.notifier)
                    .toggleLike(post.id),
                onComment: () => context.push(
                    '/explore/post/${post.id}?author=${post.authorUsername}'),
                onSave: () => toggleSavePost(context, ref, post.id),
              );
            },
          ),
        );
      },
    );
  }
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
        onAction: () => context.push('/explore/create'),
        colors: colors,
      );
    }

    // NOTE: was GridView with default childAspectRatio (1.0) -> square
    // ~174x162 cells, but a PostCard's natural height is >370px, causing
    // "A RenderFlex overflowed by 213 pixels" at post_card.dart Column.
    // PostCards need unbounded height, so lay out two natural-height
    // columns inside one scroll view instead of sizing cells.
    Widget cardFor(ExplorePost post) => PostCard(
          post: post,
          onTap: () => context.push('/explore/post/${post.id}?author=${post.authorUsername}'),
          onLike: () =>
              ref.read(exploreFeedNotifierProvider.notifier).toggleLike(post.id),
          onComment: () => context
              .push('/explore/post/${post.id}?author=${post.authorUsername}'),
          onSave: () => toggleSavePost(context, ref, post.id),
          onEdit: post.isAuthoredBy(
                  userId:
                      ref.read(authNotifierProvider).user?.githubId.toString(),
                  login: ref.read(authNotifierProvider).user?.username ?? '')
              ? () => promptEditPost(context, ref, post)
              : null,
          onDelete: post.isAuthoredBy(
                  userId:
                      ref.read(authNotifierProvider).user?.githubId.toString(),
                  login: ref.read(authNotifierProvider).user?.username ?? '')
              ? () async {
                  try {
                    await ref
                        .read(exploreFeedNotifierProvider.notifier)
                        .deletePost(post.id);
                  } on Object catch (e) {
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                            content: Text(
                                'Could not delete post: ${describeApiError(e)}')),
                      );
                    }
                  }
                }
              : null,
        );

    final left = <Widget>[
      for (var i = 0; i < feed.posts.length; i += 2) cardFor(feed.posts[i]),
    ];
    final right = <Widget>[
      for (var i = 1; i < feed.posts.length; i += 2) cardFor(feed.posts[i]),
    ];

    return SingleChildScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: Column(children: left)),
          const SizedBox(width: AppSpacing.md),
          Expanded(child: Column(children: right)),
        ],
      ),
    );
  }
}