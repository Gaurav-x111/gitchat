// apps/client/lib/features/code/screens/repo_browser_screen.dart
import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/dio_client.dart' show describeApiError;
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/chat_links.dart';
import '../../../core/widgets/github_avatar.dart';
import '../../../core/widgets/guarded_nav_button.dart';
import '../../di/message_providers.dart';
import '../../explore/widgets/star_button.dart';
import '../repo_detail_providers.dart';
import '../../di/providers.dart';
import '../widgets/send_snippet_sheet.dart';
import '../../profile/widgets/user_profile_sheet.dart';
import '../widgets/github_readme_card.dart';
import '../widgets/repo_subresource_sheets.dart';

void openRepoBrowser(BuildContext context, GithubRepo repo) {
  final parts = repo.fullName.split('/');
  final owner = parts.first;
  final name = parts.length > 1 ? parts.sublist(1).join('/') : repo.name;
  context.push(
    '/repo/${Uri.encodeComponent(owner)}/${Uri.encodeComponent(name)}'
    '?branch=${Uri.encodeComponent(repo.defaultBranch)}',
  );
}

class RepoBrowserScreen extends ConsumerStatefulWidget {
  const RepoBrowserScreen({
    super.key,
    required this.owner,
    required this.name,
    this.branch = 'main',
  });

  final String owner;
  final String name;
  final String branch;

  @override
  ConsumerState<RepoBrowserScreen> createState() => _RepoBrowserScreenState();
}

class _RepoBrowserScreenState extends ConsumerState<RepoBrowserScreen> {
  final _scrollController = ScrollController();
  final _codeSectionKey = GlobalKey();
  late String _branch = widget.branch;
  String _path = '';
  String? _file;
  String _fileContent = '';
  String _fileUrl = '';

  List<_RepoEntry> _entriesFromDynamic(dynamic data) {
    // Worker shape: {items: [...]} (single file maps to an object, not list).
    final List<dynamic> list;
    if (data is List) {
      list = data;
    } else if (data is Map && data['items'] is List) {
      list = data['items'] as List<dynamic>;
    } else {
      return const <_RepoEntry>[];
    }
    return list
        .whereType<Map>()
        .map((e) => _RepoEntry.fromJson(Map<String, dynamic>.from(e)))
        .where((entry) => entry.name.isNotEmpty)
        .toList()
      ..sort((a, b) {
        if (a.isDirectory == b.isDirectory) {
          return a.name.toLowerCase().compareTo(b.name.toLowerCase());
        }
        return a.isDirectory ? -1 : 1;
      });
  }

  /// Worker proxy first (stored-token quota, public fallback server-side),
  /// then direct api.github.com with the hydrated OAuth/PAT token. Throws
  /// when both fail so the UI shows an error + retry instead of a silent
  /// empty tree.
  Future<List<_RepoEntry>> _loadContents() async {
    Object? workerError;
    try {
      final response =
          await ref.read(dioClientProvider).get<dynamic>(
                '/github/repos/${Uri.encodeComponent(widget.owner)}/'
                '${Uri.encodeComponent(widget.name)}/contents',
                queryParameters: {
                  if (_path.isNotEmpty) 'path': _path,
                  'ref': _branch,
                },
              );
      final entries = _entriesFromDynamic(response.data);
      if (entries.isNotEmpty) return entries;
      if (response.data is Map && response.data['items'] is List) {
        return entries; // genuinely empty directory/file payload
      }
    } on Object catch (e) {
      workerError = e;
    }
    final token = ref.read(githubAccessTokenProvider);
    try {
      final response = await Dio().get<dynamic>(
        'https://api.github.com/repos/${widget.owner}/${widget.name}/contents/$_path',
        queryParameters: {'ref': _branch},
        options: Options(headers: {
          'User-Agent': 'GitChat',
          'Accept': 'application/vnd.github+json',
          if (token != null) 'Authorization': 'Bearer $token',
        }),
      );
      return _entriesFromDynamic(response.data);
    } on Object catch (e) {
      throw StateError(
          'Could not load files for ${widget.owner}/${widget.name}: '
          '${workerError != null ? describeApiError(workerError) : describeApiError(e)}');
    }
  }

