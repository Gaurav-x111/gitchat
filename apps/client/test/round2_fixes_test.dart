// Round-2 fixes: chat link parsing + GitHub routing, background-isolate
// image compression, cacheWidth decoding, pinned chats ordering, chat
// prefs/themes persistence, separate Chat Status, peer call avatars.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dio/dio.dart';
import 'package:flutter_svg/flutter_svg.dart';

import 'package:gitchat/core/api/dio_client.dart';
import 'package:gitchat/core/utils/chat_links.dart';
import 'package:gitchat/core/utils/local_media.dart';
import 'package:gitchat/core/widgets/github_avatar.dart';
import 'package:gitchat/core/widgets/local_media_image.dart';
import 'package:gitchat/core/widgets/message_body.dart';
import 'package:gitchat/features/call/screens/call_screen.dart';
import 'package:gitchat/features/code/screens/repo_browser_screen.dart';
import 'package:gitchat/features/code/widgets/github_readme_card.dart';
import 'package:gitchat/features/chat/chat_prefs.dart';
import 'package:gitchat/features/di/providers.dart';
import 'package:gitchat/features/profile/widgets/chat_status_sheet.dart';
import 'package:gitchat/features/profile/widgets/profile_status_sheet.dart';

Uint8List _png(int w, int h) {
  final image = img.Image(width: w, height: h);
  return Uint8List.fromList(img.encodePng(image));
}

