// apps/client/lib/features/di/providers.dart
import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/api/dio_client.dart';
import '../../core/config/app_config.dart';
import '../../core/network/doh_resolver.dart';
import '../../core/security/runtime_integrity_service.dart'
    show applySecureFlag;
import '../../core/security/secure_session_store.dart';

import '../../core/notifications/push_notification_service.dart'
    show kFcmTokenPrefsKey;
import 'message_providers.dart' show chatRepositoryProvider;
import '../../core/utils/github_avatar_url.dart';
import '../auth/auth_service.dart';
import '../auth/models/user.dart';

export '../../core/security/secure_session_store.dart' show SecureSessionStore;

/// Hardware-backed (Android Keystore) session-token store. Overridden
/// in main() with a preloaded+migrated instance.
final secureSessionStoreProvider = Provider<SecureSessionStore>((ref) {
  final store = SecureSessionStore();
  unawaited(store.load());
  return store;
});

// ── App configuration ──────────────────────────────────────────────────

final appConfigProvider = Provider<AppConfig>((ref) => AppConfig.instance);

/// Media item for post image display.
class PostMediaItem {
  const PostMediaItem({
    required this.url,
    this.caption,
    this.type = 'image',
    this.width,
    this.height,
  });
  final String url;
  final String? caption;
  final String type;
  final int? width;
  final int? height;

  factory PostMediaItem.fromJson(Map<String, dynamic> json) => PostMediaItem(
        url: (json['url'] ?? json['media_url'] ?? json['image_url'] ?? '')
            .toString(),
        caption: (json['caption'] ?? json['alt'])?.toString(),
        type: (json['type'] ?? json['media_type'] ?? 'image').toString(),
        width: (json['width'] as num?)?.toInt(),
        height: (json['height'] as num?)?.toInt(),
      );

  Map<String, dynamic> toJson() => {
        'url': url,
        if (caption != null) 'caption': caption,
        'type': type,
        if (width != null) 'width': width,
        if (height != null) 'height': height,
      };
}

/// Always overridden in `main()` with the pre-loaded instance.
final sharedPreferencesProvider = Provider<SharedPreferences>((ref) {
  throw UnimplementedError(
      'sharedPreferencesProvider must be overridden in main()');
});

// ── HTTP client ────────────────────────────────────────────────────────

/// Legacy login-screen override key, cleared on startup (see below).
const String _staleServerUrlOverrideKey = 'server_url_override';

final dioClientProvider = Provider<DioClient>((ref) {
  // Persisted-session fallbacks, consulted per request when AuthNotifier
  // has not (yet) pushed in-memory credentials into the client. This is
  // what guarantees Explore mutations always carry the Bearer JWT.
  String? persisted(String key) {
    // Secrets resolve from the Keystore-backed store first; plaintext
    // SharedPreferences is only a pre-migration fallback.
    try {
      final secure = ref.read(secureSessionStoreProvider).cached(key);
      if (secure != null && secure.isNotEmpty) return secure;
    } on Object catch (_) {}
    try {
      final prefs = ref.read(sharedPreferencesProvider);
      // Presence of a stored access_token is sufficient: gating on
      // auth_kind=='github' dropped the JWT for dev-token sessions and
      // every Explore mutation then went out unauthenticated (401).
      final value = prefs.getString(key)?.trim();
      return (value == null || value.isEmpty) ? null : value;
    } on Object catch (_) {
      return null;
    }
  }

  // The production base URL is fixed. Clear any stale custom-URL
  // override persisted by older tester builds so installs can never be
  // wedged on a bad URL; the silent DoH fallback handles ISP blocks.
  try {
    final prefs = ref.read(sharedPreferencesProvider);
    if (prefs.containsKey(_staleServerUrlOverrideKey)) {
      unawaited(prefs.remove(_staleServerUrlOverrideKey));
    }
  } on Object catch (_) {
    // SharedPreferences not ready (tests): default URL still applies.
  }

  // Shared singleton DoH resolver with SharedPreferences persistence:
  // resolved edge IPs survive restarts (10-minute TTL), so cold starts
  // skip DNS entirely on networks where a previous resolution succeeded.
  DohResolver? dohResolver;
  try {
    dohResolver = createDefaultDohResolver()
      ..attachPersistence(ref.read(sharedPreferencesProvider));
  } on Object catch (_) {
    dohResolver = null; // Tests without prefs: in-memory singleton only.
  }

  return DioClient(
    baseUrl: AppConfig.apiBaseUrl,
    tokenResolver: () => persisted('access_token'),
    usernameResolver: () => persisted('username'),
    dohResolver: dohResolver,
  );
});

/// OAuth access token returned by the Worker during /auth/github exchange.
/// Saved in `SharedPreferences` under key `github_access_token` and used by
/// `githubApiDioProvider` for every `api.github.com` request, raising the
/// public rate limit from 60/hr to 5,000/hr.
final githubAccessTokenProvider = Provider<String?>((ref) {
  final prefs = ref.watch(sharedPreferencesProvider);
  // Keystore-backed copy wins; plaintext prefs is the legacy fallback.
  final store = ref.watch(secureSessionStoreProvider);
  // Hydrated OAuth token (from GET /auth/me) wins; manual PAT is fallback.
  for (final key in const <String>[
    'github_access_token',
    'github_backup_token'
  ]) {
    final secure = store.cached(key)?.trim();
    if (secure != null && secure.isNotEmpty) return secure;
    final value = prefs.getString(key)?.trim();
    if (value != null && value.isNotEmpty) return value;
  }
  return null;
});

/// Authenticated Dio client that automatically attaches
/// `Authorization: Bearer <github_access_token>` and
/// `Accept: application/vnd.github+json` on every `api.github.com` request.
/// When no token is present it falls back to the unauthenticated client
/// (same options as before, without the Bearer header).
final githubApiDioProvider = Provider<Dio>((ref) {
  final dio = Dio(BaseOptions(
    baseUrl: 'https://api.github.com',
    connectTimeout: const Duration(seconds: 10),
    receiveTimeout: const Duration(seconds: 15),
    headers: const <String, String>{
      'User-Agent': 'GitChat',
      'Accept': 'application/vnd.github+json',
      'X-GitHub-Api-Version': '2022-11-28',
    },
  ));
  // Resolve the signed-in user's GitHub token per request so a token
  // hydrated after startup (GET /auth/me) or a newly saved PAT applies
  // immediately, without rebuilding every consumer's Dio.
  dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (options, handler) {
        try {
          final prefs = ref.read(sharedPreferencesProvider);
          String? token;
          for (final key in const <String>[
            'github_access_token',
            'github_backup_token',
          ]) {
            final secure =
                ref.read(secureSessionStoreProvider).cached(key)?.trim();
            if (secure != null && secure.isNotEmpty) {
              token = secure;
              break;
            }
            final value = prefs.getString(key)?.trim();
            if (value != null && value.isNotEmpty) {
              token = value;
              break;
            }
          }
          if (token != null) {
            options.headers['Authorization'] = 'Bearer $token';
          }
          options.headers['Accept'] = 'application/vnd.github+json';
          options.headers['X-GitHub-Api-Version'] = '2022-11-28';
        } on Object catch (_) {
          // Never let token resolution break a request.
        }
        handler.next(options);
      },
    ),
  );
  return dio;
});

/// Optional local GitHub token (the one saved in Settings → Backups). It is
/// used for direct unauthenticated calls so public API rate limits do not hide a
/// user's repositories and following list when no authenticated token is present.
final githubPatProvider = Provider<String?>((ref) {
  final value = ref
      .watch(sharedPreferencesProvider)
      .getString('github_backup_token')
      ?.trim();
  return (value == null || value.isEmpty) ? null : value;
});

final authServiceProvider = Provider<AuthService>((ref) {
  return AuthService(
      ref.watch(dioClientProvider), ref.watch(appConfigProvider));
});

// ── Auth ───────────────────────────────────────────────────────────────

enum AuthStatus { unknown, unauthenticated, authenticated, loading }

class AuthState {
  const AuthState({
    this.status = AuthStatus.unknown,
    this.user,
    this.accessToken,
    this.error,
  });

  final AuthStatus status;
  final User? user;
  final String? accessToken;
  final String? error;

  bool get isAuthenticated =>
      status == AuthStatus.authenticated && user != null;

  AuthState copyWith({
    AuthStatus? status,
    User? user,
    String? accessToken,
    String? error,
    bool clearError = false,
    bool clearUser = false,
    bool clearToken = false,
  }) =>
      AuthState(
        status: status ?? this.status,
        user: clearUser ? null : (user ?? this.user),
        accessToken: clearToken ? null : (accessToken ?? this.accessToken),
        error: clearError ? null : (error ?? this.error),
      );
}

class AuthNotifier extends StateNotifier<AuthState> {
  AuthNotifier(this._authService, this._prefs, this._client,
      {SecureSessionStore? secureStore})
      : _secureStore = secureStore ?? SecureSessionStore(),
        super(const AuthState(status: AuthStatus.loading)) {
    // Single wiring point: any 401 from gitchat-server expires the local
    // session (see DioClient.onUnauthorized) instead of raw error walls.
    _client.onUnauthorized = () => unawaited(expireSession());
    _restore();
  }

  bool _expireInFlight = false;

  /// Clears the persisted JWT session after a server 401 (expired token /
  /// rotated JWT secret) and surfaces a sign-in prompt. Idempotent and a
  /// no-op when already signed out, so concurrent 401s fire it once.
  Future<void> expireSession() async {
    if (_expireInFlight || state.status != AuthStatus.authenticated) return;
    _expireInFlight = true;
    try {
      for (final key in <String>[
        _tokenKey,
        _usernameKey,
        _avatarKey,
        _kindKey,
        _githubIdKey,
        _nodeIdKey,
        _publicKeyKey,
        _mlkemKey,
      ]) {
        await _prefs.remove(key);
      }
      _client.setCredentials();
      state = const AuthState(
        status: AuthStatus.unauthenticated,
        error: 'Session expired — please sign in with GitHub again',
      );
    } finally {
      _expireInFlight = false;
    }
  }

  final AuthService _authService;
  final SharedPreferences _prefs;
  final DioClient _client;
  final SecureSessionStore _secureStore;

  static const _tokenKey = 'access_token';
  static const _usernameKey = 'username';
  static const _avatarKey = 'avatar_url';
  static const _kindKey = 'auth_kind';
  static const _githubIdKey = 'github_id';
  static const _nodeIdKey = 'iroh_node_id';
  static const _publicKeyKey = 'public_key';
  static const _mlkemKey = 'mlkem768_public_key_b64';

