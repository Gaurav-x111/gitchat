// apps/client/lib/features/code/widgets/github_readme_card.dart
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_theme.dart';
import '../../di/providers.dart';

bool _isSafeUrl(String value) {
  final uri = Uri.tryParse(value.trim());
  return uri != null && (uri.scheme == 'http' || uri.scheme == 'https');
}

String? _htmlAttribute(String tag, String name) {
  final pattern = '\\b$name\\s*=\\s*[\\x22\\x27]([^\\x22\\x27]*)[\\x22\\x27]';
  return RegExp(pattern, caseSensitive: false).firstMatch(tag)?.group(1);
}

String _stripHtmlTags(String value) =>
    value.replaceAll(RegExp(r'</?[A-Za-z][^>]*>'), '');

String sanitizeReadmeMarkdown(String source) {
  var text = source.replaceAll('\r\n', '\n');
  text = text.replaceAll(RegExp(r'<!--.*?-->', dotAll: true), '');
  text = text.replaceAll(
    RegExp(r'<svg\b[^>]*>.*?</svg\s*>', caseSensitive: false, dotAll: true),
    '',
  );
  text = text.replaceAll(RegExp(r'<svg\b[^>]*/>', caseSensitive: false), '');
  text = text.replaceAll(
    RegExp(r'<br\s*/?>', caseSensitive: false),
    '\n',
  );
  text = text.replaceAllMapped(
    RegExp(r'<img\b[^>]*>', caseSensitive: false),
    (match) {
      final tag = match.group(0)!;
      final src = _htmlAttribute(tag, 'src');
      if (src == null || !_isSafeUrl(src)) return '';
      return '![${_htmlAttribute(tag, 'alt') ?? ''}]($src)';
    },
  );
  text = text.replaceAllMapped(
    RegExp(
      r'<a\b[^>]*?href\s*=\s*[\x22\x27]([^\x22\x27]*)[\x22\x27][^>]*>(.*?)</a\s*>',
      caseSensitive: false,
      dotAll: true,
    ),
    (match) {
      final href = match.group(1) ?? match.group(2) ?? match.group(3) ?? '';
      final label = _stripHtmlTags(match.group(2) ?? '').trim();
      if (!_isSafeUrl(href) || label.isEmpty) return label;
      return '[$label]($href)';
    },
  );
  text = _stripHtmlTags(text);
  return text.replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
}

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
    final raw = readme.valueOrNull;
    if (raw == null || raw.trim().isEmpty) return const SizedBox.shrink();
    final data = sanitizeReadmeMarkdown(raw);
    if (data.isEmpty) return const SizedBox.shrink();
    final imageMaxWidth = math.min(
      600.0,
      math.max(160.0, MediaQuery.sizeOf(context).width - 96),
    );

    final body = Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: colors.bgSurface,
        borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
        border: Border.all(color: colors.borderSubtle),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 560),
        child: SingleChildScrollView(
          physics: const ClampingScrollPhysics(),
          child: MarkdownBody(
            data: data,
            styleSheet: MarkdownStyleSheet(
              p: TextStyle(
                  color: colors.textPrimary, fontSize: 14, height: 1.5),
              tableBody: TextStyle(
                  color: colors.textPrimary, fontSize: 14, height: 1.5),
              tableHead: TextStyle(
                color: colors.textPrimary,
                fontWeight: FontWeight.w600,
                fontSize: 14,
              ),
              tableBorder:
                  TableBorder.all(color: colors.borderSubtle, width: 1),
              tableCellsDecoration: BoxDecoration(color: colors.bgElevated),
              a: TextStyle(
                  color: colors.accentBlue,
                  decoration: TextDecoration.underline),
              code: TextStyle(
                color: colors.accentBlue,
                backgroundColor: colors.bgElevated,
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
                border: Border(
                    left: BorderSide(color: colors.borderSubtle, width: 3)),
              ),
              listBullet: TextStyle(color: colors.textPrimary, fontSize: 13),
            ),
            sizedImageBuilder: (config) => ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: imageMaxWidth,
                maxHeight: math.min(400.0, imageMaxWidth * 0.75),
              ),
              child: config.uri.path.toLowerCase().endsWith('.svg')
                  ? SvgPicture.network(
                      config.uri.toString(),
                      fit: BoxFit.contain,
                      placeholderBuilder: (_) => const SizedBox(
                        height: 120,
                        child: Center(child: CircularProgressIndicator()),
                      ),
                    )
                  : Image.network(
                      config.uri.toString(),
                      fit: BoxFit.contain,
                      errorBuilder: (_, __, ___) =>
                          Text('Image: ${config.alt}'),
                    ),
            ),
            onTapLink: (text, href, title) {
              if (href == null || !_isSafeUrl(href)) return;
              unawaited(launchUrl(Uri.parse(href),
                  mode: LaunchMode.externalApplication));
            },
          ),
        ),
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
