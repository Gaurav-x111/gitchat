// apps/client/lib/features/code/screens/code_screen.dart
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/github_token_dialog.dart';
import '../../di/providers.dart';
import 'repo_browser_screen.dart';

final repoSearchProvider = StateProvider<String>((ref) => '');

class CodeScreen extends ConsumerWidget {
  const CodeScreen({super.key, this.username});

  final String? username;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    final userName = username ??
        ref.watch(authNotifierProvider).user?.username ??
        'devuser';

    return Scaffold(
      backgroundColor: colors.bgCanvas,
      appBar: AppBar(title: const Text('My Code')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Repositories',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: AppSpacing.md),
                const _SearchBar(),
                const SizedBox(height: AppSpacing.lg),
                Expanded(child: _RepositoryList(userName: userName)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SearchBar extends ConsumerStatefulWidget {
  const _SearchBar();

  @override
  ConsumerState<_SearchBar> createState() => _SearchBarState();
}

class _SearchBarState extends ConsumerState<_SearchBar> {
  final _controller = TextEditingController();
  Timer? _debounce;

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () {
      if (mounted) {
        ref.read(repoSearchProvider.notifier).state = value.trim();
      }
    });
    setState(() {});
  }

  @override
  Widget build(BuildContext context) => TextField(
        controller: _controller,
        decoration: InputDecoration(
          hintText: 'Search repositories',
          prefixIcon: const Icon(Icons.search),
          suffixIcon: _controller.text.isEmpty
              ? null
              : IconButton(
                  tooltip: 'Clear search',
                  icon: const Icon(Icons.close, size: 16),
                  onPressed: () {
                    _debounce?.cancel();
                    _controller.clear();
                    ref.read(repoSearchProvider.notifier).state = '';
                    setState(() {});
                  },
                ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(AppSpacing.inputRadius),
          ),
        ),
        onChanged: _onChanged,
      );
}

class _RepositoryList extends ConsumerWidget {
  const _RepositoryList({required this.userName});

  final String userName;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    final rawQuery = ref.watch(repoSearchProvider).trim();
    final query = rawQuery.toLowerCase();
    final local = ref.watch(githubRepositoriesProvider(userName));
    final live = rawQuery.isEmpty
        ? null
        : ref.watch(githubRepoSearchProvider(
            (query: rawQuery, username: userName)));
    final asyncRepos = live ?? local;

    return asyncRepos.when(
      loading: () => const _ShimmerListItem(height: 120, count: 4),
      error: (error, _) => _ErrorView(
            error: error.toString(),
            onRetry: () => ref.invalidate(githubRepositoriesProvider(userName)),
          ),
      data: (repos) {
        final visible = live == null
            ? repos
                .where((repo) =>
                    repo.name.toLowerCase().contains(query) ||
                    repo.description.toLowerCase().contains(query) ||
                    (repo.language ?? '').toLowerCase().contains(query))
                .toList()
            : repos;
        if (visible.isEmpty) {
          return _EmptyState(colors: colors, query: rawQuery);
        }
        return ListView.builder(
          padding: const EdgeInsets.only(top: AppSpacing.sm),
          itemCount: visible.length,
          itemBuilder: (context, index) => _RepositoryTile(visible[index]),
        );
      },
    );
  }
}

class _RepositoryTile extends StatelessWidget {
  const _RepositoryTile(this.repo);

  final GithubRepo repo;

  @override
  Widget build(BuildContext context) => Card(
        color: Theme.of(context).brightness == Brightness.dark
            ? Colors.grey[850]
            : Colors.white,
        margin: const EdgeInsets.only(bottom: AppSpacing.md),
        child: ListTile(
          contentPadding: const EdgeInsets.all(AppSpacing.md),
          leading: CircleAvatar(
            radius: 24,
            backgroundColor: Colors.grey[800],
            child: Icon(Icons.code, color: Colors.grey[400]),
          ),
          title: Text(
            repo.name,
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: Colors.white,
            ),
          ),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: AppSpacing.xs),
              Text(
                repo.description.isEmpty ? 'No description' : repo.description,
                style: TextStyle(fontSize: 12, color: Colors.grey[400]),
                overflow: TextOverflow.ellipsis,
                maxLines: 2,
              ),
              const SizedBox(height: AppSpacing.xs),
              Row(
                children: [
                  const Icon(Icons.star, size: 12, color: Colors.amber),
                  const SizedBox(width: AppSpacing.xs),
                  Text(
                    '${repo.stars}',
                    style: TextStyle(fontSize: 11, color: Colors.grey[300]),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  if (repo.language != null)
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 3, vertical: 1),
                      decoration: BoxDecoration(
                        color: Colors.grey[700],
                        borderRadius: BorderRadius.circular(3),
                      ),
                      child: Text(
                        repo.language!,
                        style: TextStyle(fontSize: 9, color: Colors.grey[400]),
                      ),
                    ),
                ],
              ),
            ],
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => openRepoBrowser(context, repo),
        ),
      );
}

class _EmptyState extends ConsumerWidget {
  const _EmptyState({required this.colors, this.query = ''});

  final AppColors colors;
  final String query;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Center(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.folder_outlined, size: 64, color: colors.borderSubtle),
              const SizedBox(height: AppSpacing.lg),
              Text(
                query.isEmpty
                    ? 'No repositories found'
                    : 'No repositories match “$query”',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(
                query.isEmpty
                    ? 'Repositories will appear here once GitHub is connected.'
                    : 'Try a different search, or add a GitHub token in Settings for a live search.',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: AppSpacing.md),
              TextButton.icon(
                onPressed: () => showGitHubTokenDialog(context),
                icon: const Icon(Icons.key_outlined, size: 16),
                label: const Text('Add a GitHub token'),
              ),
            ],
          ),
        ),
      );
}

class _ErrorView extends ConsumerWidget {
  const _ErrorView({required this.error, this.onRetry});

  final String error;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Center(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.error_outline, size: 64, color: Colors.grey[400]),
              const SizedBox(height: AppSpacing.lg),
              Text(
                'Failed to load repositories',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(
                error.replaceFirst('Bad state: ', ''),
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: AppSpacing.md),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: AppSpacing.sm,
                children: [
                  if (onRetry != null)
                    TextButton.icon(
                      onPressed: onRetry,
                      icon: const Icon(Icons.refresh, size: 16),
                      label: const Text('Retry'),
                    ),
                  TextButton.icon(
                    onPressed: () => showGitHubTokenDialog(context),
                    icon: const Icon(Icons.key_outlined, size: 16),
                    label: const Text('Add a GitHub token'),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
}

class _ShimmerListItem extends StatelessWidget {
  const _ShimmerListItem({required this.height, required this.count});

  final double height;
  final int count;

  @override
  Widget build(BuildContext context) => ListView.builder(
        itemCount: count,
        itemBuilder: (context, index) => _ShimmerRow(height: height),
      );
}

class _ShimmerRow extends StatelessWidget {
  const _ShimmerRow({required this.height});

  final double height;

  @override
  Widget build(BuildContext context) => Container(
        height: height,
        margin: const EdgeInsets.only(bottom: AppSpacing.xs),
        decoration: BoxDecoration(
          color: Colors.grey[850],
          borderRadius: BorderRadius.circular(AppSpacing.inputRadius),
        ),
      );
}