void main() {
  group('findChatUrls', () {
    test('markdown link form matches the URL', () {
      const text =
          '[https://github.com/sudipnext/glasstoys](https://github.com/sudipnext/glasstoys)';
      final urls = findChatUrls(text);
      expect(urls.map((u) => u.url), contains('https://github.com/sudipnext/glasstoys'));
      expect(firstGitHubUrl(text), 'https://github.com/sudipnext/glasstoys');
    });

    test('trailing punctuation is trimmed', () {
      final urls = findChatUrls('see https://github.com/a/b, and https://x.dev/y.');
      expect(urls.map((u) => u.url),
          ['https://github.com/a/b', 'https://x.dev/y']);
    });

    test('no urls -> empty', () {
      expect(findChatUrls('hello @alice'), isEmpty);
      expect(firstGitHubUrl('hello'), isNull);
    });
  });

  group('background image compression via compute()', () {
    test('compressImageBytesToDataUri runs in a worker isolate entrypoint', () async {
      final uri = await compute(compressImageBytesToDataUri, _png(1200, 900));
      expect(uri, startsWith('data:image/jpeg;base64,'));
      final bytes = decodeDataImage(uri)!;
      final decoded = img.decodeImage(bytes)!;
      expect(decoded.width, lessThanOrEqualTo(1080));
      expect(decoded.height, lessThanOrEqualTo(1080));
    });
  });

  group('pinned chats', () {
    test('pinned first, stable within groups', () {
      final items = ['alice', 'bob', 'carol', 'dave'];
      final sorted = sortPinnedFirst<String>(
          items, (u) => u, {'CAROL'.toLowerCase(), 'alice'});
      expect(sorted, ['alice', 'carol', 'bob', 'dave']);
      expect(isPinnedChat({'alice'}, '@Alice'), isFalse);
      expect(isPinnedChat({'alice'}, 'alice'), isTrue);
    });

    test('toggle persists to SharedPreferences', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();
      final notifier = PinnedChatsNotifier(prefs);
      await notifier.toggle('Alice');
      expect(notifier.state, {'alice'});
      expect(prefs.getString(kPinnedChatsKey), 'alice');
      await notifier.toggle('alice');
      expect(notifier.state, isEmpty);
    });
  });

  group('ChatPrefs (pin message, mute, disappearing, theme)', () {
    test('JSON roundtrip + persistence', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();
      final notifier = ChatPrefsNotifier(prefs, '@Bob');
      expect(notifier.state.themeId, 'github-blue');
      await notifier.pinMessage('c-1', 'pinned!');
      await notifier.setMuted(true);
      await notifier.setDisappearingHours(24 * 7);
      await notifier.setTheme('emerald');
      final reloaded = ChatPrefsNotifier(prefs, 'bob');
      expect(reloaded.state.pinnedMessageId, 'c-1');
      expect(reloaded.state.pinnedMessageText, 'pinned!');
      expect(reloaded.state.muted, isTrue);
      expect(reloaded.state.disappearingHours, 168);
      expect(reloaded.state.theme.accent, const Color(0xFF3FB950));
      await reloaded.unpinMessage();
      expect(reloaded.state.hasPinnedMessage, isFalse);
    });
  });

  group('Chat Status is separate from GitHub profile status', () {
    test('uses its own prefs key and sync shape', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();
      ChatStatus? synced;
      bool syncCalled = false;
      final notifier = ChatStatusNotifier(prefs, 'alice', sync: (s) async {
        syncCalled = true;
        synced = s;
      });
      await notifier.save(
          const ChatStatus(presetId: 'coding', text: 'Shipping'));
      expect(prefs.getString('chat_status_alice'), isNotNull);
      expect(prefs.getString(profileStatusKey('alice')), isNull);
      await Future<void>.delayed(Duration.zero);
      expect(syncCalled, isTrue);
      expect(synced!.presetId, 'coding');
      expect(synced!.toJson(), containsPair('preset', 'coding'));
      expect(synced!.badgeText, contains('Shipping'));

      final reloaded = ChatStatusNotifier(prefs, 'alice');
      expect(reloaded.state.presetId, 'coding');
      expect(reloaded.state.badgeText, contains('Shipping'));
    });

    test('default available status shows no badge', () {
      expect(const ChatStatus().badgeText, '');
      expect(const ChatStatus(presetId: 'busy').badgeText, contains('Busy'));
    });
  });

  group('peer call avatars', () {
    test('explicit wins, else github.com/<user>.png?size=200', () {
      expect(
        resolvePeerAvatarUrl(username: 'sudipnext'),
        'https://github.com/sudipnext.png?size=200',
      );
      expect(
        resolvePeerAvatarUrl(
            username: 'sudipnext', explicit: 'https://avatars/x.png'),
        'https://avatars/x.png',
      );
      expect(
        resolvePeerAvatarUrl(username: '@octocat'),
        'https://github.com/octocat.png?size=200',
      );
    });
  });

  testWidgets('MessageBody linkifies github URL and shows repo card',
      (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
        child: const MaterialApp(
          home: Scaffold(
            body: MessageBody(
              content:
                  'try this https://github.com/sudipnext/glasstoys today',
              color: Colors.white,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.textContaining('sudipnext/glasstoys'), findsWidgets);
    expect(find.text('sudipnext/glasstoys'), findsOneWidget); // card title
    expect(find.text('Open in GitChat'), findsOneWidget);
    // Let the card's (blocked-in-test) HTTP attempt time out cleanly.
    await tester.pump(const Duration(seconds: 30));
    await tester.pump();
  });

  testWidgets('LocalMediaImage passes cacheWidth at display size',
      (tester) async {
    final png = _png(64, 64);
    final uri = 'data:image/png;base64,${base64.encode(png)}';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LocalMediaImage(source: uri, width: 40, height: 40),
        ),
      ),
    );
    await tester.pump();
    final image = tester.widget<Image>(find.byType(Image).first);
    final provider = image.image as ResizeImage;
    final dpr = tester.view.devicePixelRatio;
    expect(provider.width, (40 * dpr).round()); // display pixels, not 64px source
    expect(provider.height, (40 * dpr).round());
    expect(provider.width, lessThan(64 * dpr));
  });

  test('looksLikeSvgBytes sniffs svg vs raster payloads', () {
    expect(
      looksLikeSvgBytes(Uint8List.fromList(
          utf8.encode('<?xml version="1.0"?><svg xmlns="x"></svg>'))),
      isTrue,
    );
    expect(
      looksLikeSvgBytes(Uint8List.fromList(utf8.encode('<SVG viewBox="0 0 1 1"/>'))),
      isTrue,
    );
    expect(looksLikeSvgBytes(_png(4, 4)), isFalse);
    expect(looksLikeSvgBytes(Uint8List(0)), isFalse);
  });

  group('Shields.io badge viewBox injection', () {
    test('width/height-only svg gets a matching viewBox', () {
      const xml =
          '<svg xmlns="http://www.w3.org/2000/svg" width="124" height="28"><rect width="124" height="28"/></svg>';
      final patched = injectSvgViewBox(xml);
      expect(patched, contains('viewBox="0 0 124 28"'));
      expect(patched, contains('width="124"'));
      // Aspect drives the 20px-high render size without cropping.
      final size = parseSvgSize(patched)!;
      expect((size.w, size.h), (124.0, 28.0));
      expect(badgeTargetWidth(size.w, size.h), closeTo(124 / 28 * 20, 0.001));
    });

    test('existing viewBox is left untouched', () {
      const xml =
          '<svg xmlns="http://www.w3.org/2000/svg" width="124" height="28" viewBox="0 0 124 28"></svg>';
      expect(injectSvgViewBox(xml), xml);
    });

    test('no size / no svg tag -> unchanged', () {
      expect(injectSvgViewBox('<svg><rect/></svg>'), '<svg><rect/></svg>');
      expect(injectSvgViewBox('not svg'), 'not svg');
    });

    testWidgets('ReadmeBadgeImage renders patched shields svg at 20px',
        (tester) async {
      badgeFetcherOverride = (_) async =>
          '<svg xmlns="http://www.w3.org/2000/svg" width="124" height="28">'
          '<rect width="124" height="28" fill="#333"/></svg>';
      addTearDown(() => badgeFetcherOverride = null);
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: ReadmeBadgeImage(
              url: 'https://img.shields.io/badge/build-passing',
              alt: 'build',
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(find.byType(SvgPicture), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('401 session expiry interceptor', () {
    test('401 on authed route fires onUnauthorized; login route exempt',
        () async {
      var calls = 0;
      final dio = Dio()
        ..httpClientAdapter =
            _FakeAdapter((_) => (401, {'error': 'Unauthorized'}));
      final client = DioClient(
        baseUrl: 'https://worker.test',
        dio: dio,
        token: 'stale-jwt',
      );
      client.onUnauthorized = () => calls++;
      await expectLater(
        client.post<dynamic>('/explore/posts', data: {'body': 'hi'}),
        throwsA(isA<DioException>()),
      );
      expect(calls, 1);
      await expectLater(
        client.post<dynamic>('/auth/github', data: {'code': 'x'}),
        throwsA(isA<DioException>()),
      );
      expect(calls, 1, reason: 'login exchange must not expire a session');
    });
  });

  group('RepoBrowser contents loading', () {
    Future<ProviderScope> scope({
      required SharedPreferences prefs,
      required DioClient client,
      required Widget child,
    }) async {
      return ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          dioClientProvider.overrideWithValue(client),
        ],
        child: child,
      );
    }

    DioClient workerClient(bool failContents) {
      final dio = Dio()
        ..httpClientAdapter = _FakeAdapter((options) {
          final path = options.path;
          if (path.contains('/contents')) {
            return failContents
                ? (401, {'error': 'Unauthorized'})
                : (200, {
                    'items': [
                      {
                        'name': 'lib',
                        'path': 'lib',
                        'type': 'dir',
                        'size': 0,
                        'sha': 'a',
                        'download_url': '',
                      },
                      {
                        'name': 'main.dart',
                        'path': 'main.dart',
                        'type': 'file',
                        'size': 10,
                        'sha': 'b',
                        'download_url': 'https://raw/x/main.dart',
                      },
                    ],
                  });
          }
          if (path.contains('/readme')) {
            return (200, {'content': '# glasstoys', 'html_url': 'https://github.com/sudipnext/glasstoys'});
          }
          return (200, {
            'repo': {
              'name': 'glasstoys',
              'full_name': 'sudipnext/glasstoys',
              'description': 'Glass toys',
              'language': 'Dart',
              'stargazers_count': 7,
              'forks_count': 1,
              'default_branch': 'main',
              'owner': {'login': 'sudipnext'},
            },
          });
        });
      return DioClient(baseUrl: 'https://worker.test', dio: dio);
    }

    testWidgets('worker contents render the file tree (no silent empty)',
        (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();
      await tester.pumpWidget(
        await scope(
          prefs: prefs,
          client: workerClient(false),
          child: const MaterialApp(
            home: RepoBrowserScreen(owner: 'sudipnext', name: 'glasstoys'),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('lib'), findsWidgets);
      expect(find.text('main.dart'), findsWidgets);
      expect(tester.takeException(), isNull);
      await tester.pump(const Duration(seconds: 30));
    });

    testWidgets('worker 401 + direct blocked -> error state with Retry',
        (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();
      await tester.pumpWidget(
        await scope(
          prefs: prefs,
          client: workerClient(true),
          child: const MaterialApp(
            home: RepoBrowserScreen(owner: 'sudipnext', name: 'glasstoys'),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Retry'), findsWidgets);
      expect(find.textContaining('Could not load files'), findsWidgets);
      await tester.pump(const Duration(seconds: 30));
    });
  });

  testWidgets('GithubAvatar renders username-derived fallback', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: GithubAvatar(username: 'sudipnext', radius: 24)),
      ),
    );
    await tester.pump();
    expect(find.byType(GithubAvatar), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}


/// Minimal HttpClientAdapter returning (status, jsonBody) per request.
class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this.handler);
  final (int, Object?) Function(RequestOptions) handler;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final (status, body) = handler(options);
    return ResponseBody.fromString(
      body == null ? '' : jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }
}