  void _restore() {
    final token = _secureStore.cached(_tokenKey) ?? _prefs.getString(_tokenKey);
    final username = _prefs.getString(_usernameKey);
    final kind = _prefs.getString(_kindKey);

    // A dev session is only ever entered explicitly through the switcher.
    // Never auto-restore it on a normal launch (production or debug).
    if (token == null || username == null || kind != 'github') {
      _client.setCredentials();
      state = const AuthState(status: AuthStatus.unauthenticated);
      return;
    }
    final user = User(
      githubId: _prefs.getInt(_githubIdKey) ?? 0,
      username: username,
      avatarUrl: _prefs.getString(_avatarKey) ?? '',
      irohNodeId: _prefs.getString(_nodeIdKey) ?? '',
      publicKey: _prefs.getString(_publicKeyKey) ?? '',
      mlkem768PublicKeyB64: _prefs.getString(_mlkemKey) ?? '',
    );
    _client.setCredentials(token: token, username: username);
    state = AuthState(
      status: AuthStatus.authenticated,
      accessToken: token,
      user: user,
    );
    unawaited(_hydrateGitHubToken());
  }

  /// Fetches the user's stored GitHub OAuth token from the Worker
  /// (GET /auth/me, JWT-authenticated) and persists it locally so direct
  /// api.github.com calls are authenticated even on cold start. Best
  /// effort: failures leave any existing PAT/hydrated token untouched.
  Future<void> _hydrateGitHubToken() async {
    try {
      final response = await _client.get<Map<String, dynamic>>('/auth/me');
      final token = (response.data?['github_access_token'] as String?)?.trim();
      if (token != null && token.isNotEmpty) {
        await _secureStore.set('github_access_token', token);
        await _prefs.setString('github_access_token', token);
      }
      // Hydrate our own Chat Status (separate from GitHub profile status).
      final chatStatus = response.data?['chat_status'];
      final me = state.user?.username ?? '';
      if (chatStatus is Map && me.isNotEmpty) {
        await _prefs.setString(
          'chat_status_${me.toLowerCase()}',
          jsonEncode(<String, dynamic>{
            'preset': chatStatus['preset'] ?? 'available',
            'emoji': chatStatus['emoji'] ?? '',
            'text': chatStatus['text'] ?? '',
          }),
        );
      }
    } on Object catch (_) {
      // Offline or missing token: PAT fallback still applies.
    }
  }

  Future<void> signInWithGitHub() async {
    state = state.copyWith(status: AuthStatus.loading, clearError: true);
    try {
      final result = await _authService.signInWithGitHub();
      await _persist(result.user, result.token, 'github');
      _client.setCredentials(
        token: result.token,
        username: result.user.username,
      );
      state = AuthState(
        status: AuthStatus.authenticated,
        user: result.user,
        accessToken: result.token,
      );
      unawaited(_hydrateGitHubToken());
    } on Object catch (e) {
      _client.setCredentials();
      state = state.copyWith(
        status: AuthStatus.unauthenticated,
        clearToken: true,
        clearUser: true,
        error: e.toString().replaceFirst('Exception: ', ''),
      );
    }
  }

  Future<void> signInAsDev(String username) async {
    if (!kDebugMode && !AppConfig.enableDevAccounts) {
      throw StateError('Dev accounts are disabled in this build');
    }
    final clean = username.trim().isEmpty ? 'devuser' : username.trim();
    final user = User(githubId: 999999, username: clean);
    final token = 'dev-token-${DateTime.now().microsecondsSinceEpoch}';
    await _persist(user, token, 'dev');
    _client.setCredentials(token: token, username: clean);
    state = AuthState(
      status: AuthStatus.authenticated,
      user: user,
      accessToken: token,
    );
  }

  Future<void> _persist(User user, String token, String kind) async {
    await _secureStore.set(_tokenKey, token);
    await _prefs.setString(_tokenKey, token);
    await _prefs.setString(_usernameKey, user.username);
    await _prefs.setString(_avatarKey, user.avatarUrl);
    await _prefs.setString(_kindKey, kind);
    await _prefs.setInt(_githubIdKey, user.githubId);
    await _prefs.setString(_nodeIdKey, user.irohNodeId);
    await _prefs.setString(_publicKeyKey, user.publicKey);
    await _prefs.setString(_mlkemKey, user.mlkem768PublicKeyB64);
  }

  Future<void> signOut() async {
    // Deregister the FCM token before credentials are cleared so the
    // next user on this device does not inherit our pushes.
    try {
      final fcmToken = _prefs.getString(kFcmTokenPrefsKey);
      if (fcmToken != null && fcmToken.isNotEmpty) {
        await _client.delete<dynamic>(
          '/devices/token',
          data: {'token': fcmToken},
        );
      }
      await _prefs.remove(kFcmTokenPrefsKey);
    } catch (_) {
      // Best-effort: sign-out must never fail on push cleanup.
    }
    await _secureStore.delete(_tokenKey);
    await _secureStore.delete('github_access_token');
    await _secureStore.delete('github_backup_token');
    for (final key in <String>[
      _tokenKey,
      _usernameKey,
      _avatarKey,
      _kindKey,
      _githubIdKey,
      _nodeIdKey,
      _publicKeyKey,
      _mlkemKey,
      'github_backup_token',
      'github_access_token',
      'oauth_state',
    ]) {
      await _prefs.remove(key);
    }
    _client.setCredentials();
    await AuthService.clearDanglingCalls();
    state = const AuthState(status: AuthStatus.unauthenticated);
  }
}

final authNotifierProvider =
    StateNotifierProvider<AuthNotifier, AuthState>((ref) {
  final client = ref.watch(dioClientProvider);
  return AuthNotifier(
    ref.watch(authServiceProvider),
    ref.watch(sharedPreferencesProvider),
    client,
    secureStore: ref.watch(secureSessionStoreProvider),
  );
});

/// Visible only in debug/dev builds or with ENABLE_DEV_ACCOUNTS=true.
final devAccountsProvider = Provider<List<String>>((ref) {
  if (!kDebugMode && !AppConfig.enableDevAccounts) return const <String>[];
  return <String>[
    ...AppConfig.devAccounts,
    AppConfig.randomDevAccount(),
  ];
});

// ── Settings & theme ───────────────────────────────────────────────────

class SettingsState {
  const SettingsState({
    this.isDarkMode = true,
    this.autoConnectP2P = true,
    this.backupProvider,
    this.blockScreenshots = false,
    this.hideMessagePreview = false,
  });

  final bool isDarkMode;
  final bool autoConnectP2P;
  final String? backupProvider;

  /// FLAG_SECURE app-wide (blocks screenshots/recording + recents cover).
  final bool blockScreenshots;

  /// Notifications show 'New encrypted message' instead of sender text.
  final bool hideMessagePreview;

  SettingsState copyWith({
    bool? isDarkMode,
    bool? autoConnectP2P,
    String? backupProvider,
    bool? blockScreenshots,
    bool? hideMessagePreview,
  }) =>
      SettingsState(
        isDarkMode: isDarkMode ?? this.isDarkMode,
        autoConnectP2P: autoConnectP2P ?? this.autoConnectP2P,
        backupProvider: backupProvider ?? this.backupProvider,
        blockScreenshots: blockScreenshots ?? this.blockScreenshots,
        hideMessagePreview: hideMessagePreview ?? this.hideMessagePreview,
      );
}

class SettingsNotifier extends StateNotifier<SettingsState> {
  SettingsNotifier(this._prefs) : super(const SettingsState()) {
    state = SettingsState(
      isDarkMode: _prefs.getBool('is_dark_mode') ?? true,
      autoConnectP2P: _prefs.getBool('auto_connect_p2p') ?? true,
      backupProvider: _prefs.getString('backup_provider'),
      blockScreenshots: _prefs.getBool('block_screenshots') ?? false,
      hideMessagePreview: _prefs.getBool('hide_message_preview') ?? false,
    );
  }

  final SharedPreferences _prefs;

  Future<void> setDarkMode(bool value) async {
    await _prefs.setBool('is_dark_mode', value);
    state = state.copyWith(isDarkMode: value);
  }

  Future<void> setAutoConnectP2P(bool value) async {
    await _prefs.setBool('auto_connect_p2p', value);
    state = state.copyWith(autoConnectP2P: value);
  }

  Future<void> setBlockScreenshots(bool value) async {
    await _prefs.setBool('block_screenshots', value);
    state = state.copyWith(blockScreenshots: value);
    await applySecureFlag(value);
  }

  Future<void> setHideMessagePreview(bool value) async {
    await _prefs.setBool('hide_message_preview', value);
    state = state.copyWith(hideMessagePreview: value);
  }

  Future<void> setBackupProvider(String? provider) async {
    if (provider == null) {
      await _prefs.remove('backup_provider');
    } else {
      await _prefs.setString('backup_provider', provider);
    }
    state = state.copyWith(backupProvider: provider);
  }
}

final settingsNotifierProvider =
    StateNotifierProvider<SettingsNotifier, SettingsState>((ref) {
  return SettingsNotifier(ref.watch(sharedPreferencesProvider));
});

final themeModeProvider = Provider<ThemeMode>((ref) {
  return ref.watch(settingsNotifierProvider).isDarkMode
      ? ThemeMode.dark
      : ThemeMode.light;
});

// ── P2P status (placeholder until the Rust engine lands) ───────────────

class P2PStatus {
  const P2PStatus({this.isOnline = false, this.nodeId, this.error});
  final bool isOnline;
  final String? nodeId;
  final String? error;
}

final p2pStatusProvider = Provider<P2PStatus>((ref) => const P2PStatus());

/// Placeholder until conversations are loaded from Drift in the next phase.
final unreadMessagesProvider = Provider<int>((ref) => 2);

// ── Explore feed ───────────────────────────────────────────────────────

class LinkMeta {
  const LinkMeta({
    required this.url,
    required this.title,
    this.description,
    this.imageUrl,
  });

  final String url;
  final String title;
  final String? description;
  final String? imageUrl;

  factory LinkMeta.fromJson(Map<String, dynamic> json) => LinkMeta(
        url: json['url'] as String? ?? '',
        title: json['title'] as String? ?? '',
        description: json['description'] as String?,
        imageUrl: json['image_url'] as String?,
      );

  Map<String, dynamic> toJson() => {
        'url': url,
        'title': title,
        if (description != null) 'description': description,
        if (imageUrl != null) 'image_url': imageUrl,
      };
}

