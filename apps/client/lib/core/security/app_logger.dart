// apps/client/lib/core/security/app_logger.dart
/// Release-safe logging + user-error sanitization.
///
/// Rules: release builds never log internals and never render raw
/// exception text, stack traces, tokens, or internal URLs to users.
/// Debug builds get a single sanitized line (URLs/bearer tokens/long
/// secrets redacted) for diagnosis.
library;

import 'package:flutter/foundation.dart' show debugPrint, kReleaseMode;

final RegExp _urlPattern = RegExp(r'https?://\S+');
final RegExp _bearerPattern = RegExp(r'Bearer\s+\S+', caseSensitive: false);
final RegExp _longTokenPattern = RegExp(r'\b[A-Za-z0-9_\-]{32,}\b');
final RegExp _pathPattern =
    RegExp(r'(^|\s)(/(?:[A-Za-z0-9._-]+/)+[A-Za-z0-9._-]+)');

/// Strip URLs, bearer tokens, long secret-looking blobs, and stack-trace
/// lines from [text]. Pure and unit-testable.
String sanitizeErrorText(String text) {
  var out = text;
  // Drop stack-trace shaped lines entirely.
  out = out
      .split('\n')
      .where((line) {
        final t = line.trim();
        return !t.startsWith('#') &&
            !t.contains('package:') &&
            !t.contains('.dart:');
      })
      .join(' ');
  out = out.replaceAllMapped(_bearerPattern, (_) => 'Bearer [redacted]');
  out = out.replaceAllMapped(_urlPattern, (_) => '[server]');
  out = out.replaceAllMapped(_pathPattern, (m) => '${m.group(1)}[path]');
  out = out.replaceAllMapped(_longTokenPattern, (_) => '[redacted]');
  out = out.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (out.length > 200) out = '${out.substring(0, 200)}…';
  return out;
}

/// User-facing error text for raw exceptions: generic in release builds,
/// sanitized single-line detail otherwise. Never a stack trace.
String userVisibleError(Object? error, {bool? release}) {
  final isRelease = release ?? kReleaseMode;
  if (isRelease) return 'Something went wrong. Please try again.';
  final raw = error?.toString() ?? 'Unknown error';
  // Unwrap PlatformException/DioException wrappers to their message part.
  final inner = raw.replaceFirst(RegExp(r'^[A-Za-z]+Exception:\s*'), '');
  final cleaned = sanitizeErrorText(inner);
  return cleaned.isEmpty ? 'Something went wrong. Please try again.' : cleaned;
}

/// Release-safe logger: a no-op in release builds.
abstract final class AppLog {
  static void info(String message) => _log('info', message);
  static void warn(String message, [Object? error]) => _log('warn', message, error);
  static void error(String message, [Object? error]) =>
      _log('error', message, error);

  static void _log(String level, String message, [Object? error]) {
    if (kReleaseMode) return;
    final detail = error == null ? '' : ' (${sanitizeErrorText(error.toString())})';
    debugPrint('[gitchat:$level] $message$detail');
  }
}
