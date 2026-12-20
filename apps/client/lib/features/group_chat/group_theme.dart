// Dark-obsidian group chat design tokens + pure helpers.
// Exact visual hierarchy for group threads (see group_chat_screen.dart).
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/config/app_config.dart';

/// Group-chat palette (dark slate system, independent of the app light theme
/// so group threads always match the obsidian aesthetic).
abstract final class GroupColors {
  static const canvas = Color(0xFF0D1117);
  static const appBar = Color(0xFF0E131B);
  static const hairline = Color(0xFF1C232E);
  static const avatarBorder = Color(0xFF253042);
  static const avatarFallback = Color(0xFF161D29);
  static const subtitle = Color(0xFF94A3B8);
  static const datePill = Color(0xFF1A2029);
  static const datePillBorder = Color(0xFF27313F);
  static const dateText = Color(0xFFCBD5E1);
  static const banner = Color(0xFF141921);
  static const systemPill = Color(0xFF181F29);
  static const incomingBubble = Color(0xFF1E2530);
  static const incomingText = Color(0xFFF1F5F9);
  static const outgoingBubble = Color(0xFF263854);
  static const outgoingText = Color(0xFFF8FAFC);
  static const timestamp = Color(0xFF7C8B9E);
  static const muted = Color(0xFF94A3B8);
  static const reactionPill = Color(0xFF181F29);
  static const reactionBorder = Color(0xFF2D3748);
  static const seenPill = Color(0xFF181F29);
  static const composer = Color(0xFF0E131B);
  static const composerPill = Color(0xFF131922);
  static const composerBorder = Color(0xFF26303E);
  static const statusStrip = Color(0xFF121A26);
  static const accent = Color(0xFF53A8FF);
  static const link = Color(0xFF5CAEFF);
  static const danger = Color(0xFFF85149);
}

/// Deterministic, readable sender-name palette.
const List<Color> kGroupSenderPalette = [
  Color(0xFF4FB6FF), // sky blue
  Color(0xFFB69CFF), // soft lavender
  Color(0xFF6FA8FF), // periwinkle
  Color(0xFF4FD1C5), // mint
  Color(0xFFF6AD55), // peach
  Color(0xFFF687B3), // rose
];

/// Stable color for a sender (hash of userId/username).
Color senderColorForUserId(String userId) {
  var hash = 0;
  for (final unit in userId.codeUnits) {
    hash = (hash * 31 + unit) & 0x7fffffff;
  }
  return kGroupSenderPalette[hash % kGroupSenderPalette.length];
}

/// 12-hour clock label, e.g. `10:34 PM`.
String formatGroupBubbleTime(DateTime t) {
  final local = t.toLocal();
  final hour12 = local.hour % 12 == 0 ? 12 : local.hour % 12;
  final minute = local.minute.toString().padLeft(2, '0');
  final suffix = local.hour >= 12 ? 'PM' : 'AM';
  return '$hour12:$minute $suffix';
}

const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

/// Date-divider label in the viewer's local timezone.
String formatGroupDateDivider(DateTime day, DateTime now) {
  final d = day.toLocal();
  final n = now.toLocal();
  bool sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;
  if (sameDay(d, n)) return 'Today';
  if (sameDay(d, n.subtract(const Duration(days: 1)))) return 'Yesterday';
  return '${_weekdays[d.weekday - 1]}, ${_months[d.month - 1]} ${d.day}';
}

/// Exact-ish timestamp for the status card: `Today, 10:15 PM`.
String formatGroupStatusTimestamp(DateTime t, DateTime now) =>
    '${formatGroupDateDivider(t, now)}, ${formatGroupBubbleTime(t)}';

/// Relative last-active label: `Active now`, `Active 2m ago`, `Active 3h ago`.
String formatActiveAgo(DateTime? lastSeen, DateTime now) {
  if (lastSeen == null) return 'Active recently';
  final diff = now.toLocal().difference(lastSeen.toLocal());
  if (diff.isNegative || diff.inSeconds < 45) return 'Active now';
  if (diff.inMinutes < 60) return 'Active ${diff.inMinutes}m ago';
  if (diff.inHours < 24) return 'Active ${diff.inHours}h ago';
  return 'Active ${diff.inDays}d ago';
}

/// Only http(s) may be handed to the OS browser (never intent:/file:/data:).
bool isSafeExternalUrl(String raw) {
  final uri = Uri.tryParse(raw.trim());
  if (uri == null) return false;
  return uri.scheme == 'http' || uri.scheme == 'https';
}

/// GIFs must keep their animation bytes: never route them through the JPEG
/// compressor. True when [contentTypeOrName] looks like a still image.
bool groupImageNeedsCompression(String contentTypeOrName) {
  final v = contentTypeOrName.toLowerCase();
  if (v.contains('gif')) return false;
  return v.contains('image/') ||
      v.endsWith('.jpg') ||
      v.endsWith('.jpeg') ||
      v.endsWith('.png') ||
      v.endsWith('.webp');
}

/// Human-readable byte size, e.g. `2.4 MB`.
String formatGroupBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).round()} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

/// Server-relative media paths (`/media/…`) resolve against the Worker;
/// absolute http(s) and data URIs pass through untouched.
String resolveGroupMediaUrl(String url) {
  final u = url.trim();
  if (u.isEmpty || u.startsWith('http://') || u.startsWith('https://') || u.startsWith('data:')) {
    return u;
  }
  if (u.startsWith('/')) {
    final base = AppConfig.apiBaseUrl.replaceAll(RegExp(r'/$'), '');
    return '$base$u';
  }
  return u;
}

/// Clamp helper for zoom-style values.
double clampGroupValue(double v, double min, double max) =>
    math.min(max, math.max(min, v));