List<PostMediaItem> _parsePostMedia(dynamic raw) {
  final out = <PostMediaItem>[];
  void addEntry(dynamic entry) {
    if (entry is Map) {
      final item = PostMediaItem.fromJson(entry.cast<String, dynamic>());
      if (item.url.trim().isNotEmpty) out.add(item);
    } else if (entry is String) {
      final url = entry.trim();
      if (url.isEmpty) return;
      final lower = url.toLowerCase();
      final isGif = lower.startsWith('data:image/gif') ||
          (Uri.tryParse(url)?.path.toLowerCase().endsWith('.gif') ?? false);
      out.add(PostMediaItem(url: url, type: isGif ? 'gif' : 'image'));
    }
  }

  if (raw is List) {
    for (final entry in raw) {
      addEntry(entry);
    }
  } else if (raw is Map) {
    addEntry(raw);
  } else if (raw is String) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return const <PostMediaItem>[];
    if (trimmed.startsWith('[') || trimmed.startsWith('{')) {
      try {
        final decoded = jsonDecode(trimmed);
        if (decoded is List || decoded is Map) return _parsePostMedia(decoded);
      } on Object {
        // Not JSON: fall through to delimiter parsing below.
      }
    }
    for (final chunk in trimmed.split(RegExp(r'[\n|]+'))) {
      // Split on commas only when the next token starts a URL/data URI/path;
      // data URIs contain a comma before their base64 payload and must stay
      // intact. Supports comma-, newline-, and pipe-delimited media lists.
      final parts =
          chunk.trim().split(RegExp(r',\s*(?=(?:https?://|data:|/))'));
      for (final part in parts) {
        addEntry(part);
      }
    }
  }
  return out;
}

class ExplorePost {
  const ExplorePost({
    required this.id,
    required this.authorUsername,
    required this.content,
    required this.createdAt,
    this.authorId,
    this.imageUrl,
    this.gifUrl,
    this.media = const <PostMediaItem>[],
    this.linkMeta,
    this.likesCount = 0,
    this.commentsCount = 0,
    this.isLiked = false,
    this.savedByMe = false,
  });

  final String id;
  final String? authorId;
  final String authorUsername;

  /// GitHub login of the author (server alias of [authorUsername]).
  String get authorLogin => authorUsername;

  /// True when [login]/[userId] identify this post's author. Login is
  /// compared case-insensitively; id must match exactly.
  bool isAuthoredBy({String? userId, String? login}) {
    if (userId != null &&
        userId.isNotEmpty &&
        userId != '0' &&
        authorId != null &&
        authorId == userId) {
      return true;
    }
    if (login != null &&
        login.isNotEmpty &&
        authorUsername.toLowerCase() == login.toLowerCase()) {
      return true;
    }
    // Legacy rows may carry the login in author_id.
    if (login != null &&
        login.isNotEmpty &&
        (authorId ?? '').toLowerCase() == login.toLowerCase()) {
      return true;
    }
    return false;
  }

  final String content;
  final DateTime createdAt;
  final String? imageUrl;
  final String? gifUrl;
  final List<PostMediaItem> media;
  final LinkMeta? linkMeta;
  final int likesCount;
  final int commentsCount;
  final bool isLiked;
  final bool savedByMe;

  /// Ordered media for rendering/uploading, falling back to legacy single
  /// `imageUrl` / `gifUrl` fields when no explicit media list is present.
  List<PostMediaItem> get effectiveMedia {
    if (media.isNotEmpty) return media;
    final out = <PostMediaItem>[];
    final image = imageUrl?.trim();
    if (image != null && image.isNotEmpty) {
      out.add(PostMediaItem(url: image, type: 'image'));
    }
    final gif = gifUrl?.trim();
    if (gif != null && gif.isNotEmpty) {
      out.add(PostMediaItem(url: gif, type: 'gif'));
    }
    return out;
  }

  factory ExplorePost.fromJson(Map<String, dynamic> json) {
    final mediaType = json['media_type'] as String?;
    final mediaUrl = (json['media_url'] as String?) ??
        (json['image_url'] as String?) ??
        (json['gif_url'] as String?);
    final imageUrl = json['image_url'] as String? ??
        (mediaType == 'photo' ? mediaUrl : null);
    final gifUrl =
        json['gif_url'] as String? ?? (mediaType == 'gif' ? mediaUrl : null);
    final parsedMedia = _parsePostMedia(json['media'] ??
        json['media_urls'] ??
        json['mediaUrls'] ??
        json['images'] ??
        json['attachments']);
    final fallbackMedia = <PostMediaItem>[
      if (imageUrl != null && imageUrl.trim().isNotEmpty)
        PostMediaItem(url: imageUrl.trim(), type: 'image'),
      if (gifUrl != null && gifUrl.trim().isNotEmpty)
        PostMediaItem(url: gifUrl.trim(), type: 'gif'),
    ];
    return ExplorePost(
      id: json['id'] as String? ?? '',
      authorId: (json['author_id'] ?? json['authorId'])?.toString(),
      authorUsername: json['author_username'] as String? ??
          json['authorUsername'] as String? ??
          json['username'] as String? ??
          '',
      content: json['content'] as String? ?? json['body'] as String? ?? '',
      imageUrl: imageUrl,
      gifUrl: gifUrl,
      media: parsedMedia.isNotEmpty ? parsedMedia : fallbackMedia,
      linkMeta: json['link_meta'] != null
          ? LinkMeta.fromJson(
              (json['link_meta'] as Map).cast<String, dynamic>())
          : json['link_json'] is Map
              ? LinkMeta.fromJson(
                  (json['link_json'] as Map).cast<String, dynamic>())
              : (json['link_url'] is String &&
                      (json['link_url'] as String).isNotEmpty)
                  ? LinkMeta(
                      url: json['link_url'] as String,
                      title: json['link_url'] as String,
                    )
                  : null,
      likesCount: _asInt(
          json['likes_count'] ?? json['like_count'] ?? json['likesCount']),
      commentsCount: _asInt(json['comments_count'] ??
          json['comment_count'] ??
          json['commentsCount']),
      isLiked: (json['is_liked'] ??
              json['liked_by_me'] ??
              json['likedByMe'] ??
              json['liked']) ==
          true,
      savedByMe: (json['saved_by_me'] ?? json['savedByMe']) == true,
      createdAt: _parseCreatedAt(
        json['created_at'] ?? json['createdAt'] ?? json['createdAt'],
      ),
    );
  }

  static DateTime _parseCreatedAt(dynamic value) {
    if (value == null) return DateTime.now();
    if (value is String) {
      if (value.isEmpty) return DateTime.now();
      try {
        final parsed = DateTime.parse(value);
        return parsed;
      } on Object {
        return DateTime.now();
      }
    }
    if (value is num) {
      final ms = value.toInt();
      // Treat values < 1e12 as seconds (epoch seconds), >= 1e12 as milliseconds
      final isSeconds = ms < 1000000000000;
      return DateTime.fromMillisecondsSinceEpoch(isSeconds ? ms * 1000 : ms);
    }
    return DateTime.now();
  }

  ExplorePost copyWith({
    int? likesCount,
    int? commentsCount,
    bool? isLiked,
    bool? savedByMe,
  }) =>
      ExplorePost(
        id: id,
        authorId: authorId,
        authorUsername: authorUsername,
        content: content,
        createdAt: createdAt,
        imageUrl: imageUrl,
        gifUrl: gifUrl,
        media: media,
        linkMeta: linkMeta,
        likesCount: likesCount ?? this.likesCount,
        commentsCount: commentsCount ?? this.commentsCount,
        isLiked: isLiked ?? this.isLiked,
        savedByMe: savedByMe ?? this.savedByMe,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        if (authorId != null) 'author_id': authorId,
        'author_username': authorUsername,
        'content': content,
        'created_at': createdAt.toIso8601String(),
        if (imageUrl != null) 'image_url': imageUrl,
        if (gifUrl != null) 'gif_url': gifUrl,
        if (media.isNotEmpty) 'media': media.map((m) => m.toJson()).toList(),
        if (linkMeta != null) 'link_meta': linkMeta!.toJson(),
        'likes_count': likesCount,
        'comments_count': commentsCount,
        'is_liked': isLiked,
        'saved_by_me': savedByMe,
      };
}

class PostComment {
  const PostComment({
    required this.id,
    required this.postId,
    required this.authorUsername,
    required this.content,
    required this.createdAt,
    this.mediaUrl,
    this.mediaType,
    this.mediaName,
  });

  final String id;
  final String postId;
  final String authorUsername;
  final String content;
  final DateTime createdAt;

  /// Optional attachment: `/media/<id>` (server upload), an absolute
  /// image/GIF URL, or a downloadable file URL. Null for plain comments.
  final String? mediaUrl;

  /// `'image' | 'gif' | 'file'` (legacy `'photo'` normalizes to image).
  final String? mediaType;
  final String? mediaName;

  bool get hasImageMedia =>
      mediaUrl != null &&
      mediaUrl!.isNotEmpty &&
      (mediaType == 'image' || mediaType == 'gif' || mediaType == 'photo');
  bool get hasFileMedia =>
      mediaUrl != null && mediaUrl!.isNotEmpty && !hasImageMedia;

  factory PostComment.fromJson(Map<String, dynamic> json) {
    final rawType = (json['media_type'] ?? json['mediaType']) as String?;
    return PostComment(
      id: json['id'] as String? ?? '',
      postId: json['post_id'] as String? ?? '',
      authorUsername: json['author_username'] as String? ??
          json['authorUsername'] as String? ??
          '',
      content: json['content'] as String? ?? json['body'] as String? ?? '',
      mediaUrl: (json['media_url'] ?? json['mediaUrl']) as String?,
      mediaType: rawType == 'photo' ? 'image' : rawType,
      mediaName: (json['media_name'] ?? json['mediaName']) as String?,
      createdAt:
          ExplorePost._parseCreatedAt(json['created_at'] ?? json['createdAt']),
    );
  }
}

/// Resolve a server-relative media path (`/media/<id>`) against the API
/// base URL; absolute/data URLs pass through unchanged.
String resolveServerMediaUrl(String url) {
  final trimmed = url.trim();
  if (trimmed.isEmpty ||
      trimmed.startsWith('http://') ||
      trimmed.startsWith('https://') ||
      trimmed.startsWith('data:')) {
    return trimmed;
  }
  if (trimmed.startsWith('/')) return '${AppConfig.apiBaseUrl}$trimmed';
  return '${AppConfig.apiBaseUrl}/$trimmed';
}

class ExploreFeedState {
  const ExploreFeedState({
    this.posts = const [],
    this.isLoading = false,
    this.isPublishing = false,
    this.hasMore = false,
    this.error,
  });

  final List<ExplorePost> posts;
  final bool isLoading;
  final bool isPublishing;
  final bool hasMore;
  final String? error;

