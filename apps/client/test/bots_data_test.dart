// Phase 3 data layer: REST sync -> Drift cache, offline reads, UserHub
// frame ingestion bump, preferences persistence, sign-out wipe.
import 'dart:convert';

import 'package:dio/dio.dart' show DioException;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gitchat/data/database/app_database.dart';
import 'package:gitchat/features/bots/bot_providers.dart';
import 'package:gitchat/features/bots/bot_repository.dart';
import 'package:gitchat/features/di/message_providers.dart';
import 'package:gitchat/features/di/providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'bot_test_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('syncThreads + syncMessages upsert into Drift; offline watch reads cache', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    var online = true;
    final repo = BotRepository(
      db: db,
      username: 'alice',
      client: fakeDioClient((options) {
        if (!online) throw StateError('offline');
        if (options.path == '/bots/threads') {
          return {'threads': [botThreadJson(unread: 3)]};
        }
        if (options.path == '/bots/threads/thread-1/messages') {
          return {
            'messages': [botMessageJson()],
            'next_cursor': null,
          };
        }
        return {};
      }),
    );

    await repo.syncThreads();
    final synced = await repo.syncMessages('thread-1');
    expect(synced, 1);

    final threads = await repo.watchThreads().first;
    expect(threads.length, 1);
    expect(threads.single.botDisplayName, 'Dependabot');
    expect(threads.single.unreadCount, 3);

    final messages = await repo.watchMessages('thread-1').first;
    expect(messages.single.title, 'Bump lodash to 4.17.21');
    expect(messages.single.actions.map((a) => a.id), contains('rebase'));

    // Offline: sync now fails, but cached reads still return the rows.
    online = false;
    await expectLater(repo.syncThreads(), throwsA(isA<DioException>()));
    final cached = await repo.watchThreads().first;
    expect(cached.single.repoFullName, 'alice/repo');
  });

  test('ingestSocketFrame stores message and bumps unread count', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final repo = BotRepository(
      db: db,
      username: 'alice',
      client: fakeDioClient((options) => {
            'threads': [
              if (options.path == '/bots/threads') botThreadJson()
            ],
            'messages': <dynamic>[],
            'next_cursor': null,
          }),
    );
    await repo.syncThreads();

    final frame = <String, dynamic>{
      'type': 'bot_message',
      'thread_id': 'thread-1',
      'message': botMessageJson(id: 'msg-live', createdAt: 1700000002000),
    };
    expect(await repo.ingestSocketFrame(frame), isTrue);

    var threads = await repo.watchThreads().first;
    expect(threads.single.unreadCount, 1);
    expect(threads.single.lastMessageAt, 1700000002000);

    final frame2 = <String, dynamic>{
      'type': 'bot_message',
      'thread_id': 'thread-1',
      'message': botMessageJson(id: 'msg-live-2', createdAt: 1700000003000),
    };
    expect(await repo.ingestSocketFrame(frame2), isTrue);
    threads = await repo.watchThreads().first;
    expect(threads.single.unreadCount, 2);
    expect((await repo.watchMessages('thread-1').first).length, 2);

    // Non-bot frames and malformed frames are ignored.
    expect(await repo.ingestSocketFrame({'type': 'pong'}), isFalse);
  });

  test('UserHub socket frame ingestion updates Drift via BotSocketNotifier', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'access_token': 'test-jwt',
      'username': 'alice',
      'auth_kind': 'github',
      'github_id': 1001,
    });
    final prefs = await SharedPreferences.getInstance();
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final socket = FakeBotSocket();
    addTearDown(socket.close);

    final container = ProviderContainer(overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      appDatabaseProvider.overrideWithValue(db),
      dioClientProvider.overrideWithValue(
        fakeDioClient((options) => {
              'threads': [botThreadJson()],
              'messages': <dynamic>[],
              'next_cursor': null,
              'repos': <dynamic>[],
            }),
      ),
      botSocketConnectorProvider.overrideWithValue((uri) => socket),
    ]);
    addTearDown(container.dispose);

    // Seed the thread via REST sync, then start the socket notifier.
    await container.read(botRepositoryProvider)!.syncThreads();
    container.read(botSocketProvider);

    socket.emit(jsonEncode(<String, dynamic>{
      'type': 'bot_message',
      'thread_id': 'thread-1',
      'message': botMessageJson(id: 'msg-ws', createdAt: 1700000009000),
    }));
    await Future<void>.delayed(const Duration(milliseconds: 100));

    final messages = await (db.select(db.botMessages)
          ..where((m) => m.id.equals('msg-ws')))
        .get();
    expect(messages.length, 1);
    final thread = await db.select(db.botThreads).getSingle();
    expect(thread.unreadCount, 1);
  });

  test('preferences toggle mute + digest and persist to SharedPreferences', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final notifier = BotPreferencesNotifier(prefs);

    expect(notifier.state.isBotMuted('dependabot[bot]'), isFalse);
    await notifier.toggleBotMute('dependabot[bot]');
    expect(notifier.state.isBotMuted('dependabot[bot]'), isTrue);
    expect(prefs.getStringList('bot_muted_bots'), contains('dependabot[bot]'));

    await notifier.toggleRepoMute(123);
    expect(notifier.state.isRepoMuted(123), isTrue);

    await notifier.setDigest('daily');
    expect(notifier.state.digest, 'daily');
    expect(prefs.getString('bot_digest'), 'daily');

    // A fresh notifier over the same prefs reloads persisted values.
    final reloaded = BotPreferencesNotifier(prefs);
    expect(reloaded.state.isBotMuted('dependabot[bot]'), isTrue);
    expect(reloaded.state.digest, 'daily');
  });

  test('wipeBotData deletes Drift bot rows and clears bot preferences', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    SharedPreferences.setMockInitialValues(<String, Object>{
      'bot_muted_bots': <String>['dependabot[bot]'],
      'bot_digest': 'hourly',
    });
    final prefs = await SharedPreferences.getInstance();
    final repo = BotRepository(
      db: db,
      username: 'alice',
      client: fakeDioClient((_) => {
            'threads': [botThreadJson()],
            'messages': [botMessageJson()],
            'next_cursor': null,
          }),
    );
    await repo.syncThreads();
    await repo.syncMessages('thread-1');
    expect(await db.select(db.bots).get(), isNotEmpty);
    expect(await db.select(db.botThreads).get(), isNotEmpty);
    expect(await db.select(db.botMessages).get(), isNotEmpty);

    await wipeBotData(db: db, prefs: prefs);

    expect(await db.select(db.bots).get(), isEmpty);
    expect(await db.select(db.botThreads).get(), isEmpty);
    expect(await db.select(db.botMessages).get(), isEmpty);
    expect(prefs.getStringList('bot_muted_bots'), isNull);
    expect(prefs.getString('bot_digest'), isNull);
  });
}
