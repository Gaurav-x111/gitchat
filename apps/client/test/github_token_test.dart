// GitHub API rate-limit fix: dynamic Bearer attachment (hydrated OAuth
// token, PAT fallback), /auth/me hydration on restore, following cache.
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gitchat/core/api/dio_client.dart';
import 'package:gitchat/features/di/providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _CaptureAdapter implements HttpClientAdapter {
  _CaptureAdapter(this.handler);

  final Map<String, dynamic> Function(RequestOptions options) handler;
  final List<RequestOptions> requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final body = handler(options);
    return ResponseBody.fromString(
      jsonEncode(body),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Future<ProviderContainer> _container({
  required Map<String, Object> prefsValues,
  required DioClient workerClient,
}) async {
  SharedPreferences.setMockInitialValues(prefsValues);
  final prefs = await SharedPreferences.getInstance();
  return ProviderContainer(overrides: [
    sharedPreferencesProvider.overrideWithValue(prefs),
    dioClientProvider.overrideWithValue(workerClient),
  ]);
}

DioClient _workerClient(_CaptureAdapter adapter) {
  final dio = Dio()..httpClientAdapter = adapter;
  return DioClient(
    baseUrl: 'https://test.local',
    dio: dio,
    token: 'jwt-token',
    username: 'alice',
  );
}

Map<String, Object> _authPrefs({Map<String, Object> extra = const {}}) => {
      'access_token': 'jwt-token',
      'username': 'alice',
      'auth_kind': 'github',
      'github_id': 1001,
      ...extra,
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('githubApiDio attaches hydrated OAuth Bearer + api version header', () async {
    final container = await _container(
      prefsValues: _authPrefs(extra: {'github_access_token': 'tok-123'}),
      workerClient: _workerClient(_CaptureAdapter((_) => <String, dynamic>{})),
    );
    addTearDown(container.dispose);

    final dio = container.read(githubApiDioProvider);
    final capture = _CaptureAdapter(
      (_) => <String, dynamic>{'ok': true},
    );
    dio.httpClientAdapter = capture;
    await dio.get<dynamic>('/user/following?per_page=100');

    final req = capture.requests.single;
    expect(req.headers['Authorization'], 'Bearer tok-123');
    expect(req.headers['X-GitHub-Api-Version'], '2022-11-28');
    expect(req.headers['Accept'], 'application/vnd.github+json');
  });

  test('githubApiDio falls back to manually saved PAT', () async {
    final container = await _container(
      prefsValues: _authPrefs(extra: {'github_backup_token': 'pat-999'}),
      workerClient: _workerClient(_CaptureAdapter((_) => <String, dynamic>{})),
    );
    addTearDown(container.dispose);

    final dio = container.read(githubApiDioProvider);
    final capture = _CaptureAdapter((_) => <String, dynamic>{});
    dio.httpClientAdapter = capture;
    await dio.get<dynamic>('/user/following');

    expect(capture.requests.single.headers['Authorization'], 'Bearer pat-999');
  });

  test('session restore hydrates github_access_token via /auth/me', () async {
    final workerAdapter = _CaptureAdapter((options) {
      if (options.path == '/auth/me') {
        return <String, dynamic>{
          'user': <String, dynamic>{'username': 'alice'},
          'github_access_token': 'gh-hydrated-1',
        };
      }
      return <String, dynamic>{};
    });
    final container = await _container(
      prefsValues: _authPrefs(),
      workerClient: _workerClient(workerAdapter),
    );
    addTearDown(container.dispose);

    // Reading auth provider restores the session and kicks hydration.
    final auth = container.read(authNotifierProvider);
    expect(auth.isAuthenticated, isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 60));

    final prefs = container.read(sharedPreferencesProvider);
    expect(prefs.getString('github_access_token'), 'gh-hydrated-1');
    expect(workerAdapter.requests.any((r) => r.path == '/auth/me'), isTrue);

    // And direct GitHub calls now carry that token dynamically.
    final dio = container.read(githubApiDioProvider);
    final capture = _CaptureAdapter((_) => <String, dynamic>{});
    dio.httpClientAdapter = capture;
    await dio.get<dynamic>('/user/following');
    expect(
      capture.requests.single.headers['Authorization'],
      'Bearer gh-hydrated-1',
    );
  });

  test('signOut clears the hydrated GitHub token', () async {
    final container = await _container(
      prefsValues: _authPrefs(extra: {'github_access_token': 'tok-123'}),
      workerClient: _workerClient(_CaptureAdapter((_) => <String, dynamic>{
            'github_access_token': 'tok-123',
          })),
    );
    addTearDown(container.dispose);
    container.read(authNotifierProvider);
    await Future<void>.delayed(const Duration(milliseconds: 30));

    await container.read(authNotifierProvider.notifier).signOut();
    final prefs = container.read(sharedPreferencesProvider);
    expect(prefs.getString('github_access_token'), isNull);
    expect(container.read(githubAccessTokenProvider), isNull);
  });

  test('following: caches online result, serves cache when refresh fails', () async {
    var online = true;
    final workerAdapter = _CaptureAdapter((options) {
      if (!online) throw StateError('network down');
      if (options.path == '/auth/me') {
        return <String, dynamic>{'github_access_token': 'gh-tok'};
      }
      if (options.path == '/github/following') {
        return <String, dynamic>{
          'following': <Map<String, dynamic>>[
            {
              'username': 'bob',
              'display_name': 'Bob',
              'avatar_url': 'https://example.com/bob.png',
            },
            {
              'username': 'carol',
              'display_name': 'Carol',
              'avatar_url': 'https://example.com/carol.png',
            },
          ],
        };
      }
      return <String, dynamic>{};
    });
    final container = await _container(
      prefsValues: _authPrefs(),
      workerClient: _workerClient(workerAdapter),
    );
    addTearDown(container.dispose);

    final first = await container.read(githubFollowingProvider.future);
    expect(first.map((u) => u.username), containsAll(['bob', 'carol']));

    final prefs = container.read(sharedPreferencesProvider);
    expect(prefs.getString('github_following_cache_alice'), isNotNull);

    online = false;
    container.invalidate(githubFollowingProvider);
    final second = await container.read(githubFollowingProvider.future);
    expect(second.map((u) => u.username), containsAll(['bob', 'carol']));
  });
}