  ExploreFeedState copyWith({
    List<ExplorePost>? posts,
    bool? isLoading,
    bool? isPublishing,
    bool? hasMore,
    String? error,
    bool clearError = false,
  }) =>
      ExploreFeedState(
        posts: posts ?? this.posts,
        isLoading: isLoading ?? this.isLoading,
        isPublishing: isPublishing ?? this.isPublishing,
        hasMore: hasMore ?? this.hasMore,
        error: clearError ? null : (error ?? this.error),
      );
}

class ExploreFeedNotifier extends StateNotifier<ExploreFeedState> {
  // Cache-first: seed from the persisted snapshot so Explore renders
  // posts on frame 1 with no spinner, then refresh silently.
  ExploreFeedNotifier(this._client, this._ref)
      : super(ExploreFeedState(
          posts: _mergePosts(_readPosts(_ref.read(sharedPreferencesProvider))),
        )) {
    fetchFeed();
  }

  final DioClient _client;
  final Ref _ref;

  static const _localPostsKey = 'local_explore_posts_v1';
  static const _seedPostIds = <String>{
    'post-octocat',
    'post-sindresorhus',
    'post-gaearon',
  };

  String get _username =>
      _ref.read(authNotifierProvider).user?.username ?? 'devuser';

  static List<ExplorePost> _readPosts(SharedPreferences prefs) {
    final raw = prefs.getString(_localPostsKey);
    if (raw == null || raw.isEmpty) return const <ExplorePost>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const <ExplorePost>[];
      return decoded
          .whereType<Map>()
          .map((e) => ExplorePost.fromJson(Map<String, dynamic>.from(e)))
          .where((post) => post.id.isNotEmpty && post.content.isNotEmpty)
          .toList();
    } on Object {
      return const <ExplorePost>[];
    }
  }

  List<ExplorePost> _readLocalPosts() =>
      _readPosts(_ref.read(sharedPreferencesProvider));

  Future<void> _persistLocalPosts(List<ExplorePost> posts) async {
    await _ref.read(sharedPreferencesProvider).setString(
          _localPostsKey,
          jsonEncode(posts.map((post) => post.toJson()).toList()),
        );
  }

  static List<ExplorePost> _mergePosts(Iterable<ExplorePost> posts) {
    final seen = <String>{};
    final merged = <ExplorePost>[];
    for (final post in posts) {
      if (post.id.isEmpty || _seedPostIds.contains(post.id)) continue;
      if (!seen.add(post.id)) continue;
      merged.add(post);
    }
    return merged;
  }

  Future<void> fetchFeed({bool refresh = false}) async {
    if (state.isLoading) return;
    // Silent refresh when cached posts are already on screen; only show
    // the loading state on a genuinely empty first load.
    if (state.posts.isEmpty) {
      state = state.copyWith(isLoading: true, clearError: true);
    }
    try {
      final response = await _client.get<Map<String, dynamic>>(
        '/explore/posts',
        queryParameters: {'username': _username, 'limit': 20},
      );
      final raw = (response.data?['posts'] as List?) ?? const [];
      final posts = raw
          .whereType<Map>()
          .map((e) => ExplorePost.fromJson(e.cast<String, dynamic>()))
          .toList();
      final localPosts = _readLocalPosts();
      // Server rows win on overlap: counts/liked flags are authoritative
      // in D1, so a stale cached snapshot must never shadow them (that
      // merge order was resetting optimistic likes to 0 on reload).
      // Local-only rows (outside the server window) keep their place
      // after the server page instead of vanishing.
      final serverIds = posts.map((p) => p.id).toSet();
      final merged = _mergePosts([
        ...posts,
        ...state.posts.where((p) => !serverIds.contains(p.id)),
        ...localPosts.where((p) => !serverIds.contains(p.id)),
      ]);
      state = state.copyWith(
        posts: merged,
        isLoading: false,
        hasMore: posts.length >= 20,
      );
      // Persist snapshot for instant cache-first render next launch.
      unawaited(_persistLocalPosts(merged));
      unawaited(_persistSavedIds());
    } on Object catch (e) {
      final localPosts = _readLocalPosts();
      state = state.copyWith(
        posts: _mergePosts([...localPosts, ...state.posts]),
        isLoading: false,
        error: describeApiError(e),
      );
    }
  }

  Future<ExplorePost?> createPost({
    required String content,
    String? imageUrl,
    String? gifUrl,
    List<PostMediaItem>? media,
    LinkMeta? link,
  }) async {
    final explicitMedia = <PostMediaItem>[
      for (final item in media ?? const <PostMediaItem>[])
        if (item.url.trim().isNotEmpty)
          PostMediaItem(
            url: item.url.trim(),
            caption: item.caption,
            type: item.type.toLowerCase() == 'gif' ? 'gif' : 'image',
            width: item.width,
            height: item.height,
          ),
    ].take(10).toList();
    final normalizedMedia = explicitMedia.isNotEmpty
        ? explicitMedia
        : <PostMediaItem>[
            if (imageUrl != null && imageUrl.trim().isNotEmpty)
              PostMediaItem(url: imageUrl.trim(), type: 'image'),
            if (gifUrl != null && gifUrl.trim().isNotEmpty)
              PostMediaItem(url: gifUrl.trim(), type: 'gif'),
          ];
    String? firstImage;
    String? firstGif;
    for (final item in normalizedMedia) {
      if (item.type == 'gif') {
        firstGif ??= item.url;
      } else {
        firstImage ??= item.url;
      }
    }
    final imgText = imageUrl?.trim();
    if (firstImage == null && imgText != null && imgText.isNotEmpty) {
      firstImage = imgText;
    }
    final gifText = gifUrl?.trim();
    if (firstGif == null && gifText != null && gifText.isNotEmpty) {
      firstGif = gifText;
    }
    final mediaType = firstImage != null
        ? 'photo'
        : firstGif != null
            ? 'gif'
            : link != null
                ? 'link'
                : 'none';
    final primaryMediaUrl = firstImage ?? firstGif;
    state = state.copyWith(isPublishing: true, clearError: true);
    try {
      final response =
          await _client.post<Map<String, dynamic>>('/explore/posts', data: {
        'author_username': _username,
        'body': content,
        'media_type': mediaType,
        if (primaryMediaUrl != null) 'media_url': primaryMediaUrl,
        if (explicitMedia.isNotEmpty)
          'media': [for (final item in explicitMedia) item.toJson()],
        'link_json': link == null
            ? null
            : {
                'url': link.url,
                'title': link.title,
                if (link.description != null) 'description': link.description,
                if (link.imageUrl != null) 'image': link.imageUrl,
              },
        if (link != null) 'link_url': link.url,
      });
      final raw = (response.data?['post'] as Map?)?.cast<String, dynamic>();
      if (raw == null) {
        await fetchFeed(refresh: true);
        return null;
      }
      final post = ExplorePost.fromJson(raw);
      state = state.copyWith(
        posts: [post, ...state.posts.where((item) => item.id != post.id)],
        isPublishing: false,
      );
      final localPosts = _readLocalPosts();
      await _persistLocalPosts([
        post,
        ...localPosts.where((item) => item.id != post.id),
      ]);
      return post;
    } on Object catch (e) {
      state = state.copyWith(isPublishing: false, error: describeApiError(e));
      rethrow;
    }
  }

  Future<void> toggleLike(String postId) async {
    final current = state.posts
        .where((p) => p.id == postId)
        .cast<ExplorePost?>()
        .firstOrNull;
    if (current == null) return;
    final liked = !current.isLiked;
    state = state.copyWith(
      posts: [
        for (final p in state.posts)
          if (p.id == postId)
            p.copyWith(
              isLiked: liked,
              likesCount: p.likesCount + (liked ? 1 : -1),
            )
          else
            p,
      ],
    );
    try {
      final response = await _client.post<Map<String, dynamic>>(
        '/explore/posts/$postId/like',
        data: {'username': _username, 'liked': liked},
      );
      final count = ((response.data?['likes_count'] ??
              response.data?['like_count']) as num?)
          ?.toInt();
      state = state.copyWith(
        posts: [
          for (final p in state.posts)
            if (p.id == postId)
              p.copyWith(
                isLiked: (response.data?['liked'] as bool?) ?? liked,
                likesCount: count ?? p.likesCount,
              )
            else
              p,
        ],
      );
      // Persist the confirmed count so instant cache-first render after
      // a restart shows the server value, not the pre-like snapshot.
      unawaited(_persistLocalPosts(state.posts));
    } on Object catch (e) {
      state = state.copyWith(
        posts: [
          for (final p in state.posts)
            if (p.id == postId)
              p.copyWith(
                isLiked: current.isLiked,
                likesCount: current.likesCount,
              )
            else
              p,
        ],
        error: describeApiError(e),
      );
    }
  }

  /// Upload an attachment (image/GIF/file, base64) to the Worker's
  /// media store and return its `/media/<id>` path for a comment/post.
  Future<String> uploadMedia({
    required String dataBase64,
    required String contentType,
    String? fileName,
  }) async {
    final response = await _client.post<Map<String, dynamic>>(
      '/media/upload',
      data: {
        'dataBase64': dataBase64,
        'contentType': contentType,
        if (fileName != null) 'fileName': fileName,
      },
    );
    final url = response.data?['url'] as String?;
    if (url == null || url.isEmpty) {
      throw StateError('Server did not return a media URL.');
    }
    return url;
  }

  /// Returns the server-created comment so callers can show it instantly
  /// (optimistic overlay) instead of waiting for the comments refetch.
  Future<PostComment?> addComment(
    String postId,
    String content, {
    String? mediaUrl,
    String? mediaType,
    String? mediaName,
  }) async {
    try {
      final response = await _client.post<Map<String, dynamic>>(
        '/explore/posts/$postId/comments',
        data: {
          'author_username': _username,
          'body': content,
          if (mediaUrl != null && mediaUrl.isNotEmpty) 'mediaUrl': mediaUrl,
          if (mediaUrl != null && mediaUrl.isNotEmpty) 'media_url': mediaUrl,
          if (mediaType != null) 'mediaType': mediaType,
          if (mediaType != null) 'media_type': mediaType,
          if (mediaName != null) 'mediaName': mediaName,
          if (mediaName != null) 'media_name': mediaName,
        },
      );
      final rawComment = response.data?['comment'];
      final created = rawComment is Map
          ? PostComment.fromJson(rawComment.cast<String, dynamic>())
          : null;
      final serverCount = ((response.data?['comments_count'] ??
              response.data?['comment_count']) as num?)
          ?.toInt();
      state = state.copyWith(
        posts: [
          for (final p in state.posts)
            if (p.id == postId)
              p.copyWith(commentsCount: serverCount ?? p.commentsCount + 1)
            else
              p,
        ],
      );
      unawaited(_persistLocalPosts(state.posts));
      _ref.invalidate(postCommentsProvider(postId));
      return created;
    } on Object catch (e) {
      state = state.copyWith(error: describeApiError(e));
      rethrow;
    }
  }

  Future<ExplorePost?> editPost(String postId, String content) async {
    final trimmed = content.trim();
    if (trimmed.isEmpty) return null;
    try {
      final response = await _client.patch<Map<String, dynamic>>(
        '/explore/posts/$postId',
        data: {'body': trimmed},
      );
      final raw = (response.data?['post'] as Map?)?.cast<String, dynamic>();
      final edited = raw != null ? ExplorePost.fromJson(raw) : null;
      if (edited != null) {
        state = state.copyWith(posts: [
          for (final p in state.posts) p.id == postId ? edited : p,
        ]);
        unawaited(_persistLocalPosts(state.posts));
      }
      return edited;
    } on Object catch (e) {
      state = state.copyWith(error: describeApiError(e));
      rethrow;
    }
  }

  Future<PostComment?> editComment(
    String postId,
    String commentId,
    String content,
  ) async {
    final trimmed = content.trim();
    if (trimmed.isEmpty) return null;
    try {
      final response = await _client.patch<Map<String, dynamic>>(
        '/explore/posts/$postId/comments/$commentId',
        data: {'body': trimmed},
      );
      final raw = (response.data?['comment'] as Map?)?.cast<String, dynamic>();
      final edited = raw != null ? PostComment.fromJson(raw) : null;
      _ref.invalidate(postCommentsProvider(postId));
      return edited;
    } on Object catch (e) {
      state = state.copyWith(error: describeApiError(e));
      rethrow;
    }
  }

  static const _savedIdsKey = 'saved_post_ids_v1';

  Future<void> _persistSavedIds() async {
    final ids = state.posts.where((p) => p.savedByMe).map((p) => p.id).toList();
    await _ref
        .read(sharedPreferencesProvider)
        .setString(_savedIdsKey, jsonEncode(ids));
  }

  /// Bookmark toggle: optimistic local flip (persisted via the post
  /// snapshot + saved-ids backup), then POST/DELETE on the Worker.
  Future<bool> toggleSave(String postId) async {
    final current = state.posts.where((p) => p.id == postId).firstOrNull;
    final nowSaved = !(current?.savedByMe ?? false);
    if (current != null) {
      state = state.copyWith(posts: [
        for (final p in state.posts)
          p.id == postId ? p.copyWith(savedByMe: nowSaved) : p,
      ]);
      unawaited(_persistLocalPosts(state.posts));
    }
    unawaited(_persistSavedIds());
    try {
      if (nowSaved) {
        await _client.post<Map<String, dynamic>>('/explore/posts/$postId/save');
      } else {
        await _client.delete<dynamic>('/explore/posts/$postId/save');
      }
    } on Object catch (e) {
      if (current != null) {
        state = state.copyWith(posts: [
          for (final p in state.posts)
            p.id == postId ? p.copyWith(savedByMe: current.savedByMe) : p,
        ]);
        unawaited(_persistLocalPosts(state.posts));
        unawaited(_persistSavedIds());
      }
      state = state.copyWith(error: describeApiError(e));
      rethrow;
    }
    _ref.invalidate(savedPostsProvider);
    return nowSaved;
  }

  Future<void> deleteComment(String postId, String commentId) async {
    try {
      final response = await _client.delete<Map<String, dynamic>>(
        '/explore/posts/$postId/comments/$commentId',
      );
      final serverCount = ((response.data?['comments_count'] ??
              response.data?['comment_count']) as num?)
          ?.toInt();
      state = state.copyWith(posts: [
        for (final p in state.posts)
          p.id == postId
              ? p.copyWith(
                  commentsCount: serverCount ??
                      ((response.data?['commentsCount'] as num?)?.toInt() ??
                          (p.commentsCount - 1).clamp(0, 1 << 30)))
              : p,
      ]);
      unawaited(_persistLocalPosts(state.posts));
      _ref.invalidate(postCommentsProvider(postId));
    } on Object catch (e) {
      state = state.copyWith(error: describeApiError(e));
      rethrow;
    }
  }

  Future<void> deletePost(String postId) async {
    final removed = state.posts.where((p) => p.id == postId).toList();
    state = state.copyWith(
      posts: state.posts.where((p) => p.id != postId).toList(),
    );
    await _persistLocalPosts(
      _readLocalPosts().where((p) => p.id != postId).toList(),
    );
    try {
      await _client.delete<dynamic>('/explore/posts/$postId');
    } on Object catch (e) {
      state = state.copyWith(
        posts: [...state.posts, ...removed],
        error: describeApiError(e),
      );
      rethrow;
    }
  }
}

