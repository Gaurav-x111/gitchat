// apps/client/lib/features/di/providers.dart
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/api/dio_client.dart';
import '../../core/config/app_config.dart';
import '../../core/utils/github_avatar_url.dart';
import '../auth/auth_service.dart';
import '../auth/models/user.dart';

// ── App configuration ──────────────────────────────────────────────────

final appConfigProvider = Provider<AppConfig>((ref) => AppConfig.instance);

/// Always overridden in `main()` with the pre-loaded instance.
final sharedPreferencesProvider = Provider<SharedPreferences>((ref) {
  throw UnimplementedError(
      'sharedPreferencesProvider must be overridden in main()');
});

// ── HTTP client ────────────────────────────────────────────────────────

final dioClientProvider = Provider<DioClient>((ref) {
  return DioClient(baseUrl: AppConfig.apiBaseUrl);
});

/// OAuth access token returned by the Worker during /auth/github exchange.
/// Saved in `SharedPreferences` under key `github_access_token` and used by
/// `githubApiDioProvider` for every `api.github.com` request, raising the
/// public rate limit from 60/hr to 5,000/hr.
final githubAccessTokenProvider = Provider<String?>((ref) {
  final value = ref
      .watch(sharedPreferencesProvider)
      .getString('github_access_token')
      ?.trim();
  return (value == null || value.isEmpty) ? null : value;
});

/// Authenticated Dio client that automatically attaches
/// `Authorization: Bearer <github_access_token>` and
/// `Accept: application/vnd.github+json` on every `api.github.com` request.
/// When no token is present it falls back to the unauthenticated client
/// (same options as before, without the Bearer header).
final githubApiDioProvider = Provider<Dio>((ref) {
  final token = ref.watch(githubAccessTokenProvider);
  final dio = Dio(BaseOptions(
    baseUrl: 'https://api.github.com',
    connectTimeout: const Duration(seconds: 10),
    receiveTimeout: const Duration(seconds: 15),
    headers: {
      'User-Agent': 'GitChat',
      'Accept': 'application/vnd.github+json',
      if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
    },
  ));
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
  AuthNotifier(this._authService, this._prefs, this._client)
      : super(const AuthState(status: AuthStatus.loading)) {
    _restore();
  }

  final AuthService _authService;
  final SharedPreferences _prefs;
  final DioClient _client;

  static const _tokenKey = 'access_token';
  static const _usernameKey = 'username';
  static const _avatarKey = 'avatar_url';
  static const _kindKey = 'auth_kind';
  static const _githubIdKey = 'github_id';
  static const _nodeIdKey = 'iroh_node_id';
  static const _publicKeyKey = 'public_key';
  static const _mlkemKey = 'mlkem768_public_key_b64';

  void _restore() {
    final token = _prefs.getString(_tokenKey);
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
  });

  final bool isDarkMode;
  final bool autoConnectP2P;
  final String? backupProvider;

  SettingsState copyWith({
    bool? isDarkMode,
    bool? autoConnectP2P,
    String? backupProvider,
  }) =>
      SettingsState(
        isDarkMode: isDarkMode ?? this.isDarkMode,
        autoConnectP2P: autoConnectP2P ?? this.autoConnectP2P,
        backupProvider: backupProvider ?? this.backupProvider,
      );
}

class SettingsNotifier extends StateNotifier<SettingsState> {
  SettingsNotifier(this._prefs) : super(const SettingsState()) {
    state = SettingsState(
      isDarkMode: _prefs.getBool('is_dark_mode') ?? true,
      autoConnectP2P: _prefs.getBool('auto_connect_p2p') ?? true,
      backupProvider: _prefs.getString('backup_provider'),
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

class ExplorePost {
  const ExplorePost({
    required this.id,
    required this.authorUsername,
    required this.content,
    required this.createdAt,
    this.imageUrl,
    this.gifUrl,
    this.linkMeta,
    this.likesCount = 0,
    this.commentsCount = 0,
    this.isLiked = false,
  });

  final String id;
  final String authorUsername;
  final String content;
  final DateTime createdAt;
  final String? imageUrl;
  final String? gifUrl;
  final LinkMeta? linkMeta;
  final int likesCount;
  final int commentsCount;
  final bool isLiked;

  factory ExplorePost.fromJson(Map<String, dynamic> json) => ExplorePost(
        id: json['id'] as String? ?? '',
        authorUsername: json['author_username'] as String? ??
            json['authorUsername'] as String? ??
            json['username'] as String? ??
            '',
        content: json['content'] as String? ?? json['body'] as String? ?? '',
        imageUrl: json['image_url'] as String?,
        gifUrl: json['gif_url'] as String?,
        linkMeta: json['link_meta'] != null
            ? LinkMeta.fromJson(
                (json['link_meta'] as Map).cast<String, dynamic>())
            : null,
        likesCount: json['likes_count'] as int? ?? 0,
        commentsCount: json['comments_count'] as int? ?? 0,
        isLiked: json['is_liked'] as bool? ?? false,
        createdAt: _parseCreatedAt(
          json['created_at'] ?? json['createdAt'] ?? json['createdAt'],
        ),
      );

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
  }) =>
      ExplorePost(
        id: id,
        authorUsername: authorUsername,
        content: content,
        createdAt: createdAt,
        imageUrl: imageUrl,
        gifUrl: gifUrl,
        linkMeta: linkMeta,
        likesCount: likesCount ?? this.likesCount,
        commentsCount: commentsCount ?? this.commentsCount,
        isLiked: isLiked ?? this.isLiked,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'author_username': authorUsername,
        'content': content,
        'created_at': createdAt.toIso8601String(),
        if (imageUrl != null) 'image_url': imageUrl,
        if (gifUrl != null) 'gif_url': gifUrl,
        if (linkMeta != null) 'link_meta': linkMeta!.toJson(),
        'likes_count': likesCount,
        'comments_count': commentsCount,
        'is_liked': isLiked,
      };
}

class PostComment {
  const PostComment({
    required this.id,
    required this.postId,
    required this.authorUsername,
    required this.content,
    required this.createdAt,
  });

