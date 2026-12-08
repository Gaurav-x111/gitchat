// White-box tests for session restoration, dev-account gating and header flow.
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart' ;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:gitchat/core/api/dio_client.dart';
import 'package:gitchat/core/config/app_config.dart';
import 'package:gitchat/features/auth/auth_service.dart';
import 'package:gitchat/features/di/providers.dart';

class _CapturingAdapter implements HttpClientAdapter {
  Map<String, dynamic>? lastHeaders;
  String? lastPath;

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream,
      Future<void>? cancelFuture) async {
    lastHeaders = Map<String, dynamic>.from(options.headers);
    lastPath = options.path;
    return ResponseBody.fromBytes(
      Uint8List.fromList('{"ok":true}'.codeUnits),
      200,
      headers: {Headers.contentTypeHeader: [Headers.jsonContentType]},
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
  });

  test('persisted dev session is never auto-restored', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'access_token': 'dev-token-123',
      'username': 'devuser',
      'auth_kind': 'dev',
    });
    final prefs = await SharedPreferences.getInstance();
    final client = DioClient(baseUrl: 'http://localhost', dio: Dio());
    final notifier = AuthNotifier(
      AuthService(client, AppConfig.instance),
      prefs,
      client,
    );

    expect(notifier.state.status, AuthStatus.unauthenticated);
    expect(notifier.state.accessToken, isNull);
    expect(client.currentUsername, isNull);
  });

  test('explicit dev sign-in persists one consistent token and sign-out clears it',
      () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final client = DioClient(baseUrl: 'http://localhost', dio: Dio());
    final notifier = AuthNotifier(
      AuthService(client, AppConfig.instance),
      prefs,
      client,
    );

    await notifier.signInAsDev('dev_alice');
    final persisted = prefs.getString('access_token');
    expect(persisted, isNotNull);
    expect(persisted, notifier.state.accessToken);
    expect(prefs.getString('auth_kind'), 'dev');
    expect(client.currentUsername, 'dev_alice');

    await notifier.signOut();
    expect(prefs.getString('access_token'), isNull);
    expect(prefs.getString('auth_kind'), isNull);
    expect(client.currentUsername, isNull);
    expect(notifier.state.status, AuthStatus.unauthenticated);
  });

  test('credentials are applied as headers once, without stacking interceptors',
      () async {
    final dio = Dio();
    final adapter = _CapturingAdapter();
    dio.httpClientAdapter = adapter;
    
    final client = DioClient(baseUrl: 'http://localhost', dio: dio);
    client.setCredentials(token: 't1', username: 'alice');
    client.setCredentials(token: 't2', username: 'bob');
    
    // Make a request to trigger the interceptor
    await client.get('/health');
    
    // Verify headers were set correctly
    expect(adapter.lastHeaders!['Authorization'], 'Bearer t2');
    expect(adapter.lastHeaders!['X-User-Id'], 'bob');

    client.setCredentials();
    await client.get('/health');
    
    expect(adapter.lastHeaders!['Authorization'], isNull);
    expect(adapter.lastHeaders!['X-User-Id'], isNull);
  });
}
