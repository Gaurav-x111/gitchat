// Rich message cards for server-bridged GitHub Bot activity, by kind.
// Colors come exclusively from AppColors tokens (light + dark contrast).
// Markdown goes through the shared sanitizeReadmeMarkdown helper (the same
// one README cards use) so badges/links render as markup, never raw code.
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/github_avatar.dart';
import '../../code/widgets/github_readme_card.dart';
import '../bot_models.dart';

IconData botFallbackIcon(String botLogin) => switch (botLogin) {
      'dependabot[bot]' => Icons.shield_outlined,
      'copilot-swe-agent[bot]' => Icons.auto_awesome_outlined,
      'github-actions[bot]' => Icons.play_circle_outline,
      'renovate[bot]' => Icons.refresh_outlined,
      _ => Icons.smart_toy_outlined,
    };

String botDisplayNameFor(String botLogin) => switch (botLogin) {
      'dependabot[bot]' => 'Dependabot',
      'copilot-swe-agent[bot]' => 'GitHub Copilot',
      'github-actions[bot]' => 'GitHub Actions',
      'renovate[bot]' => 'Renovate',
      _ => botLogin,
    };

class BotAvatar extends StatelessWidget {
  const BotAvatar({
    super.key,
    required this.botLogin,
    this.avatarUrl,
    this.radius = 20,
    required this.colors,
  });

  final String botLogin;
  final String? avatarUrl;
  final double radius;
  final AppColors colors;

  @override
  Widget build(BuildContext context) {
    if (avatarUrl != null && avatarUrl!.isNotEmpty) {
      return GithubAvatar(
        username: botLogin,
        url: avatarUrl,
        radius: radius,
        backgroundColor: colors.bgElevated,
      );
    }
    return CircleAvatar(
      radius: radius,
      backgroundColor: colors.bgElevated,
      child: Icon(
        botFallbackIcon(botLogin),
        size: radius * 1.1,
        color: colors.accentBlue,
      ),
    );
  }
}

class BotVerifiedBadge extends StatelessWidget {
  const BotVerifiedBadge({super.key, required this.colors, this.compact = false});

  final AppColors colors;
  final bool compact;

  @override
  Widget build(BuildContext context) => Semantics(
        label: 'Verified bot',
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.verified, size: compact ? 12 : 14, color: colors.accentBlue),
            if (!compact) ...[
              const SizedBox(width: 4),
              Text(
                'Verified Bot',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: colors.accentBlue,
                ),
              ),
            ],
          ],
        ),
      );
}

bool isSafeGitHubUrl(String? value) {
  if (value == null || value.isEmpty) return false;
  final uri = Uri.tryParse(value);
  return uri != null && uri.scheme == 'https' && uri.host == 'github.com';
}

Future<void> launchGitHubUrl(String? value) async {
  if (!isSafeGitHubUrl(value)) return;
  await launchUrl(Uri.parse(value!), mode: LaunchMode.externalApplication);
}

Color _pillColor(AppColors c, String label) {
  switch (label.toUpperCase()) {
    case 'OPEN':
    case 'APPROVED':
    case 'PASSED':
      return c.successGreen;
    case 'MERGED':
      return c.accentPurple;
    case 'CLOSED':
    case 'FAILED':
    case 'CHANGES_REQUESTED':
    case 'CRITICAL':
      return c.dangerRed;
    case 'HIGH':
      return c.accentPurple;
    case 'MODERATE':
      return c.accentBlue;
    case 'DRAFT':
    case 'LOW':
    default:
      return c.textSecondary;
  }
}

class BotPill extends StatelessWidget {
  const BotPill({super.key, required this.label, required this.colors});

  final String label;
  final AppColors colors;

  @override
  Widget build(BuildContext context) {
    final color = _pillColor(colors, label);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Text(
        label.toUpperCase(),
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          color: color,
          letterSpacing: 0.4,
        ),
      ),
    );
  }
}

class BotMessageCard extends StatelessWidget {
  const BotMessageCard({
    super.key,
    required this.message,
    required this.colors,
    this.onAction,
    this.onOpenUrl,
    this.busyActionIds = const <String>{},
  });

  final BotMessageInfo message;
  final AppColors colors;
  final ValueChanged<BotActionInfo>? onAction;
  final ValueChanged<String>? onOpenUrl;

  /// Action ids currently in flight: their chips show a spinner and are
  /// disabled to prevent double-submission.
  final Set<String> busyActionIds;

  void _open() {
    final url = message.url;
    if (url == null) return;
    if (onOpenUrl != null) {
      onOpenUrl!(url);
    } else {
      launchGitHubUrl(url);
    }
  }

