// apps/client/lib/features/settings/screens/storage_cleanup_screen.dart
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/storage/local_db.dart';
import '../../../core/storage/media_cleanup_service.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_theme.dart';
import '../../di/feature_providers.dart';

/// Settings → Storage & Media Cleanup. Shows actual disk usage broken down
/// by Images / GIFs / Files / Voice Notes plus per-conversation usage, and
/// deletes only cached local files (chat messages stay intact).
class StorageCleanupScreen extends ConsumerStatefulWidget {
  const StorageCleanupScreen({super.key, this.db});

  /// Test seam: inject an in-memory [LocalDb].
  final LocalDb? db;

  @override
  ConsumerState<StorageCleanupScreen> createState() =>
      _StorageCleanupScreenState();
}

class _StorageCleanupScreenState extends ConsumerState<StorageCleanupScreen> {
  MediaCleanupService? _service;
  MediaUsageBreakdown? _usage;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    unawaited(_init());
  }

  Future<void> _init() async {
    final LocalDb db = widget.db ?? await ref.read(localDbProvider.future);
    if (!mounted) return;
    setState(() {
      _service = MediaCleanupService(db);
    });
    _refresh();
  }

  void _refresh() {
    final service = _service;
    if (service == null) return;
    setState(() {
      _usage = service.scan();
      _loading = false;
    });
  }

  void _delete({String? conversationKey, MediaCategory? category}) {
    final service = _service;
    if (service == null) return;
    final result = service.delete(
      conversationKey: conversationKey,
      category: category,
    );
    _refresh();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          result.freedBytes > 0
              ? 'Freed ${formatMediaBytes(result.freedBytes)}'
              : 'No cached files to remove',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    final usage = _usage;
    final service = _service;
    return Scaffold(
      backgroundColor: colors.bgCanvas,
      appBar: AppBar(title: const Text('Storage & Media Cleanup')),
      body: _loading || usage == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: EdgeInsets.symmetric(
                horizontal: pagePadding(context),
                vertical: AppSpacing.lg,
              ),
              children: [
                Text(
                  'Cached media on this device',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 4),
                Text(
                  'Deleting cached files does not delete messages or remote '
                  'media. Removed thumbnails re-download when tapped.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: AppSpacing.md),
                Container(
                  padding: const EdgeInsets.all(AppSpacing.md),
                  decoration: BoxDecoration(
                    color: colors.bgSurface,
                    borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
                    border: Border.all(color: colors.borderSubtle),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.sd_storage_outlined, color: colors.accentBlue),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          '${formatMediaBytes(usage.totalBytes)} used · '
                          '${usage.entryCount} cached items',
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                      ),
                      TextButton(
                        key: const Key('delete-all-media-cache'),
                        onPressed: usage.entryCount == 0
                            ? null
                            : () => _delete(),
                        child: const Text('Delete all'),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: AppSpacing.lg),
                Text('By type',
                    style: Theme.of(context).textTheme.titleSmall),
                const SizedBox(height: 6),
                for (final category in MediaCategory.values) ...[
                  _CleanupRow(
                    icon: switch (category) {
                      MediaCategory.images => Icons.image_outlined,
                      MediaCategory.gifs => Icons.gif_box_outlined,
                      MediaCategory.files => Icons.description_outlined,
                      MediaCategory.voiceNotes => Icons.mic_none_rounded,
                    },
                    title: category.label,
                    subtitle: formatMediaBytes(usage.bytesFor(category)),
                    onDelete: () => _delete(category: category),
                  ),
                ],
                const SizedBox(height: AppSpacing.lg),
                Text('By conversation',
                    style: Theme.of(context).textTheme.titleSmall),
                const SizedBox(height: 6),
                if (usage.byConversation.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(AppSpacing.md),
                    child: Text('No cached media yet',
                        style: Theme.of(context).textTheme.bodySmall),
                  )
                else
                  for (final entry in usage.byConversation.entries)
                    _CleanupRow(
                      icon: Icons.chat_outlined,
                      title: entry.key,
                      subtitle: formatMediaBytes(entry.value),
                      onDelete: () => _delete(conversationKey: entry.key),
                    ),
                if (service != null && usage.missingFileCount > 0)
                  Padding(
                    padding: const EdgeInsets.only(top: AppSpacing.md),
                    child: Text(
                      '${usage.missingFileCount} cached entries point to '
                      'files already removed by the system.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
              ],
            ),
    );
  }
}

class _CleanupRow extends StatelessWidget {
  const _CleanupRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onDelete,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: colors.bgSurface,
        borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
        border: Border.all(color: colors.borderSubtle),
      ),
      child: ListTile(
        leading: Icon(icon, color: colors.textSecondary),
        title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text(subtitle),
        trailing: IconButton(
          tooltip: 'Delete cached files',
          icon: Icon(Icons.delete_outline, color: colors.dangerRed),
          onPressed: onDelete,
        ),
      ),
    );
  }
}
