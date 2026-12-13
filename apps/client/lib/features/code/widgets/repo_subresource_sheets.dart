// Interactive sheets for Repository Detail rows: Releases (with .apk
// asset downloads), Issues, Pull Requests, Actions, Agents/Bots.
// Commits + branch switching live in repo_browser_screen.dart.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/github_avatar.dart';
import '../../bots/bot_models.dart';
import '../../bots/bot_providers.dart';
import '../repo_detail_providers.dart';
import 'github_readme_card.dart' show encodeMarkdownDestSpaces;

void _openSheet(BuildContext context, Widget child) {
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.85,
        child: child,
      ),
    ),
  );
}

AppColors _colors(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;

class _SheetList<T> extends StatelessWidget {
  const _SheetList({
    required this.title,
    required this.value,
    required this.emptyText,
    required this.itemBuilder,
    this.onRetry,
  });

  final String title;
  final AsyncValue<List<T>> value;
  final String emptyText;
  final Widget Function(BuildContext context, T item, int index) itemBuilder;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final colors = _colors(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.sm,
          ),
          child: Text(
            title,
            style: TextStyle(
              color: colors.textPrimary,
              fontSize: 17,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        Expanded(
          child: value.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('Could not load: $e',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: colors.textSecondary)),
                  if (onRetry != null) ...[
                    const SizedBox(height: AppSpacing.md),
                    FilledButton.icon(
                      onPressed: onRetry,
                      icon: const Icon(Icons.refresh, size: 16),
                      label: const Text('Retry'),
                    ),
                  ],
                ],
              ),
            ),
            data: (items) => items.isEmpty
                ? Center(
                    child: Text(emptyText,
                        style: TextStyle(color: colors.textSecondary)),
                  )
                : ListView.separated(
                    itemCount: items.length,
                    separatorBuilder: (ctx, i) => const Divider(height: 1),
                    itemBuilder: (ctx, i) => itemBuilder(ctx, items[i], i),
                  ),
          ),
        ),
      ],
    );
  }
}

// ── Releases ─────────────────────────────────────────────────────────

Future<void> _downloadAsset(BuildContext context, ReleaseAsset asset) async {
  final uri = Uri.tryParse(asset.downloadUrl);
  var launched = false;
  if (uri != null && (uri.scheme == 'https' || uri.scheme == 'http')) {
    try {
      launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } on Object catch (_) {
      launched = false;
    }
  }
  if (!context.mounted) return;
  if (!launched) {
    await Clipboard.setData(ClipboardData(text: asset.downloadUrl));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
          content: Text('Download link copied — paste it in your browser')),
    );
  }
}

