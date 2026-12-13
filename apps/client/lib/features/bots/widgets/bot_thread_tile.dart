// Messages-tab Bots section: linked bot threads with verified badge,
// repo subtitle, latest preview and unread badge (suppressed when muted).
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_theme.dart';
import '../bot_models.dart';
import '../bot_providers.dart';
import '../../di/providers.dart';
import 'bot_message_card.dart';

class BotThreadTile extends StatelessWidget {
  const BotThreadTile({
    super.key,
    required this.thread,
    required this.colors,
    required this.muted,
    required this.onTap,
  });

  final BotThreadInfo thread;
  final AppColors colors;
  final bool muted;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final showUnread = !muted && thread.unreadCount > 0;
    return Semantics(
      button: true,
      label:
          '${thread.botDisplayName} bot thread for ${thread.repoFullName}'
          '${showUnread ? ', ${thread.unreadCount} unread' : ''}',
      child: InkWell(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 64),
          padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.md, vertical: AppSpacing.sm),
          child: Row(
            children: [
              BotAvatar(
                botLogin: thread.botLogin,
                avatarUrl: thread.avatarUrl,
                radius: 22,
                colors: colors,
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            thread.botDisplayName,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: colors.textPrimary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        BotVerifiedBadge(colors: colors, compact: true),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      thread.repoFullName,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 12, color: colors.textSecondary),
                    ),
                    if (thread.latestTitle != null &&
                        thread.latestTitle!.isNotEmpty)
                      Text(
                        thread.latestTitle!,
                        overflow: TextOverflow.ellipsis,
                        maxLines: 1,
                        style: TextStyle(
                            fontSize: 12, color: colors.textSecondary),
                      ),
                  ],
                ),
              ),
              if (showUnread)
                Container(
                  constraints:
                      const BoxConstraints(minWidth: 22, minHeight: 22),
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  decoration: BoxDecoration(
                    color: colors.dangerRed,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    '${thread.unreadCount}',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                )
              else
                Icon(Icons.chevron_right, color: colors.textSecondary),
            ],
          ),
        ),
      ),
    );
  }
}

class BotsSection extends ConsumerStatefulWidget {
  const BotsSection({super.key, required this.colors, this.autoExpand = false});

  final AppColors colors;

  /// Expand automatically (Messages Bots filter pill selected).
  final bool autoExpand;

  @override
  ConsumerState<BotsSection> createState() => _BotsSectionState();
}

class _BotsSectionState extends ConsumerState<BotsSection> {
  bool _syncing = false;
  bool _isExpanded = false;

  AppColors get colors => widget.colors;

