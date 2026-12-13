// apps/client/lib/features/messages/screens/messages_screen.dart
import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/github_avatar.dart';
import '../../../core/widgets/github_token_dialog.dart';
import '../../di/providers.dart';
import '../../di/message_providers.dart' show presenceProvider;
import '../../bots/bot_providers.dart';
import '../../bots/widgets/bot_thread_tile.dart';
import '../../chat/chat_prefs.dart';
import '../../profile/widgets/chat_status_sheet.dart';
import '../../profile/widgets/user_profile_sheet.dart';

enum MessageFilter { all, inbox, bots, following, groups }

class MessagesScreen extends ConsumerStatefulWidget {
  const MessagesScreen({super.key});

  @override
  ConsumerState<MessagesScreen> createState() => _MessagesScreenState();
}

class _MessagesScreenState extends ConsumerState<MessagesScreen>
    with WidgetsBindingObserver {
  MessageFilter _filter = MessageFilter.all;
  final TextEditingController _searchController = TextEditingController();
  Timer? _searchDebounce;
  String _search = '';

  bool get _showInbox =>
      _filter == MessageFilter.all || _filter == MessageFilter.inbox;
  bool get _showGroups =>
      _filter == MessageFilter.all || _filter == MessageFilter.groups;
  bool get _showFollowing =>
      _filter == MessageFilter.all || _filter == MessageFilter.following;
  bool get _showBots =>
      _filter == MessageFilter.all || _filter == MessageFilter.bots;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _searchController.addListener(_onSearchChanged);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state == AppLifecycleState.resumed) {
      // Back in foreground: pull fresh bot threads (socket may have missed
      // events while backgrounded) without a manual refresh.
      unawaited(
        ref.read(botThreadsProvider.notifier).refresh().catchError((_) {}),
      );
    }
  }

  void _onSearchChanged() {
    final text = _searchController.text
        .trim()
        .replaceFirst(RegExp(r'^@+'), '')
        .toLowerCase();
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 300), () {
      if (mounted) setState(() => _search = text);
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _searchDebounce?.cancel();
    _searchController.removeListener(_onSearchChanged);
    _searchController.dispose();
    super.dispose();
  }

  AsyncValue<List<FollowingUser>> _searchedFollowing(
    AsyncValue<List<FollowingUser>> local,
  ) {
    if (_search.isEmpty || !local.hasValue) return local;
    final visible = (local.valueOrNull ?? const <FollowingUser>[])
        .where((item) =>
            item.username.toLowerCase().contains(_search) ||
            (item.displayName ?? '').toLowerCase().contains(_search))
        .toList();
    return AsyncData<List<FollowingUser>>(visible);
  }

  Widget _searchField(AppColors colors) => TextField(
        controller: _searchController,
        decoration: InputDecoration(
          hintText: 'Search messages, people and groups',
          prefixIcon: const Icon(Icons.search),
          suffixIcon: _searchController.text.isEmpty
              ? null
              : IconButton(
                  tooltip: 'Clear search',
                  icon: const Icon(Icons.close, size: 16),
                  onPressed: () {
                    _searchDebounce?.cancel();
                    _searchController.clear();
                    setState(() => _search = '');
                  },
                ),
          isDense: true,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(AppSpacing.inputRadius),
          ),
        ),
      );

  void _openDm(String username) {
    context.go('/messages/dm/${Uri.encodeComponent(username)}');
  }

  Future<void> _createGroup() async {
    final name = await showDialog<String>(
      context: context,
      builder: (dialogContext) => const _NewGroupDialog(),
    );
    if (name == null || name.isEmpty) return;

    final username = ref.read(authNotifierProvider).user?.username ?? '';

    // 1️⃣ Post to server in the background; ignore errors.
    try {
      await ref.read(dioClientProvider).post<dynamic>(
            '/groups',
            data: {
              'name': name,
              'creator_username': username,
              'members': <String>[username],
            },
          );
    } on Object catch (_) {
      // Server creation may fail (e.g. no token); UI will still show the
      // cached/local groups from SharedPreferences after rebuild.
    }

    // 2️⃣ Invalidate the provider so it refetches (and picks up any cached locals).
    ref.invalidate(groupsProvider);

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Group “$name” created')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    final auth = ref.watch(authNotifierProvider);
    final username = auth.user?.username ?? '';
    final conversations = ref.watch(conversationsProvider);
    final groups = ref.watch(groupsProvider);
    final following = ref.watch(githubFollowingProvider);
    final searchResults = _search.length >= 2
        ? ref.watch(githubUserSearchProvider(_search))
        : null;
    final followingValue = _searchedFollowing(following);
    final followingNames = (following.valueOrNull ?? const <FollowingUser>[])
        .map((item) => item.username.toLowerCase())
        .toSet();
    final globalUsers = (searchResults?.valueOrNull ?? const <FollowingUser>[])
        .where((item) => !followingNames.contains(item.username.toLowerCase()))
        .toList();

    return Scaffold(
      backgroundColor: colors.bgCanvas,
      appBar: AppBar(
        backgroundColor: colors.bgSurface,
        foregroundColor: colors.textPrimary,
        elevation: 0,
        title: const Text('Messages'),
        actions: [
          IconButton(
            tooltip: 'Set chat status',
            icon: const Icon(Icons.emoji_emotions_outlined),
            onPressed: username.isEmpty
                ? null
                : () => showChatStatusSheet(context, ref, username),
          ),
          Padding(
            padding: const EdgeInsets.only(right: AppSpacing.md),
            child: Semantics(
              button: true,
              label: 'Open your profile',
              child: InkWell(
                borderRadius: BorderRadius.circular(999),
                onTap: username.isEmpty
                    ? null
                    : () => showUserProfile(context, ref, username),
                child: GithubAvatar(
                  username: username,
                  url: auth.user?.avatarUrl,
                  radius: 16,
                  backgroundColor: colors.bgElevated,
                ),
              ),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          _FilterChips(
            colors: colors,
            selected: _filter,
            onSelected: (filter) {
              setState(() => _filter = filter);
              if (filter == MessageFilter.bots) {
                unawaited(
                  ref
                      .read(botThreadsProvider.notifier)
                      .refresh()
                      .catchError((_) {}),
                );
              }
            },
          ),
          Divider(height: 1, color: colors.borderSubtle),
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.md,
              vertical: AppSpacing.sm,
            ),
            child: _searchField(colors),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(AppSpacing.md),
              children: [
                if (_showBots) ...[
                  BotsSection(
                    colors: colors,
                    autoExpand: _filter == MessageFilter.bots,
                  ),
                  const SizedBox(height: AppSpacing.lg),
                ],
                if (_showInbox || _showGroups) ...[
                  _SectionHeader(
                    title: 'Inbox & Groups',
                    colors: colors,
                    action: TextButton.icon(
                      onPressed: _createGroup,
                      icon: const Icon(Icons.group_add, size: 16),
                      label: const Text('New Group'),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  if (_showInbox)
                    _AsyncList<ConversationSummary>(
                      value: conversations,
                      emptyText: _search.isEmpty
                          ? 'direct messages'
                          : 'direct messages matching “$_search”',
                      colors: colors,
                      builder: (items) {
                        final visible = _search.isEmpty
                            ? items
                            : items
                                .where((item) =>
                                    item.username.toLowerCase().contains(_search) ||
                                    item.lastMessage
                                        .toLowerCase()
                                        .contains(_search))
                                .toList();
                        if (visible.isEmpty) {
                          return [
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                  vertical: AppSpacing.md),
                              child: Text(
                                'No direct messages match “$_search”',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: colors.textSecondary,
                                ),
                              ),
                            ),
                          ];
                        }
                        final pinned = ref.watch(pinnedChatsProvider);
                        final sorted = sortPinnedFirst<ConversationSummary>(
                            visible, (i) => i.username, pinned);
                        return [
                          for (final item in sorted)
                            _ConversationTile(
                              item: item,
                              colors: colors,
                              onTap: () => _openDm(item.username),
                            ),
                        ];
                      },
                    ),
                  if (_showInbox && _showGroups)
                    _SubHeader(title: 'Groups', colors: colors),
                  if (_showGroups)
                    _AsyncList<GroupSummary>(
                      value: groups,
                      emptyText: _search.isEmpty
                          ? 'groups'
                          : 'groups matching “$_search”',
                      colors: colors,
                      builder: (items) {
                        final visible = _search.isEmpty
                            ? items
                            : items
                                .where((item) => item.name
                                    .toLowerCase()
                                    .contains(_search))
                                .toList();
                        if (visible.isEmpty) {
                          return [
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                  vertical: AppSpacing.md),
                              child: Text(
                                'No groups match “$_search”',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: colors.textSecondary,
                                ),
                              ),
                            ),
                          ];
                        }
                        return [
                          for (final item in visible)
                            _GroupTile(
                              item: item,
                              colors: colors,
                              onTap: () => context.go(
                                '/messages/group/${Uri.encodeComponent(item.id)}',
                              ),
                            ),
                        ];
                      },
                    ),
                  const SizedBox(height: AppSpacing.lg),
                ],
                if (_showFollowing) ...[
                  _SectionHeader(
                    title: 'Following on GitHub',
                    colors: colors,
                    action: Padding(
                      padding: const EdgeInsets.only(right: AppSpacing.sm),
                      child: Text(
                        '@$username',
                        style: TextStyle(
                          fontSize: 12,
                          color: colors.textSecondary,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  _AsyncList<FollowingUser>(
                    value: followingValue,
                    emptyText: _search.isEmpty
                        ? 'followed developers'
                        : 'developers matching “$_search”',
                    colors: colors,
                    onRetry: () => ref.invalidate(githubFollowingProvider),
                    builder: (items) {
                      final visible = _search.isEmpty
                          ? items
                          : items
                              .where((item) =>
                                  item.username.toLowerCase().contains(_search) ||
                                  (item.displayName ?? '')
                                      .toLowerCase()
                                      .contains(_search))
                              .toList();
                      if (visible.isEmpty) {
                        return [
                          Padding(
                            padding:
                                const EdgeInsets.symmetric(vertical: AppSpacing.md),
                            child: Text(
                              'No developers match “$_search”',
                              style: TextStyle(
                                fontSize: 12,
                                color: colors.textSecondary,
                              ),
                            ),
                          ),
                        ];
                      }
                      return [
                        for (final item in visible)
                          _FollowingTile(
                            item: item,
                            colors: colors,
                            onTap: () => _openDm(item.username),
                          ),
                      ];
                    },
                  ),
                ],
                if (_search.length >= 2) ...[
                  const SizedBox(height: AppSpacing.lg),
                  _SectionHeader(
                    title: 'Global GitHub Users',
                    colors: colors,
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  if (searchResults?.isLoading ?? false)
                    const Padding(
                      padding: EdgeInsets.all(AppSpacing.md),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  else if (searchResults?.hasError ?? false)
                    Padding(
                      padding: const EdgeInsets.all(AppSpacing.md),
                      child: Text(
                        'Could not search GitHub users',
                        style:
                            TextStyle(fontSize: 12, color: colors.textSecondary),
                      ),
                    )
                  else if (globalUsers.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(AppSpacing.md),
                      child: Text(
                        'No GitHub users match “$_search”',
                        style:
                            TextStyle(fontSize: 12, color: colors.textSecondary),
                      ),
                    )
                  else
                    for (final user in globalUsers)
                      _FollowingTile(
                        item: user,
                        colors: colors,
                        onTap: () => _openDm(user.username),
                      ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _NewGroupDialog extends StatefulWidget {
  const _NewGroupDialog();

  @override
  State<_NewGroupDialog> createState() => _NewGroupDialogState();
}

class _NewGroupDialogState extends State<_NewGroupDialog> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('New Group'),
        content: TextField(
          controller: _controller,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Group name'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(_controller.text.trim()),
            child: const Text('Create'),
          ),
        ],
      );
}

class _FilterChips extends StatelessWidget {
  const _FilterChips({
    required this.colors,
    required this.selected,
    required this.onSelected,
  });

  final AppColors colors;
  final MessageFilter selected;
  final ValueChanged<MessageFilter> onSelected;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.sm,
        ),
        child: Wrap(
          spacing: AppSpacing.sm,
          children: [
            for (final filter in MessageFilter.values)
              FilterChip(
                label: Text(_filterLabel(filter)),
                selected: filter == selected,
                onSelected: (_) => onSelected(filter),
                selectedColor: colors.accentBlue.withValues(alpha: 0.2),
                backgroundColor: colors.bgSurface,
                side: BorderSide(color: colors.borderSubtle),
                labelStyle: TextStyle(
                  fontSize: 12,
                  color: filter == selected ? colors.accentBlue : colors.textSecondary,
                ),
              ),
          ],
        ),
      );

  static String _filterLabel(MessageFilter filter) => switch (filter) {
        MessageFilter.all => 'All',
        MessageFilter.inbox => 'Inbox',
        MessageFilter.bots => 'Bots',
        MessageFilter.following => 'Following',
        MessageFilter.groups => 'Groups',
      };
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.title,
    required this.colors,
    this.action,
  });

  final String title;
  final AppColors colors;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Row(
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: colors.textPrimary,
            ),
          ),
          const Spacer(),
          if (action != null) action!,
        ],
      );
}

