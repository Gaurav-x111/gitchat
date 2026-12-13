// "Send Code Snippet to..." recipient picker: search across recent
// chats/groups and followed developers, then send a structured snippet
// message into the chosen conversation.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/github_avatar.dart';
import '../../di/providers.dart';

class SnippetRecipient {
  const SnippetRecipient({
    this.username,
    this.groupId,
    this.groupName,
    this.subtitle = '',
    this.isGroup = false,
  });

  final String? username;
  final String? groupId;
  final String? groupName;
  final String subtitle;
  final bool isGroup;

  String get label =>
      isGroup ? (groupName ?? 'Group') : '@${username ?? ''}';
}

/// Structured snippet message body sent into the conversation.
String buildSnippetMessage({
  required String repoFullName,
  required String filePath,
  required String branch,
  required String code,
}) {
  final language = filePath.contains('.')
      ? filePath.split('.').last.toLowerCase()
      : '';
  final trimmed = code.length > 4000 ? '${code.substring(0, 4000)}…' : code;
  return 'Snippet · $repoFullName\n'
      '`$filePath` @ $branch\n\n'
      '```$language\n$trimmed\n```';
}

Future<SnippetRecipient?> showSendSnippetSheet(BuildContext context) {
  return showModalBottomSheet<SnippetRecipient>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => const SendSnippetSheet(),
  );
}

class SendSnippetSheet extends ConsumerStatefulWidget {
  const SendSnippetSheet({super.key});

  @override
  ConsumerState<SendSnippetSheet> createState() => _SendSnippetSheetState();
}

class _SendSnippetSheetState extends ConsumerState<SendSnippetSheet> {
  final TextEditingController _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  bool _matches(String value, String query) =>
      query.isEmpty || value.toLowerCase().contains(query.toLowerCase());

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    final query = _search.text;
    final recent = (ref.watch(conversationsProvider).valueOrNull ??
            const <ConversationSummary>[])
        .where((c) => _matches(c.username, query))
        .toList();
    final groups = (ref.watch(groupsProvider).valueOrNull ??
            const <GroupSummary>[])
        .where((g) => _matches(g.name.isEmpty ? g.id : g.name, query))
        .toList();
    final following = (ref.watch(githubFollowingProvider).valueOrNull ??
            const <FollowingUser>[])
        .where((u) => _matches(u.username, query))
        .toList();
    final recentUsernames = recent.map((c) => c.username).toSet();

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          AppSpacing.lg,
          AppSpacing.sm,
          AppSpacing.lg,
          AppSpacing.lg + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Send Code Snippet to...',
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: _search,
              autofocus: true,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                hintText: 'Search people and groups',
                prefixIcon: Icon(Icons.search),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  if (recent.isNotEmpty || groups.isNotEmpty) ...[
                    _SectionLabel('Recent Chats & Groups', colors),
                    for (final chat in recent)
                      _RecipientTile(
                        label: '@${chat.username}',
                        subtitle: chat.lastMessage,
                        avatar: GithubAvatar(
                            username: chat.username, radius: 18),
                        onTap: () => Navigator.of(context).pop(
                          SnippetRecipient(
                            username: chat.username,
                            subtitle: chat.lastMessage,
                          ),
                        ),
                      ),
                    for (final group in groups)
                      _RecipientTile(
                        label: group.name.isEmpty ? group.id : group.name,
                        subtitle: group.lastMessage.isEmpty
                            ? 'Group'
                            : group.lastMessage,
                        avatar: CircleAvatar(
                          radius: 18,
                          backgroundColor: colors.bgElevated,
                          child: Icon(Icons.group_outlined,
                              size: 18, color: colors.accentBlue),
                        ),
                        onTap: () => Navigator.of(context).pop(
                          SnippetRecipient(
                            groupId: group.id,
                            groupName: group.name,
                            subtitle: group.lastMessage,
                            isGroup: true,
                          ),
                        ),
                      ),
                  ],
                  if (following.isNotEmpty) ...[
                    _SectionLabel('Followed Developers', colors),
                    for (final user in following)
                      _RecipientTile(
                        label: '@${user.username}',
                        subtitle: recentUsernames.contains(user.username)
                            ? user.displayName ?? ''
                            : (user.displayName?.isNotEmpty ?? false)
                                ? user.displayName!
                                : 'GitHub contact',
                        avatar: GithubAvatar(
                            username: user.username, radius: 18),
                        onTap: () => Navigator.of(context).pop(
                          SnippetRecipient(username: user.username),
                        ),
                      ),
                  ],
                  if (recent.isEmpty &&
                      groups.isEmpty &&
                      following.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                          vertical: AppSpacing.xl),
                      child: Text(
                        'No contacts found. Try a different search.',
                        style: TextStyle(color: colors.textSecondary),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text, this.colors);
  final String text;
  final AppColors colors;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(
            top: AppSpacing.md, bottom: AppSpacing.sm),
        child: Text(
          text,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: colors.textSecondary,
          ),
        ),
      );
}

class _RecipientTile extends StatelessWidget {
  const _RecipientTile({
    required this.label,
    required this.subtitle,
    required this.avatar,
    required this.onTap,
  });

  final String label;
  final String subtitle;
  final Widget avatar;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: 'Send snippet to $label',
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppSpacing.inputRadius),
          child: Padding(
            padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.sm, vertical: AppSpacing.sm),
            child: Row(
              children: [
                avatar,
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(label,
                          style: const TextStyle(fontWeight: FontWeight.w600)),
                      if (subtitle.isNotEmpty)
                        Text(subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall),
                    ],
                  ),
                ),
                const Icon(Icons.send, size: 18),
              ],
            ),
          ),
        ),
      );
}
