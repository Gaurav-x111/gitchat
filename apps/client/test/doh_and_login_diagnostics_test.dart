// Unit tests: DoH JSON IP extraction, login error formatting/classification,
// DioClient timeouts + single retry, and the Server URL override.
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:gitchat/core/api/dio_client.dart';
import 'package:gitchat/core/config/app_config.dart';
import 'package:gitchat/core/constants.dart';
import 'package:gitchat/core/network/doh_resolver.dart';
import 'package:gitchat/core/network/network_diagnostics.dart';
import 'package:gitchat/features/auth/auth_service.dart';
import 'package:gitchat/features/auth/screens/auth_screen.dart';
import 'package:gitchat/features/di/providers.dart';

const _host = 'gitchat-server.080bei018.workers.dev';
const _base = 'https://$_host';

DioException _dioError({
  DioExceptionType type = DioExceptionType.connectionError,
  Object? cause,
  String method = 'POST',
  String path = '/auth/github',
}) {
  return DioException(
    requestOptions: RequestOptions(
      path: path,
      baseUrl: _base,
      method: method,
    ),
    type: type,
    error: cause,
    message: cause?.toString(),
  );
}

Map<String, dynamic> _cfJson(List<Map<String, dynamic>> answer) =>
    <String, dynamic>{'Status': 0, 'Answer': answer};

