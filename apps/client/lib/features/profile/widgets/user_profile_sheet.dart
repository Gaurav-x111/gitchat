// apps/client/lib/features/profile/widgets/user_profile_sheet.dart
import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/chat_links.dart';
import '../../../core/widgets/guarded_nav_button.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/github_avatar.dart';
import '../../code/widgets/github_readme_card.dart';
import '../../di/pq_providers.dart';
import '../../di/providers.dart';
import 'github_contribution_card.dart';

void showUserProfile(BuildContext context, WidgetRef ref, String username) {
  if (username.isEmpty) return;
  final router = GoRouter.of(context);
  Future<void>? sheetFuture;
  sheetFuture = showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.dark.bgCanvas,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(AppSpacing.cardRadius),
      ),
    ),
    builder: (sheetContext) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.9,
      maxChildSize: 0.95,
      minChildSize: 0.4,
      builder: (context, scrollController) => UserProfileSheet(
        username: username,
        scrollController: scrollController,
        // Navigate only after the sheet route has fully popped. Calling
        // router.go/push in the same frame as Navigator.pop() races
        // go_router's page registry (the popped sheet page is not a
        // go_router Page), causing "Null check operator used on a null
        // value" in _handlePopPage and duplicate-Page-key assertions.
        onNavigate: (path) {
          Navigator.of(context).pop();
          unawaited(sheetFuture?.then((_) => router.go(path)) ?? Future.value());
        },
        onPush: (path) {
          Navigator.of(context).pop();
          unawaited(sheetFuture?.then((_) => router.push(path)) ?? Future.value());
        },
      ),
    ),
  );
}


/// Block [username] (server-enforced both directions: messages, feed,
/// calls, and pushes are filtered). Confirms first; best-effort offline.
Future<void> blockUserByName(
    BuildContext context, WidgetRef ref, String username) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text('Block @$username?'),
      content: const Text(
        'They can no longer message or call you, and their posts are '
        'hidden from your feed.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: const Text('Block'),
        ),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) return;
  try {
    await ref.read(dioClientProvider).post<dynamic>(
      '/users/${Uri.encodeComponent(username)}/block',
    );
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Blocked @$username')),
      );
    }
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not block this user.')),
      );
    }
  }
}

/// Report [username] with a short reason sent to POST /reports.
Future<void> reportUserByName(
    BuildContext context, WidgetRef ref, String username) async {
  final controller = TextEditingController();
  final reason = await showDialog<String>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text('Report @$username'),
      content: TextField(
        controller: controller,
        autofocus: true,
        maxLength: 500,
        decoration: const InputDecoration(
          hintText: 'Spam, harassment, impersonation…',
        ),
        onSubmitted: (v) => Navigator.of(dialogContext).pop(v.trim()),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () =>
              Navigator.of(dialogContext).pop(controller.text.trim()),
          child: const Text('Send report'),
        ),
      ],
    ),
  );
  controller.dispose();
  if (reason == null || reason.isEmpty || !context.mounted) return;
  try {
    await ref.read(dioClientProvider).post<dynamic>('/reports', data: {
      'target': username,
      'reason': reason,
    });
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Report sent. Thank you.')),
      );
    }
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not send report.')),
      );
    }
  }
}

class UserProfileSheet extends ConsumerWidget {
  const UserProfileSheet({
    super.key,
    required this.username,
    required this.scrollController,
    required this.onNavigate,
    required this.onPush,
  });

  final String username;
  final ScrollController scrollController;
  final ValueChanged<String> onNavigate;
  final ValueChanged<String> onPush;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    final profile = ref.watch(githubProfileProvider(username));
    final socials = ref.watch(githubSocialAccountsProvider(username));
    final peer = ref.watch(peerProvider(username));
    final isBot = username.toLowerCase() == 'github';
    final canCall = !isBot && peer.valueOrNull != null;