void showReleasesSheet(BuildContext context, String fullName) {
  _openSheet(
    context,
    Consumer(
      builder: (ctx, ref, _) {
        final colors = _colors(ctx);
        final releases = ref.watch(repoReleasesProvider(fullName));
        return _SheetList<RepoRelease>(
          title: 'Releases',
          value: releases,
          emptyText: 'No releases yet',
          onRetry: () => ref.invalidate(repoReleasesProvider(fullName)),
          itemBuilder: (itemCtx, release, index) => Padding(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        release.tag,
                        style: TextStyle(
                          color: colors.textPrimary,
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (index == 0 && !release.prerelease)
                      _badge('Latest', Colors.green),
                    if (release.prerelease) ...[
                      if (index == 0) const SizedBox(width: AppSpacing.xs),
                      _badge('Pre-release', Colors.amber.shade700),
                    ],
                  ],
                ),
                if (release.name.isNotEmpty && release.name != release.tag)
                  Text(release.name,
                      style: TextStyle(
                          color: colors.textPrimary, fontSize: 13)),
                Text('Released ${release.relativeDate}',
                    style: TextStyle(
                        color: colors.textSecondary, fontSize: 12)),
                if (release.body.isNotEmpty) ...[
                  const SizedBox(height: AppSpacing.sm),
                  MarkdownBody(
                    data: encodeMarkdownDestSpaces(release.body),
                    onTapLink: (text, href, title) {
                      final uri = href == null ? null : Uri.tryParse(href);
                      if (uri != null &&
                          (uri.scheme == 'http' || uri.scheme == 'https')) {
                        unawaited(launchUrl(uri,
                            mode: LaunchMode.externalApplication));
                      }
                    },
                    styleSheet: MarkdownStyleSheet(
                      p: TextStyle(color: colors.textSecondary, fontSize: 13),
                      code: TextStyle(
                          color: colors.textPrimary,
                          backgroundColor: colors.bgElevated),
                    ),
                  ),
                ],
                if (release.assets.isNotEmpty) ...[
                  const SizedBox(height: AppSpacing.md),
                  Text('Assets',
                      style: TextStyle(
                        color: colors.textPrimary,
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                      )),
                  const SizedBox(height: AppSpacing.xs),
                  for (final asset in release.assets)
                    Padding(
                      padding:
                          const EdgeInsets.only(bottom: AppSpacing.xs),
                      child: Row(
                        children: [
                          if (asset.isApk)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 6, vertical: 3),
                              decoration: BoxDecoration(
                                color: Colors.amber.shade700,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: const Text('APK',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                  )),
                            )
                          else
                            Icon(Icons.insert_drive_file_outlined,
                                size: 18, color: colors.textSecondary),
                          const SizedBox(width: AppSpacing.sm),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(asset.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                        color: colors.textPrimary,
                                        fontSize: 13)),
                                Text(
                                  '${formatBytes(asset.size)} · ${asset.downloadCount} downloads',
                                  style: TextStyle(
                                      color: colors.textSecondary,
                                      fontSize: 11),
                                ),
                              ],
                            ),
                          ),
                          FilledButton.tonalIcon(
                            onPressed: asset.downloadUrl.isEmpty
                                ? null
                                : () => unawaited(
                                    _downloadAsset(itemCtx, asset)),
                            icon: const Icon(Icons.download, size: 16),
                            label: const Text('Download'),
                          ),
                        ],
                      ),
                    ),
                ],
              ],
            ),
          ),
        );
      },
    ),
  );
}

Widget _badge(String label, Color color) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Text(label,
          style: TextStyle(
              color: color, fontSize: 11, fontWeight: FontWeight.w600)),
    );

// ── Issues ───────────────────────────────────────────────────────────

void showIssuesSheet(BuildContext context, String fullName) {
  _openSheet(context, _IssuesSheetContent(fullName: fullName));
}

class _IssuesSheetContent extends ConsumerStatefulWidget {
  const _IssuesSheetContent({required this.fullName});
  final String fullName;

  @override
  ConsumerState<_IssuesSheetContent> createState() =>
      _IssuesSheetContentState();
}

class _IssuesSheetContentState extends ConsumerState<_IssuesSheetContent> {
  String _state = 'open';