final exploreFeedNotifierProvider =
    StateNotifierProvider<ExploreFeedNotifier, ExploreFeedState>((ref) {
  return ExploreFeedNotifier(ref.watch(dioClientProvider), ref);
});

final postCommentsProvider =
    FutureProvider.family<List<PostComment>, String>((ref, postId) async {
  final client = ref.watch(dioClientProvider);
  final response = await client.get<Map<String, dynamic>>(
    '/explore/posts/$postId/comments',
    queryParameters: {
      'username': ref.read(authNotifierProvider).user?.username
    },
  );
  final raw = (response.data?['comments'] as List?) ?? const [];
  return raw
      .whereType<Map>()
      .map((e) => PostComment.fromJson(e.cast<String, dynamic>()))
      .toList();
});

class PostLike {
  const PostLike({
    required this.userId,
    required this.login,
    this.name = '',
    this.avatarUrl,
    this.createdAt,
  });

  final String userId;
  final String login;
  final String name;
  final String? avatarUrl;
  final DateTime? createdAt;

  factory PostLike.fromJson(Map<String, dynamic> json) => PostLike(
        userId: json['user_id']?.toString() ?? json['userId']?.toString() ?? '',
        login: json['login']?.toString() ?? json['username']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
        avatarUrl: json['avatar_url']?.toString(),
        createdAt: ExplorePost._parseCreatedAt(
            json['created_at'] ?? json['createdAt']),
      );
}

final postLikesProvider =
    FutureProvider.family<List<PostLike>, String>((ref, postId) async {
  final client = ref.watch(dioClientProvider);
  final response = await client.get<Map<String, dynamic>>(
    '/explore/posts/$postId/likes',
  );
  final raw = (response.data?['likes'] as List?) ?? const [];
  return raw
      .whereType<Map>()
      .map((e) => PostLike.fromJson(e.cast<String, dynamic>()))
      .toList();
});

/// Posts saved by the signed-in user (GET /explore/saved).
final savedPostsProvider = FutureProvider<List<ExplorePost>>((ref) async {
  final client = ref.watch(dioClientProvider);
  final response = await client.get<Map<String, dynamic>>('/explore/saved');
  final raw = (response.data?['posts'] as List?) ?? const [];
  return raw
      .whereType<Map>()
      .map((e) => ExplorePost.fromJson(e.cast<String, dynamic>()))
      .toList();
});

final postDetailProvider =
    FutureProvider.family<ExplorePost?, String>((ref, postId) async {
  final client = ref.watch(dioClientProvider);
  final response = await client.get<Map<String, dynamic>>(
    '/explore/posts/$postId',
    queryParameters: {
      'username': ref.read(authNotifierProvider).user?.username
    },
  );
  final raw = (response.data?['post'] as Map?)?.cast<String, dynamic>();
  return raw == null ? null : ExplorePost.fromJson(raw);
});

/// Post + focus-comment context for notification deep links, fetched from
/// `GET /posts/:postId/context?commentId=`. Either side may be absent when
/// the post/comment was deleted ([unavailable] is then true).
class PostContextData {
  const PostContextData({this.unavailable = false, this.post, this.comment});

  final bool unavailable;
  final ExplorePost? post;
  final PostComment? comment;

  factory PostContextData.fromJson(Map<String, dynamic> json) {
    final rawPost = json['post'] ?? json['postData'];
    final rawComment = json['comment'] ?? json['commentData'];
    return PostContextData(
      unavailable: json['unavailable'] == true ||
          json['unavailable'] == 1 ||
          rawPost == null ||
          rawComment == null,
      post: rawPost is Map
          ? ExplorePost.fromJson(rawPost.cast<String, dynamic>())
          : null,
      comment: rawComment is Map
          ? PostComment.fromJson(rawComment.cast<String, dynamic>())
          : null,
    );
  }
}

/// Fetches `/posts/:postId/context?commentId=` for notification deep
/// links. Returns `null` on 404/403 (deleted/forbidden) instead of
/// throwing, so callers can show the unavailable banner cleanly.
Future<PostContextData?> fetchPostContext(
  DioClient client,
  String postId,
  String commentId,
) async {
  try {
    final response = await client.get<Map<String, dynamic>>(
      '/posts/${Uri.encodeComponent(postId)}/context',
      queryParameters: {'commentId': commentId},
    );
    final raw = response.data;
    return raw == null ? null : PostContextData.fromJson(raw);
  } on DioException catch (e) {
    final status = e.response?.statusCode;
    if (status == 404 || status == 403) {
      return const PostContextData(unavailable: true);
    }
    rethrow;
  }
}

// ── Messages: D1 inbox, groups and GitHub following ─────────────────────

class ConversationSummary {
  const ConversationSummary({
    required this.username,
    this.lastMessage = '',
    this.unreadCount = 0,
    this.updatedAt,
    this.previewLines = const <String>[],
    this.lastMessageAtMicros = 0,
    this.online = false,
    this.lastSeen,
  });

  final String username;
  final String lastMessage;
  final int unreadCount;
  final String? updatedAt;

  /// Up to 3 most recent messages, oldest-to-newest, for the stacked
  /// line-by-line tile preview.
  final List<String> previewLines;

  /// Epoch microseconds of the latest activity (recency ordering).
  final int lastMessageAtMicros;
  final bool online;
  final int? lastSeen;

  factory ConversationSummary.fromJson(Map<String, dynamic> json) =>
      ConversationSummary(
        username: _asString(json['username'] ??
            json['peer_username'] ??
            json['peerUsername'] ??
            json['login'] ??
            json['other_username']),
        lastMessage: _asString(
            json['last_message'] ?? json['lastMessage'] ?? json['preview']),
        unreadCount: _asInt(json['unread_count'] ?? json['unreadCount']),
        updatedAt: json['updated_at']?.toString(),
        previewLines: _previewLinesFromJson(json),
        lastMessageAtMicros: _lastMessageAtFromJson(json),
        online: json['online'] == true,
        lastSeen: (json['last_seen'] as num?)?.toInt(),
      );
}

