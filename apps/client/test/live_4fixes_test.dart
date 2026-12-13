// Regression tests for the 4 live hardware fixes:
// Explore auth header + 401 message + author delete matching + image
// compression, bots linkable fallback, 20px shields badges, camera flip.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:gitchat/core/api/dio_client.dart';
import 'package:gitchat/core/utils/local_media.dart';
import 'package:gitchat/data/database/app_database.dart';
import 'package:gitchat/features/bots/bot_repository.dart';
import 'package:gitchat/features/call/screens/call_screen.dart';
import 'package:gitchat/features/code/widgets/github_readme_card.dart';
import 'package:gitchat/features/di/providers.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';

class _CaptureAdapter implements HttpClientAdapter {
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    var body = <String, dynamic>{'ok': true};
    if (options.path.contains('/bots/repos')) {
      body = <String, dynamic>{
        'repos': <dynamic>[],
        'installations': 0,
        'linkable': <dynamic>[
          <String, dynamic>{
            'id': '',
            'installation_id': 190814041,
            'repo_id': 777,
            'repo_full_name': 'alice/live-repo',
            'added_at': 0,
          },
          <String, dynamic>{
            'id': '',
            'installation_id': 0,
            'repo_id': 778,
            'repo_full_name': 'bob/shared-repo',
            'added_at': 0,
          },
        ],
      };
    }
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

class _FakeTrack extends Fake implements MediaStreamTrack {}

void main() {
  test('DioClient attaches Bearer JWT from resolver on every request', () async {
    final adapter = _CaptureAdapter();
    final dio = Dio()..httpClientAdapter = adapter;
    final client = DioClient(
      baseUrl: 'https://test.local',
      dio: dio,
      tokenResolver: () => 'persisted-jwt',
      usernameResolver: () => 'alice',
    );
    await client.post<Map<String, dynamic>>('/explore/posts', data: {'body': 'x'});
    await client.delete<dynamic>('/explore/posts/p1');
    expect(adapter.requests.length, 2);
    for (final r in adapter.requests) {
      expect(r.headers['Authorization'], 'Bearer persisted-jwt');
      expect(r.headers['X-User-Id'], 'alice');
    }
  });

  test('describeApiError maps 401 to session-expired, surfaces server message', () {
    DioException bad(int status, [dynamic data]) => DioException(
          requestOptions: RequestOptions(path: '/explore/posts'),
          response: Response(
            requestOptions: RequestOptions(path: '/explore/posts'),
            statusCode: status,
            data: data,
          ),
          type: DioExceptionType.badResponse,
        );
    expect(
      describeApiError(bad(401)),
      'Session expired — please sign in again',
    );
    expect(
      describeApiError(bad(413, {'error': 'Image is too large.'})),
      'Image is too large.',
    );
    expect(describeApiError(bad(500)), 'Server error (500).');
  });

  test('ExplorePost author matching is login case-insensitive and id aware', () {
    final post = ExplorePost.fromJson(<String, dynamic>{
      'id': 'p1',
      'author_id': 'ALICE',
      'author_username': 'Alice',
      'body': 'hi',
      'created_at': 1700000000000,
    });
    expect(post.authorId, 'ALICE');
    expect(post.authorLogin, 'Alice');
    expect(post.isAuthoredBy(login: 'alice'), isTrue);
    expect(post.isAuthoredBy(login: 'bob'), isFalse);
    expect(post.isAuthoredBy(userId: 'ALICE'), isTrue);
    expect(post.isAuthoredBy(userId: '0', login: ''), isFalse);
  });

  test('image compression caps dimension at 1080 and size under 300 KB', () {
    final big = img.Image(width: 2400, height: 1200);
    img.fill(big, color: img.ColorRgb8(200, 120, 40));
    final png = Uint8List.fromList(img.encodePng(big));
    final uri = compressImageBytesToDataUri(png);
    expect(uri, startsWith('data:image/jpeg;base64,'));
    final bytes = decodeDataImage(uri)!;
    expect(bytes.length, lessThan(maxExploreImageBytes));
    final decoded = img.decodeImage(bytes)!;
    expect(decoded.width, lessThanOrEqualTo(1080));
    expect(decoded.height, lessThanOrEqualTo(1080));
  });

  test('BotRepository.fetchLinkableRepos reads /bots/repos linkable fallback', () async {
    final adapter = _CaptureAdapter();
    final dio = Dio()..httpClientAdapter = adapter;
    final repo = BotRepository(
      db: AppDatabase(NativeDatabase.memory()),
      client: DioClient(
        baseUrl: 'https://test.local',
        dio: dio,
        token: 'test-jwt',
        username: 'alice',
      ),
      username: 'alice',
    );
    final linkable = await repo.fetchLinkableRepos();
    expect(linkable.map((r) => r.repoFullName),
        containsAll(<String>['alice/live-repo', 'bob/shared-repo']));
    expect(
      linkable.firstWhere((r) => r.repoId == 777).installationId,
      190814041,
    );
    expect(adapter.requests.map((r) => r.path), ['/bots/repos']);
  });

  testWidgets('shields badge image is pinned to 20px height', (tester) async {
    badgeFetcherOverride = (url) async =>
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 118 28" width="118" height="28"></svg>';
    addTearDown(() => badgeFetcherOverride = null);
    expect(
      isShieldsBadgeUrl('https://img.shields.io/badge/Flutter-%2302569B'),
      isTrue,
    );
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ReadmeBadgeImage(
            url: 'https://img.shields.io/badge/Flutter-%2302569B',
            alt: 'Flutter',
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.byType(ClipRRect), findsOneWidget);
    final sized = tester.widgetList<SizedBox>(find.byType(SizedBox));
    expect(
      sized.any((w) => w.height == readmeBadgeHeight),
      isTrue,
      reason: 'badge must be constrained to 20px height',
    );
    expect(readmeBadgeHeight, 20);
  });

  test('camera flip invokes the switcher seam (Helper.switchCamera in prod)',
      () async {
    MediaStreamTrack? seen;
    final ok = await flipCameraTrack(
      _FakeTrack(),
      switcher: (track) async {
        seen = track;
        return true;
      },
    );
    expect(ok, isTrue);
    expect(seen, isNotNull);
  });
}