  @override
  void initState() {
    super.initState();
    // Hydrate immediately whenever the Bots section mounts (tab switch
    // back, Bots filter pill, first open): the Drift stream re-emits and
    // syncThreads pulls the Worker's backfilled threads.
    if (widget.autoExpand) {
      _isExpanded = true;
    } else {
      final persisted =
          ref.read(sharedPreferencesProvider).getBool('bots_section_expanded');
      if (persisted == true) _isExpanded = true;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _refreshThreads();
    });
  }

  Future<void> _refreshThreads() async {
    try {
      await ref.read(botThreadsProvider.notifier).refresh();
      // Auto-sync: linked repos exist but no threads came back (e.g. repo
      // linked before backfill existed) -> POST /bots/sync seeds threads
      // server-side instead of leaving Messages -> Bots empty.
      final threads = ref.read(botThreadsProvider).valueOrNull;
      final linked = ref.read(linkedBotReposProvider).valueOrNull;
      if ((threads == null || threads.isEmpty) &&
          linked != null &&
          linked.isNotEmpty &&
          !_syncing) {
        await _syncNow();
      }
    } on Object catch (_) {
      // Drift cache + socket keep the section usable offline.
    }
  }

  Future<void> _syncNow() async {
    if (_syncing) return;
    setState(() => _syncing = true);
    try {
      final repo = ref.read(botRepositoryProvider);
      if (repo != null) {
        await repo.syncBots();
      } else {
        await _refreshThreads();
      }
    } on Object catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Bot sync failed — pull to retry shortly')),
      );
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  static const _expandedPrefKey = 'bots_section_expanded';

  void _setExpanded(bool value) {
    if (_isExpanded == value) return;
    setState(() => _isExpanded = value);
    unawaited(
        ref.read(sharedPreferencesProvider).setBool(_expandedPrefKey, value));
  }

  @override
  void didUpdateWidget(BotsSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Tapping the Bots filter pill (All -> Bots) auto-expands the section.
    if (widget.autoExpand && !oldWidget.autoExpand && !_isExpanded) {
      _setExpanded(true);
    }
  }

  Widget _pill(String label, {bool danger = false}) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: danger ? colors.dangerRed : colors.bgElevated,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: colors.borderSubtle),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w600,
            color: danger ? Colors.white : colors.textSecondary,
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    // Keep the UserHub socket alive while the Messages tab is visible.
    ref.watch(botSocketProvider);
    final threadsAsync = ref.watch(botThreadsProvider);
    final prefs = ref.watch(botPreferencesProvider);
    final threads = threadsAsync.valueOrNull ?? const <BotThreadInfo>[];
    final unreadTotal = threads
        .where((t) => !prefs.isThreadMuted(t))
        .fold<int>(0, (sum, t) => sum + t.unreadCount);

    Widget body;
    if (threadsAsync.isLoading && threads.isEmpty) {
      body = const Padding(
        padding: EdgeInsets.all(AppSpacing.lg),
        child: Center(child: CircularProgressIndicator()),
      );
    } else if (threadsAsync.hasError && threads.isEmpty) {
      body = Container(
        decoration: BoxDecoration(
          color: colors.bgSurface,
          borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
          border: Border.all(color: colors.borderSubtle),
        ),
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Could not load bot threads',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: colors.textPrimary,
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            FilledButton.icon(
              onPressed: _syncing ? null : _syncNow,
              icon: const Icon(Icons.refresh, size: 16),
              label: const Text('Retry sync'),
            ),
          ],
        ),
      );
    } else if (threads.isEmpty) {
      body = Container(
        decoration: BoxDecoration(
          color: colors.bgSurface,
          borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
          border: Border.all(color: colors.borderSubtle),
        ),
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'No bot threads yet',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: colors.textPrimary,
              ),
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              'Link a repository to see Dependabot, Copilot, '
              'GitHub Actions and Renovate activity here.',
              style: TextStyle(fontSize: 12, color: colors.textSecondary),
            ),
            const SizedBox(height: AppSpacing.md),
            Semantics(
              button: true,
              label: 'Link repositories in Settings',
              child: FilledButton(
                // /settings is now a shell branch; go() switches to it
                // declaratively instead of pushing a second copy of the
                // shell route onto the root navigator.
                onPressed: () => context.go('/settings'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size(48, 48),
                  backgroundColor: colors.accentBlue,
                  foregroundColor: Colors.white,
                ),
                child: const Text('Link repositories'),
              ),
            ),
          ],
        ),
      );
    } else {
      body = Container(
        decoration: BoxDecoration(
          color: colors.bgSurface,
          borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
          border: Border.all(color: colors.borderSubtle),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < threads.length; i++) ...[
              if (i > 0) Divider(height: 1, color: colors.borderSubtle),
              BotThreadTile(
                thread: threads[i],
                colors: colors,
                muted: prefs.isThreadMuted(threads[i]),
                onTap: () =>
                    context.push('/messages/bots/${threads[i].id}'),
              ),
            ],
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          button: true,
          label: _isExpanded ? 'Collapse bots section' : 'Expand bots section',
          child: InkWell(
            borderRadius: BorderRadius.circular(AppSpacing.sm),
            onTap: () => _setExpanded(!_isExpanded),
            child: Padding(
              padding:
                  const EdgeInsets.symmetric(vertical: AppSpacing.xs),
              child: Row(
                children: [
                  Text(
                    'Bots',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: colors.textPrimary,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  _pill('Bridged GitHub Activity'),
                  const SizedBox(width: AppSpacing.xs),
                  _pill('${threads.length} threads'),
                  if (unreadTotal > 0) ...[
                    const SizedBox(width: AppSpacing.xs),
                    _pill('$unreadTotal unread', danger: true),
                  ],
                  const Spacer(),
                  IconButton(
                    tooltip: 'Sync bot activity',
                    onPressed: _syncing ? null : _syncNow,
                    icon: _syncing
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.sync, size: 18),
                  ),
                  IconButton(
                    tooltip: _isExpanded ? 'Collapse' : 'Expand',
                    onPressed: () => _setExpanded(!_isExpanded),
                    icon: Icon(
                      _isExpanded
                          ? Icons.keyboard_arrow_up
                          : Icons.keyboard_arrow_down,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeInOut,
          alignment: Alignment.topCenter,
          child: _isExpanded
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(height: AppSpacing.sm),
                    body,
                  ],
                )
              : const SizedBox.shrink(),
        ),
      ],
    );
  }
}
