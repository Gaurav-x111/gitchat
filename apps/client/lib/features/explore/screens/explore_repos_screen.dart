// apps/client/lib/features/explore/screens/explore_repos_screen.dart
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/github_avatar.dart';
import '../../../core/widgets/github_token_dialog.dart';
import '../../code/screens/repo_browser_screen.dart';
import '../../di/providers.dart';
import '../../profile/widgets/user_profile_sheet.dart';

const _languages = <String>[
  'All',
  'Dart',
  'Rust',
  'Python',
  'TypeScript',
  'Go',
  'C++',
];

class ExploreReposScreen extends ConsumerStatefulWidget {
  const ExploreReposScreen({super.key});

  @override
  ConsumerState<ExploreReposScreen> createState() => _ExploreReposScreenState();
}

class _ExploreReposScreenState extends ConsumerState<ExploreReposScreen> {
  String _language = 'All';
  final TextEditingController _search = TextEditingController();
  Timer? _searchDebounce;
  String _query = '';
  final Set<String> _starred = <String>{};

  @override
  void initState() {
    super.initState();
    _search.addListener(_onSearchChanged);
  }

  void _onSearchChanged() {
    final text = _search.text.trim().toLowerCase();
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 300), () {
      if (mounted) setState(() => _query = text);
    });
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _search.removeListener(_onSearchChanged);
    _search.dispose();
    super.dispose();
  }

  Future<void> _share(GithubRepo repo) async {
    await Clipboard.setData(ClipboardData(text: repo.htmlUrl));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Repository link copied — paste into a chat')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    final trending = ref.watch(trendingRepositoriesProvider(_language));
    final live = _query.isNotEmpty
        ? ref.watch(
            githubRepoSearchProvider((query: _query, username: null)))
        : null;
    final repos = live ?? trending;
    Future<void> refresh() async {
      if (live != null) {
        ref.invalidate(githubRepoSearchProvider((query: _query, username: null)));
      } else {
        ref.invalidate(trendingRepositoriesProvider(_language));
      }
    }

    return Scaffold(
      backgroundColor: colors.bgCanvas,
      appBar: AppBar(
        title: const Text('Trending Repositories'),
        backgroundColor: colors.bgCanvas,
        foregroundColor: colors.textPrimary,
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.md,
              vertical: AppSpacing.sm,
            ),
            child: TextField(
              controller: _search,
              decoration: InputDecoration(
                hintText: 'Search GitHub repositories',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _search.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Clear search',
                        icon: const Icon(Icons.close, size: 16),
                        onPressed: () {
                          _searchDebounce?.cancel();
                          _search.clear();
                          setState(() => _query = '');
                        },
                      ),
                isDense: true,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(AppSpacing.inputRadius),
                ),
              ),
            ),
          ),
          SizedBox(
            height: 42,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
              itemCount: _languages.length,
              separatorBuilder: (_, __) => const SizedBox(width: AppSpacing.sm),
              itemBuilder: (context, index) {
                final language = _languages[index];
                return FilterChip(
                  label: Text(language),
                  selected: language == _language,
                  onSelected: (_) => setState(() => _language = language),
                  selectedColor: colors.accentBlue.withValues(alpha: 0.2),
                  side: BorderSide(color: colors.borderSubtle),
                  labelStyle: TextStyle(
                    fontSize: 12,
                    color: language == _language
                        ? colors.accentBlue
                        : colors.textSecondary,
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Expanded(
            child: repos.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (error, _) => Center(
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.lg),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Could not load repositories: '
                        '${error.toString().replaceFirst('Bad state: ', '')}',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: colors.dangerRed),
                      ),
                      const SizedBox(height: AppSpacing.md),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          TextButton.icon(
                            onPressed: refresh,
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
              ),
              data: (all) {
                final visible = _query.isEmpty
                    ? all
                    : all
                        .where((repo) =>
                            repo.fullName.toLowerCase().contains(_query) ||
                            repo.description.toLowerCase().contains(_query))
                        .toList();
                if (visible.isEmpty) {
                  return Center(
                    child: Text(
                      _query.isEmpty
                          ? 'No trending repositories found'
                          : 'No repositories match “$_query”',
                      style: TextStyle(color: colors.textSecondary),
                    ),
                  );
                }
                return RefreshIndicator(
                  onRefresh: refresh,
                  child: ListView.builder(
                    itemCount: visible.length,
                    itemBuilder: (context, index) {
                      final repo = visible[index];
                      final owner = repo.fullName.split('/').first;
                      final starred = _starred.contains(repo.fullName);
                      return Card(
                        color: colors.bgSurface,
                        margin: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.md,
                          vertical: AppSpacing.xs,
                        ),
                        child: ListTile(
                          leading: GestureDetector(
                            onTap: () => showUserProfile(context, ref, owner),
                            child: GithubAvatar(
                              username: owner,
                              backgroundColor: colors.bgElevated,
                            ),
                          ),
                          title: GestureDetector(
                            onTap: () => openRepoBrowser(context, repo),
                            child: Text(
                              repo.fullName,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: colors.accentBlue,
                              ),
                            ),
                          ),
                          subtitle: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const SizedBox(height: AppSpacing.xs),
                              Text(
                                repo.description.isEmpty
                                    ? 'No description'
                                    : repo.description,
                                maxLines: 2,
                                style: TextStyle(
                                  fontSize: 11,
                                  color: colors.textSecondary,
                                ),
                              ),
                              const SizedBox(height: AppSpacing.xs),
                              Row(
                                children: [
                                  if (repo.language != null) ...[
                                    Container(
                                      width: 8,
                                      height: 8,
                                      decoration: BoxDecoration(
                                        color: colors.accentPurple,
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                    const SizedBox(width: AppSpacing.xs),
                                    Text(
                                      repo.language!,
                                      style: TextStyle(
                                        fontSize: 10,
                                        color: colors.textSecondary,
                                      ),
                                    ),
                                    const SizedBox(width: AppSpacing.md),
                                  ],
                                  const Icon(Icons.star,
                                      size: 11, color: Colors.amber),
                                  const SizedBox(width: 3),
                                  Text('${repo.stars}',
                                      style: TextStyle(
                                        fontSize: 10,
                                        color: colors.textSecondary,
                                      )),
                                  const SizedBox(width: AppSpacing.sm),
                                  Icon(Icons.fork_left,
                                      size: 11, color: colors.textSecondary),
                                  const SizedBox(width: 3),
                                  Text('${repo.forks}',
                                      style: TextStyle(
                                        fontSize: 10,
                                        color: colors.textSecondary,
                                      )),
                                ],
                              ),
                            ],
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                tooltip: starred ? 'Unstar' : 'Star',
                                icon: Icon(
                                  starred ? Icons.star : Icons.star_border,
                                  color:
                                      starred ? Colors.amber : colors.textSecondary,
                                ),
                                onPressed: () => setState(() {
                                  if (starred) {
                                    _starred.remove(repo.fullName);
                                  } else {
                                    _starred.add(repo.fullName);
                                  }
                                }),
                              ),
                              IconButton(
                                tooltip: 'Share to Chat',
                                icon: Icon(Icons.share_outlined,
                                    color: colors.textSecondary),
                                onPressed: () => unawaited(_share(repo)),
                              ),
                            ],
                          ),
                          onTap: () => openRepoBrowser(context, repo),
                        ),
                      );
                    },
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
