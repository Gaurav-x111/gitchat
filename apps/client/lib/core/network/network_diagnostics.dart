// apps/client/lib/core/network/network_diagnostics.dart
/// Pure classification + formatting of connectivity failures, so the login
/// screen can tell the user *what* is wrong (offline vs DNS/ISP block vs
/// slow-mobile timeout) instead of a bare "cannot reach the server".
///
/// No `dart:io` here: classification inspects the `DioException` type and
/// the stringified underlying error (a `SocketException` stringifies with
/// its OS message, e.g. "Failed host lookup"), which works on every
/// platform and is trivially unit-testable.
library;

import 'package:dio/dio.dart';

enum NetworkFailureKind {
  /// Device has no working route to the internet at all
  /// (probe to 1.1.1.1 failed, or "network unreachable" OS errors).
  deviceOffline,

  /// Internet works but the `*.workers.dev` name cannot be resolved /
  /// connected — the classic mobile-ISP DNS block.
  dnsOrIspBlock,

  /// Connection/response timed out (slow mobile link, cold Worker).
  serverTimeout,

  /// Host resolved but the server could not be reached (refused/reset).
  serverUnreachable,

  /// Server answered with an error status.
  serverError,

  unknown,
}

class NetworkFailure {
  const NetworkFailure({
    required this.kind,
    required this.message,
    this.hint,
  });

  final NetworkFailureKind kind;

  /// Full user-facing sentence(s), safe to show verbatim in a banner.
  final String message;
  final String? hint;
}

const String privateDnsHint =
    'Check your internet connection or enable Private DNS (one.one.one.one)';

/// Normalize a user-entered server URL: trim, default to https, drop a
/// trailing slash. Returns null when it cannot be a usable URL.
String? normalizeServerUrl(String raw) {
  var value = raw.trim();
  if (value.isEmpty) return null;
  if (!value.contains('://')) value = 'https://$value';
  final uri = Uri.tryParse(value);
  if (uri == null || uri.host.isEmpty) return null;
  if (uri.scheme != 'http' && uri.scheme != 'https') return null;
  var normalized = uri.toString();
  while (normalized.endsWith('/')) {
    normalized = normalized.substring(0, normalized.length - 1);
  }
  return normalized.isEmpty ? null : normalized;
}

String _hostOf(DioException error) {
  final uriHost = error.requestOptions.uri.host;
  if (uriHost.isNotEmpty) return uriHost;
  final base = Uri.tryParse(error.requestOptions.baseUrl)?.host ?? '';
  return base;
}

String _baseOf(DioException error) {
  final base = error.requestOptions.baseUrl.trim();
  if (base.isNotEmpty) return base;
  final uri = error.requestOptions.uri;
  return uri.hasScheme ? '${uri.scheme}://${uri.host}' : uri.host;
}

/// Whether [error] (or its cause) looks like a system-DNS failure.
bool looksLikeDnsFailure(Object? error) {
  final text = error?.toString().toLowerCase() ?? '';
  return text.contains('failed host lookup') ||
      text.contains('name or service not known') ||
      text.contains('nodename nor servname') ||
      text.contains('temporary failure in name resolution') ||
      text.contains('no such host') ||
      text.contains('server misbehaving');
}

bool _looksOffline(Object error) {
  final text = error.toString().toLowerCase();
  return text.contains('network is unreachable') ||
      text.contains('no route to host') ||
      text.contains('network is down') ||
      text.contains('the network is unreachable');
}

/// Classify [error]. [internetReachable] is the result of probing
/// 1.1.1.1 (`probeInternetViaDoh`): false ⇒ definitively offline,
/// true ⇒ a workers.dev failure is a DNS/ISP block, null ⇒ heuristics.
NetworkFailure classifyNetworkFailure(
  Object error, {
  bool? internetReachable,
  String? baseUrl,
}) {
  if (error is DioException) {
    final base = baseUrl ?? _baseOf(error);
    final host = _hostOf(error);
    final isWorkers = host.toLowerCase().endsWith('.workers.dev') ||
        host.toLowerCase() == 'workers.dev' ||
        base.toLowerCase().contains('.workers.dev');
    final cause = '${error.error ?? ''} ${error.message ?? ''}';

    switch (error.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
        return NetworkFailure(
          kind: NetworkFailureKind.serverTimeout,
          message: 'Cannot reach the server at $base. '
              'The connection timed out — mobile networks can be slow. '
              'Check your connection and tap Retry.',
          hint: 'The server took too long to respond. Tap Retry — '
              'a cold Worker start can exceed a slow mobile link.',
        );
      case DioExceptionType.badResponse:
        final status = error.response?.statusCode;
        return NetworkFailure(
          kind: NetworkFailureKind.serverError,
          message: 'Server error${status == null ? '' : ' ($status)'}.',
        );
      case DioExceptionType.connectionError:
        if (internetReachable == false || _looksOffline(error.error ?? error)) {
          return NetworkFailure(
            kind: NetworkFailureKind.deviceOffline,
            message: 'Cannot reach the server at $base. '
                'No internet connection detected — check your mobile '
                'data/Wi-Fi, then tap Retry.',
            hint: 'This device appears to be offline.',
          );
        }
        final dnsFailed =
            looksLikeDnsFailure(error.error ?? cause) || looksLikeDnsFailure(cause);
        final refused = cause.toLowerCase().contains('connection refused');
        if (dnsFailed || (refused && internetReachable == true)) {
          return NetworkFailure(
            kind: NetworkFailureKind.dnsOrIspBlock,
            message: 'Cannot reach the server at $base. '
                'DNS lookup failed${isWorkers ? ' for $host' : ''} — your '
                'network may be blocking this host. $privateDnsHint, '
                'then tap Retry.',
            hint: privateDnsHint,
          );
        }
        if (isWorkers && (internetReachable == true || refused)) {
          return NetworkFailure(
            kind: NetworkFailureKind.dnsOrIspBlock,
            message: 'Cannot reach the server at $base. '
                'Your network may be blocking $host. $privateDnsHint, '
                'then tap Retry.',
            hint: privateDnsHint,
          );
        }
        return NetworkFailure(
          kind: NetworkFailureKind.serverUnreachable,
          message: 'Cannot reach the server at $base. '
              '$privateDnsHint, then tap Retry.',
          hint: privateDnsHint,
        );
      default:
        break;
    }
  }
  if (internetReachable == false || _looksOffline(error)) {
    return const NetworkFailure(
      kind: NetworkFailureKind.deviceOffline,
      message: 'No internet connection detected — check your mobile '
          'data/Wi-Fi, then tap Retry.',
      hint: 'This device appears to be offline.',
    );
  }
  if (looksLikeDnsFailure(error)) {
    return const NetworkFailure(
      kind: NetworkFailureKind.dnsOrIspBlock,
      message: 'The server name could not be resolved. '
          'Your network may be blocking it. $privateDnsHint, then tap Retry.',
      hint: privateDnsHint,
    );
  }
  return NetworkFailure(
    kind: NetworkFailureKind.unknown,
    message: error.toString(),
  );
}

/// Banner text for the login screen: actionable, distinguishes offline
/// vs DNS/ISP block vs timeout.
String formatLoginError(Object error, {bool? internetReachable, String? baseUrl}) =>
    classifyNetworkFailure(
      error,
      internetReachable: internetReachable,
      baseUrl: baseUrl,
    ).message;