List<String> _previewLinesFromJson(Map<String, dynamic> json) {
  final recent = json['recent_messages'] ?? json['preview_lines'];
  if (recent is List) {
    final lines = recent
        .map((e) => e is Map
            ? _asString(e['ciphertext'] ?? e['text'] ?? e['body'])
            : _asString(e))
        .where((s) => s.isNotEmpty)
        .toList();
    if (lines.isNotEmpty) {
      return lines.length <= 3 ? lines : lines.sublist(lines.length - 3);
    }
  }
  final last = _asString(json['last_message'] ?? json['lastMessage']);
  return last.isEmpty ? const <String>[] : <String>[last];
}

int _lastMessageAtFromJson(Map<String, dynamic> json) {
  final raw = json['last_message_at'] ?? json['updated_at'];
  if (raw is num) {
    // Server epoch values are milliseconds; local values are microseconds.
    return raw > 100000000000000 ? raw.toInt() : (raw.toInt() * 1000);
  }
  if (raw is String) {
    final parsed = DateTime.tryParse(raw);
    if (parsed != null) return parsed.microsecondsSinceEpoch;
  }
  return 0;
}

class GroupSummary {
  const GroupSummary({
    required this.id,
    this.name = '',
    this.lastMessage = '',
    this.unreadCount = 0,
    this.memberCount = 0,
  });

  final String id;
  final String name;
  final String lastMessage;
  final int unreadCount;
  final int memberCount;

  factory GroupSummary.fromJson(Map<String, dynamic> json) => GroupSummary(
        id: _asString(json['id'] ?? json['group_id'] ?? json['groupId']),
        name: _asString(json['name'] ?? json['title']),
        lastMessage: _asString(json['last_message'] ?? json['lastMessage']),
        unreadCount: _asInt(json['unread_count'] ?? json['unreadCount']),
        memberCount: _asInt(json['member_count'] ?? json['memberCount']),
      );
}

class GithubRepo {
  const GithubRepo({
    this.id = 0,
    required this.name,
    required this.fullName,
    this.description = '',
    this.stars = 0,
    this.forks = 0,
    this.language,
    this.htmlUrl = '',
    this.defaultBranch = 'main',
    this.ownerAvatarUrl,
    this.openIssuesCount = 0,
    this.watchersCount = 0,
    this.homepage = '',
  });

  final int id;
  final String name;
  final String fullName;
  final String description;
  final int stars;
  final int forks;
  final String? language;
  final String htmlUrl;
  final String defaultBranch;
  final String? ownerAvatarUrl;
  final int openIssuesCount;
  final int watchersCount;
  final String homepage;

  String get owner =>
      fullName.contains('/') ? fullName.split('/').first : fullName;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'name': name,
        'full_name': fullName,
        'description': description,
        'stargazers_count': stars,
        'forks_count': forks,
        'language': language,
        'html_url': htmlUrl,
        'default_branch': defaultBranch,
      };

  factory GithubRepo.fromJson(Map<String, dynamic> json) {
    final name = _asString(json['name']);
    final owner = _asString(json['owner_login'] ?? json['owner']?['login']);
    final branch = _asString(json['default_branch']);
    return GithubRepo(
      id: _asInt(json['id']),
      name: name,
      fullName: _asString(
        json['full_name'] ??
            json['fullName'] ??
            (owner.isEmpty ? name : '$owner/$name'),
      ),
      description: _asString(json['description']),
      stars: _asInt(json['stargazers_count'] ?? json['stars']),
      forks: _asInt(json['forks_count'] ?? json['forks']),
      language: json['language'] as String?,
      htmlUrl: _asString(json['html_url'] ?? json['htmlUrl']),
      defaultBranch: branch.isEmpty ? 'main' : branch,
      ownerAvatarUrl: _asStringOrNull(json['owner'] is Map
          ? (json['owner'] as Map)['avatar_url']
          : json['owner_avatar_url']),
      openIssuesCount: _asInt(json['open_issues_count'] ?? json['open_issues']),
      watchersCount: _asInt(json['subscribers_count'] ??
          json['watchers_count'] ??
          json['watchers']),
      homepage: _asString(json['homepage']),
    );
  }
}

class FollowingUser {
  const FollowingUser({
    required this.username,
    this.displayName,
    this.avatarUrl,
    this.hasE2eKey = false,
    this.pqReady = false,
  });

  final String username;
  final String? displayName;
  final String? avatarUrl;
  final bool hasE2eKey;
  final bool pqReady;

  factory FollowingUser.fromJson(Map<String, dynamic> json) => FollowingUser(
        username: _asString(json['username'] ?? json['login'] ?? json['name']),
        displayName: json['display_name'] is String
            ? json['display_name'] as String
            : json['name'] as String?,
        avatarUrl: json['avatar_url'] as String?,
        hasE2eKey: json['has_e2e_key'] == true,
        pqReady: json['pq_ready'] == true,
      );

  String get avatar => (avatarUrl != null && avatarUrl!.isNotEmpty)
      ? avatarUrl!
      : githubAvatarUrl(username);
}

String _asString(Object? value) => value == null ? '' : value.toString();

String? _asStringOrNull(Object? value) {
  final s = _asString(value);
  return s.isEmpty ? null : s;
}

int _asInt(Object? value) {
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '') ?? 0;
}

List<Map<String, dynamic>> _asMapList(dynamic data, {String? key}) {
  final source = key != null && data is Map ? data[key] : data;
  if (source is! List) return const <Map<String, dynamic>>[];
  return source
      .whereType<Map>()
      .map((e) => Map<String, dynamic>.from(e))
      .toList();
}

Future<List<Map<String, dynamic>>> _safeApiList(
  Future<List<Map<String, dynamic>>> Function() fetch,
) async {
  try {
    return await fetch();
  } on Object catch (_) {
    return const <Map<String, dynamic>>[];
  }
}

String _githubErrorText(Object error) {
  if (error is DioException) {
    final data = error.response?.data;
    if (data is Map && data['message'] is String) {
      return data['message'] as String;
    }
    return error.message ?? error.toString();
  }
  return error.toString();
}

/// Unauthenticated GitHub requests must send a User-Agent and Accept header;
/// without them the API answers 403 and the UI used to show a false "empty".
Future<List<Map<String, dynamic>>> _publicGithubList(
  String path, {
  String? token,
  String? key,
  Map<String, dynamic>? queryParameters,
}) async {
  late final Response<dynamic> response;
  try {
    response = await Dio().get<dynamic>(
      'https://api.github.com$path',
      queryParameters: queryParameters,
      // Read 4xx bodies ourselves so GitHub's own message reaches the UI.
      options: _githubOptions(token, true),
    );
  } on DioException catch (error) {
    throw StateError(_githubErrorText(error));
  }
  final data = response.data;
  if (data is Map && data['message'] is String) {
    throw StateError(data['message'] as String);
  }
  if (data is Map && key == null && data.containsKey('message')) {
    throw StateError(
      'GitHub request failed (${response.statusCode ?? 'unknown status'}).',
    );
  }
  return _asMapList(data, key: key);
}

/// Direct conversations from the local Drift store, recency-ordered
/// (`last_message_at DESC`) with plaintext line-by-line previews (the
/// server only ever sees ciphertext, so it cannot build previews).
/// Any sent/received DM immediately re-sorts this list.
final conversationsProvider =
    StreamProvider<List<ConversationSummary>>((ref) async* {
  final auth = ref.watch(authNotifierProvider);
  if (!auth.isAuthenticated) {
    yield const <ConversationSummary>[];
    return;
  }
  final repository = await ref.watch(chatRepositoryProvider.future);
  yield* repository.watchConversations().map(
        (locals) => locals
            .map(
              (c) => ConversationSummary(
                username: c.peerUsername,
                lastMessage: c.lastMessage,
                unreadCount: c.unreadCount,
                updatedAt:
                    DateTime.fromMicrosecondsSinceEpoch(c.lastMessageAtMicros)
                        .toIso8601String(),
                previewLines: c.previewLines,
                lastMessageAtMicros: c.lastMessageAtMicros,
              ),
            )
            .where((item) => item.username.isNotEmpty)
            .toList(),
      );
});

final groupsProvider = FutureProvider<List<GroupSummary>>((ref) async {
  final client = ref.watch(dioClientProvider);
  final username = ref.read(authNotifierProvider).user?.username ?? '';
  // Read any locally‑cached group IDs from SharedPreferences.
  final cachedIds = ref
          .watch(sharedPreferencesProvider)
          .getString('local_groups_v1')
          ?.split(',')
          .where((id) => id.isNotEmpty)
          .toList() ??
      [];
  final raw = await _safeApiList(() async {
    final response = await client.get<dynamic>(
      '/groups',
      queryParameters: {'username': username},
    );
    return _asMapList(response.data, key: 'groups');
  });
  final serverGroups = raw
      .map(GroupSummary.fromJson)
      .where((item) => item.id.isNotEmpty)
      .toList();
  // Prepend any cached local groups (newest first).
  final combined = [...cachedIds, ...serverGroups]
      .where((g) => g is GroupSummary && g.id.isNotEmpty)
      .toList()
      .cast<GroupSummary>();
  return combined;
});

/// SharedPreferences caches so My Code / profiles still load offline or
/// during transient Worker/GitHub errors instead of flashing empty lists.
String _reposCacheKey(String username) => 'github_repos_cache_$username';
String _profileCacheKey(String username) =>
    'github_profile_cache_${username.toLowerCase()}';

List<GithubRepo> _readReposCache(SharedPreferences prefs, String username) {
  try {
    final raw = prefs.getString(_reposCacheKey(username));
    if (raw == null || raw.isEmpty) return const <GithubRepo>[];
    final decoded = jsonDecode(raw);
    if (decoded is! List) return const <GithubRepo>[];
    return decoded
        .whereType<Map>()
        .map((e) => GithubRepo.fromJson(Map<String, dynamic>.from(e)))
        .where((r) => r.name.isNotEmpty)
        .toList();
  } on Object {
    return const <GithubRepo>[];
  }
}

Future<void> _writeReposCache(
    SharedPreferences prefs, String username, List<GithubRepo> repos) async {
  try {
    await prefs.setString(
      _reposCacheKey(username),
      jsonEncode(repos.map((r) => r.toJson()).toList()),
    );
  } on Object catch (_) {}
}

