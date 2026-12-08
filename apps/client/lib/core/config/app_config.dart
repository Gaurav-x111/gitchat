// apps/client/lib/core/config/app_config.dart
/// Central runtime configuration. Values can be overridden with --dart-define.
class AppConfig {
  AppConfig._();

  static final AppConfig instance = AppConfig._();

  static const String apiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'https://gitchat-server.080bei018.workers.dev',
  );

  static const String githubClientId = String.fromEnvironment(
    'GITHUB_CLIENT_ID',
    defaultValue: 'Ov23liJJuxiNyEPOzard',
  );

  static const String githubAuthorizeUrl =
      'https://github.com/login/oauth/authorize';

  static const String oauthCallbackUrlScheme = 'gitchat';
  static const String oauthCallbackUrlHost = 'oauth2redirect';

  /// Production builds never auto-enter a mock session. Only enabling this
  /// explicitly (debug builds / QA) exposes the dev-account switcher.
  static const bool mockMode = bool.fromEnvironment(
    'MOCK_MODE',
    defaultValue: false,
  );

  static const bool enableDevAccounts = bool.fromEnvironment(
    'ENABLE_DEV_ACCOUNTS',
    defaultValue: false,
  );

  static const List<String> devAccounts = <String>[
    'dev_alice',
    'dev_bob',
    'dev_charlie',
  ];

  /// Named accounts are used for repeatable QA; random ones for chaos tests.
  static String randomDevAccount() =>
      'dev_rand_${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}';

  String get oauthRedirectUrl =>
      '$oauthCallbackUrlScheme://$oauthCallbackUrlHost';

  /// Loopback callback used on Linux/Windows instead of the embedded
  /// WebKitGTK webview, whose second-window teardown crashes the Flutter view.
  static String oauthLoopbackRedirectUrl(int port) =>
      'http://127.0.0.1:$port/callback';

  /// Callback URL scheme accepted by flutter_web_auth_2's internal HTTP server.
  static String oauthLoopbackScheme(int port) => 'http://127.0.0.1:$port';

  /// OAuth authorization URL with a per-attempt CSRF `state` value.
  ///
  /// If [redirectUrl] is provided, it is used as the `redirect_uri` query parameter.
  /// When [useServerCallback] is true, the GitHub `redirect_uri` is set to the
  /// fixed production callback URL so that the server can mediate the loopback
  /// redirect and prevent open‑redirect abuse.
  String oauthAuthorizeUrl({
    required String state,
    String? redirectUrl,
    bool useServerCallback = false,
  }) {
    final redirect = Uri.encodeComponent(
      useServerCallback
          ? 'https://gitchat-server.080bei018.workers.dev/auth/github/callback'
          : (redirectUrl ?? oauthRedirectUrl),
    );
    return '$githubAuthorizeUrl?client_id=$githubClientId'
        '&redirect_uri=$redirect'
        '&scope=read%3Auser%20user%3Aemail%20repo%20notifications%20workflow'
        '&state=${Uri.encodeComponent(state)}';
  }

  /// Kept for callers that only need the legacy shape.
  String get oauthAuthorizeUrlLegacy =>
      oauthAuthorizeUrl(state: 'gitchat');

  String get wsCallUrl => '${apiBaseUrl.replaceFirst('http', 'ws')}/ws/call';

  /// Fixed GitHub OAuth callback URL mediated through the Cloudflare Worker.
  /// Used when [useServerCallback] is true in [oauthAuthorizeUrl].
  String get serverOAuthCallbackUrl =>
      'https://gitchat-server.080bei018.workers.dev/auth/github/callback';
}