class _SubHeader extends StatelessWidget {
  const _SubHeader({required this.title, required this.colors});

  final String title;
  final AppColors colors;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: AppSpacing.sm, bottom: AppSpacing.xs),
        child: Text(
          title,
          style: TextStyle(fontSize: 11, color: colors.textSecondary),
        ),
      );
}

class _AsyncList<T> extends ConsumerWidget {
  const _AsyncList({
    required this.value,
    required this.emptyText,
    required this.colors,
    required this.builder,
    this.onRetry,
  });

  final AsyncValue<List<T>> value;
  final String emptyText;
  final AppColors colors;
  final List<Widget> Function(List<T> items) builder;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context, WidgetRef ref) => value.when(
        loading: () => Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
          child: Center(
            child: SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2, color: colors.accentBlue),
            ),
          ),
        ),
        error: (error, _) => Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Could not load $emptyText: '
                '${error.toString().replaceFirst('Bad state: ', '')}',
                style: TextStyle(fontSize: 12, color: colors.dangerRed),
              ),
              const SizedBox(height: AppSpacing.xs),
              Wrap(
                spacing: AppSpacing.sm,
                children: [
                  if (onRetry != null)
                    TextButton.icon(
                      onPressed: onRetry,
                      icon: const Icon(Icons.refresh, size: 14),
                      label: const Text('Retry'),
                    ),
                  TextButton.icon(
                    onPressed: () => showGitHubTokenDialog(context),
                    icon: const Icon(Icons.key_outlined, size: 14),
                    label: const Text('Add a GitHub token'),
                  ),
                ],
              ),
            ],
          ),
        ),
        data: (items) {
          if (items.isEmpty) {
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
              child: Text(
                'No $emptyText yet',
                style: TextStyle(fontSize: 12, color: colors.textSecondary),
              ),
            );
          }
          return Column(children: builder(items));
        },
      );
}

