// apps/client/lib/core/widgets/adaptive_shell.dart
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../features/bots/bot_providers.dart';
import '../../features/di/providers.dart';
import '../../features/profile/widgets/user_profile_sheet.dart';
import '../theme/app_spacing.dart';
import 'github_avatar.dart';
import '../theme/app_theme.dart';

class _Destination {
  const _Destination(this.label, this.icon);
  final String label;
  final IconData icon;
}

/// Order must match the StatefulShellBranch order in app_router.dart.
const _destinations = [
  _Destination('Messages', Icons.chat_bubble_outline),
  _Destination('My Code', Icons.code),
  _Destination('Explore', Icons.explore_outlined),
  _Destination('Notifications', Icons.notifications_outlined),
  _Destination('Settings', Icons.settings_outlined),
];

/// Fluid three-breakpoint shell. The navigation never overlaps content.
class AdaptiveShell extends ConsumerWidget {
  const AdaptiveShell({super.key, required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  static String? _hydratedForUser;

  /// Fire all tab data providers concurrently once the shell mounts
  /// (auth is already restored synchronously from the cached token in
  /// AuthNotifier._restore, so nothing waits on /auth/me). Each future
  /// swallows its own errors; tab screens still refresh on visit.
  void _hydrateStartup(WidgetRef ref) {
    final username = ref.read(authNotifierProvider).user?.username;
    if (username == null || username.isEmpty) return;
    if (_hydratedForUser == username) return;
    _hydratedForUser = username;
    Future<void> guard(Future<void> Function() run) async {
      try {
        await run();
      } on Object catch (_) {
        // Best-effort hydration; screens show their own error/retry.
      }
    }

    unawaited(Future.wait([
      guard(() async {
        ref.read(conversationsProvider);
      }),
      guard(() => ref.read(botThreadsProvider.notifier).refresh()),
      guard(() async {
        ref.read(githubFollowingProvider);
      }),
      guard(() async {
        ref.read(githubRepositoriesProvider(username));
      }),
      guard(() async {
        ref.read(exploreFeedNotifierProvider);
      }),
    ]));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    _hydrateStartup(ref);
    final width = MediaQuery.sizeOf(context).width;
    final colors = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    final selected = _selectedIndex(context);

    return Scaffold(
      backgroundColor: colors.bgCanvas,
      body: SafeArea(
        child: width < AppSpacing.mobileBreakpoint
            ? Column(
                children: [
                  Expanded(child: navigationShell),
                  _mobileBar(context, ref, colors, selected),
                ],
              )
            : Row(
                children: [
                  if (width < AppSpacing.desktopBreakpoint)
                    _tabletRail(context, ref, colors, selected)
                  else
                    _desktopSidebar(context, ref, colors, selected),
                  Expanded(child: navigationShell),
                ],
              ),
      ),
    );
  }

  Widget _mobileBar(
      BuildContext context, WidgetRef ref, AppColors c, int selected) {
    return Container(
      height: 68,
      decoration: BoxDecoration(
        color: c.bgSurface,
        border: Border(top: BorderSide(color: c.borderSubtle)),
      ),
      child: NavigationBar(
        selectedIndex: selected,
        onDestinationSelected: (i) => _go(context, i),
        destinations: [
          for (final d in _destinations)
            NavigationDestination(
              icon: _maybeBadge(ref, d.icon),
              selectedIcon: Icon(d.icon, color: c.accentBlue),
              label: d.label,
            ),
        ],
      ),
    );
  }

  Widget _tabletRail(BuildContext context, WidgetRef ref, AppColors c, int selected) {
    final dark = ref.watch(settingsNotifierProvider).isDarkMode;
    final user = ref.watch(authNotifierProvider).user;
    return Container(
      width: AppSpacing.navRailWidth,
      decoration: BoxDecoration(
        color: c.bgSurface,
        border: Border(right: BorderSide(color: c.borderSubtle)),
      ),
      child: Column(
        children: [
          const SizedBox(height: AppSpacing.xl),
          Icon(Icons.chat, color: c.accentBlue, size: 26),
          const SizedBox(height: AppSpacing.xxl),
          Expanded(
            child: NavigationRail(
              selectedIndex: selected,
              onDestinationSelected: (i) => _go(context, i),
              backgroundColor: Colors.transparent,
              extended: false,
              indicatorColor: Colors.transparent,
              destinations: [
                for (final d in _destinations)
                  NavigationRailDestination(
                    icon: _maybeBadge(ref, d.icon),
                    selectedIcon: Icon(d.icon, color: c.accentBlue),
                    label: Text(d.label),
                  ),
              ],
            ),
          ),
          _themeToggle(ref, dark, c),
          const SizedBox(height: AppSpacing.sm),
          GestureDetector(
          onTap: () => showUserProfile(context, ref, user?.username.replaceAll('@', '') ?? 'dev'),
          child: GithubAvatar(
            username: user?.username.replaceAll('@', '') ?? 'dev',
            url: user?.avatarUrl,
            radius: 18,
            backgroundColor: c.bgElevated,
          ),
        ),
          const SizedBox(height: AppSpacing.lg),
        ],
      ),
    );
  }

  Widget _desktopSidebar(
      BuildContext context, WidgetRef ref, AppColors c, int selected) {
    final dark = ref.watch(settingsNotifierProvider).isDarkMode;
    final auth = ref.watch(authNotifierProvider);
    final username = auth.user?.username ?? 'devuser';

    return Container(
      width: AppSpacing.sidebarWidth,
      decoration: BoxDecoration(
        color: c.bgSurface,
        border: Border(right: BorderSide(color: c.borderSubtle)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
Padding(
              padding: const EdgeInsets.all(AppSpacing.xl),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(AppSpacing.sm),
                    decoration: BoxDecoration(
                      color: c.bgSurface,
                      border: Border.all(color: c.borderSubtle, width: 1),
                      borderRadius: BorderRadius.circular(AppSpacing.inputRadius),
                    ),
                    child: SvgPicture.asset(
                      'assets/images/gitchat-logo.svg',
                      width: 32,
                      height: 32,
                      fit: BoxFit.contain,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Text(
                    'GitChat',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: c.textPrimary,
                    ),
                  ),
                ],
              ),
            ),
          Divider(height: 1, color: c.borderSubtle),
          const SizedBox(height: AppSpacing.lg),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
            child: Column(
              children: [
                for (var i = 0; i < _destinations.length; i++)
                  _sidebarButton(
                    context,
                    ref: ref,
                    destination: _destinations[i],
                    selected: selected == i,
                    colors: c,
                  ),
              ],
            ),
          ),
          const Spacer(),
          _profileCard(context, ref, c, username, dark),
          const SizedBox(height: AppSpacing.lg),
        ],
      ),
    );
  }

  Widget _sidebarButton(
    BuildContext context, {
    required WidgetRef ref,
    required _Destination destination,
    required bool selected,
    required AppColors colors,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.xs),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          decoration: BoxDecoration(
            color: selected ? colors.bgElevated : Colors.transparent,
            borderRadius: BorderRadius.circular(AppSpacing.inputRadius),
          ),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(AppSpacing.inputRadius),
              hoverColor: colors.bgElevated,
              onTap: () => _go(
                context,
                _destinations.indexOf(destination),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.md, vertical: AppSpacing.md),
                child: Row(
                  children: [
                    _maybeBadge(ref, destination.icon,
                        color: selected ? colors.accentBlue : null),
                    const SizedBox(width: AppSpacing.md),
                    Expanded(
                      child: Text(
                        destination.label,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight:
                              selected ? FontWeight.w600 : FontWeight.w400,
                          color: selected ? colors.accentBlue : colors.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _profileCard(
      BuildContext ctx, WidgetRef ref, AppColors c, String username, bool dark) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: c.bgElevated,
        borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
        border: Border.all(color: c.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              GestureDetector(
                onTap: () => showUserProfile(ctx, ref, username.replaceAll('@', '')),
                child: GithubAvatar(
                  username: username.replaceAll('@', ''),
                  url: ref.watch(authNotifierProvider).user?.avatarUrl,
                  radius: 18,
                  backgroundColor: c.bgElevated,
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '@$username',
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: c.textPrimary),
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            color: c.statusOnline,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text('P2P Ready',
                            style: TextStyle(
                                fontSize: 11, color: c.textSecondary)),
                      ],
                    ),
                  ],
                ),
              ),
              _themeToggle(ref, dark, c),
            ],
          ),
        ],
      ),
    );
  }

  Widget _themeToggle(WidgetRef ref, bool isDark, AppColors c) => Tooltip(
        message: isDark ? 'Switch to light mode' : 'Switch to dark mode',
        child: IconButton(
          icon: Icon(isDark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
              size: 18),
          color: c.textSecondary,
          onPressed: () => ref
              .read(settingsNotifierProvider.notifier)
              .setDarkMode(!isDark),
        ),
      );

  Widget _maybeBadge(WidgetRef ref, IconData icon, {Color? color}) {
    final unread = ref.watch(unreadMessagesProvider);
    final badgeChild = Icon(icon, size: 21, color: color);
    if (unread <= 0 || icon != Icons.message_outlined) return badgeChild;
    return Badge(
      label: Text('$unread'),
      smallSize: 7,
      child: badgeChild,
    );
  }

  void _go(BuildContext context, int index) {
    if (index < 0 || index >= _destinations.length) return;
    // Switch branches via the shell (preserves each branch's stack in the
    // IndexedStack). context.go() here declaratively tore down the current
    // branch navigator while imperative routes (post detail, bottom sheets)
    // were still on it, tripping Navigator's duplicate-Page-key assertion.
    // Re-tapping the active tab resets that branch to its root.
    navigationShell.goBranch(
      index,
      initialLocation: index == navigationShell.currentIndex,
    );
  }

  int _selectedIndex(BuildContext context) => navigationShell.currentIndex;
}