  final String id;
  final String postId;
  final String authorUsername;
  final String content;
  final DateTime createdAt;

  factory PostComment.fromJson(Map<String, dynamic> json) => PostComment(
        id: json['id'] as String? ?? '',
        postId: json['post_id'] as String? ?? '',
        authorUsername: json['author_username'] as String? ?? '',
        content: json['content'] as String? ?? '',
        createdAt: ExplorePost._parseCreatedAt(
            json['created_at'] ?? json['createdAt']),
      );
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
  ExploreFeedNotifier(this._client, this._ref)
      : super(const ExploreFeedState()) {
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

  List<ExplorePost> _readLocalPosts() {
    final raw = _ref.read(sharedPreferencesProvider).getString(_localPostsKey);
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

  Future<void> _persistLocalPosts(List<ExplorePost> posts) async {
    await _ref.read(sharedPreferencesProvider).setString(
          _localPostsKey,
          jsonEncode(posts.map((post) => post.toJson()).toList()),
        );
  }

  List<ExplorePost> _mergePosts(Iterable<ExplorePost> posts) {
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
    state = state.copyWith(isLoading: true, clearError: true);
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
      state = state.copyWith(
        posts: refresh
            ? _mergePosts([...localPosts, ...posts])
            : _mergePosts([...localPosts, ...state.posts, ...posts]),
        isLoading: false,
        hasMore: posts.length >= 20,
      );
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
    LinkMeta? link,
  }) async {
    state = state.copyWith(isPublishing: true, clearError: true);
    try {
      final response =
          await _client.post<Map<String, dynamic>>('/explore/posts', data: {
        'author_username': _username,
        'body': content,
        'media_type': imageUrl != null
            ? 'photo'
            : gifUrl != null
                ? 'gif'
                : link != null
                    ? 'link'
                    : 'none',
        if (imageUrl != null || gifUrl != null) 'media_url': imageUrl ?? gifUrl,
        'link_json': link == null
            ? null
            : {
                'url': link.url,
                'title': link.title,
                if (link.description != null) 'description': link.description,
                if (link.imageUrl != null) 'image': link.imageUrl,
              },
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
      final count = (response.data?['like_count'] as num?)?.toInt();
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

  Future<void> addComment(String postId, String content) async {
    try {
      await _client.post<Map<String, dynamic>>(
        '/explore/posts/$postId/comments',
        data: {'author_username': _username, 'body': content},
      );
      state = state.copyWith(
        posts: [
          for (final p in state.posts)
            if (p.id == postId)
              p.copyWith(commentsCount: p.commentsCount + 1)
            else
              p,
        ],
      );
      _ref.invalidate(postCommentsProvider(postId));
    } on Object catch (e) {
      state = state.copyWith(error: describeApiError(e));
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

// ── Messages: D1 inbox, groups and GitHub following ─────────────────────

class ConversationSummary {
  const ConversationSummary({
    required this.username,
    this.lastMessage = '',
    this.unreadCount = 0,
    this.updatedAt,
  });

  final String username;
  final String lastMessage;
  final int unreadCount;
  final String? updatedAt;

  factory ConversationSummary.fromJson(Map<String, dynamic> json) =>
      ConversationSummary(
        username: _asString(json['username'] ??
            json['peer_username'] ??
            json['peerUsername'] ??
            json['other_username']),
        lastMessage: _asString(
            json['last_message'] ?? json['lastMessage'] ?? json['preview']),
        unreadCount: _asInt(json['unread_count'] ?? json['unreadCount']),
        updatedAt: json['updated_at']?.toString(),
      );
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
    required this.name,
    required this.fullName,
    this.description = '',
    this.stars = 0,
    this.forks = 0,
    this.language,
    this.htmlUrl = '',
    this.defaultBranch = 'main',
  });

  final String name;
  final String fullName;
  final String description;
  final int stars;
  final int forks;
  final String? language;
  final String htmlUrl;
  final String defaultBranch;

  factory GithubRepo.fromJson(Map<String, dynamic> json) {
    final name = _asString(json['name']);
    final owner = _asString(json['owner_login'] ?? json['owner']?['login']);
    final branch = _asString(json['default_branch']);
    return GithubRepo(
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

final conversationsProvider =
    FutureProvider<List<ConversationSummary>>((ref) async {
  final client = ref.watch(dioClientProvider);
  final username = ref.read(authNotifierProvider).user?.username ?? '';
  final raw = await _safeApiList(() async {
    final response = await client.get<dynamic>(
      '/conversations',
      queryParameters: {'username': username},
    );
    return _asMapList(response.data, key: 'conversations');
  });
  return raw
      .map(ConversationSummary.fromJson)
      .where((item) => item.username.isNotEmpty)
      .toList();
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

final githubRepositoriesProvider =
    FutureProvider.family<List<GithubRepo>, String>((ref, username) async {
  final client = ref.watch(githubApiDioProvider);
  final token = ref.watch(githubAccessTokenProvider);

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

  if (repos.isEmpty && username.isNotEmpty) {
    final items = await _publicGithubList(
      '/users/${Uri.encodeComponent(username)}/repos?sort=updated&per_page=100',
      token: token,
    );
    repos = items
        .map(GithubRepo.fromJson)
        .where((repo) => repo.name.isNotEmpty)
        .toList();
  }
  return repos;
});

final githubFollowingProvider =
    FutureProvider<List<FollowingUser>>((ref) async {
  final client = ref.watch(githubApiDioProvider);
  final token = ref.watch(githubAccessTokenProvider);
  final username = ref.read(authNotifierProvider).user?.username ?? '';
  if (username.isEmpty) return const <FollowingUser>[];

  final raw = await _safeApiList(() async {
    final response = await client.get<dynamic>(
      '/github/following',
      queryParameters: {'username': username},
    );
    return _asMapList(response.data, key: 'following');
  });
  var following = raw
      .map(FollowingUser.fromJson)
      .where((item) => item.username.isNotEmpty)
      .toList();

  if (following.isEmpty) {
    final items = await _publicGithubList(
      '/users/${Uri.encodeComponent(username)}/following?per_page=100',
      token: token,
    );
    following = items
        .map(FollowingUser.fromJson)
        .where((item) => item.username.isNotEmpty)
        .toList();
  }
  return following;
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

final githubProfileProvider =
    FutureProvider.family<GithubProfile?, String>((ref, username) async {
  if (username.isEmpty) return null;
  final token = ref.watch(githubPatProvider);
  final raw = await _safeApiList(() async {
    final response = await Dio().get<dynamic>(
      'https://api.github.com/users/${Uri.encodeComponent(username)}',
      options: _githubOptions(token),
    );
    return <Map<String, dynamic>>[
      if (response.data is Map) Map<String, dynamic>.from(response.data as Map)
    ];
  });
  if (raw.isEmpty) return null;
  return GithubProfile.fromJson(raw.first);
});

final githubSocialAccountsProvider =
    FutureProvider.family<List<GithubSocialAccount>, String>(
        (ref, username) async {
  if (username.isEmpty) return const <GithubSocialAccount>[];
  final token = ref.watch(githubPatProvider);
  final raw = await _safeApiList(() async {
    final response = await Dio().get<dynamic>(
      'https://api.github.com/users/${Uri.encodeComponent(username)}/social_accounts',
      options: _githubOptions(token),
    );
    return _asMapList(response.data);
  });
  return raw.map(GithubSocialAccount.fromJson).toList();
});

Future<String?> _fetchRawReadme(String encodedPath, String? token) async {
  try {
    final response = await Dio().get<String>(
      'https://api.github.com/repos/$encodedPath/readme',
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

final githubProfileReadmeProvider =
    FutureProvider.family<String?, String>((ref, username) async {
  if (username.isEmpty) return null;
  final login = Uri.encodeComponent(username);
  return _fetchRawReadme('$login/$login', ref.watch(githubPatProvider));
});

final githubRepoReadmeProvider =
    FutureProvider.family<String?, String>((ref, fullName) async {
  final parts = fullName.split('/');
  if (parts.length < 2 || parts.first.isEmpty) return null;
  final path = parts.map(Uri.encodeComponent).join('/');
  return _fetchRawReadme(path, ref.watch(githubPatProvider));
});

final githubRepoDetailProvider =
    FutureProvider.family<GithubRepo?, String>((ref, fullName) async {
  if (!fullName.contains('/')) return null;
  final token = ref.watch(githubPatProvider);
  final parts = fullName.split('/');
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
  final token = ref.watch(githubPatProvider);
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
  final token = ref.watch(githubPatProvider);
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
