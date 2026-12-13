// Settings -> GitHub Bots: linked repositories (link/unlink via the Worker
// /bots/repos endpoints), per-bot and per-repo mute toggles, and the
// notification digest preference. Preferences are local (SharedPreferences)
// and cleared on sign-out; repo links live server-side in user_repo_links.
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/api/dio_client.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_theme.dart';
import '../bot_models.dart';
import '../bot_repository.dart';
import '../bot_providers.dart';
import 'bot_message_card.dart';

const List<(String, String)> kModeratedBots = <(String, String)>[
  ('dependabot[bot]', 'Dependabot'),
  ('copilot-swe-agent[bot]', 'GitHub Copilot'),
  ('github-actions[bot]', 'GitHub Actions'),
  ('renovate[bot]', 'Renovate'),
];

const Map<String, String> kDigestLabels = <String, String>{
  'realtime': 'Real-time',
  'hourly': 'Hourly digest',
  'daily': 'Daily summary',
  'off': 'Off',
};

class GitHubBotsSettings extends ConsumerStatefulWidget {
  const GitHubBotsSettings({super.key, required this.colors});

  final AppColors colors;

  @override
  ConsumerState<GitHubBotsSettings> createState() => _GitHubBotsSettingsState();
}

class _GitHubBotsSettingsState extends ConsumerState<GitHubBotsSettings>
    with WidgetsBindingObserver {
  AppColors get colors => widget.colors;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Returning from the external GitHub App authorization browser:
    // refetch linked/linkable repos so a just-authorized installation
    // appears without reopening Settings.
    if (state == AppLifecycleState.resumed) {
      ref.read(linkedBotReposProvider.notifier).refresh();
    }
  }

  Widget _row({
    required Widget leading,
    required String title,
    String? subtitle,
    Widget? trailing,
  }) =>
      Container(
        constraints: const BoxConstraints(minHeight: 56),
        padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md, vertical: AppSpacing.xs),
        child: Row(
          children: [
            leading,
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                      color: colors.textPrimary,
                    ),
                  ),
                  if (subtitle != null)
                    Text(
                      subtitle,
                      style:
                          TextStyle(fontSize: 12, color: colors.textSecondary),
                    ),
                ],
              ),
            ),
            if (trailing != null) trailing,
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final linksAsync = ref.watch(linkedBotReposProvider);
    final links = linksAsync.valueOrNull ?? const <BotRepoLink>[];
    final prefs = ref.watch(botPreferencesProvider);
    final notifier = ref.read(botPreferencesProvider.notifier);
    final linksNotifier = ref.read(linkedBotReposProvider.notifier);

    Future<void> showLinkDialog() async {
      final repo = ref.read(botRepositoryProvider);
      if (repo == null) return;
      final picked = await showDialog<LinkableRepo>(
        context: context,
        builder: (_) => _LinkRepoDialog(colors: colors, repository: repo),
      );
      if (picked == null || !context.mounted) return;
      try {
        await linksNotifier.link(picked);
        if (!context.mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Linked ${picked.repoFullName}')),
        );
      } on Object catch (e) {
        if (!context.mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(describeApiError(e))),
        );
      }
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _row(
          leading: Icon(Icons.link_outlined, color: colors.accentBlue),
          title: 'Linked repositories',
          subtitle: links.isEmpty
              ? 'No repositories linked yet'
              : '${links.length} linked',
          trailing: Semantics(
            button: true,
            label: 'Link a repository',
            child: IconButton(
              tooltip: 'Link a repository',
              icon: const Icon(Icons.add_link_outlined),
              onPressed: linksAsync.isLoading ? null : () => unawaited(showLinkDialog()),
            ),
          ),
        ),
        _row(
          leading: Icon(Icons.verified_user_outlined,
              color: colors.accentBlue),
          title: 'GitHub App authorization',
          subtitle: 'Authorize the GitHub App for richer bot access',
          trailing: Semantics(
            button: true,
            label: 'Authorize GitHub App',
            child: IconButton(
              tooltip: 'Authorize GitHub App',
              icon: const Icon(Icons.open_in_new_outlined),
              onPressed: () async {
                final repository = ref.read(botRepositoryProvider);
                if (repository == null || !context.mounted) return;
                try {
                  final url = await repository.fetchGitHubAppAuthUrl();
                  if (url == null || !context.mounted) return;
                  await launchUrl(Uri.parse(url),
                      mode: LaunchMode.externalApplication);
                } on Object catch (e) {
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(describeApiError(e))),
                  );
                }
              },
            ),
          ),
        ),
        for (final link in links)
          _row(
            leading: BotAvatar(
                botLogin: 'github-actions[bot]', radius: 16, colors: colors),
            title: link.repoFullName,
            subtitle: prefs.isRepoMuted(link.repoId)
                ? 'Muted'
                : 'Bot activity will appear in Bots',
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Semantics(
                  label: 'Mute ${link.repoFullName}',
                  toggled: prefs.isRepoMuted(link.repoId),
                  child: Switch(
                    value: !prefs.isRepoMuted(link.repoId),
                    onChanged: (_) =>
                        unawaited(notifier.toggleRepoMute(link.repoId)),
                  ),
                ),
                Semantics(
                  button: true,
                  label: 'Unlink ${link.repoFullName}',
                  child: IconButton(
                    tooltip: 'Unlink ${link.repoFullName}',
                    icon: Icon(Icons.link_off_outlined, color: colors.dangerRed),
                    onPressed: () async {
                      try {
                        await linksNotifier.unlink(
                            link.id.isNotEmpty ? link.id : '${link.repoId}');
                      } on Object catch (e) {
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text(describeApiError(e))),
                        );
                      }
                    },
                  ),
                ),
              ],
            ),
          ),
        Divider(height: 1, color: colors.borderSubtle),
        Padding(
          padding: const EdgeInsets.fromLTRB(
              AppSpacing.md, AppSpacing.md, AppSpacing.md, AppSpacing.xs),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              'Mute by bot',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: colors.textSecondary,
              ),
            ),
          ),
        ),
        for (final (login, name) in kModeratedBots)
          _row(
            leading: BotAvatar(botLogin: login, radius: 16, colors: colors),
            title: name,
            subtitle: login,
            trailing: Semantics(
              label: 'Mute $name',
              toggled: prefs.isBotMuted(login),
              child: Switch(
                value: !prefs.isBotMuted(login),
                onChanged: (_) => unawaited(notifier.toggleBotMute(login)),
              ),
            ),
          ),
        Divider(height: 1, color: colors.borderSubtle),
        _row(
          leading: Icon(Icons.schedule_outlined, color: colors.accentBlue),
          title: 'Notification digest',
          subtitle: 'How bot activity notifications are batched',
          trailing: Container(
            constraints: const BoxConstraints(minHeight: 48),
            alignment: Alignment.center,
            child: DropdownButton<String>(
              value: prefs.digest,
              dropdownColor: colors.bgElevated,
              style: TextStyle(color: colors.textPrimary, fontSize: 13),
              items: [
                for (final entry in kDigestLabels.entries)
                  DropdownMenuItem(value: entry.key, child: Text(entry.value)),
              ],
              onChanged: (value) {
                if (value != null) unawaited(notifier.setDigest(value));
              },
            ),
          ),
        ),
      ],
    );
  }
}

