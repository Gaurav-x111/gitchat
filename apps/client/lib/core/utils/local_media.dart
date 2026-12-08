// apps/client/lib/core/utils/local_media.dart
import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

import 'github_avatar_url.dart';

/// 3 MB keeps a base64-encoded attachment small enough for the message queue.
const int maxLocalMediaBytes = 3 * 1024 * 1024;

class LocalMediaException implements Exception {
  const LocalMediaException(this.message);

  final String message;

  @override
  String toString() => message;
}

class LocalMedia {
  const LocalMedia({
    required this.dataUri,
    required this.name,
    required this.size,
  });

  final String dataUri;
  final String name;
  final int size;

  String get sizeLabel => size >= 1024 * 1024
      ? '${(size / 1024 / 1024).toStringAsFixed(1)} MB'
      : '${(size / 1024).round()} KB';
}

/// Pick an image or animated GIF from the device (mobile, desktop or web).
Future<LocalMedia?> pickLocalImage() async {
  final result = await FilePicker.platform.pickFiles(
    type: FileType.image,
    allowMultiple: false,
    withData: true,
  );
  if (result == null || result.files.isEmpty) return null;
  final file = result.files.first;
  final bytes = file.bytes;
  if (bytes == null || bytes.isEmpty) {
    throw const LocalMediaException('Could not read this file.');
  }
  if (bytes.length > maxLocalMediaBytes) {
    throw const LocalMediaException('Image is larger than 3 MB.');
  }
  final extension = (file.extension ?? 'png').toLowerCase();
  final mime = switch (extension) {
    'jpg' || 'jpeg' => 'image/jpeg',
    'gif' => 'image/gif',
    'webp' => 'image/webp',
    'png' => 'image/png',
    _ => 'image/$extension',
  };
  return LocalMedia(
    dataUri: 'data:$mime;base64,${base64.encode(bytes)}',
    name: file.name,
    size: bytes.length,
  );
}

Uint8List? decodeDataImage(String value) {
  if (!isDataImage(value)) return null;
  final comma = value.indexOf(',');
  if (comma < 0) return null;
  try {
    return base64.decode(value.substring(comma + 1));
  } on Object {
    return null;
  }
}