  Future<void> _openFile(_RepoEntry entry) async {
    setState(() {
      _file = entry.path;
      _fileUrl = entry.downloadUrl;
      _fileContent = '';
    });
    if (_isMediaFile(entry.path)) return;
    try {
      final token = ref.read(githubAccessTokenProvider);
      final response = await Dio().get<String>(
        entry.downloadUrl,
        options: Options(
          responseType: ResponseType.plain,
          headers: {if (token != null) 'Authorization': 'Bearer $token'},
        ),
      );
      if (!mounted) return;
      setState(() => _fileContent = response.data ?? '');
    } on Object catch (error) {
      if (!mounted) return;
      setState(() => _fileContent = 'Could not load file: $error');
    }
  }

  void _openEntry(_RepoEntry entry) {
    if (entry.isDirectory) {
      setState(() {
        _path = entry.path;
        _file = null;
      });
    } else {
      unawaited(_openFile(entry));
    }
  }

  void _goToSegment(int index) {
    final segments = _path.split('/').where((s) => s.isNotEmpty).toList();
    setState(() {
      _path = index >= segments.length ? segments.join('/') : segments.take(index).join('/');
      _file = null;
    });
  }

  Future<void> _sendSnippet() async {
    final file = _file ?? '';
    final isMedia = _isMediaFile(file);
    final code = isMedia
        ? _fileUrl
        : (_fileContent.isEmpty ? file : _fileContent);
    final recipient = await showSendSnippetSheet(context);
    if (recipient == null || !mounted) return;
    final message = buildSnippetMessage(
      repoFullName: '${widget.owner}/${widget.name}',
      filePath: file.isEmpty ? '${widget.owner}/${widget.name}' : file,
      branch: _branch,
      code: code,
    );
    try {
      final repo = await ref.read(chatRepositoryProvider.future);
      await repo.send(
        recipientUsername: recipient.username ?? '',
        groupId: recipient.groupId,
        content: message,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Snippet sent to ${recipient.label}')),
      );
      context.go(recipient.isGroup
          ? '/messages/group/${Uri.encodeComponent(recipient.groupId ?? '')}'
          : '/messages/dm/${Uri.encodeComponent(recipient.username ?? '')}');
    } on Object catch (_) {
      if (!mounted) return;
      await Clipboard.setData(ClipboardData(text: message));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content:
                Text('Could not send — snippet copied, paste it into a chat')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    final segments = _path.split('/').where((s) => s.isNotEmpty).toList();

    return Scaffold(
      backgroundColor: colors.bgCanvas,
      appBar: AppBar(
        title: Text(
          '${widget.name}: ${_file ?? (_path.isEmpty ? '/' : _path)}',
        ),
        backgroundColor: colors.bgSurface,
        foregroundColor: colors.textPrimary,
      ),
      body: SingleChildScrollView(
        controller: _scrollController,
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _RepoOverview(
              owner: widget.owner,
              name: widget.name,
              branch: _branch,
              onBranchChanged: (next) => setState(() {
                _branch = next;
                _path = '';
                _file = null;
              }),
              onBrowseFiles: () => setState(() {
                _path = '';
                _file = null;
              }),
              onCodeTap: () {
                setState(() {
                  _path = '';
                  _file = null;
                });
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  final ctx = _codeSectionKey.currentContext;
                  if (ctx != null) {
                    Scrollable.ensureVisible(
                      ctx,
                      duration: const Duration(milliseconds: 300),
                    );
                  }
                });
              },
            ),
            Padding(
              key: _codeSectionKey,
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.md,
                vertical: AppSpacing.sm,
              ),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    TextButton(
                      onPressed: () => setState(() {
                        _path = '';
                        _file = null;
                      }),
                      child: Text(widget.owner),
                    ),
                    const Text('/'),
                    TextButton(
                      onPressed: () => _goToSegment(0),
                      child: Text(widget.name),
                    ),
                    for (var i = 0; i < segments.length; i++) ...[
                      const Text('/'),
                      TextButton(
                        onPressed: () => _goToSegment(i + 1),
                        child: Text(segments[i]),
                      ),
                    ],
                    if (_file != null) ...[
                      const Text('/'),
                      Text(_file!.split('/').last),
                    ],
                  ],
                ),
              ),
            ),
            Divider(height: 1, color: colors.borderSubtle),
            _file != null
                ? (_isMediaFile(_file!)
                    ? Padding(
                        padding: const EdgeInsets.all(AppSpacing.md),
                        child: _RepoMediaPreview(url: _fileUrl, path: _file!),
                      )
                    : Padding(
                        padding: const EdgeInsets.all(AppSpacing.md),
                        child: SelectableText(
                          _fileContent.isEmpty ? 'Loading…' : _fileContent,
                          style: codeTextStyle(context),
                        ),
                      ))
                : FutureBuilder<List<_RepoEntry>>(
                    future: _loadContents(),
                    builder: (context, snapshot) {
                      if (snapshot.connectionState ==
                          ConnectionState.waiting) {
                        return const Center(child: CircularProgressIndicator());
                      }
                      if (snapshot.hasError) {
                        return Center(
                          child: Padding(
                            padding: const EdgeInsets.all(AppSpacing.md),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.cloud_off_outlined,
                                    size: 40, color: colors.textSecondary),
                                const SizedBox(height: AppSpacing.sm),
                                Text(
                                  '${snapshot.error}',
                                  textAlign: TextAlign.center,
                                  style:
                                      TextStyle(color: colors.textSecondary),
                                ),
                                const SizedBox(height: AppSpacing.sm),
                                FilledButton.icon(
                                  onPressed: () => setState(() {}),
                                  icon: const Icon(Icons.refresh, size: 16),
                                  label: const Text('Retry'),
                                ),
                              ],
                            ),
                          ),
                        );
                      }
                      final entries = snapshot.data ?? const <_RepoEntry>[];
                      if (entries.isEmpty) {
                        return Center(
                          child: Text(
                            'No files found',
                            style: TextStyle(color: colors.textSecondary),
                          ),
                        );
                      }
                      return ListView.builder(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        itemCount: entries.length,
                        itemBuilder: (context, index) {
                          final entry = entries[index];
                          return ListTile(
                            leading: Icon(
                              entry.isDirectory
                                  ? Icons.folder
                                  : Icons.description,
                              color: entry.isDirectory
                                  ? colors.accentBlue
                                  : colors.textSecondary,
                            ),
                            title: Text(entry.name),
                            onTap: () => _openEntry(entry),
                          );
                        },
                      );
                    },
                  ),
            // README.md goes at the BOTTOM, below the file list (GitHub layout).
            if (_file == null) ...[
              const SizedBox(height: AppSpacing.md),
              GitHubReadmeCard(owner: widget.owner, repo: widget.name, branch: _branch),
            ],
          ],
        ),
      ),
      floatingActionButton: _file != null
          ? FloatingActionButton.extended(
              onPressed: _sendSnippet,
              icon: const Icon(Icons.send),
              label: const Text('Send Snippet to Chat'),
            )
          : null,
    );
  }
}