class _LinkRepoDialog extends ConsumerStatefulWidget {
  const _LinkRepoDialog({required this.colors, required this.repository});

  final AppColors colors;
  final BotRepository repository;

  @override
  ConsumerState<_LinkRepoDialog> createState() => _LinkRepoDialogState();
}

class _LinkRepoDialogState extends ConsumerState<_LinkRepoDialog> {
  late Future<List<LinkableRepo>> _repos;
  LinkableRepo? _selected;

  @override
  void initState() {
    super.initState();
    _repos = widget.repository.fetchLinkableRepos();
  }

  void _refresh() {
    setState(() {
      _selected = null;
      _repos = widget.repository.fetchLinkableRepos();
    });
  }

  Widget _sectionHeader(String title) {
    final colors = widget.colors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          AppSpacing.sm, AppSpacing.md, AppSpacing.sm, AppSpacing.xs),
      child: Text(
        title,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: colors.textSecondary,
        ),
      ),
    );
  }

  Widget _badge(String label, Color bg, Color fg) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: TextStyle(
            fontSize: 10, fontWeight: FontWeight.w600, color: fg),
      ),
    );
  }

  Widget _repoRow(LinkableRepo repo) {
    final colors = widget.colors;
    final selected = _selected?.repoId == repo.repoId;
    return Semantics(
      button: true,
      selected: selected,
      label: 'Select ${repo.repoFullName}',
      child: InkWell(
        onTap: () => setState(() => _selected = repo),
        child: Container(
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.sm, vertical: AppSpacing.sm),
          color: selected ? colors.bgElevated : null,
          child: Row(
            children: [
              Icon(
                selected
                    ? Icons.radio_button_checked
                    : Icons.radio_button_unchecked,
                size: 18,
                color: colors.accentBlue,
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  repo.repoFullName,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: colors.textPrimary),
                ),
              ),
              if (repo.linked) ...[
                _badge('Linked', const Color(0xFF238636), Colors.white),
                IconButton(
                  tooltip: 'Unlink ${repo.repoFullName}',
                  icon: Icon(Icons.link_off_outlined,
                      size: 18, color: colors.dangerRed),
                  onPressed: () async {
                    await ref
                        .read(linkedBotReposProvider.notifier)
                        .unlink('${repo.repoId}');
                    if (!mounted) return;
                    _refresh();
                  },
                ),
              ] else if (!repo.appInstalled) ...[
                _badge('App not installed', const Color(0xFFD29922),
                    Colors.black87),
              ],
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = widget.colors;
    return AlertDialog(
      backgroundColor: colors.bgSurface,
      title: Row(
        children: [
          Expanded(
            child: Text('Link a repository',
                style: TextStyle(color: colors.textPrimary)),
          ),
          IconButton(
            tooltip: 'Refresh repositories',
            icon: const Icon(Icons.refresh),
            onPressed: _refresh,
          ),
        ],
      ),
      content: SizedBox(
        width: 420,
        child: FutureBuilder<List<LinkableRepo>>(
          future: _repos,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const SizedBox(
                height: 120,
                child: Center(child: CircularProgressIndicator()),
              );
            }
            if (snapshot.hasError) {
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Could not load repositories: ${describeApiError(snapshot.error!)}',
                    style: TextStyle(color: colors.dangerRed),
                  ),
                  const SizedBox(height: AppSpacing.md),
                  FilledButton.icon(
                    onPressed: _refresh,
                    icon: const Icon(Icons.refresh, size: 16),
                    label: const Text('Retry'),
                  ),
                ],
              );
            }
            final repos = snapshot.data ?? const <LinkableRepo>[];
            if (repos.isEmpty) {
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'No repositories available to link. '
                    'Make sure the GitHub App is installed on a repository.',
                    style: TextStyle(color: colors.textSecondary),
                  ),
                  const SizedBox(height: AppSpacing.md),
                  FilledButton.icon(
                    onPressed: _refresh,
                    icon: const Icon(Icons.refresh, size: 16),
                    label: const Text('Retry'),
                  ),
                ],
              );
            }
            final groups = groupLinkableRepos(repos, widget.repository.username);
            return ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 360),
              child: ListView(
                shrinkWrap: true,
                children: [
                  if (groups.yours.isNotEmpty) ...[
                    _sectionHeader(
                        'Your Repositories (@${widget.repository.username})'),
                    for (final repo in groups.yours) _repoRow(repo),
                  ],
                  if (groups.orgs.isNotEmpty) ...[
                    _sectionHeader('Organizations & Collaborations'),
                    for (final repo in groups.orgs) _repoRow(repo),
                  ],
                ],
              ),
            );
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _selected == null
              ? null
              : () => Navigator.of(context).pop(_selected),
          style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
          child: const Text('Link'),
        ),
      ],
    );
  }
}