final githubRepositoriesProvider =
    FutureProvider.family<List<GithubRepo>, String>((ref, username) async {
  // Worker proxy (uses the stored GitHub token server-side); the
  // api.github.com Dio would 404 on '/github/repos'.
  final client = ref.watch(dioClientProvider);
  final token = ref.watch(githubAccessTokenProvider);
  final prefs = ref.watch(sharedPreferencesProvider);

  var repos = (await _safeApiList(() async {
    final response = await client.get<dynamic>(
      '/github/repos',
      queryParameters: {'username': username},
    );
    return _asMapList(response.data, key: 'repos');
  }))
      .map(GithubRepo.fromJson)
      .where((repo) => repo.name.isNotEmpty)
      .toList();

  if (repos.isNotEmpty) {
    unawaited(_writeReposCache(prefs, username, repos));
    return repos;
  }

  if (username.isNotEmpty) {
    try {
      final items = await _publicGithubList(
        '/users/${Uri.encodeComponent(username)}/repos?sort=updated&per_page=100',
        token: token,
      );
      repos = items
          .map(GithubRepo.fromJson)
          .where((repo) => repo.name.isNotEmpty)
          .toList();
      if (repos.isNotEmpty) {
        unawaited(_writeReposCache(prefs, username, repos));
        return repos;
      }
    } on Object catch (_) {
      // Fall through to cache: a rate-limit/network failure must never
      // look like "this user has no repositories".
    }
  }
  return _readReposCache(prefs, username);
});

List<FollowingUser> _readFollowingCache(
    SharedPreferences prefs, String username) {
  try {
    final raw = prefs.getString('github_following_cache_$username');
    if (raw == null || raw.isEmpty) return const <FollowingUser>[];
    final decoded = jsonDecode(raw);
    if (decoded is! List) return const <FollowingUser>[];
    return decoded
        .whereType<Map>()
        .map((e) => FollowingUser.fromJson(Map<String, dynamic>.from(e)))
        .where((u) => u.username.isNotEmpty)
        .toList();
  } on Object {
    return const <FollowingUser>[];
  }
}

Future<void> _writeFollowingCache(
  SharedPreferences prefs,
  String username,
  List<FollowingUser> users,
) async {
  try {
    await prefs.setString(
      'github_following_cache_$username',
      jsonEncode([
        for (final u in users)
          <String, dynamic>{
            'username': u.username,
            'display_name': u.displayName,
            'avatar_url': u.avatarUrl,
            'has_e2e_key': u.hasE2eKey,
            'pq_ready': u.pqReady,
          },
      ]),
    );
  } on Object catch (_) {
    // Cache is best-effort; a failed write never breaks the feed.
  }
}

/// Following list with cache-first rendering: cached developers show
/// immediately, refresh in the background, and a failed refresh
/// (offline / GitHub 403 rate limit) keeps the cached list instead of
/// erroring the section away.
final githubFollowingProvider =
    StreamProvider<List<FollowingUser>>((ref) async* {
  final prefs = ref.watch(sharedPreferencesProvider);
  final username = ref.read(authNotifierProvider).user?.username ?? '';
  if (username.isEmpty) {
    yield const <FollowingUser>[];
    return;
  }

  final cached = _readFollowingCache(prefs, username);
  if (cached.isNotEmpty) yield cached;

  var fresh = <FollowingUser>[];
  try {
    // 1) Worker proxy: uses the stored GitHub token server-side and
    //    enriches rows with E2E/PQ key flags.
    final raw = await _safeApiList(() async {
      final response = await ref.read(dioClientProvider).get<dynamic>(
        '/github/following',
        queryParameters: {'username': username},
      );
      return _asMapList(response.data, key: 'following');
    });
    fresh = raw
        .map(FollowingUser.fromJson)
        .where((item) => item.username.isNotEmpty)
        .toList();
  } on Object catch (_) {
    fresh = <FollowingUser>[];
  }

  if (fresh.isEmpty) {
    try {
      // 2) Direct GitHub with the signed-in user's token attached.
      final items = await _publicGithubList(
        '/user/following?per_page=100',
        token: ref.read(githubAccessTokenProvider),
      );
      fresh = items
          .map(FollowingUser.fromJson)
          .where((item) => item.username.isNotEmpty)
          .toList();
    } on Object catch (_) {
      fresh = <FollowingUser>[];
    }
  }

  if (fresh.isNotEmpty) {
    await _writeFollowingCache(prefs, username, fresh);
    yield fresh;
  } else if (cached.isEmpty) {
    yield const <FollowingUser>[];
  }
  // cached.isNotEmpty && fresh empty: already yielded cache; keep it.
});

/// Live GitHub user search, used by @mention autocomplete and the developer
/// search field. Failures are rendered by consumers via AsyncValue.error.
final githubUserSearchProvider =
    FutureProvider.family<List<FollowingUser>, String>((ref, query) async {
  final term = query.trim().replaceFirst(RegExp(r'^@+'), '');
  final token = ref.watch(githubAccessTokenProvider);
  if (term.length < 2) return const <FollowingUser>[];
  final items = await _publicGithubList(
    '/search/users',
    token: token,
    key: 'items',
    queryParameters: {'q': term, 'per_page': 20},
  );
  return items
      .map(FollowingUser.fromJson)
      .where((item) => item.username.isNotEmpty)
      .toList();
});

/// Live GitHub repository search. [username] scopes the query to one account
/// when supplied (My Code), otherwise search is global (Explore).
final githubRepoSearchProvider =
    FutureProvider.family<List<GithubRepo>, ({String query, String? username})>(
        (ref, args) async {
  final term = args.query.trim();
  if (term.isEmpty) return const <GithubRepo>[];
  final token = ref.watch(githubAccessTokenProvider);
  final user = args.username?.trim() ?? '';
  final query = user.isEmpty ? term : '$term user:$user';
  final items = await _publicGithubList(
    '/search/repositories',
    token: token,
    key: 'items',
    queryParameters: {'q': query, 'sort': 'updated', 'per_page': 30},
  );
  return items
      .map(GithubRepo.fromJson)
      .where((repo) => repo.name.isNotEmpty)
      .toList();
});

// ── GitHub Mobile profile, trending and contribution data ────────────────

class GithubProfile {
  const GithubProfile({
    required this.username,
    this.name,
    this.bio,
    this.avatarUrl = '',
    this.company,
    this.location,
    this.blog,
    this.twitterUsername,
    this.followers = 0,
    this.following = 0,
    this.publicRepos = 0,
    this.publicGists = 0,
    this.createdAt,
  });

  final String username;
  final String? name;
  final String? bio;
  final String avatarUrl;
  final String? company;
  final String? location;
  final String? blog;
  final String? twitterUsername;
  final int followers;
  final int following;
  final int publicRepos;
  final int publicGists;
  final DateTime? createdAt;

  String get avatar =>
      avatarUrl.isNotEmpty ? avatarUrl : githubAvatarUrl(username);

  factory GithubProfile.fromJson(Map<String, dynamic> json) => GithubProfile(
        username: _asString(json['login'] ?? json['username']),
        name: json['name'] as String?,
        bio: json['bio'] as String?,
        avatarUrl: _asString(json['avatar_url']),
        company: json['company'] as String?,
        location: json['location'] as String?,
        blog: _asString(json['blog']) == '' ? null : _asString(json['blog']),
        twitterUsername: json['twitter_username'] as String?,
        followers: _asInt(json['followers']),
        following: _asInt(json['following']),
        publicRepos: _asInt(json['public_repos']),
        publicGists: _asInt(json['public_gists']),
        createdAt: DateTime.tryParse(_asString(json['created_at'])),
      );
}

class GithubSocialAccount {
  const GithubSocialAccount({
    required this.provider,
    required this.url,
    this.username,
  });

  final String provider;
  final String url;
  final String? username;

  factory GithubSocialAccount.fromJson(Map<String, dynamic> json) =>
      GithubSocialAccount(
        provider: _asString(json['provider']),
        url: _asString(json['url']),
        username: json['name'] as String?,
      );
}

class ContributionDay {
  const ContributionDay({
    required this.date,
    required this.count,
    required this.level,
  });

  final DateTime date;
  final int count;
  final int level;

  factory ContributionDay.fromJson(Map<String, dynamic> json) =>
      ContributionDay(
        date: DateTime.tryParse(_asString(json['date'])) ?? DateTime.now(),
        count: _asInt(json['count']),
        level: _asInt(json['level']),
      );
}

class GithubContributions {
  const GithubContributions({required this.total, required this.days});

  final int total;
  final List<ContributionDay> days;
}

class GithubEventSummary {
  const GithubEventSummary({
    required this.description,
    required this.createdAt,
  });

  final String description;
  final DateTime createdAt;
}

Options _githubOptions([String? token, bool readErrors = false]) => Options(
      headers: {
        'User-Agent': 'GitChat',
        'Accept': 'application/vnd.github+json',
        if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
      },
      validateStatus:
          readErrors ? (status) => status != null && status < 500 : null,
    );

GithubProfile? _readProfileCache(SharedPreferences prefs, String username) {
  try {
    final raw = prefs.getString(_profileCacheKey(username));
    if (raw == null || raw.isEmpty) return null;
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return null;
    return GithubProfile.fromJson(decoded.cast<String, dynamic>());
  } on Object {
    return null;
  }
}

/// Cache-first profile: emits the persisted profile immediately (no
/// spinner on repeat visits), then silently yields the fresh network
/// profile. Errors surface only when nothing is cached.
final githubProfileProvider =
    StreamProvider.family<GithubProfile?, String>((ref, username) async* {
  if (username.isEmpty) {
    yield null;
    return;
  }
  final clean = username.startsWith('@') ? username.substring(1) : username;
  final prefs = ref.watch(sharedPreferencesProvider);
  final client = ref.watch(dioClientProvider);

  final cached = _readProfileCache(prefs, clean);
  if (cached != null) yield cached;

  // 1) Worker proxy with the caller's stored OAuth token (5,000 req/hr).
  //    A genuine upstream 404 means "no such user" -> null. Any other
  //    failure (401/403/5xx/offline) must NOT masquerade as "not found".
  Object? workerError;
  try {
    final response = await client.get<dynamic>(
      '/github/users/${Uri.encodeComponent(clean)}',
    );
    final data = response.data;
    final user = data is Map ? data['user'] : null;
    if (user is Map) {
      final map = Map<String, dynamic>.from(user);
      unawaited(prefs.setString(_profileCacheKey(clean), jsonEncode(map)));
      yield GithubProfile.fromJson(map);
      return;
    }
  } on DioException catch (e) {
    if (e.response?.statusCode == 404) {
      yield null;
      return;
    }
    workerError = e;
  } on Object catch (e) {
    workerError = e;
  }

  // 2) Direct api.github.com with the hydrated OAuth/PAT token (not PAT-only).
  final token = ref.watch(githubAccessTokenProvider);
  final raw = await _safeApiList(() async {
    final response = await Dio().get<dynamic>(
      'https://api.github.com/users/${Uri.encodeComponent(clean)}',
      options: _githubOptions(token),
    );
    return <Map<String, dynamic>>[
      if (response.data is Map) Map<String, dynamic>.from(response.data as Map)
    ];
  });
  if (raw.isNotEmpty) {
    unawaited(prefs.setString(_profileCacheKey(clean), jsonEncode(raw.first)));
    yield GithubProfile.fromJson(raw.first);
    return;
  }

  // 3) Cached profile already emitted above; only surface the error when
  //    there is nothing to show (sheet shows an error, not a false
  //    "GitHub profile not found").
  if (cached != null) return;
  if (workerError != null) {
    throw StateError(
        'Could not load GitHub profile for @$clean: ${_githubErrorText(workerError)}');
  }
  yield null;
});