String _relativeDate(DateTime? at) {
  if (at == null) return '';
  final diff = DateTime.now().difference(at);
  if (diff.inMinutes < 1) return 'just now';
  if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
  if (diff.inHours < 24) return '${diff.inHours}h ago';
  if (diff.inDays < 30) return '${diff.inDays}d ago';
  if (diff.inDays < 365) return '${(diff.inDays / 30).floor()}mo ago';
  return '${at.year}-${at.month.toString().padLeft(2, '0')}-${at.day.toString().padLeft(2, '0')}';
}

class _NavRow extends StatelessWidget {
  const _NavRow({
    required this.icon,
    required this.badgeColor,
    required this.label,
    this.subtitle,
    this.trailing,
    this.onTap,
  });

  final IconData icon;
  final Color badgeColor;
  final String label;
  final String? subtitle;
  final String? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    // material_ui's InkWell has no `behavior` param; an opaque inner
    // GestureDetector gives full-row hit area (padding included).
    return InkWell(
      onTap: onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.sm,
        ),
        child: Row(
          children: [
            Container(
              width: 28,
              height: 28,
              decoration: BoxDecoration(color: badgeColor, shape: BoxShape.circle),
              child: Icon(icon, size: 15, color: Colors.white),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(label,
                      style: TextStyle(
                        color: colors.textPrimary,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      )),
                  if (subtitle != null && subtitle!.isNotEmpty)
                    Text(subtitle!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: colors.textSecondary, fontSize: 12)),
                ],
              ),
            ),
            if (trailing != null && trailing!.isNotEmpty)
              Text(trailing!,
                  style: TextStyle(color: colors.textSecondary, fontSize: 13)),
            Icon(Icons.chevron_right, size: 18, color: colors.textSecondary),
            ],
          ),
        ),
      ),
    );
  }
}