    return Container(
      decoration: BoxDecoration(
        color: colors.bgCanvas,
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(AppSpacing.cardRadius),
        ),
      ),
      child: ListView(
        controller: scrollController,
        padding: const EdgeInsets.all(AppSpacing.lg),
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: colors.borderSubtle,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.lg),
          profile.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (error, _) => Text(
              'Could not load profile: $error',
              style: TextStyle(color: colors.dangerRed),
            ),
            data: (data) {
              if (data == null) {
                return Text(
                  'GitHub profile not found for @$username',
                  style: TextStyle(color: colors.textSecondary),
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      GithubAvatar(
                        username: data.username,
                        url: data.avatar,
                        radius: 36,
                        backgroundColor: colors.bgElevated,
                      ),
                      const SizedBox(width: AppSpacing.md),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              data.name ?? data.username,
                              style: TextStyle(
                                color: colors.textPrimary,
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Text(
                              '@${data.username}',
                              style: TextStyle(
                                color: colors.textSecondary,
                                fontSize: 13,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  if (data.bio != null && data.bio!.isNotEmpty) ...[
                    const SizedBox(height: AppSpacing.md),
                    _LinkifiedBio(
                      bio: data.bio!,
                      color: colors.textPrimary,
                      linkColor: colors.accentBlue,
                    ),
                  ],
                  if (data.company != null ||
                      data.location != null ||
                      data.blog != null)
                    Padding(
                      padding: const EdgeInsets.only(top: AppSpacing.sm),
                      child: Wrap(
                        spacing: AppSpacing.md,
                        children: [
                          if (data.company != null)
                            _Meta(icon: Icons.business, text: data.company!),
                          if (data.location != null)
                            _Meta(icon: Icons.location_on_outlined, text: data.location!),
                          if (data.blog != null)
                            _Meta(
                              icon: Icons.link,
                              text: data.blog!,
                              url: data.blog,
                              colors: colors,
                            ),
                        ],
                      ),
                    ),
                  const SizedBox(height: AppSpacing.md),
                  Row(
                    children: [
                      _CountButton(
                        label: 'followers',
                        count: data.followers,
                        colors: colors,
                        onTap: () => showUserList(
                          context,
                          ref,
                          username,
                          isFollowers: true,
                        ),
                      ),
                      const SizedBox(width: AppSpacing.lg),
                      _CountButton(
                        label: 'following',
                        count: data.following,
                        colors: colors,
                        onTap: () => showUserList(
                          context,
                          ref,
                          username,
                          isFollowers: false,
                        ),
                      ),
                      const Spacer(),
                      _StatusPill(
                        text: peer.valueOrNull != null
                            ? (peer.value!.pqEnabled
                                ? 'PQ + Classical E2E'
                                : 'Classical E2E')
                            : 'Not on GitChat yet',
                        colors: colors,
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Wrap(
                    spacing: AppSpacing.sm,
                    children: [
                      _Badge(
                        icon: Icons.folder_open,
                        label: '${data.publicRepos} public repos',
                        colors: colors,
                      ),
                      _Badge(
                        icon: Icons.code,
                        label: '${data.publicGists} gists',
                        colors: colors,
                      ),
                      if (data.createdAt != null)
                        _Badge(
                          icon: Icons.calendar_today_outlined,
                          label: 'Joined ${data.createdAt!.year}',
                          colors: colors,
                        ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.md),
                  socials.when(
                    data: (accounts) => accounts.isEmpty
                        ? const SizedBox.shrink()
                        : Wrap(
                            spacing: AppSpacing.sm,
                            children: [
                              for (final account in accounts)
                                ActionChip(
                                  avatar: Icon(
                                    _socialIcon(account.provider),
                                    size: 14,
                                    color: colors.accentBlue,
                                  ),
                                  label: Text(
                                    account.username ?? account.provider,
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: colors.accentBlue,
                                    ),
                                  ),
                                  onPressed: () {
                                    final url = Uri.tryParse(account.url);
                                    if (url != null) {
                                      unawaited(launchUrl(url,
                                          mode: LaunchMode.externalApplication));
                                    }
                                  },
                                ),
                            ],
                          ),
                    loading: () => const SizedBox.shrink(),
                    error: (_, __) => const SizedBox.shrink(),
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: AppSpacing.lg),
          GitHubReadmeCard(
            owner: username,
            repo: username,
            collapsible: true,
          ),
          const SizedBox(height: AppSpacing.lg),
          GitHubContributionCard(username: username),
          const SizedBox(height: AppSpacing.lg),
          Wrap(
            spacing: AppSpacing.sm,
            children: [
              GuardedNavButton(
                label: 'Message @$username',
                path: '/messages/dm/${Uri.encodeComponent(username)}',
                onNavigate: onNavigate,
              ),
              OutlinedButton.icon(
                onPressed: () => unawaited(blockUserByName(context, ref, username)),
                icon: const Icon(Icons.block, size: 16),
                label: const Text('Block'),
              ),
              OutlinedButton.icon(
                onPressed: () => unawaited(reportUserByName(context, ref, username)),
                icon: const Icon(Icons.flag_outlined, size: 16),
                label: const Text('Report'),
              ),
              if (canCall) ...[
                OutlinedButton.icon(
                  onPressed: () => onPush(
                    '/call/${Uri.encodeComponent(username)}?mode=voice&peer=${Uri.encodeQueryComponent(username)}',
                  ),
                  icon: const Icon(Icons.call_outlined, size: 16),
                  label: const Text('Voice Call'),
                ),
                OutlinedButton.icon(
                  onPressed: () => onPush(
                    '/call/${Uri.encodeComponent(username)}?mode=video&peer=${Uri.encodeQueryComponent(username)}',
                  ),
                  icon: const Icon(Icons.videocam_outlined, size: 16),
                  label: const Text('Video Call'),
                ),
              ],
              // In-app navigation only: no external "Open on GitHub" button
              // (github.com links route inside GitChat via deep links).
            ],
          ),
        ],
      ),
    );
  }
}

void showUserList(
  BuildContext context,
  WidgetRef ref,
  String username, {
  required bool isFollowers,
}) {
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.dark.bgSurface,
    builder: (sheetContext) => SizedBox(
      height: MediaQuery.sizeOf(sheetContext).height * 0.7,
      child: _UserListSheet(
        username: username,
        isFollowers: isFollowers,
        onTap: (user) {
          Navigator.of(sheetContext).pop();
          showUserProfile(sheetContext, ref, user);
        },
      ),
    ),
  );
}

class _UserListSheet extends ConsumerWidget {
  const _UserListSheet({
    required this.username,
    required this.isFollowers,
    required this.onTap,
  });

  final String username;
  final bool isFollowers;
  final ValueChanged<String> onTap;

  Future<List<String>> _load(WidgetRef ref) async {
    try {
      // Pooled singleton GitHub client (token attached per request by its
      // interceptor) instead of a throwaway Dio per sheet open.
      final response = await ref.read(githubApiDioProvider).get<dynamic>(
        '/users/${Uri.encodeComponent(username)}/'
        '${isFollowers ? 'followers' : 'following'}?per_page=100',
      );
      final data = response.data;
      if (data is! List) return const <String>[];
      return data
          .whereType<Map>()
          .map((e) => '${e['login'] ?? ''}')
          .where((name) => name.isNotEmpty)
          .toList();
    } on Object catch (_) {
      return const <String>[];
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) => FutureBuilder<List<String>>(
        future: _load(ref),
        builder: (context, snapshot) {
          final users = snapshot.data ?? const <String>[];
          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(AppSpacing.lg),
                child: Text(
                  isFollowers ? 'Followers' : 'Following',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              Expanded(
                child: users.isEmpty
                    ? const Center(child: CircularProgressIndicator())
                    : ListView.builder(
                        itemCount: users.length,
                        itemBuilder: (context, index) => ListTile(
                          leading: GithubAvatar(
                            username: users[index],
                            radius: 20,
                          ),
                          title: Text('@${users[index]}'),
                          onTap: () => onTap(users[index]),
                        ),
                      ),
              ),
            ],
          );
        },
      );
}

/// Normalize a user-entered website/portfolio value to an absolute
/// http(s) URL: bare domains (`karkikaruna1.com.np`) gain `https://`,
/// already-absolute URLs pass through, anything else yields null.
String? normalizeExternalUrl(String? raw) {
  final trimmed = raw?.trim() ?? '';
  if (trimmed.isEmpty || trimmed.contains(' ')) return null;
  final withScheme = (trimmed.startsWith('http://') ||
          trimmed.startsWith('https://'))
      ? trimmed
      : 'https://$trimmed';
  final uri = Uri.tryParse(withScheme);
  if (uri == null || uri.host.isEmpty) return null;
  if (uri.scheme != 'http' && uri.scheme != 'https') return null;
  return withScheme;
}

void _launchExternal(String? rawUrl) {
  final normalized = normalizeExternalUrl(rawUrl);
  if (normalized == null) return;
  final uri = Uri.tryParse(normalized);
  if (uri != null) {
    unawaited(launchUrl(uri, mode: LaunchMode.externalApplication));
  }
}

/// Bio text with tappable http(s) links (primary color + underline).
class _LinkifiedBio extends StatelessWidget {
  const _LinkifiedBio({
    required this.bio,
    required this.color,
    required this.linkColor,
  });

  final String bio;
  final Color color;
  final Color linkColor;

  @override
  Widget build(BuildContext context) {
    final urls = findChatUrls(bio);
    if (urls.isEmpty) {
      return Text(bio, style: TextStyle(color: color, fontSize: 13));
    }
    final spans = <InlineSpan>[];
    var start = 0;
    for (final u in urls) {
      if (u.start > start) {
        spans.add(TextSpan(text: bio.substring(start, u.start)));
      }
      final urlText = bio.substring(u.start, u.end);
      spans.add(TextSpan(
        text: urlText,
        style: TextStyle(
          color: linkColor,
          decoration: TextDecoration.underline,
        ),
        recognizer: TapGestureRecognizer()
          ..onTap = () => _launchExternal(urlText),
      ));
      start = u.end;
    }
    if (start < bio.length) spans.add(TextSpan(text: bio.substring(start)));
    return Text.rich(TextSpan(
      style: TextStyle(color: color, fontSize: 13, height: 1.45),
      children: spans,
    ));
  }
}

class _Meta extends StatelessWidget {
  const _Meta({required this.icon, required this.text, this.url, this.colors});

  final IconData icon;
  final String text;
  final String? url;
  final AppColors? colors;

  @override
  Widget build(BuildContext context) {
    final linkColor = colors?.accentBlue;
    final child = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon,
            size: 13,
            color: url != null
                ? (linkColor ?? AppColors.dark.textSecondary)
                : AppColors.dark.textSecondary),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              color: url != null
                  ? (linkColor ?? AppColors.dark.textSecondary)
                  : AppColors.dark.textSecondary,
              decoration:
                  url != null ? TextDecoration.underline : TextDecoration.none,
            ),
          ),
        ),
      ],
    );
    if (url == null) return child;
    return Semantics(
      button: true,
      label: 'Open $text',
      child: InkWell(
        onTap: () => _launchExternal(url),
        child: child,
      ),
    );
  }
}

