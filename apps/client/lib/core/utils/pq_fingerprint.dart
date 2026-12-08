// apps/client/lib/core/utils/pq_fingerprint.dart
/// Compact, stable fingerprint for displaying base64 public keys in the UI.
String pqFingerprint(String value, {int chars = 16}) {
  if (value.isEmpty) return '—';
  int h1 = 0x811c9dc5;
  int h2 = 0x01000193;
  for (final unit in value.codeUnits) {
    h1 = ((h1 ^ unit) * 0x01000193) & 0xffffffff;
    h2 = ((h2 + unit) * 0x85ebca6b) & 0xffffffff;
  }
  final hex =
      '${h1.toRadixString(16).padLeft(8, '0')}${h2.toRadixString(16).padLeft(8, '0')}';
  return hex.substring(0, chars.clamp(1, hex.length).toInt());
}

/// Truncated raw key, e.g. `ML-KEM-768 · AbCd…wXYZ`.
String truncateKey(String value, {int head = 8, int tail = 4}) {
  if (value.isEmpty) return '—';
  if (value.length <= head + tail + 1) return value;
  return '${value.substring(0, head)}…${value.substring(value.length - tail)}';
}
