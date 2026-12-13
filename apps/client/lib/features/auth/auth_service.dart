// apps/client/lib/features/auth/auth_service.dart
import 'dart:async';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';
import 'package:flutter_web_auth_2_platform_interface/flutter_web_auth_2_platform_interface.dart';

import '../../core/api/dio_client.dart';
import '../../core/config/app_config.dart';
import '../../core/network/doh_http_adapter.dart';
import '../../core/platform/platform_info.dart';
import 'models/user.dart';

/// Thrown when GitHub OAuth cannot be started on the current platform.
class OAuthUnavailable implements Exception {
  const OAuthUnavailable(this.message);
  final String message;

  @override
  String toString() => message;
}

class AuthResult {
  const AuthResult(this.user, this.token);
  final User user;
  final String token;
}

/// Constant-time string equality (no early exit on mismatch).
bool constantTimeEquals(String a, String b) {
  final ab = a.codeUnits;
  final bb = b.codeUnits;
  var diff = ab.length ^ bb.length;
  final len = ab.length > bb.length ? ab.length : bb.length;
  for (var i = 0; i < len; i++) {
    diff |= (i < ab.length ? ab[i] : 0) ^ (i < bb.length ? bb[i] : 0);
  }
  return diff == 0;
}

/// Verify the OAuth callback `state` against the locally generated nonce,
/// handling the Linux `<port>::<nonce>` composite form.
bool verifyOAuthState(String? returnedState, String expectedNonce) {
  if (returnedState == null || returnedState.isEmpty) return false;
  final effective = returnedState.contains('::')
      ? returnedState.split('::').last
      : returnedState;
  return constantTimeEquals(effective, expectedNonce);
}

/// GitHub OAuth + token exchange.
///
/// On Linux the embedded WebKitGTK webview is deliberately bypassed: its
/// second-window teardown drives a native SIGSEGV (`~WebviewWindow`,
/// `FlutterEngineRemoveView`, `Failed to create fence`). We instead use the
/// plugin's loopback HTTP listener plus the system browser, which has no
/// Flutter view of its own and therefore no engine teardown race.
class AuthService {
  AuthService(this._client, this._config);

  final DioClient _client;
  final AppConfig _config;

  Future<AuthResult>? _inFlight;

  /// Clear any pending OAuth state from previous sessions.
/// On Linux the method may not be implemented in the platform channel;
/// the call is best-effort and never crashes the sign-out flow.
static Future<void> clearDanglingCalls() async {
  try {
    await FlutterWebAuth2Platform.instance.clearAllDanglingCalls();
  } on PlatformException catch (_) {
    // Method not implemented on this platform (e.g. Linux); ignore.
  } catch (_) {
    // Best-effort: never throw from sign-out.
  }
}

  /// Serialize OAuth attempts: a second authenticate() while the first
  /// webview/browser is still unwinding is the crash trigger on Linux.
  Future<AuthResult> signInWithGitHub() {
    final existing = _inFlight;
    if (existing != null) return existing;
    final future = _signInWithGitHub();
    _inFlight = future;
    return future.whenComplete(() => _inFlight = null);
  }

  Future<AuthResult> _signInWithGitHub() async {
    final state = _newState();
    final String result;
    try {
      if (isLinuxDesktop) {
        final port = await findFreeLoopbackPort();
        // Encode port in state for CSRF verification + correlation
        final portCsrf = '$port::$state';
        result = await FlutterWebAuth2.authenticate(
          url: AppConfig.instance.oauthAuthorizeUrl(
            state: portCsrf,
            redirectUrl: AppConfig.oauthLoopbackRedirectUrl(port),
            useServerCallback: true,
          ),
          callbackUrlScheme: AppConfig.oauthLoopbackScheme(port),
          options: const FlutterWebAuth2Options(
            useWebview: false,
            timeout: 180,
            landingPageHtml:
                '<!doctype html><meta charset="utf-8">'
                '<title>Signed in</title><h2>You may close this page.</h2>',
          ),
        );
      } else {
        result = await FlutterWebAuth2.authenticate(
          url: _config.oauthAuthorizeUrl(state: state),
          callbackUrlScheme: AppConfig.oauthCallbackUrlScheme,
        );
      }
    } on PlatformException catch (e) {
      if (e.code == 'CANCELED' || e.code == 'canceled') {
        throw const OAuthUnavailable('GitHub sign-in was cancelled.');
      }
      throw OAuthUnavailable('GitHub sign-in failed: ${e.message ?? e.code}');
    } on Object catch (e) {
      // Preserve the underlying error: the old blanket wrapper hid the real
      // native failure and made the crash look like "platform unavailable".
      throw OAuthUnavailable('GitHub sign-in failed: $e');
    }

    final uri = Uri.parse(result);
    final returnedState = uri.queryParameters['state'];
    // The Linux desktop client sends state = "<port>::<csrf_nonce>". GitHub
    // echoes it back verbatim. Validate the CSRF nonce (the part after "::")
    // against the locally generated nonce; for non-Linux flows state is the
    // nonce itself. Compared in constant time (login-CSRF guard).
    if (!verifyOAuthState(returnedState, state)) {
      throw const OAuthUnavailable(
        'GitHub sign-in rejected: invalid OAuth state (possible CSRF).',
      );
    }
    final error = uri.queryParameters['error'];
    if (error != null && error.isNotEmpty) {
      throw OAuthUnavailable(
        uri.queryParameters['error_description'] ?? 'GitHub denied access.',
      );
    }
    final code = uri.queryParameters['code'] ?? '';
    if (code.isEmpty) {
      throw const OAuthUnavailable('GitHub sign-in was cancelled.');
    }

    final response = await _client.post<Map<String, dynamic>>(
      '/auth/github',
      data: {
        'code': code,
        // On Linux the authorize step used the server callback URL as
        // redirect_uri, so the token exchange must send the same value.
        // Other platforms use the custom-scheme redirect URL directly.
        'redirect_uri': isLinuxDesktop
            ? AppConfig.instance.serverOAuthCallbackUrl
            : AppConfig.instance.oauthRedirectUrl,
      },
    ).onError((e, stackTrace) async {
      if (e is DioException) {
        final serverMsg = e.response?.data?['error'] as String?;
        if (serverMsg != null && serverMsg.isNotEmpty) {
          throw OAuthUnavailable(serverMsg);
        }
        // Distinguish offline vs DNS/ISP block vs timeout for the login
        // banner: probe 1.1.1.1 only on connection failures (failure
        // path only, never on the happy path).
        final reachable = e.type == DioExceptionType.connectionError
            ? await probeInternetViaDoh()
            : null;
        throw OAuthUnavailable(
          formatLoginError(e, internetReachable: reachable),
        );
      }
      throw OAuthUnavailable(e.toString());
    });
    final data = response.data ?? {};
    final payload = (data['user'] as Map?)?.cast<String, dynamic>() ?? data;
    final token = (data['token'] as String?) ?? 'gh-token-${payload['username']}';
    return AuthResult(User.fromJson(payload), token);
  }

  String _newState() {
    final random = Random.secure();
    final bytes = List<int>.generate(32, (_) => random.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }
}
