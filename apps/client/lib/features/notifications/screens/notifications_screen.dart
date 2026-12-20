// apps/client/lib/features/notifications/screens/notifications_screen.dart
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_spacing.dart';
import '../../di/providers.dart';
import '../notification_navigator.dart';
import '../notifications_providers.dart';
import '../widgets/follow_activity_card.dart';
import '../widgets/interaction_notification_tile.dart';
import '../widgets/repo_star_activity_card.dart';

class NotificationsScreen extends ConsumerStatefulWidget {
  const NotificationsScreen({super.key});

  @override
  ConsumerState<NotificationsScreen> createState() =>
      _NotificationsScreenState();
}

class _NotificationsScreenState extends ConsumerState<NotificationsScreen> {
  final ScrollController _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(ref.read(notificationsProvider.notifier).refresh());
      }
    });
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final pos = _scrollController.position;
    if (pos.maxScrollExtent > 0 && pos.pixels >= pos.maxScrollExtent * 0.9) {
      unawaited(ref.read(notificationsProvider.notifier).loadMore());
    }
  }

  String _repoOf(AppNotification n) {
    final direct = (n.repoFullName ?? '').trim();
    if (direct.isNotEmpty) return direct;
    for (final key in const ['repo_full_name', 'repoFullName', 'full_name']) {
      final v = n.metadata[key]?.toString().trim() ?? '';
      if (v.isNotEmpty) return v;
    }
    final repo = n.metadata['repo'];
    if (repo is Map) {
      final v = (repo['full_name'] ?? repo['fullName'] ?? '').toString().trim();
      if (v.isNotEmpty) return v;
    }
    return '';
  }

  bool _isStar(AppNotification n) {
    final e = n.eventType.toLowerCase();
    return e == 'github_star' ||
        e == 'repo_star_mine' ||
        e == 'following_starred_repo' ||
        e == 'repo_star' ||
        e == 'star';
  }

  bool _isFollow(AppNotification n) {
    final e = n.eventType.toLowerCase();
    return e == 'follow' || e == 'follow_me' || e == 'following_followed_user';
  }

  Future<void> _open(AppNotification n) async {
    final notifier = ref.read(notificationsProvider.notifier);
    if (!n.isRead) unawaited(notifier.markRead(n.id));
    await NotificationNavigator.open(context, ref, n);
  }

  Future<void> _mute(AppNotification n) async {
    final notifier = ref.read(notificationsProvider.notifier);
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: NotificationColors.card,
      builder: (sheetContext) => SafeArea(
        child: ListTile(
          leading: const Icon(Icons.volume_off_outlined,
              color: NotificationColors.textPrimary),
          title: const Text('Mute',
              style: TextStyle(color: NotificationColors.textPrimary)),
          subtitle: const Text('Stop notifications from this target',
              style: TextStyle(color: NotificationColors.textMuted)),
          onTap: () async {
            Navigator.of(sheetContext).pop();
            await notifier.muteTarget(n);
            if (!mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Muted')),
            );
          },
        ),
      ),
    );
  }

  Widget _tileFor(AppNotification n, String me) {
    final notifier = ref.read(notificationsProvider.notifier);
    void onTap() => unawaited(_open(n));
    void onLongPress() => unawaited(_mute(n));

    if (_isStar(n)) {
      return RepoStarActivityCard(
        notification: n,
        onToggleStar: (starred) =>
            notifier.toggleRepoStarred(_repoOf(n), starred),
        onTap: onTap,
        onLongPress: onLongPress,
      );
    }
    if (_isFollow(n)) {
      return FollowActivityCard(
        notification: n,
        onToggleFollow: (following) => notifier.toggleFollowing(
          (n.targetUserLogin ?? '').trim().isNotEmpty
              ? n.targetUserLogin!.trim()
              : n.actorLogin,
          following,
        ),
        onTap: onTap,
        onLongPress: onLongPress,
        currentUserLogin: me,
      );
    }
    return InteractionNotificationTile(
      notification: n,
      onTap: onTap,
      onLongPress: onLongPress,
      currentUsername: me,
    );
  }

  Widget _filterPills(NotificationsState state) => SizedBox(
        height: 38,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
          itemCount: NotificationsFilter.values.length,
          separatorBuilder: (_, __) => const SizedBox(width: AppSpacing.sm),
          itemBuilder: (context, index) {
            final filter = NotificationsFilter.values[index];
            final selected = identical(state.filter, filter);
            return FilterChip(
              label: Text(filter.label),
              selected: selected,
              onSelected: (_) => unawaited(
                  ref.read(notificationsProvider.notifier).setFilter(filter)),
              side: const BorderSide(color: NotificationColors.border),
              backgroundColor: NotificationColors.card,
              selectedColor: NotificationColors.actionButton,
              labelStyle: TextStyle(
                color: selected
                    ? NotificationColors.mention
                    : NotificationColors.textPrimary,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
              checkmarkColor: NotificationColors.mention,
            );
          },
        ),
      );

  Widget _emptyState(NotificationsState state) {
    final isActivity = identical(state.filter, NotificationsFilter.activity);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              isActivity ? Icons.people_outline : Icons.notifications_none,
              size: 40,
              color: NotificationColors.textMuted,
            ),
            const SizedBox(height: AppSpacing.md),
            Text(
              isActivity ? 'No activity yet' : 'No notifications',
              style: const TextStyle(
                color: NotificationColors.textPrimary,
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              isActivity
                  ? 'Follows and repository stars from people you follow will show up here.'
                  : 'You are all caught up.',
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: NotificationColors.textMuted,
                fontSize: 13,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(notificationsProvider);
    final notifier = ref.read(notificationsProvider.notifier);
    final me = ref.watch(authNotifierProvider).user?.username ?? '';
    final items = state.visibleItems;

    return Scaffold(
      backgroundColor: NotificationColors.bg,
      appBar: AppBar(
        backgroundColor: NotificationColors.bg,
        foregroundColor: NotificationColors.textPrimary,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        title: const Text('Notifications'),
        actions: [
          TextButton(
            onPressed: state.unreadCount > 0
                ? () => unawaited(notifier.markAllRead())
                : null,
            style: TextButton.styleFrom(
              foregroundColor: NotificationColors.mention,
              disabledForegroundColor: NotificationColors.textMuted,
            ),
            child: const Text('Mark all read'),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: AppSpacing.sm),
              _filterPills(state),
              const SizedBox(height: AppSpacing.sm),
              Expanded(
                child: RefreshIndicator(
                  color: NotificationColors.mention,
                  backgroundColor: NotificationColors.card,
                  onRefresh: notifier.refresh,
                  child: _body(state, items, me),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _body(
      NotificationsState state, List<AppNotification> items, String me) {
    if (items.isEmpty && state.isLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (items.isEmpty && state.error != null) {
      return ListView(
        controller: _scrollController,
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          SizedBox(
            height: MediaQuery.of(context).size.height * 0.5,
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.lg),
                child: Text(
                  state.error!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: NotificationColors.textMuted),
                ),
              ),
            ),
          ),
        ],
      );
    }
    if (items.isEmpty) {
      return ListView(
        controller: _scrollController,
        physics: const AlwaysScrollableScrollPhysics(),
        children: [_emptyState(state)],
      );
    }
    return ListView.builder(
      controller: _scrollController,
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
      itemCount: items.length + (state.isLoadingMore ? 1 : 0),
      itemBuilder: (context, index) {
        if (index >= items.length) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: AppSpacing.lg),
            child: Center(child: CircularProgressIndicator()),
          );
        }
        final n = items[index];
        return Dismissible(
          key: ValueKey(n.id),
          direction: DismissDirection.horizontal,
          background: Container(
            alignment: Alignment.centerLeft,
            padding: const EdgeInsets.only(left: AppSpacing.lg),
            color: NotificationColors.actionButton,
            child: const Icon(Icons.mark_email_unread_outlined,
                color: NotificationColors.mention),
          ),
          secondaryBackground: Container(
            alignment: Alignment.centerRight,
            padding: const EdgeInsets.only(right: AppSpacing.lg),
            color: NotificationColors.actionButton,
            child:
                const Icon(Icons.done_all, color: NotificationColors.mention),
          ),
          confirmDismiss: (direction) async {
            if (direction == DismissDirection.startToEnd) {
              await ref.read(notificationsProvider.notifier).markUnread(n.id);
            } else {
              await ref.read(notificationsProvider.notifier).markRead(n.id);
            }
            return false;
          },
          child: _tileFor(n, me),
        );
      },
    );
  }
}