class _ConversationTile extends ConsumerWidget {
  const _ConversationTile({
    required this.item,
    required this.colors,
    required this.onTap,
  });

  final ConversationSummary item;
  final AppColors colors;
  final VoidCallback onTap;

  /// `HH:mm` for today, `d MMM` otherwise (empty when unknown).
  static String _timestampOf(ConversationSummary item) {
    if (item.lastMessageAtMicros <= 0) return '';
    final dt = DateTime.fromMicrosecondsSinceEpoch(item.lastMessageAtMicros);
    final now = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    if (dt.year == now.year && dt.month == now.month && dt.day == now.day) {
      return '${two(dt.hour)}:${two(dt.minute)}';
    }
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return '${dt.day} ${months[dt.month - 1]}';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pinnedSet = ref.watch(pinnedChatsProvider);
    final isPinned = isPinnedChat(pinnedSet, item.username);
    final peerStatus =
        ref.watch(peerChatStatusProvider(item.username)).valueOrNull;
    final statusBadge = peerStatus?.badgeText ?? '';
    final peerOnline =
        ref.watch(presenceProvider).valueOrNull?[item.username.toLowerCase()]
                ?.online ??
            item.online;
    final previews = item.previewLines.isNotEmpty
        ? item.previewLines
        : (item.lastMessage.isEmpty ? const <String>[] : [item.lastMessage]);
    return GestureDetector(
      onLongPress: () async {
        await ref.read(pinnedChatsProvider.notifier).toggle(item.username);
        if (!context.mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(isPinned
              ? 'Unpinned @${item.username}'
              : 'Pinned @${item.username} 📍'),
        ));
      },
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.xs,
          vertical: AppSpacing.xs,
        ),
        leading: GestureDetector(
          onTap: () => showUserProfile(context, ref, item.username),
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              GithubAvatar(
                username: item.username,
                radius: 20,
                backgroundColor: colors.bgElevated,
              ),
              Positioned(
                right: -1,
                bottom: -1,
                child: Container(
                  width: 11,
                  height: 11,
                  decoration: BoxDecoration(
                    color: peerOnline
                        ? colors.statusOnline
                        : colors.statusOffline,
                    shape: BoxShape.circle,
                    border: Border.all(color: colors.bgCanvas, width: 2),
                  ),
                ),
              ),
            ],
          ),
        ),
        title: GestureDetector(
          onTap: () => showUserProfile(context, ref, item.username),
          child: Text(
            '@${item.username}',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: colors.textPrimary,
            ),
          ),
        ),
        // Line-by-line preview: up to 3 stacked lines, each recent
        // message on its own clean line (not one truncated blob).
        subtitle: previews.isEmpty
            ? Text(
                'No messages yet',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11, color: colors.textSecondary),
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final line in previews.take(3))
                    Text(
                      line,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 11, color: colors.textSecondary),
                    ),
                  if (statusBadge.isNotEmpty)
                    Text(
                      statusBadge,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 11, color: colors.textSecondary),
                    ),
                ],
              ),
        trailing: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (isPinned) ...[
                  const Icon(Icons.push_pin, size: 14),
                  const SizedBox(width: 4),
                ],
                if (_timestampOf(item).isNotEmpty)
                  Text(
                    _timestampOf(item),
                    style: TextStyle(fontSize: 11, color: colors.textSecondary),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            item.unreadCount > 0
                ? Badge(label: Text('${item.unreadCount}'))
                : Icon(Icons.chevron_right,
                    size: 16, color: colors.textSecondary),
          ],
        ),
        onTap: onTap,
      ),
    );
  }
}

