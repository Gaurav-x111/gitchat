// apps/client/lib/core/storage/media_cleanup_service.dart
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

import 'local_db.dart';

/// Disk-usage buckets shown in Storage & Media Cleanup.
enum MediaCategory { images, gifs, files, voiceNotes }

extension MediaCategoryLabel on MediaCategory {
  String get label => switch (this) {
        MediaCategory.images => 'Images',
        MediaCategory.gifs => 'GIFs',
        MediaCategory.files => 'Files',
        MediaCategory.voiceNotes => 'Voice Notes',
      };
}

MediaCategory mediaCategoryForMime(String mimeType) {
  final mime = mimeType.toLowerCase().trim();
  if (mime == 'image/gif') return MediaCategory.gifs;
  if (mime.startsWith('image/')) return MediaCategory.images;
  if (mime.startsWith('audio/')) return MediaCategory.voiceNotes;
  return MediaCategory.files;
}

class MediaUsageBreakdown {
  const MediaUsageBreakdown({
    required this.byCategory,
    required this.byConversation,
    required this.entryCount,
    required this.missingFileCount,
  });

  final Map<MediaCategory, int> byCategory;
  final Map<String, int> byConversation;
  final int entryCount;
  final int missingFileCount;

  int get totalBytes =>
      byCategory.values.fold<int>(0, (sum, bytes) => sum + bytes);

  int bytesFor(MediaCategory category) => byCategory[category] ?? 0;
}

class MediaCleanupResult {
  const MediaCleanupResult({
    required this.freedBytes,
    required this.removedFiles,
    required this.removedRows,
  });

  final int freedBytes;
  final int removedFiles;
  final int removedRows;
}

/// Computes real on-disk usage from `local_media_cache` + `File.lengthSync`
/// and deletes cached local files globally or per conversation. Chat
/// messages and remote references are never touched, so tapping a removed
/// thumbnail re-downloads it on demand.
class MediaCleanupService {
  MediaCleanupService(this.db);

  final LocalDb db;

  int _diskBytes(LocalDbEntryPath entry) {
    try {
      final file = File(entry.localPath);
      if (!file.existsSync()) return 0;
      return file.lengthSync();
    } catch (_) {
      return 0;
    }
  }

  MediaUsageBreakdown scan({String? conversationKey}) {
    final entries = db.listMediaCache(conversationKey: conversationKey);
    final byCategory = <MediaCategory, int>{
      for (final c in MediaCategory.values) c: 0,
    };
    final byConversation = <String, int>{};
    var missing = 0;
    for (final entry in entries) {
      final exists = _safeExists(entry.localPath);
      final bytes = exists ? _diskBytes(_toPath(entry.localPath)) : 0;
      if (!exists) missing++;
      final category = mediaCategoryForMime(entry.mimeType);
      byCategory[category] = (byCategory[category] ?? 0) + bytes;
      byConversation[entry.conversationKey] =
          (byConversation[entry.conversationKey] ?? 0) + bytes;
    }
    return MediaUsageBreakdown(
      byCategory: byCategory,
      byConversation: byConversation,
      entryCount: entries.length,
      missingFileCount: missing,
    );
  }

  bool _safeExists(String path) {
    try {
      return File(path).existsSync();
    } catch (_) {
      return false;
    }
  }

  LocalDbEntryPath _toPath(String path) => LocalDbEntryPath(path);

  MediaCleanupResult delete({
    String? conversationKey,
    MediaCategory? category,
  }) {
    final entries = db.listMediaCache(conversationKey: conversationKey);
    var freed = 0;
    var removedFiles = 0;
    var removedRows = 0;
    for (final entry in entries) {
      if (category != null &&
          mediaCategoryForMime(entry.mimeType) != category) {
        continue;
      }
      try {
        final file = File(entry.localPath);
        if (file.existsSync()) {
          final size = file.lengthSync();
          file.deleteSync();
          freed += size;
          removedFiles++;
        }
      } catch (_) {
        // Best-effort file deletion; still drop the stale row below.
      }
      db.deleteMediaCacheRow(entry.mediaId);
      removedRows++;
    }
    return MediaCleanupResult(
      freedBytes: freed,
      removedFiles: removedFiles,
      removedRows: removedRows,
    );
  }

  MediaCleanupResult deleteAll() => delete();
}

/// Tiny path wrapper used so tests can reason about file paths.
class LocalDbEntryPath {
  const LocalDbEntryPath(this.localPath);
  final String localPath;
}


/// Persists a locally selected/cached media payload into the app's media
/// cache directory and records its real byte size + dimensions in
/// `local_media_cache`. Never touches chat messages; failures are
/// best-effort so sending/attaching still succeeds on storage-less test
/// environments.
Future<void> cacheLocalMediaBytes({
  required LocalDb db,
  required String conversationKey,
  required Uint8List bytes,
  required String name,
  required String mimeType,
  int? width,
  int? height,
  DateTime? now,
}) async {
  try {
    if (bytes.isEmpty) return;
    final root = await getApplicationSupportDirectory();
    final safeConversation =
        conversationKey.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    final dir = Directory('${root.path}/media_cache/$safeConversation');
    await dir.create(recursive: true);
    final digest = sha256.convert(bytes).toString();
    final base = name.split(RegExp(r'[/\\]')).last.toLowerCase();
    final dot = base.lastIndexOf('.');
    var ext = dot >= 0 ? base.substring(dot + 1) : '';
    if (!RegExp(r'^[a-z0-9]{1,5}$').hasMatch(ext)) {
      ext = switch (mimeType.toLowerCase()) {
        'image/jpeg' => 'jpg',
        'image/png' => 'png',
        'image/gif' => 'gif',
        'image/webp' => 'webp',
        'audio/mp4' => 'm4a',
        'audio/mpeg' => 'mp3',
        'application/pdf' => 'pdf',
        _ => 'bin',
      };
    }
    final file = File('${dir.path}/$digest.$ext');
    if (!await file.exists() || await file.length() != bytes.length) {
      await file.writeAsBytes(bytes, flush: true);
    }
    db.upsertMediaCache(LocalMediaCacheEntry(
      mediaId: '$conversationKey:$digest',
      conversationKey: conversationKey,
      localPath: file.path,
      mimeType: mimeType,
      byteSize: bytes.length,
      width: width,
      height: height,
      lastAccessedAtMs: (now ?? DateTime.now()).millisecondsSinceEpoch,
    ));
  } catch (_) {
    // Cache is best-effort (e.g. unit tests without path_provider).
  }
}

String formatMediaBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) {
    return '${(bytes / 1024).toStringAsFixed(1)} KB';
  }
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
}