class _CountButton extends StatelessWidget {
  const _CountButton({
    required this.label,
    required this.count,
    required this.colors,
    required this.onTap,
  });

  final String label;
  final int count;
  final AppColors colors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        child: Row(
          children: [
            Text(
              '$count',
              style: TextStyle(
                color: colors.textPrimary,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(color: colors.textSecondary, fontSize: 12),
            ),
          ],
        ),
      );
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.text, required this.colors});

  final String text;
  final AppColors colors;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.sm,
          vertical: AppSpacing.xs,
        ),
        decoration: BoxDecoration(
          color: colors.bgElevated,
          borderRadius: BorderRadius.circular(AppSpacing.xs),
          border: Border.all(color: colors.borderSubtle),
        ),
        child: Text(
          text,
          style: TextStyle(color: colors.statusOnline, fontSize: 10),
        ),
      );
}

class _Badge extends StatelessWidget {
  const _Badge({
    required this.icon,
    required this.label,
    required this.colors,
  });

  final IconData icon;
  final String label;
  final AppColors colors;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.sm,
          vertical: AppSpacing.xs,
        ),
        decoration: BoxDecoration(
          color: colors.bgElevated,
          borderRadius: BorderRadius.circular(AppSpacing.xs),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 12, color: colors.textSecondary),
            const SizedBox(width: 4),
            Text(label, style: TextStyle(fontSize: 10, color: colors.textSecondary)),
          ],
        ),
      );
}

IconData _socialIcon(String provider) => switch (provider.toLowerCase()) {
      'linkedin' => Icons.work_outline,
      'twitter' => Icons.alternate_email,
      'youtube' => Icons.video_library_outlined,
      'reddit' => Icons.forum_outlined,
      _ => Icons.link,
    };
