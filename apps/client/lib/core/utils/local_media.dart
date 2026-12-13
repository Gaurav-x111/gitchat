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

/// Pure compression: decode [bytes], downscale the longest edge to
/// [maxDimension], re-encode as JPEG (quality 75, stepping down until the
/// result is under [maxBytes]), and return a `data:image/jpeg;base64,...`
/// URI. Undecodable inputs are returned unchanged as PNG data URIs.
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