  @override
  Widget build(BuildContext context) {
    final meta = message.meta;
    final metaLine = _metaLine(meta);
    final severity = (meta['severity'] as String?)?.toUpperCase();
    final hasUrl = isSafeGitHubUrl(message.url);

    return Semantics(
      button: hasUrl,
      label: hasUrl ? 'Open on GitHub: ${message.title ?? message.kind}' : null,
      child: InkWell(
        onTap: hasUrl ? _open : null,
        borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
        child: Container(
          decoration: BoxDecoration(
            color: colors.bgSurface,
            borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
            border: Border.all(color: colors.borderSubtle),
          ),
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  BotAvatar(botLogin: message.botLogin, radius: 16, colors: colors),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Text(
                      message.title ??
                          switch (message.kind) {
                            'pr_opened' => 'Pull request opened',
                            'pr_updated' => 'Pull request updated',
                            'check_failed' => 'Checks failed',
                            'check_passed' => 'Checks passed',
                            'alert' => 'Dependabot alert',
                            'review' => 'Review',
                            'comment' => 'Comment',
                            _ => 'Status update',
                          },
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: colors.textPrimary,
                      ),
                    ),
                  ),
                  if (message.state != null && message.state!.isNotEmpty) ...[
                    const SizedBox(width: AppSpacing.sm),
                    BotPill(label: message.state!, colors: colors),
                  ],
                ],
              ),
              const SizedBox(height: AppSpacing.xs),
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: 2,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (message.number != null)
                    Text(
                      '${message.repoFullName} #${message.number}',
                      style: TextStyle(fontSize: 12, color: colors.textSecondary),
                    )
                  else if (message.repoFullName.isNotEmpty)
                    Text(
                      message.repoFullName,
                      style: TextStyle(fontSize: 12, color: colors.textSecondary),
                    ),
                  if (severity != null && severity.isNotEmpty)
                    BotPill(label: severity, colors: colors),
                  if (metaLine != null)
                    Text(
                      metaLine,
                      style: TextStyle(fontSize: 12, color: colors.textSecondary),
                    ),
                ],
              ),
              if (message.kind == 'check_failed' ||
                  message.kind == 'check_passed') ...[
                const SizedBox(height: AppSpacing.xs),
                _checkMetaRow(meta),
              ],
              if (message.bodyMd != null && message.bodyMd!.trim().isNotEmpty) ...[
                const SizedBox(height: AppSpacing.sm),
                MarkdownBody(
                  data: sanitizeReadmeMarkdown(message.bodyMd!),
                  selectable: false,
                  onTapLink: (text, href, title) {
                    if (href != null && isSafeGitHubUrl(href)) {
                      if (onOpenUrl != null) {
                        onOpenUrl!(href);
                      } else {
                        launchGitHubUrl(href);
                      }
                    }
                  },
                  styleSheet: MarkdownStyleSheet(
                    p: TextStyle(fontSize: 13, color: colors.textPrimary, height: 1.35),
                    a: TextStyle(color: colors.accentBlue),
                    strong: TextStyle(
                        fontWeight: FontWeight.w600, color: colors.textPrimary),
                    code: TextStyle(
                      fontSize: 12,
                      color: colors.textPrimary,
                      backgroundColor: colors.bgElevated,
                    ),
                  ),
                ),
              ],
              if (message.actions.isNotEmpty && onAction != null) ...[
                const SizedBox(height: AppSpacing.sm),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final action in message.actions) ...[
                        Semantics(
                          button: true,
                          label: action.label,
                          child: InkWell(
                            onTap: busyActionIds.contains(action.id)
                                ? null
                                : () => onAction!(action),
                            borderRadius: BorderRadius.circular(999),
                            child: Container(
                              constraints: const BoxConstraints(minHeight: 48),
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 14, vertical: 12),
                              decoration: BoxDecoration(
                                color: colors.bgElevated,
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(color: colors.borderSubtle),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (busyActionIds.contains(action.id)) ...[
                                    const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                          strokeWidth: 2),
                                    ),
                                    const SizedBox(width: 6),
                                  ],
                                  if (action.destructive &&
                                      !busyActionIds.contains(action.id))
                                    Icon(Icons.warning_amber,
                                        size: 14, color: colors.dangerRed),
                                  if (action.destructive)
                                    const SizedBox(width: 4),
                                  Text(
                                    action.label,
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: colors.textPrimary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                      ],
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _checkMetaRow(Map<String, dynamic> meta) {
    final jobs = meta['failing_jobs'];
    final branch = meta['head_branch'] as String?;
    final runId = meta['run_id'];
    final parts = <String>[
      if (branch != null && branch.isNotEmpty) 'Branch: $branch',
      if (runId != null) 'Run #$runId',
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (jobs is List && jobs.isNotEmpty)
          Text(
            'Failing: ${jobs.join(', ')}',
            style: TextStyle(fontSize: 12, color: colors.dangerRed),
          ),
        if (parts.isNotEmpty)
          Text(
            parts.join(' · '),
            style: TextStyle(fontSize: 12, color: colors.textSecondary),
          ),
      ],
    );
  }

  String? _metaLine(Map<String, dynamic> meta) {
    final parts = <String>[];
    final additions = meta['additions'];
    final deletions = meta['deletions'];
    if (additions is num) parts.add('+$additions');
    if (deletions is num) parts.add('-$deletions');
    final package = meta['package'] as String?;
    if (package != null && package.isNotEmpty) {
      final ecosystem = meta['ecosystem'] as String?;
      parts.add(ecosystem != null && ecosystem.isNotEmpty
          ? '$package ($ecosystem)'
          : package);
    }
    final user = meta['user'] as String?;
    if (user != null && user.isNotEmpty) parts.add('@$user');
    return parts.isEmpty ? null : parts.join('  ');
  }
}
