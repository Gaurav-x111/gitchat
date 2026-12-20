// WhatsApp-style link preview card inside chat bubbles.
// Metadata comes from the authenticated server endpoint
// (`GET /link-preview`) so the client never fetches external sites
// directly (IP privacy); results are cached by the family provider.
library;

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/chat_links.dart';
import '../../../core/widgets/local_media_image.dart';
import '../../../core/storage/local_db.dart';
import '../../di/feature_providers.dart';
import '../../di/providers.dart';

class LinkPreviewData {
  const LinkPreviewData({
    required this.url,
    required this.domain,
    required this.title,
    this.description = '',
    this.image,
  });

  final String url;
  final String domain;
  final String title;
  final String description;
  final String? image;

  factory LinkPreviewData.fromJson(Map<String, dynamic> json) =>
      LinkPreviewData(
        url: json['url'] as String? ?? '',
        domain: json['domain'] as String? ?? '',
        title: json['title'] as String? ?? '',
        description: json['description'] as String? ?? '',
        image: json['image'] as String?,
      );
}

/// Fetches + caches OG metadata for [url] via the Worker (SSRF-hardened
/// server-side). Failures resolve to null and the card simply omits itself.
final linkPreviewProvider =
    FutureProvider.family<LinkPreviewData?, String>((ref, url) async {
  final breaker = ref.watch(rateLimitBreakerProvider);
  if (breaker.isOpen) return null;
  final cacheKey = 'link_preview:$url';
  LocalDb? db;
  try {
    final opened = await ref.read(localDbProvider.future);
    db = opened;
    if (opened.getMiss(cacheKey) != null || isMissMemoActive(cacheKey)) {
      return null;
    }
  } on Object {
    if (isMissMemoActive(cacheKey)) return null;
  }
  try {
    final response = await ref.read(dioClientProvider).get<Map<String, dynamic>>(
          '/link-preview',
          queryParameters: {'url': url},
        );
    final data = response.data;
    if (data == null) {
      db?.putMiss(cacheKey, 'link_preview', 'none');
      recordMissMemo(cacheKey, LocalDb.ttlNone);
      return null;
    }
    return LinkPreviewData.fromJson(data);
  } on Object catch (e) {
    final status = (e is DioException) ? e.response?.statusCode : null;
    final missStatus = (status == 403 || status == 404) ? 'hidden' : 'error';
    db?.putMiss(cacheKey, 'link_preview', missStatus);
    recordMissMemo(cacheKey, LocalDb.ttlForStatus(missStatus));
    return null;
  }
});

class LinkPreviewCard extends ConsumerWidget {
  const LinkPreviewCard({super.key, required this.url});

  final String url;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final preview = ref.watch(linkPreviewProvider(url)).valueOrNull;
    if (preview == null) return const SizedBox.shrink();
    final colors = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    final image = preview.image;
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () => openChatUrl(context, preview.url),
      child: Container(
        decoration: BoxDecoration(
          color: colors.bgElevated.withValues(alpha: 0.7),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: colors.borderSubtle),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (image != null && image.isNotEmpty)
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 130),
                  child: LocalMediaImage(source: image, fit: BoxFit.cover),
                ),
              Padding(
                padding: const EdgeInsets.all(8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.link, size: 16, color: colors.textSecondary),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            preview.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: colors.textPrimary,
                            ),
                          ),
                          if (preview.description.isNotEmpty) ...[
                            const SizedBox(height: 2),
                            Text(
                              preview.description,
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontSize: 12, color: colors.textSecondary),
                            ),
                          ],
                          const SizedBox(height: 3),
                          Text(
                            preview.domain,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 11, color: colors.accentBlue),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