class _GroupTile extends StatelessWidget {
  const _GroupTile({
    required this.item,
    required this.colors,
    required this.onTap,
  });

  final GroupSummary item;
  final AppColors colors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ListTile(
        contentPadding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.xs,
          vertical: AppSpacing.xs,
        ),
        leading: CircleAvatar(
          radius: 20,
          backgroundColor: colors.bgElevated,
          child: Icon(Icons.group, size: 18, color: colors.accentPurple),
        ),
        title: Text(
          item.name.isEmpty ? 'Group ${item.id}' : item.name,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: colors.textPrimary,
          ),
        ),
        subtitle: Text(
          item.lastMessage.isEmpty
              ? '${item.memberCount} members'
              : item.lastMessage,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 11, color: colors.textSecondary),
        ),
        trailing: item.unreadCount > 0
            ? Badge(label: Text('${item.unreadCount}'))
            : Icon(Icons.chevron_right, color: colors.textSecondary),
        onTap: onTap,
      );
}

class _FollowingTile extends StatelessWidget {
  const _FollowingTile({
    required this.item,
    required this.colors,
    required this.onTap,
  });

  final FollowingUser item;
  final AppColors colors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ListTile(
        contentPadding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.xs,
          vertical: AppSpacing.xs,
        ),
        leading: GithubAvatar(
          username: item.username,
          url: item.avatarUrl,
          radius: 20,
          backgroundColor: colors.bgElevated,
        ),
        title: Text(
          '@${item.username}',
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: colors.textPrimary,
          ),
        ),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: AppSpacing.xs),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _StatusPill(ready: item.hasE2eKey, colors: colors),
            ],
          ),
        ),
        trailing: Icon(Icons.chat_bubble_outline, color: colors.textSecondary),
        onTap: onTap,
      );
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.ready, required this.colors});

  final bool ready;
  final AppColors colors;

  @override
  Widget build(BuildContext context) {
    final label = ready ? 'E2E Ready' : 'Not signed in yet';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: 2),
      decoration: BoxDecoration(
        color: ready
            ? colors.statusOnline.withValues(alpha: 0.16)
            : colors.bgElevated,
        borderRadius: BorderRadius.circular(AppSpacing.xs),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10,
          color: ready ? colors.statusOnline : colors.textSecondary,
        ),
      ),
    );
  }
}
