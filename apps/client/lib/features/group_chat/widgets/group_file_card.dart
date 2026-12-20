// Dark file/document card for group bubbles: color-coded extension chip,
// sanitized filename, human size, progress ring while sending, retry.
library;

import 'package:material_ui/material_ui.dart';

import '../group_theme.dart';

/// Uppercase extension label for a filename, e.g. `PDF`.
String groupFileExtensionLabel(String filename) {
  final base = filename.split('/').last;
  final dot = base.lastIndexOf('.');
  if (dot <= 0 || dot == base.length - 1) return 'FILE';
  return base.substring(dot + 1).toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '').padRight(1).substring(0, 4);
}

Color groupFileExtensionColor(String filename) {
  switch (groupFileExtensionLabel(filename)) {
    case 'PDF':
      return const Color(0xFFF85149);
    case 'DOC':
    case 'DOCX':
      return const Color(0xFF58A6FF);
    case 'ZIP':
    case 'RAR':
    case '7Z':
      return const Color(0xFFF6AD55);
    case 'TXT':
    case 'MD':
      return const Color(0xFF4FD1C5);
    case 'XLS':
    case 'XLSX':
    case 'CSV':
      return const Color(0xFF3FB950);
    default:
      return const Color(0xFFB69CFF);
  }
}

/// Basename with any path/control characters stripped for display.
String sanitizeGroupFilename(String raw) {
  final base = raw.split('/').last.split('\\').last;
  return base.replaceAll(RegExp(r'[\u0000-\u001f]'), '').trim();
}

class GroupFileCard extends StatelessWidget {
  const GroupFileCard({
    super.key,
    required this.filename,
    this.byteSize,
    this.uploading = false,
    this.failed = false,
    this.onTap,
    this.onRetry,
  });

  final String filename;
  final int? byteSize;
  final bool uploading;
  final bool failed;
  final VoidCallback? onTap;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final name = sanitizeGroupFilename(filename);
    final ext = groupFileExtensionLabel(name);
    final color = groupFileExtensionColor(name);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 300),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: const Color(0xFF141B26),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0xFF27313F)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.18),
                borderRadius: BorderRadius.circular(10),
              ),
              alignment: Alignment.center,
              child: Text(
                ext,
                style: TextStyle(
                    color: color, fontSize: 9, fontWeight: FontWeight.w800),
              ),
            ),
            const SizedBox(width: 10),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    name.isEmpty ? 'File' : name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        color: GroupColors.outgoingText,
                        fontSize: 13,
                        fontWeight: FontWeight.w600),
                  ),
                  Text(
                    byteSize == null ? 'File' : formatGroupBytes(byteSize!),
                    style: const TextStyle(
                        color: GroupColors.timestamp, fontSize: 11),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            if (uploading)
              const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            else if (failed && onRetry != null)
              IconButton(
                tooltip: 'Retry',
                icon: const Icon(Icons.refresh_rounded,
                    color: GroupColors.danger, size: 18),
                onPressed: onRetry,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
              )
            else
              const Icon(Icons.download_rounded,
                  color: GroupColors.timestamp, size: 18),
          ],
        ),
      ),
    );
  }
}
