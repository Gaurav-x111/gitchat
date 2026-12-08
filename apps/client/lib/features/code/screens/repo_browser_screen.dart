// apps/client/lib/features/code/screens/repo_browser_screen.dart
import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/github_avatar.dart';
import '../../di/providers.dart';
import '../../profile/widgets/user_profile_sheet.dart';
import '../widgets/github_readme_card.dart';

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
  String _path = '';
  String? _file;
  String _fileContent = '';

  Future<List<_RepoEntry>> _loadContents() async {
    final token = ref.read(githubPatProvider);
    try {
      final response = await Dio().get<dynamic>(
        'https://api.github.com/repos/${widget.owner}/${widget.name}/contents/$_path',
        queryParameters: {'ref': widget.branch},
        options: Options(headers: {
          'User-Agent': 'GitChat',
          'Accept': 'application/vnd.github+json',
          if (token != null) 'Authorization': 'Bearer $token',
        }),
      );
      final data = response.data;
      if (data is! List) return const <_RepoEntry>[];
      return data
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
    } on Object {
      return const <_RepoEntry>[];
    }
  }

  Future<void> _openFile(_RepoEntry entry) async {
    setState(() {
      _file = entry.path;
      _fileContent = '';
    });
    try {
      final token = ref.read(githubPatProvider);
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
    await Clipboard.setData(
      ClipboardData(text: '```\n$_fileContent\n```\n${_file ?? ''}'),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Snippet copied — paste it into a chat')),
    );
    context.go('/messages');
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
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _RepoOverview(
              owner: widget.owner,
              name: widget.name,
              onBrowseFiles: () => setState(() {
                _path = '';
                _file = null;
              }),
            ),
            Padding(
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
                ? Padding(
                    padding: const EdgeInsets.all(AppSpacing.md),
                    child: SelectableText(
                      _fileContent.isEmpty ? 'Loading…' : _fileContent,
                      style: codeTextStyle(context),
                    ),
                  )
                : FutureBuilder<List<_RepoEntry>>(
                    future: _loadContents(),
                    builder: (context, snapshot) {
                      if (snapshot.connectionState ==
                          ConnectionState.waiting) {
                        return const Center(child: CircularProgressIndicator());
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

class _RepoOverview extends ConsumerWidget {
  const _RepoOverview({
    required this.owner,
    required this.name,
    required this.onBrowseFiles,
  });

  final String owner;
  final String name;
  final VoidCallback onBrowseFiles;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    final repo = ref.watch(githubRepoDetailProvider('$owner/$name')).valueOrNull;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: colors.bgSurface,
        border: Border(bottom: BorderSide(color: colors.borderSubtle)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              GestureDetector(
                onTap: () => showUserProfile(context, ref, owner),
                child: GithubAvatar(
                  username: owner,
                  radius: 22,
                  backgroundColor: colors.bgElevated,
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '$owner/$name',
                      style: TextStyle(
                        color: colors.accentBlue,
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (repo?.description != null)
                      Text(
                        repo!.description,
                        maxLines: 2,
                        style: TextStyle(
                          color: colors.textSecondary,
                          fontSize: 11,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: AppSpacing.md,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.star, size: 12, color: Colors.amber),
                  const SizedBox(width: 4),
                  Text(
                    '${repo?.stars ?? 0} stars',
                    style: TextStyle(fontSize: 11, color: colors.textSecondary),
                  ),
                ],
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.fork_left,
                      size: 12, color: colors.textSecondary),
                  const SizedBox(width: 4),
                  Text(
                    '${repo?.forks ?? 0} forks',
                    style: TextStyle(fontSize: 11, color: colors.textSecondary),
                  ),
                ],
              ),
              if (repo?.language != null)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.sm,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: colors.bgElevated,
                    borderRadius: BorderRadius.circular(AppSpacing.xs),
                  ),
                  child: Text(
                    repo!.language!,
                    style: TextStyle(fontSize: 10, color: colors.textSecondary),
                  ),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: AppSpacing.sm,
            children: [
              OutlinedButton.icon(
                onPressed: onBrowseFiles,
                icon: const Icon(Icons.folder_open, size: 14),
                label: const Text('Browse Files'),
              ),
              OutlinedButton.icon(
                onPressed: () async {
                  await Clipboard.setData(
                    ClipboardData(text: 'https://github.com/$owner/$name'),
                  );
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Repo link copied — paste into a chat'),
                    ),
                  );
                },
                icon: const Icon(Icons.send, size: 14),
                label: const Text('Send Snippet to Chat'),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          GitHubReadmeCard(owner: owner, repo: name),
        ],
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
