// apps/client/lib/features/chat/widgets/github_chat_card.dart
// Inline GitHub preview shown inside a chat bubble when a message contains
// a github.com repo/user URL. Tapping opens the page inside GitChat.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/deep_links/github_deep_links.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/github_avatar.dart';
import '../../di/providers.dart';

class GitHubChatCard extends ConsumerWidget {
  const GitHubChatCard({super.key, required this.url});

  final String url;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    final target = parseGitHubUrl(url);
    if (target == null) return const SizedBox.shrink();

    final (String title, String subtitle, IconData icon, String route) =
        switch (target) {
      GitHubRepoTarget(owner: final owner, repo: final repo) => (
          '$owner/$repo',
          '',
          Icons.book_outlined,
          '/repo/${Uri.encodeComponent(owner)}/${Uri.encodeComponent(repo)}',
        ),
      GitHubUserTarget(username: final username) => (
          '@$username',
          '',
          Icons.person_outline,
          '/github-user/${Uri.encodeComponent(username)}',
        ),
    };

    String description = subtitle;
    String meta = '';
    if (target is GitHubRepoTarget) {
      final repo =
          ref.watch(githubRepoDetailProvider('${target.owner}/${target.repo}')).valueOrNull;
      if (repo != null) {
        description = repo.description;
        meta = [
          if (repo.language != null && repo.language!.isNotEmpty) repo.language!,
          '★ ${repo.stars}',
        ].join(' · ');
      }
    } else if (target is GitHubUserTarget) {
      final profile =
          ref.watch(githubProfileProvider(target.username)).valueOrNull;
      if (profile != null) {
        description = profile.bio ?? '';
        meta = '${profile.followers} followers · ${profile.publicRepos} repos';
      }
    }

    return Container(
      margin: const EdgeInsets.only(top: AppSpacing.sm),
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: colors.bgElevated,
        borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
        border: Border(left: BorderSide(color: colors.accentBlue, width: 3)),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () => GoRouter.of(context).push(route),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (target is GitHubUserTarget)
              GithubAvatar(
                username: target.username,
                radius: 16,
                backgroundColor: colors.bgSurface,
              )
            else
              Icon(icon, size: 20, color: colors.accentBlue),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      color: colors.textPrimary,
                      fontWeight: FontWeight.w700,
                      fontSize: 13,
                    ),
                  ),
                  if (description.isNotEmpty)
                    Text(
                      description,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          color: colors.textSecondary, fontSize: 12),
                    ),
                  if (meta.isNotEmpty)
                    Text(
                      meta,
                      style: TextStyle(
                          color: colors.textSecondary, fontSize: 11),
                    ),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    'Open in GitChat',
                    style: TextStyle(
                      color: colors.accentBlue,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        ),
      ),
    );
  }
}