  @override
  Widget build(BuildContext context) {
    final colors = _colors(context);
    final issues =
        ref.watch(repoIssuesProvider('${widget.fullName}|$_state'));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.sm,
          ),
          child: Row(
            children: [
              Expanded(
                child: Text('Issues',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: colors.textPrimary,
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                    )),
              ),
              for (final s in const ['open', 'closed']) ...[
                ChoiceChip(
                  label: Text(s == 'open' ? 'Open' : 'Closed'),
                  selected: _state == s,
                  onSelected: (_) => setState(() => _state = s),
                ),
                const SizedBox(width: AppSpacing.xs),
              ],
            ],
          ),
        ),
        Expanded(
          child: issues.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('Could not load issues: $e',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: colors.textSecondary)),
                  const SizedBox(height: AppSpacing.md),
                  FilledButton.icon(
                    onPressed: () => ref.invalidate(
                        repoIssuesProvider('${widget.fullName}|$_state')),
                    icon: const Icon(Icons.refresh, size: 16),
                    label: const Text('Retry'),
                  ),
                ],
              ),
            ),
            data: (items) => items.isEmpty
                ? Center(
                    child: Text('No $_state issues',
                        style: TextStyle(color: colors.textSecondary)),
                  )
                : ListView.separated(
                    itemCount: items.length,
                    separatorBuilder: (ctx, i) => const Divider(height: 1),
                    itemBuilder: (ctx, i) {
                      final issue = items[i];
                      final isOpen = issue.state == 'open';
                      return ListTile(
                        leading: Icon(
                          isOpen
                              ? Icons.circle_outlined
                              : Icons.check_circle_outline,
                          color: isOpen ? Colors.green : colors.textSecondary,
                        ),
                        title: Text(issue.title,
                            maxLines: 2, overflow: TextOverflow.ellipsis),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '#${issue.number} · @${issue.authorLogin} · ${relativeTime(issue.createdAt)} · ${issue.comments} comments',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            if (issue.labels.isNotEmpty)
                              Wrap(
                                spacing: 4,
                                children: [
                                  for (final label in issue.labels)
                                    Chip(
                                      label: Text(label.name,
                                          style: const TextStyle(fontSize: 10)),
                                      visualDensity: VisualDensity.compact,
                                    ),
                                ],
                              ),
                          ],
                        ),
                        onTap: () =>
                            _showIssueDetail(context, widget.fullName, issue),
                      );
                    },
                  ),
          ),
        ),
      ],
    );
  }

  void _showIssueDetail(
      BuildContext context, String fullName, RepoIssue issue) {
    _openSheet(
      context,
      Consumer(
        builder: (ctx, ref, _) {
          final colors = _colors(ctx);
          final comments =
              ref.watch(repoIssueCommentsProvider('$fullName|${issue.number}'));
          return ListView(
            padding: const EdgeInsets.all(AppSpacing.md),
            children: [
              Text('#${issue.number} ${issue.title}',
                  style: TextStyle(
                    color: colors.textPrimary,
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  )),
              const SizedBox(height: AppSpacing.xs),
              Text(
                '@${issue.authorLogin} · ${relativeTime(issue.createdAt)} · ${issue.comments} comments',
                style: TextStyle(color: colors.textSecondary, fontSize: 12),
              ),
              const SizedBox(height: AppSpacing.md),
              MarkdownBody(
                data: encodeMarkdownDestSpaces(
                    issue.body.isEmpty ? 'No description provided.' : issue.body),
                onTapLink: (text, href, title) {
                  final uri = href == null ? null : Uri.tryParse(href);
                  if (uri != null &&
                      (uri.scheme == 'http' || uri.scheme == 'https')) {
                    unawaited(launchUrl(uri,
                        mode: LaunchMode.externalApplication));
                  }
                },
                styleSheet: MarkdownStyleSheet(
                  p: TextStyle(color: colors.textPrimary, fontSize: 14),
                ),
              ),
              const SizedBox(height: AppSpacing.lg),
              Text('Comments',
                  style: TextStyle(
                    color: colors.textPrimary,
                    fontWeight: FontWeight.w700,
                  )),
              const SizedBox(height: AppSpacing.sm),
              comments.when(
                loading: () => const Center(
                    child: CircularProgressIndicator(strokeWidth: 2)),
                error: (e, _) => Text('Could not load comments: $e',
                    style: TextStyle(color: colors.textSecondary)),
                data: (items) => items.isEmpty
                    ? Text('No comments yet',
                        style: TextStyle(color: colors.textSecondary))
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (final c in items)
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: GithubAvatar(
                                username: c.login,
                                url: c.avatarUrl,
                                radius: 14,
                              ),
                              title: Text('@${c.login}'),
                              subtitle: Text(c.body),
                            ),
                        ],
                      ),
              ),
            ],
          );
        },
      ),
    );
  }
}

