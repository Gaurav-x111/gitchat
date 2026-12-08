// apps/client/lib/features/code/widgets/github_readme_card.dart
import 'dart:async';

import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_theme.dart';
import '../../di/providers.dart';

class GitHubReadmeCard extends ConsumerWidget {
  const GitHubReadmeCard({
    super.key,
    required this.owner,
    required this.repo,
    this.collapsible = true,
  });

  final String owner;
  final String repo;
  final bool collapsible;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    final readme = ref.watch(githubRepoReadmeProvider('$owner/$repo'));
    final data = readme.valueOrNull;

    if (data == null || data.trim().isEmpty) return const SizedBox.shrink();

    final body = Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: colors.bgSurface,
        borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
        border: Border.all(color: colors.borderSubtle),
      ),
      child: MarkdownBody(
        data: data,
        styleSheet: MarkdownStyleSheet(
          p: TextStyle(color: Color(0xFFE6EDF3), fontSize: 14, height: 1.5),
          tableBody: TextStyle(color: Color(0xFFE6EDF3), fontSize: 14, height: 1.5),
          tableHead: TextStyle(
            color: Color(0xFFFFFFFF),
            fontWeight: FontWeight.w600,
            fontSize: 14,
          ),
          tableBorder: TableBorder.all(
            color: const Color(0xFF30363D),
            width: 1,
          ),
          tableCellsDecoration: const BoxDecoration(color: Color(0xFF161B22)),
          a: TextStyle(color: colors.accentBlue, decoration: TextDecoration.underline),
          code: TextStyle(
            color: Color(0xFF79C0FF),
            backgroundColor: Color(0xFF161B22),
            fontFamily: 'JetBrains Mono',
            fontSize: 12,
          ),
          codeblockDecoration: BoxDecoration(
            color: colors.bgCanvas,
            borderRadius: BorderRadius.circular(AppSpacing.sm),
            border: Border.all(color: colors.borderSubtle),
          ),
          blockquoteDecoration: BoxDecoration(
            color: colors.bgElevated,
            border: Border(left: BorderSide(color: colors.borderSubtle, width: 3)),
          ),
          listBullet: TextStyle(color: Color(0xFFE6EDF3), fontSize: 13),
        ),
        onTapLink: (text, href, title) {
          if (href == null) return;
          unawaited(launchUrl(Uri.parse(href), mode: LaunchMode.externalApplication));
        },
      ),
    );

    if (!collapsible) return body;

    return ExpansionTile(
      title: Row(
        children: [
          Icon(Icons.description_outlined, size: 18, color: colors.accentBlue),
          const SizedBox(width: AppSpacing.sm),
          Text(
            'README.md',
            style: TextStyle(
              color: colors.textPrimary,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
      initiallyExpanded: true,
      tilePadding: EdgeInsets.zero,
      children: [body],
    );
  }
}