class _ForkButton extends ConsumerStatefulWidget {
  const _ForkButton({required this.fullName});
  final String fullName;

  @override
  ConsumerState<_ForkButton> createState() => _ForkButtonState();
}

class _ForkButtonState extends ConsumerState<_ForkButton> {
  bool _busy = false;

  Future<void> _fork() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final forkFullName = await forkRepo(ref, widget.fullName);
      if (!mounted) return;
      if (forkFullName != null && forkFullName.contains('/')) {
        final parts = forkFullName.split('/');
        context.push(
          '/repo/${Uri.encodeComponent(parts.first)}/${Uri.encodeComponent(parts.sublist(1).join('/'))}',
        );
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Fork requested — check your GitHub forks')),
        );
      }
    } on Object catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not fork: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
        onPressed: _busy ? null : _fork,
        icon: const Icon(Icons.fork_left, size: 16),
        label: const Text('Fork'),
      );
}

class _WatchButton extends ConsumerStatefulWidget {
  const _WatchButton({required this.fullName});
  final String fullName;

  @override
  ConsumerState<_WatchButton> createState() => _WatchButtonState();
}

class _WatchButtonState extends ConsumerState<_WatchButton> {
  bool _toggling = false;

  Future<void> _toggle(bool currentlyWatching) async {
    if (_toggling) return;
    setState(() => _toggling = true);
    try {
      await toggleRepoWatch(ref, widget.fullName,
          currentlyWatching: currentlyWatching);
    } on Object catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not update watch: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _toggling = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final watching =
        ref.watch(repoWatchingProvider(widget.fullName)).valueOrNull ?? false;
    return IconButton(
      tooltip: watching ? 'Unwatch repository' : 'Watch repository',
      onPressed: _toggling ? null : () => _toggle(watching),
      icon: Icon(
        watching ? Icons.notifications_active : Icons.notifications_outlined,
      ),
    );
  }
}

class _RepoOverview extends ConsumerWidget {
  const _RepoOverview({
    required this.owner,
    required this.name,
    required this.branch,
    required this.onBranchChanged,
    required this.onBrowseFiles,
    this.onCodeTap,
  });

  final String owner;
  final String name;
  final String branch;
  final ValueChanged<String> onBranchChanged;
  final VoidCallback onBrowseFiles;
  final VoidCallback? onCodeTap;

