// apps/client/lib/core/utils/local_media.dart
import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:image/image.dart' as img;

import 'github_avatar_url.dart';

/// 3 MB keeps a base64-encoded attachment small enough for the message queue.
const int maxLocalMediaBytes = 3 * 1024 * 1024;

/// Explore images are resized/re-encoded to fit Cloudflare D1 limits:
/// max dimension 1080px, JPEG quality 75, target < 300 KB.
const int maxExploreImageDimension = 1080;
const int maxExploreImageBytes = 300 * 1024;

/// Upload allowlist mirroring the Worker's `/media/upload` policy:
/// raster images + PDF only (never SVG/HTML — stored-XSS guard).
const Set<String> allowedUploadContentTypes = <String>{
  'image/jpeg',
  'image/png',
  'image/webp',
  'image/gif',
  'application/pdf',
};

String normalizeUploadContentType(String raw) {
  final ct = raw.toLowerCase().split(';').first.trim();
  return ct == 'image/jpg' ? 'image/jpeg' : ct;
}

/// Magic-byte sniff: [bytes] must start with the signature of
/// [contentType]. Client-side pre-check; the Worker re-validates.
bool matchesMediaMagicBytes(Uint8List bytes, String contentType) {
  bool startsWith(List<int> sig, [int offset = 0]) {
    if (bytes.length < offset + sig.length) return false;
    for (var i = 0; i < sig.length; i++) {
      if (bytes[offset + i] != sig[i]) return false;
    }
    return true;
  }

  return switch (normalizeUploadContentType(contentType)) {
    'image/png' => startsWith(const [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]),
    'image/jpeg' => startsWith(const [0xff, 0xd8, 0xff]),
    'image/gif' => startsWith(const [0x47, 0x49, 0x46, 0x38]),
    'image/webp' =>
      startsWith(const [0x52, 0x49, 0x46, 0x46]) &&
          startsWith(const [0x57, 0x45, 0x42, 0x50], 8),
    'application/pdf' => startsWith(const [0x25, 0x50, 0x44, 0x46, 0x2d]),
    _ => false,
  };
}

/// Validate an outbound upload: allowlisted type + matching magic bytes.
/// Returns an error message, or null when the payload may be sent.
String? validateUploadMedia(Uint8List bytes, String contentType) {
  final ct = normalizeUploadContentType(contentType);
  if (!allowedUploadContentTypes.contains(ct)) {
    return 'Unsupported file type.';
  }
  if (bytes.length > 4 * 1024 * 1024) return 'File is larger than 4 MB.';
  if (!matchesMediaMagicBytes(bytes, ct)) {
    return 'File content does not match its type.';
  }
  return null;
}

/// Pure compression: decode [bytes], downscale the longest edge to
/// [maxDimension], re-encode as JPEG (quality 75, stepping down until the
/// result is under [maxBytes]), and return a `data:image/jpeg;base64,...`
/// URI. Undecodable inputs are returned unchanged as PNG data URIs.
///
/// Privacy: decode + re-encode drops the original container metadata —
/// EXIF/GPS location blocks never reach the upload/chat wire.
String compressImageBytesToDataUri(
  Uint8List bytes, {
  int maxDimension = maxExploreImageDimension,
  int maxBytes = maxExploreImageBytes,
}) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) {
    return 'data:image/png;base64,${base64.encode(bytes)}';
  }
  img.Image image = decoded;
  final longest = image.width > image.height ? image.width : image.height;
  if (longest > maxDimension) {
    final scale = maxDimension / longest;
    image = img.copyResize(
      image,
      width: (image.width * scale).round().clamp(1, maxDimension),
      height: (image.height * scale).round().clamp(1, maxDimension),
    );
  }
  var quality = 75;
  var encoded = img.encodeJpg(image, quality: quality);
  while (encoded.length > maxBytes && quality > 30) {
    quality -= 15;
    encoded = img.encodeJpg(image, quality: quality);
  }
  var guard = 0;
  while (encoded.length > maxBytes && guard < 4) {
    guard++;
    image = img.copyResize(
      image,
      width: (image.width * 0.75).round().clamp(1, maxDimension),
      height: (image.height * 0.75).round().clamp(1, maxDimension),
    );
    encoded = img.encodeJpg(image, quality: quality);
  }
  return 'data:image/jpeg;base64,${base64.encode(encoded)}';
}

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
  // Animated GIFs keep their frames; still photos are compressed to a
  // small JPEG data URI so Explore posts never blow D1's statement limit.
  if (extension == 'gif') {
    return LocalMedia(
      dataUri: 'data:image/gif;base64,${base64.encode(bytes)}',
      name: file.name,
      size: bytes.length,
    );
  }
  // Decode/resize/encode on a background isolate: a 3072x4096 camera photo
  // decoded on the UI isolate blocks frames (skipped frames / ANR) and can
  // get the process killed ("Lost connection to device").
  final dataUri = await compute(compressImageBytesToDataUri, bytes);
  final compressed = decodeDataImage(dataUri);
  return LocalMedia(
    dataUri: dataUri,
    name: file.name,
    size: compressed?.length ?? bytes.length,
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