void main() {
  group('DoH IPv4 extraction', () {
    test('extracts first A record from Cloudflare-shaped JSON', () {
      final ip = DohResolver.extractIpv4(_cfJson([
        {'name': _host, 'type': 1, 'TTL': 300, 'data': '104.21.5.9'},
        {'name': _host, 'type': 1, 'TTL': 300, 'data': '172.67.1.2'},
      ]));
      expect(ip, '104.21.5.9');
    });

    test('extracts from Google-shaped JSON and skips AAAA/non-A', () {
      final ips = DohResolver.extractIpv4List(<String, dynamic>{
        'Status': 0,
        'Answer': [
          {'name': _host, 'type': 28, 'data': '2606:4700::6814:509'},
          {'name': _host, 'type': 1, 'data': '104.21.5.9'},
        ],
      });
      expect(ips, ['104.21.5.9']);
    });

    test('tolerates null/missing/malformed payloads and bad IPs', () {
      expect(DohResolver.extractIpv4(null), isNull);
      expect(DohResolver.extractIpv4(<String, dynamic>{}), isNull);
      expect(DohResolver.extractIpv4(_cfJson([])), isNull);
      expect(
        DohResolver.extractIpv4(_cfJson([
          {'type': 1, 'data': '999.1.1.1'},
          {'type': 1, 'data': 'not-an-ip'},
          {'type': 1},
          {'data': 42},
        ])),
        isNull,
      );
    });

    test('accepts lowercase answer key', () {
      expect(
        DohResolver.extractIpv4(<String, dynamic>{
          'answer': [
            {'type': 1, 'data': '1.2.3.4'},
          ],
        }),
        '1.2.3.4',
      );
    });
  });

  group('DohResolver', () {
    test('workers.dev host detection', () {
      expect(DohResolver.isWorkersDevHost(_host), isTrue);
      expect(DohResolver.isWorkersDevHost('EXAMPLE.WORKERS.DEV'), isTrue);
      expect(DohResolver.isWorkersDevHost('workers.dev'), isTrue);
      expect(DohResolver.isWorkersDevHost('api.github.com'), isFalse);
      expect(DohResolver.isWorkersDevHost('fakworkers.dev.evil.com'), isFalse);
    });

    test('Cloudflare first, Google fallback, then cached', () async {
      final seen = <String>[];
      final resolver = DohResolver(fetcher: (uri) async {
        seen.add(uri.host);
        if (uri.host == '1.1.1.1') throw Exception('blocked');
        return _cfJson([
          {'type': 1, 'data': '104.21.5.9'},
        ]);
      });
      expect(await resolver.resolve(_host), '104.21.5.9');
      expect(seen, ['1.1.1.1', '8.8.8.8']);
      // Second resolve is served from cache (no new fetches).
      expect(await resolver.resolve(_host), '104.21.5.9');
      expect(seen, hasLength(2));
      expect(resolver.cachedIpv4(_host), '104.21.5.9');
      resolver.clearCache(_host);
      expect(resolver.cachedIpv4(_host), isNull);
    });

    test('returns null when every endpoint fails', () async {
      final resolver = DohResolver(fetcher: (_) async => null);
      expect(await resolver.resolve(_host), isNull);
    });

    test('endpoint URIs target IP literals with type=A', () {
      expect(
        DohResolver.cloudflareUriFor(_host).toString(),
        'https://1.1.1.1/dns-query?name=$_host&type=A',
      );
      expect(
        DohResolver.googleUriFor(_host).toString(),
        'https://8.8.8.8/resolve?name=$_host&type=A',
      );
    });
  });

  group('login error classification/formatting', () {
    final dnsCause = Exception(
      "SocketException: Failed host lookup: '$_host' "
      '(OS Error: No address associated with hostname, errno = 7)',
    );

    test('device offline when the 1.1.1.1 probe fails', () {
      final failure = classifyNetworkFailure(
        _dioError(cause: dnsCause),
        internetReachable: false,
      );
      expect(failure.kind, NetworkFailureKind.deviceOffline);
      expect(failure.message, contains('No internet connection'));
      expect(failure.message, contains(_base));
    });

    test('DNS/ISP block when probe succeeds but lookup failed', () {
      final failure = classifyNetworkFailure(
        _dioError(cause: dnsCause),
        internetReachable: true,
      );
      expect(failure.kind, NetworkFailureKind.dnsOrIspBlock);
      expect(failure.message, contains('Cannot reach the server at $_base'));
      expect(failure.message, contains('one.one.one.one'));
    });

    test('workers.dev lookup failure is a DNS block even without probe', () {
      final text = formatLoginError(_dioError(cause: dnsCause));
      expect(text, contains('DNS lookup failed'));
      expect(text, contains('Private DNS (one.one.one.one)'));
    });

    test('timeout is distinguished from DNS block', () {
      final failure = classifyNetworkFailure(
        _dioError(type: DioExceptionType.connectionTimeout),
        internetReachable: true,
      );
      expect(failure.kind, NetworkFailureKind.serverTimeout);
      expect(failure.message, contains('timed out'));
      expect(failure.message, contains('Retry'));
    });

    test('connection refused + reachable internet reads as ISP block', () {
      final failure = classifyNetworkFailure(
        _dioError(cause: Exception('SocketException: Connection refused')),
        internetReachable: true,
      );
      expect(failure.kind, NetworkFailureKind.dnsOrIspBlock);
    });

    test('describeApiError keeps legacy timeout/401/500 strings', () {
      expect(
        describeApiError(_dioError(type: DioExceptionType.receiveTimeout)),
        'Request timed out. Check your connection and try again.',
      );
      expect(describeApiError(_dioError(cause: dnsCause)),
          contains('Cannot reach the server at $_base'));
    });
  });

  group('normalizeServerUrl', () {
    test('adds https, trims slash/space, rejects junk', () {
      expect(normalizeServerUrl(' example.com/ '), 'https://example.com');
      expect(normalizeServerUrl('https://example.com/'), 'https://example.com');
      expect(normalizeServerUrl('http://localhost:8080'),
          'http://localhost:8080');
      expect(normalizeServerUrl(''), isNull);
      expect(normalizeServerUrl('ftp://example.com'), isNull);
    });
  });

  group('DioClient timeouts, base URL, retry', () {
    test('connectTimeout is 25s and receiveTimeout 30s', () {
      final client = DioClient(baseUrl: _base);
      addTearDown(client.dispose);
      expect(client.raw.options.connectTimeout, const Duration(seconds: 25));
      expect(client.raw.options.receiveTimeout, const Duration(seconds: 30));
    });

    test('setBaseUrl repoints in place', () {
      final client = DioClient(baseUrl: _base);
      addTearDown(client.dispose);
      client.setBaseUrl('https://example.com');
      expect(client.baseUrl, 'https://example.com');
      expect(client.raw.options.baseUrl, 'https://example.com');
    });

    test('retry eligibility: GET and /auth/* only, once', () {
      expect(DioClient.isRetryableRequest(_dioError(method: 'GET', path: '/x')),
          isTrue);
      expect(DioClient.isRetryableRequest(_dioError()), isTrue); // POST /auth/*
      expect(
        DioClient.isRetryableRequest(
            _dioError(method: 'POST', path: '/explore/posts')),
        isFalse,
      );
      expect(
        DioClient.isRetryableRequest(_dioError(
          type: DioExceptionType.badResponse,
          method: 'GET',
          path: '/x',
        )),
        isFalse,
      );
    });

    test('GET is retried exactly once after a connection error', () async {
      final adapter = _FlakyAdapter(failures: 1);
      final client = DioClient(
        baseUrl: _base,
        dio: Dio(),
        httpClientAdapter: adapter,
        retryDelay: Duration.zero,
      );
      addTearDown(client.dispose);
      final response = await client.get<Map<String, dynamic>>('/health');
      expect(response.data?['ok'], isTrue);
      expect(adapter.calls, 2);
    });

    test('/auth POST is retried; non-auth POST is not', () async {
      final authAdapter = _FlakyAdapter(failures: 1);
      final authClient = DioClient(
        baseUrl: _base,
        dio: Dio(),
        httpClientAdapter: authAdapter,
        retryDelay: Duration.zero,
      );
      addTearDown(authClient.dispose);
      await authClient.post<dynamic>('/auth/github', data: {'code': 'x'});
      expect(authAdapter.calls, 2);

      final postAdapter = _FlakyAdapter(failures: 5);
      final postClient = DioClient(
        baseUrl: _base,
        dio: Dio(),
        httpClientAdapter: postAdapter,
        retryDelay: Duration.zero,
      );
      addTearDown(postClient.dispose);
      await expectLater(
        postClient.post<dynamic>('/explore/posts', data: {'body': 'hi'}),
        throwsA(isA<DioException>()),
      );
      expect(postAdapter.calls, 1);
    });

    test('persistent failure stops after the single retry', () async {
      final adapter = _FlakyAdapter(failures: 99);
      final client = DioClient(
        baseUrl: _base,
        dio: Dio(),
        httpClientAdapter: adapter,
        retryDelay: Duration.zero,
      );
      addTearDown(client.dispose);
      await expectLater(
        client.get<dynamic>('/health'),
        throwsA(isA<DioException>()),
      );
      expect(adapter.calls, 2);
    });
  });

  group('login screen widgets', () {
    testWidgets('error banner shows hint, Retry fires, Server URL dialog saves',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final client = DioClient(baseUrl: AppConfig.apiBaseUrl);
      addTearDown(client.dispose);
      final notifier = _ErrorAuthNotifier(
        AuthService(client, AppConfig.instance),
        prefs,
        client,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            authNotifierProvider.overrideWith((ref) => notifier),
          ],
          child: const MaterialApp(home: AuthScreen()),
        ),
      );
      await tester.pump();

      expect(find.textContaining('one.one.one.one'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
      expect(find.text('Server URL'), findsWidgets);

      await tester.tap(find.text('Retry'));
      await tester.pump();
      expect(notifier.retryTaps, 1);

      // Gear opens the Server URL dialog; saving a new URL applies it.
      await tester.tap(find.byTooltip('Server URL'));
      await tester.pumpAndSettle();
      expect(find.text('Test connection'), findsOneWidget);
      final field = find.widgetWithText(TextField, 'Server URL');
      expect(field, findsOneWidget);
      await tester.enterText(field, 'https://example.com');
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();
      expect(client.baseUrl, 'https://example.com');
      expect(prefs.getString(AppConstants.serverUrlOverrideKey),
          'https://example.com');
    });
  });

  group('Server URL override (AuthNotifier)', () {
    test('persists, applies, validates, and resets to default', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final client = DioClient(baseUrl: AppConfig.apiBaseUrl);
      addTearDown(client.dispose);
      final notifier = AuthNotifier(
        AuthService(client, AppConfig.instance),
        prefs,
        client,
      );

      await notifier.setServerUrlOverride('example.com/');
      expect(client.baseUrl, 'https://example.com');
      expect(prefs.getString(AppConstants.serverUrlOverrideKey),
          'https://example.com');
      expect(notifier.effectiveServerUrl, 'https://example.com');

      await expectLater(
        notifier.setServerUrlOverride('ftp://example.com'),
        throwsA(isA<FormatException>()),
      );
      expect(client.baseUrl, 'https://example.com'); // unchanged

      await notifier.setServerUrlOverride(null);
      expect(prefs.getString(AppConstants.serverUrlOverrideKey), isNull);
      expect(client.baseUrl, AppConfig.apiBaseUrl);
    });
  });
}

/// AuthNotifier pre-seeded with the DNS-block banner from a failed login;
/// sign-in taps are counted instead of launching real OAuth.
class _ErrorAuthNotifier extends AuthNotifier {
  _ErrorAuthNotifier(super.service, super.prefs, super.client) {
    state = const AuthState(
      status: AuthStatus.unauthenticated,
      error: 'Cannot reach the server at https://$_host. '
          'Check your internet connection or enable Private DNS '
          '(one.one.one.one), then tap Retry.',
    );
  }

  int retryTaps = 0;

  @override
  Future<void> signInWithGitHub() async {
    retryTaps++;
  }
}

/// Fails the first [failures] calls with a connectionError, then answers
/// a JSON 200 — exercises DioClient's single-retry interceptor offline.
class _FlakyAdapter implements HttpClientAdapter {
  _FlakyAdapter({required this.failures});
  final int failures;
  int calls = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    calls++;
    if (calls <= failures) {
      throw DioException.connectionError(
        requestOptions: options,
        reason: 'simulated DNS block',
        error: Exception("SocketException: Failed host lookup: '$_host'"),
      );
    }
    return ResponseBody.fromString(
      '{"ok":true}',
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}