  String get _fullName => '$owner/$name';
  String get _repoUrl => 'https://github.com/$_fullName';

  Future<void> _showBranches(BuildContext context, WidgetRef ref) async {
    final branches = await ref.read(repoBranchesProvider(_fullName).future);
    if (!context.mounted) return;
    if (branches.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not load branches')),
      );
      return;
    }
    await showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) => ListView(
        shrinkWrap: true,
        children: [
          ListTile(
            leading: const Icon(Icons.account_tree_outlined),
            title: const Text('Switch branch'),
            subtitle: Text('Current branch: $branch'),
          ),
          for (final b in branches)
            ListTile(
              leading: Icon(
                b == branch ? Icons.check_circle : Icons.account_tree_outlined,
              ),
              title: Text(b),
              onTap: () {
                Navigator.of(sheetContext).pop();
                onBranchChanged(b);
              },
            ),
        ],
      ),
    );
  }

  Future<void> _showCommits(BuildContext context, WidgetRef ref) async {
    final commits = await ref.read(repoCommitsProvider('$_fullName@$branch').future);
    if (!context.mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => SizedBox(
        height: MediaQuery.sizeOf(sheetContext).height * 0.7,
        child: commits.isEmpty
            ? const Center(child: Text('No commits found'))
            : ListView.separated(
                itemCount: commits.length,
                separatorBuilder: (c, i) => const Divider(height: 1),
                itemBuilder: (c, i) {
                  final commit = commits[i];
                  return ListTile(
                    leading: GithubAvatar(
                      username: commit.authorLogin.isNotEmpty
                          ? commit.authorLogin
                          : owner,
                      radius: 16,
                    ),
                    title: Text(commit.firstLine, maxLines: 2),
                    subtitle: Text(
                      '${commit.authorName} · ${commit.shortSha} · ${_relativeDate(commit.date)}',
                    ),
                    onTap: () async {
                      await Clipboard.setData(ClipboardData(text: commit.sha));
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                              'Commit ${commit.sha} copied — ${commit.firstLine}'),
                        ),
                      );
                    },
                  );
                },
              ),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    final repo =
        ref.watch(githubRepoDetailProvider(_fullName)).valueOrNull;
    final prCount =
        ref.watch(repoPullRequestCountProvider(_fullName)).valueOrNull;
    final latestRelease =
        ref.watch(repoLatestReleaseProvider(_fullName)).valueOrNull;
    final commits =
        ref.watch(repoCommitsProvider('$_fullName@$branch')).valueOrNull;
    final latestCommit = commits != null && commits.isNotEmpty ? commits.first : null;
    final linkUrl = (repo?.homepage.isNotEmpty ?? false)
        ? repo!.homepage
        : (repo?.htmlUrl ?? _repoUrl);

    Widget sectionBox(List<Widget> rows) => Container(
          decoration: BoxDecoration(
            color: colors.bgSurface,
            borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
            border: Border.all(color: colors.borderSubtle),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < rows.length; i++) ...[
                if (i > 0) Divider(height: 1, color: colors.borderSubtle),
                rows[i],
              ],
            ],
          ),
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(AppSpacing.md),
          decoration: BoxDecoration(
            color: colors.bgSurface,
            border: Border(bottom: BorderSide(color: colors.borderSubtle)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  GestureDetector(
                    onTap: () => showUserProfile(context, ref, owner),
                    child: GithubAvatar(
                      username: owner,
                      url: repo?.ownerAvatarUrl,
                      radius: 22,
                      backgroundColor: colors.bgElevated,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('@$owner',
                            style: TextStyle(
                              color: colors.textSecondary,
                              fontSize: 12,
                            )),
                        Text(name,
                            style: TextStyle(
                              color: colors.textPrimary,
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                            )),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Open on GitHub',
                    onPressed: () => unawaited(openChatUrl(context, _repoUrl)),
                    icon: Icon(Icons.open_in_new, size: 18,
                        color: colors.textSecondary),
                  ),
                ],
              ),
              if (repo != null && repo.description.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.sm),
                Text(repo.description,
                    style: TextStyle(color: colors.textSecondary, fontSize: 13)),
              ],
              const SizedBox(height: AppSpacing.xs),
              InkWell(
                onTap: () => unawaited(openChatUrl(context, linkUrl)),
                child: Text(
                  linkUrl,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: colors.accentBlue, fontSize: 12),
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(
                '☆ ${repo?.stars ?? 0} stars · ${repo?.forks ?? 0} forks'
                '${repo != null && repo.watchersCount > 0 ? ' · ${repo.watchersCount} watchers' : ''}'
                '${repo?.language != null ? ' · ${repo!.language}' : ''}',
                style: TextStyle(fontSize: 12, color: colors.textSecondary),
              ),
              const SizedBox(height: AppSpacing.md),
              Row(
                children: [
                  Expanded(child: StarButton(fullName: _fullName)),
                  const SizedBox(width: AppSpacing.sm),
                  _ForkButton(fullName: _fullName),
                  _WatchButton(fullName: _fullName),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              Row(
                children: [
                  Expanded(
                    child: GuardedNavButton(
                      filled: false,
                      label: 'Message @$owner',
                      path: '/messages/dm/${Uri.encodeComponent(owner)}',
                      onNavigate: (path) => context.push(path),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  OutlinedButton.icon(
                    onPressed: () async {
                      final recipient = await showSendSnippetSheet(context);
                      if (recipient == null || !context.mounted) return;
                      final message = buildSnippetMessage(
                        repoFullName: _fullName,
                        filePath: _fullName,
                        branch: branch,
                        code: _repoUrl,
                      );
                      try {
                        final chatRepo =
                            await ref.read(chatRepositoryProvider.future);
                        await chatRepo.send(
                          recipientUsername: recipient.username ?? '',
                          groupId: recipient.groupId,
                          content: message,
                        );
                        if (!context.mounted) return;
                        context.go(recipient.isGroup
                            ? '/messages/group/${Uri.encodeComponent(recipient.groupId ?? '')}'
                            : '/messages/dm/${Uri.encodeComponent(recipient.username ?? '')}');
                      } on Object catch (_) {
                        if (!context.mounted) return;
                        await Clipboard.setData(ClipboardData(text: message));
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                                'Could not send — repo link copied, paste into a chat'),
                          ),
                        );
                      }
                    },
                    icon: const Icon(Icons.send, size: 14),
                    label: const Text('Send Snippet'),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        sectionBox([
          _NavRow(
            icon: Icons.bug_report_outlined,
            badgeColor: Colors.green,
            label: 'Issues',
            trailing: '${repo?.openIssuesCount ?? 0}',
            onTap: () => showIssuesSheet(context, _fullName),
          ),
          _NavRow(
            icon: Icons.call_split,
            badgeColor: Colors.blue,
            label: 'Pull Requests',
            trailing: prCount == null ? '' : '$prCount',
            onTap: () => showPullRequestsSheet(context, _fullName),
          ),
          _NavRow(
            icon: Icons.bolt,
            badgeColor: Colors.amber.shade700,
            label: 'Actions',
            onTap: () => showActionsSheet(context, _fullName),
          ),
          _NavRow(
            icon: Icons.smart_toy_outlined,
            badgeColor: Colors.pink,
            label: 'Agents / Bots',
            onTap: () => showRepoBotsSheet(context, _fullName, repo?.id ?? 0),
          ),
          _NavRow(
            icon: Icons.local_offer_outlined,
            badgeColor: Colors.grey,
            label: 'Releases',
            trailing: latestRelease?.tag ?? '',
            onTap: () => showReleasesSheet(context, _fullName),
          ),
        ]),
        if (latestRelease != null) ...[
          const SizedBox(height: AppSpacing.sm),
          InkWell(
            borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
            onTap: () => showReleasesSheet(context, _fullName),
            child: Container(
              padding: const EdgeInsets.all(AppSpacing.md),
              decoration: BoxDecoration(
                color: colors.bgElevated,
                borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
                border: Border.all(color: colors.borderSubtle),
              ),
              child: Row(
                children: [
                  Icon(Icons.local_offer_outlined,
                      color: colors.textSecondary, size: 18),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(latestRelease.tag,
                            style: TextStyle(
                              color: colors.textPrimary,
                              fontWeight: FontWeight.w700,
                            )),
                        if (latestRelease.title.isNotEmpty &&
                            latestRelease.title != latestRelease.tag)
                          Text(latestRelease.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  color: colors.textSecondary, fontSize: 12)),
                        Text('Released ${_relativeDate(latestRelease.publishedAt)}',
                            style: TextStyle(
                                color: colors.textSecondary, fontSize: 11)),
                      ],
                    ),
                  ),
                  Icon(Icons.chevron_right,
                      size: 18, color: colors.textSecondary),
                ],
              ),
            ),
          ),
        ],
        const SizedBox(height: AppSpacing.md),
        sectionBox([
          _NavRow(
            icon: Icons.account_tree_outlined,
            badgeColor: colors.accentBlue,
            label: 'Current branch: $branch',
            onTap: () => unawaited(_showBranches(context, ref)),
          ),
          _NavRow(
            icon: Icons.code,
            badgeColor: colors.textSecondary,
            label: 'Code',
            onTap: onCodeTap ?? onBrowseFiles,
          ),
          _NavRow(
            icon: Icons.history,
            badgeColor: colors.accentPurple,
            label: 'Commits',
            subtitle: latestCommit?.firstLine,
            onTap: () => unawaited(_showCommits(context, ref)),
          ),
        ]),
      ],
    );
  }
}