// ── Pull requests ────────────────────────────────────────────────────

void showPullRequestsSheet(BuildContext context, String fullName) {
  _openSheet(context, _PullsSheetContent(fullName: fullName));
}

class _PullsSheetContent extends ConsumerStatefulWidget {
  const _PullsSheetContent({required this.fullName});
  final String fullName;

  @override
  ConsumerState<_PullsSheetContent> createState() =>
      _PullsSheetContentState();
}

class _PullsSheetContentState extends ConsumerState<_PullsSheetContent> {
  String _state = 'open';

  @override
  Widget build(BuildContext context) {
    final colors = _colors(context);
    final pulls =
        ref.watch(repoPullRequestsProvider('${widget.fullName}|$_state'));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.sm,
          ),
          child: Row(
            children: [
              Expanded(
                child: Text('Pull Requests',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: colors.textPrimary,
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                    )),
              ),
              for (final s in const ['open', 'closed']) ...[
                ChoiceChip(
                  label: Text(s == 'open' ? 'Open' : 'Closed'),
                  selected: _state == s,
                  onSelected: (_) => setState(() => _state = s),
                ),
                const SizedBox(width: AppSpacing.xs),
              ],
            ],
          ),
        ),
        Expanded(
          child: pulls.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('Could not load pull requests: $e',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: colors.textSecondary)),
                  const SizedBox(height: AppSpacing.md),
                  FilledButton.icon(
                    onPressed: () => ref.invalidate(repoPullRequestsProvider(
                        '${widget.fullName}|$_state')),
                    icon: const Icon(Icons.refresh, size: 16),
                    label: const Text('Retry'),
                  ),
                ],
              ),
            ),
            data: (items) => items.isEmpty
                ? Center(
                    child: Text('No $_state pull requests',
                        style: TextStyle(color: colors.textSecondary)),
                  )
                : ListView.separated(
                    itemCount: items.length,
                    separatorBuilder: (ctx, i) => const Divider(height: 1),
                    itemBuilder: (ctx, i) {
                      final pr = items[i];
                      final statusColor = pr.mergedAt != null
                          ? Colors.purple
                          : pr.draft
                              ? colors.textSecondary
                              : Colors.green;
                      return ListTile(
                        leading: Icon(Icons.call_split,
                            color: statusColor),
                        title: Text(pr.title,
                            maxLines: 2, overflow: TextOverflow.ellipsis),
                        subtitle: Text(
                          '#${pr.number} · ${pr.headRef} → ${pr.baseRef} · @${pr.authorLogin}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: _badge(pr.statusLabel, statusColor),
                        onTap: () =>
                            _showPullDetail(context, widget.fullName, pr),
                      );
                    },
                  ),
          ),
        ),
      ],
    );
  }

  void _showPullDetail(
      BuildContext context, String fullName, RepoPull pr) {
    _openSheet(
      context,
      Consumer(
        builder: (ctx, ref, _) {
          final colors = _colors(ctx);
          final comments =
              ref.watch(repoIssueCommentsProvider('$fullName|${pr.number}'));
          return ListView(
            padding: const EdgeInsets.all(AppSpacing.md),
            children: [
              Text('#${pr.number} ${pr.title}',
                  style: TextStyle(
                    color: colors.textPrimary,
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  )),
              const SizedBox(height: AppSpacing.xs),
              Row(
                children: [
                  _badge(
                    pr.statusLabel,
                    pr.mergedAt != null
                        ? Colors.purple
                        : pr.draft
                            ? colors.textSecondary
                            : Colors.green,
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Flexible(
                    child: Text(
                      '${pr.headRef} → ${pr.baseRef} · @${pr.authorLogin} · ${relativeTime(pr.createdAt)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style:
                          TextStyle(color: colors.textSecondary, fontSize: 12),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.md),
              MarkdownBody(
                data: encodeMarkdownDestSpaces(
                    pr.body.isEmpty ? 'No description provided.' : pr.body),
                onTapLink: (text, href, title) {
                  final uri = href == null ? null : Uri.tryParse(href);
                  if (uri != null &&
                      (uri.scheme == 'http' || uri.scheme == 'https')) {
                    unawaited(launchUrl(uri,
                        mode: LaunchMode.externalApplication));
                  }
                },
                styleSheet: MarkdownStyleSheet(
                  p: TextStyle(color: colors.textPrimary, fontSize: 14),
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              if (pr.htmlUrl.isNotEmpty)
                OutlinedButton.icon(
                  onPressed: () => unawaited(launchUrl(
                    Uri.parse(pr.htmlUrl),
                    mode: LaunchMode.externalApplication,
                  )),
                  icon: const Icon(Icons.open_in_new, size: 16),
                  label: const Text('Open on GitHub'),
                ),
              const SizedBox(height: AppSpacing.lg),
              Text('Comments',
                  style: TextStyle(
                    color: colors.textPrimary,
                    fontWeight: FontWeight.w700,
                  )),
              const SizedBox(height: AppSpacing.sm),
              comments.when(
                loading: () => const Center(
                    child: CircularProgressIndicator(strokeWidth: 2)),
                error: (e, _) => Text('Could not load comments: $e',
                    style: TextStyle(color: colors.textSecondary)),
                data: (items) => items.isEmpty
                    ? Text('No comments yet',
                        style: TextStyle(color: colors.textSecondary))
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (final c in items)
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: GithubAvatar(
                                username: c.login,
                                url: c.avatarUrl,
                                radius: 14,
                              ),
                              title: Text('@${c.login}'),
                              subtitle: Text(c.body),
                            ),
                        ],
                      ),
              ),
            ],
          );
        },
      ),
    );
  }
}

// ── Actions ──────────────────────────────────────────────────────────

void showActionsSheet(BuildContext context, String fullName) {
  _openSheet(
    context,
    Consumer(
      builder: (ctx, ref, _) {
        final colors = _colors(ctx);
        final runs = ref.watch(repoWorkflowRunsProvider(fullName));
        return _SheetList<WorkflowRun>(
          title: 'Actions',
          value: runs,
          emptyText: 'No workflow runs yet',
          onRetry: () => ref.invalidate(repoWorkflowRunsProvider(fullName)),
          itemBuilder: (itemCtx, run, runIndex) => ListTile(
            leading: Icon(
              run.succeeded
                  ? Icons.check_circle
                  : run.failed
                      ? Icons.cancel
                      : Icons.autorenew,
              color: run.succeeded
                  ? Colors.green
                  : run.failed
                      ? colors.dangerRed
                      : Colors.amber.shade700,
            ),
            title: Text(run.name.isNotEmpty ? run.name : 'Workflow run',
                maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(
              [
                if (run.displayTitle.isNotEmpty) run.displayTitle,
                if (run.headBranch.isNotEmpty) run.headBranch,
                relativeTime(run.createdAt),
              ].where((s) => s.isNotEmpty).join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: run.headBranch.isEmpty
                ? null
                : _badge(run.headBranch, colors.accentBlue),
            onTap: run.htmlUrl.isEmpty
                ? null
                : () => unawaited(launchUrl(
                      Uri.parse(run.htmlUrl),
                      mode: LaunchMode.externalApplication,
                    )),
          ),
        );
      },
    ),
  );
}

// ── Agents / Bots ────────────────────────────────────────────────────

void showRepoBotsSheet(BuildContext context, String fullName, int repoId) {
  _openSheet(
    context,
    _RepoBotsSheetContent(fullName: fullName, repoId: repoId),
  );
}

class _RepoBotsSheetContent extends ConsumerStatefulWidget {
  const _RepoBotsSheetContent({required this.fullName, required this.repoId});

  final String fullName;
  final int repoId;

  @override
  ConsumerState<_RepoBotsSheetContent> createState() =>
      _RepoBotsSheetContentState();
}

class _RepoBotsSheetContentState extends ConsumerState<_RepoBotsSheetContent> {
  bool _busy = false;

  Future<void> _toggle(bool linked, BotRepoLink? link) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final notifier = ref.read(linkedBotReposProvider.notifier);
      if (linked && link != null) {
        await notifier.unlink(link.id.isNotEmpty
            ? link.id
            : link.repoId.toString());
      } else {
        await notifier.link(LinkableRepo(
          repoId: widget.repoId,
          repoFullName: widget.fullName,
        ));
      }
    } on Object catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not update bot link: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = _colors(context);
    final linkedAsync = ref.watch(linkedBotReposProvider);
    final threads =
        ref.watch(botThreadsProvider).valueOrNull ?? const <BotThreadInfo>[];
    final repoThreads = threads
        .where((t) => t.repoFullName.toLowerCase() ==
            widget.fullName.toLowerCase())
        .toList();
    final links = linkedAsync.valueOrNull ?? const <BotRepoLink>[];
    BotRepoLink? link;
    for (final candidate in links) {
      if (candidate.repoFullName.toLowerCase() ==
          widget.fullName.toLowerCase()) {
        link = candidate;
        break;
      }
    }
    final isLinked = link != null;

    return ListView(
      padding: const EdgeInsets.all(AppSpacing.md),
      children: [
        Text('Repository Bots',
            style: TextStyle(
              color: colors.textPrimary,
              fontSize: 17,
              fontWeight: FontWeight.w700,
            )),
        const SizedBox(height: AppSpacing.sm),
        Text(
          isLinked
              ? '${widget.fullName} is linked to GitChat Bots — Actions, Dependabot, Copilot and Renovate activity flows into Messages → Bots.'
              : '${widget.fullName} is not linked yet. Link it to receive GitHub Actions, Dependabot, Copilot and Renovate activity in Messages → Bots.',
          style: TextStyle(color: colors.textSecondary, fontSize: 13),
        ),
        const SizedBox(height: AppSpacing.md),
        FilledButton.icon(
          onPressed: (_busy || (widget.repoId <= 0 && !isLinked))
              ? null
              : () => _toggle(isLinked, link),
          icon: Icon(isLinked ? Icons.link_off : Icons.link, size: 16),
          label: Text(_busy
              ? 'Updating…'
              : isLinked
                  ? 'Unlink from GitChat Bots'
                  : 'Link to GitChat Bots'),
        ),
        if (widget.repoId <= 0 && !isLinked) ...[
          const SizedBox(height: AppSpacing.xs),
          Text('Repository ID unavailable — reopen this repo to link it.',
              style: TextStyle(color: colors.textSecondary, fontSize: 11)),
        ],
        const SizedBox(height: AppSpacing.lg),
        Text('Bot threads for this repo',
            style: TextStyle(
              color: colors.textPrimary,
              fontWeight: FontWeight.w700,
            )),
        const SizedBox(height: AppSpacing.sm),
        if (repoThreads.isEmpty)
          Text('No bot threads yet for this repository.',
              style: TextStyle(color: colors.textSecondary))
        else
          for (final thread in repoThreads)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: GithubAvatar(
                username: thread.botLogin,
                url: thread.avatarUrl,
                radius: 16,
              ),
              title: Text(thread.botDisplayName),
              subtitle: Text(thread.latestTitle ?? thread.botLogin),
              trailing: thread.unreadCount > 0
                  ? _badge('${thread.unreadCount}', colors.dangerRed)
                  : null,
              onTap: () {
                Navigator.of(context).pop();
                context.push('/messages/bots/${thread.id}');
              },
            ),
      ],
    );
  }
}