final githubSocialAccountsProvider =
    FutureProvider.family<List<GithubSocialAccount>, String>(
        (ref, username) async {
  if (username.isEmpty) return const <GithubSocialAccount>[];
  final token = ref.watch(githubAccessTokenProvider);
  final raw = await _safeApiList(() async {
    final response = await Dio().get<dynamic>(
      'https://api.github.com/users/${Uri.encodeComponent(username)}/social_accounts',
      options: _githubOptions(token),
    );
    return _asMapList(response.data);
  });
  return raw.map(GithubSocialAccount.fromJson).toList();
});

Future<String?> _fetchRawReadme(String encodedPath, String? token,
    {String? ref}) async {
  try {
    final response = await Dio().get<String>(
      'https://api.github.com/repos/$encodedPath/readme',
      queryParameters: {
        if (ref != null && ref.isNotEmpty) 'ref': ref,
      },
      options: Options(
        responseType: ResponseType.plain,
        validateStatus: (_) => true,
        headers: {
          'User-Agent': 'GitChat',
          'Accept': 'application/vnd.github.raw+json',
          if (token != null) 'Authorization': 'Bearer $token',
        },
      ),
    );
    final status = response.statusCode;
    if (status == null || status < 200 || status >= 300) return null;
    final data = response.data;
    if (data == null || data.trim().isEmpty) return null;
    return data;
  } on Object {
    return null;
  }
}

/// README via the Worker proxy (caller's stored token) first, then the
/// direct api.github.com raw call with the hydrated OAuth/PAT token.
Future<String?> _fetchReadmeViaWorker(DioClient client, String workerPath,
    {Map<String, dynamic>? queryParameters}) async {
  try {
    final response =
        await client.get<dynamic>(workerPath, queryParameters: queryParameters);
    final data = response.data;
    if (data is Map && data['content'] is String) {
      final content = data['content'] as String;
      if (content.trim().isNotEmpty) return content;
    }
  } on Object catch (_) {
    // Fall through to the direct call.
  }
  return null;
}

final githubProfileReadmeProvider =
    FutureProvider.family<String?, String>((ref, username) async {
  if (username.isEmpty) return null;
  final clean = username.startsWith('@') ? username.substring(1) : username;
  final login = Uri.encodeComponent(clean);
  final viaWorker = await _fetchReadmeViaWorker(
    ref.watch(dioClientProvider),
    '/github/users/$login/readme',
  );
  if (viaWorker != null) return viaWorker;
  return _fetchRawReadme('$login/$login', ref.watch(githubAccessTokenProvider));
});

final githubRepoReadmeProvider =
    FutureProvider.family<String?, String>((ref, fullName) async {
  // Key format: '<owner>/<repo>' or '<owner>/<repo>@<branch>'.
  var branch = 'main';
  var repoFullName = fullName;
  final at = fullName.lastIndexOf('@');
  if (at > 0) {
    repoFullName = fullName.substring(0, at);
    branch = fullName.substring(at + 1);
    if (branch.isEmpty) branch = 'main';
  }
  final parts = repoFullName.split('/');
  if (parts.length < 2 || parts.first.isEmpty) return null;
  final owner = Uri.encodeComponent(parts.first);
  final repo = Uri.encodeComponent(parts.sublist(1).join('/'));
  final viaWorker = await _fetchReadmeViaWorker(
    ref.watch(dioClientProvider),
    '/github/repos/$owner/$repo/readme',
    queryParameters: {'ref': branch},
  );
  if (viaWorker != null) return viaWorker;
  final path = parts.map(Uri.encodeComponent).join('/');
  return _fetchRawReadme(path, ref.watch(githubAccessTokenProvider),
      ref: branch);
});

final githubRepoDetailProvider =
    FutureProvider.family<GithubRepo?, String>((ref, fullName) async {
  if (!fullName.contains('/')) return null;
  final parts = fullName.split('/');
  // Worker proxy first (stored-token quota), direct call as fallback.
  try {
    final response = await ref.watch(dioClientProvider).get<dynamic>(
          '/github/repos/${Uri.encodeComponent(parts.first)}/'
          '${Uri.encodeComponent(parts.sublist(1).join('/'))}',
        );
    final data = response.data;
    final repo = data is Map ? data['repo'] : null;
    if (repo is Map) {
      return GithubRepo.fromJson(Map<String, dynamic>.from(repo));
    }
  } on Object catch (_) {
    // Fall through to the direct call.
  }
  final token = ref.watch(githubAccessTokenProvider);
  final raw = await _safeApiList(() async {
    final response = await Dio().get<dynamic>(
      'https://api.github.com/repos/${Uri.encodeComponent(parts.first)}/'
      '${Uri.encodeComponent(parts.sublist(1).join('/'))}',
      options: _githubOptions(token),
    );
    return <Map<String, dynamic>>[
      if (response.data is Map) Map<String, dynamic>.from(response.data as Map)
    ];
  });
  if (raw.isEmpty) return null;
  return GithubRepo.fromJson(raw.first);
});

final githubEventsProvider =
    FutureProvider.family<List<GithubEventSummary>, String>(
        (ref, username) async {
  if (username.isEmpty) return const <GithubEventSummary>[];
  final token = ref.watch(githubAccessTokenProvider);
  final raw = await _safeApiList(() async {
    final response = await Dio().get<dynamic>(
      'https://api.github.com/users/${Uri.encodeComponent(username)}/events/public?per_page=30',
      options: _githubOptions(token),
    );
    return _asMapList(response.data);
  });
  return raw.map((event) {
    final type = _asString(event['type']);
    final repo = _asString(event['repo']?['name']);
    final payload = event['payload'];
    var detail = '';
    if (payload is Map) {
      final commits = (payload['commits'] as List?)?.length ?? 0;
      if (commits > 0) detail = '$commits commits to ';
      final action = _asString(payload['action']);
      if (action.isNotEmpty) detail = '$action ';
    }
    final verb = switch (type) {
      'PushEvent' => 'Pushed ${detail}to $repo',
      'PullRequestEvent' => '${detail}pull request in $repo',
      'WatchEvent' => 'Starred $repo',
      'CreateEvent' => 'Created $repo',
      'IssuesEvent' => '${detail}issue in $repo',
      'ForkEvent' => 'Forked $repo',
      _ => '$type in $repo',
    };
    return GithubEventSummary(
      description: verb,
      createdAt:
          DateTime.tryParse(_asString(event['created_at'])) ?? DateTime.now(),
    );
  }).toList();
});

final githubContributionsProvider =
    FutureProvider.family<GithubContributions, String>((ref, username) async {
  if (username.isEmpty) {
    return const GithubContributions(total: 0, days: <ContributionDay>[]);
  }
  try {
    final response = await Dio().get<dynamic>(
      'https://github-contributions-api.jogruber.de/v4/${Uri.encodeComponent(username)}?y=last',
      options: Options(headers: {'User-Agent': 'GitChat'}),
    );
    final data = response.data;
    if (data is Map) {
      final days = _asMapList(data['contributions'])
          .map(ContributionDay.fromJson)
          .toList();
      final total = days.fold<int>(0, (sum, day) => sum + day.count);
      return GithubContributions(total: total, days: days);
    }
  } on Object catch (_) {}

  final events = await ref.read(githubEventsProvider(username).future);
  return GithubContributions(
    total: events.length,
    days: events
        .map((event) => ContributionDay(
              date: event.createdAt,
              count: 1,
              level: 1,
            ))
        .toList(),
  );
});

final trendingRepositoriesProvider =
    FutureProvider.family<List<GithubRepo>, String>((ref, language) async {
  final token = ref.watch(githubAccessTokenProvider);
  final thirtyDaysAgo = DateTime.now()
      .subtract(const Duration(days: 30))
      .toIso8601String()
      .substring(0, 10);
  final languageQuery = language == 'All'
      ? ''
      : '+language:${Uri.encodeComponent(language.toLowerCase())}';

  var raw = await _safeApiList(() async {
    final response = await Dio().get<dynamic>(
      'https://api.github.com/search/repositories'
      '?q=created:>$thirtyDaysAgo$languageQuery'
      '&sort=stars&order=desc&per_page=25',
      options: _githubOptions(token),
    );
    return _asMapList(response.data, key: 'items');
  });

  if (raw.length < 5) {
    raw = await _safeApiList(() async {
      final response = await Dio().get<dynamic>(
        'https://api.github.com/search/repositories'
        '?q=stars:>2000$languageQuery'
        '&sort=stars&order=desc&per_page=25',
        options: _githubOptions(token),
      );
      return _asMapList(response.data, key: 'items');
    });
  }
  return raw
      .map(GithubRepo.fromJson)
      .where((repo) => repo.name.isNotEmpty)
      .toList();
});

/// Save the GitHub token from anywhere in the app and immediately refetch all
/// GitHub-backed lists. Stored locally under the same key used by Backups.
Future<void> saveGithubTokenAndRefresh(WidgetRef ref, String token) async {
  final value = token.trim();
  if (value.isEmpty) {
    throw ArgumentError.value(token, 'token', 'A GitHub token is required');
  }
  await ref
      .read(sharedPreferencesProvider)
      .setString('github_backup_token', value);
  ref.invalidate(githubPatProvider);
  ref.invalidate(githubRepositoriesProvider);
  ref.invalidate(githubFollowingProvider);
  ref.invalidate(githubUserSearchProvider);
  ref.invalidate(githubRepoSearchProvider);
  ref.invalidate(trendingRepositoriesProvider);
  ref.invalidate(githubProfileProvider);
  ref.invalidate(githubSocialAccountsProvider);
  ref.invalidate(githubProfileReadmeProvider);
  ref.invalidate(githubRepoReadmeProvider);
  ref.invalidate(githubRepoDetailProvider);
  ref.invalidate(githubEventsProvider);
  ref.invalidate(githubContributionsProvider);
}