bool _isMediaFile(String path) {
  final lower = path.toLowerCase();
  return lower.endsWith('.gif') ||
      lower.endsWith('.png') ||
      lower.endsWith('.jpg') ||
      lower.endsWith('.jpeg') ||
      lower.endsWith('.webp') ||
      lower.endsWith('.svg') ||
      lower.endsWith('.mp4') ||
      lower.endsWith('.webm') ||
      lower.endsWith('.mov');
}

/// Centered media preview for image/video files opened in the repo browser.
class _RepoMediaPreview extends StatelessWidget {
  const _RepoMediaPreview({required this.url, required this.path});

  final String url;
  final String path;

  @override
  Widget build(BuildContext context) {
    final lower = path.toLowerCase();
    if (isVideoUrl(url) || lower.endsWith('.mp4') || lower.endsWith('.webm') || lower.endsWith('.mov')) {
      return ReadmeVideoPlayer(url: url);
    }
    if (lower.endsWith('.svg')) {
      return SvgPicture.network(
        url,
        fit: BoxFit.contain,
        placeholderBuilder: (_) => const Center(child: CircularProgressIndicator()),
      );
    }
    // gif/png/jpg/webp — Image.network animates GIF frames natively.
    return Center(
      child: Image.network(
        url,
        fit: BoxFit.contain,
        cacheWidth: 800,
        errorBuilder: (context, error, stack) => Text(
          'Could not load media',
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
      ),
    );
  }
}

class _RepoEntry {
  const _RepoEntry({
    required this.name,
    required this.path,
    required this.isDirectory,
    required this.downloadUrl,
  });

  final String name;
  final String path;
  final bool isDirectory;
  final String downloadUrl;

  factory _RepoEntry.fromJson(Map<String, dynamic> json) => _RepoEntry(
        name: '${json['name'] ?? ''}',
        path: '${json['path'] ?? ''}',
        isDirectory: json['type'] == 'dir',
        downloadUrl: '${json['download_url'] ?? ''}',
      );
}
