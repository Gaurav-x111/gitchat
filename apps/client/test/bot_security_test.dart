// Phase 5 client: Drift v3->v4 migration, offline render + reconcile,
// sign-out/account-switch wipe (+revoke attempt), SSRF tap guard.
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:drift/drift.dart' show Value;
import 'package:gitchat/core/api/dio_client.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gitchat/core/theme/app_theme.dart';
import 'package:gitchat/data/database/app_database.dart';
import 'package:gitchat/features/bots/bot_models.dart';
import 'package:gitchat/features/bots/bot_providers.dart';
import 'package:gitchat/features/bots/widgets/bot_message_card.dart';
import 'package:gitchat/features/bots/widgets/bot_thread_tile.dart';
import 'package:gitchat/features/di/message_providers.dart';
import 'package:gitchat/features/di/providers.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'bot_test_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Drift v3 -> v4: upgrade preserves v3 rows, bot tables enforce unique thread', () async {
    final dir = Directory.systemTemp.createTempSync('gitchat_v3_');
    addTearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } on Object catch (_) {}
    });
    final file = File('${dir.path}/v3.db');

    // 1) Open at v4, populate v3-era rows, roll the file back to v3 shape:
    //    drop bot tables and set user_version back to 3.
    final db1 = AppDatabase(NativeDatabase(file));
    final userId = await db1.into(db1.users).insert(
          UsersCompanion.insert(
            username: 'alice',
            createdAt: 1700000000000,
            avatarUrl: const Value('https://avatars.example/alice'),
          ),
        );
    final chatId = await db1.into(db1.chats).insert(
          ChatsCompanion.insert(
            title: 'alice',
            lastMessageAt: 1700000001000,
            createdAt: 1700000000000,
          ),
        );
    await db1.into(db1.messages).insert(
          MessagesCompanion.insert(
            chatId: chatId,
            role: 'sender',
            content: 'hello v3',
            createdAt: 1700000001000,
          ),
        );
    await db1.customStatement('DROP TABLE IF EXISTS bot_messages');
    await db1.customStatement('DROP TABLE IF EXISTS bot_threads');
    await db1.customStatement('DROP TABLE IF EXISTS bots');
    // Also roll messages back to its pre-v5 shape so the v4->v5
    // addColumn migration has something to add.
    for (final col in [
      'edited_at',
      'reply_to_client_id',
      'reply_to_sender',
      'reply_to_snippet',
      'sender_client_id',
    ]) {
      await db1.customStatement('ALTER TABLE messages DROP COLUMN $col');
    }
    await db1.customStatement('PRAGMA user_version = 3');
    await db1.close();

    // 2) Reopen: onUpgrade (3 -> 4) must recreate bot tables only.
    final db2 = AppDatabase(NativeDatabase(file));
    addTearDown(db2.close);
    expect(db2.schemaVersion, 5);

    final users = await db2.select(db2.users).get();
    expect(users.single.username, 'alice');
    expect(users.single.githubId, userId);
    final chats = await db2.select(db2.chats).get();
    expect(chats.single.title, 'alice');
    final messages = await db2.select(db2.messages).get();
    expect(messages.single.content, 'hello v3');

    await db2.into(db2.bots).insert(BotsCompanion.insert(
          login: 'dependabot[bot]',
          displayName: 'Dependabot',
          createdAt: 1700000000000,
        ));
    BotThreadsCompanion thread(String id) => BotThreadsCompanion.insert(
          id: id,
          username: 'alice',
          repoId: 123,
          repoFullName: 'alice/repo',
          botLogin: 'dependabot[bot]',
          createdAt: 1700000000000,
        );
    await db2.into(db2.botThreads).insert(thread('t-1'));
    await db2.into(db2.botMessages).insert(BotMessagesCompanion.insert(
          id: 'm-1',
          threadId: 't-1',
          botLogin: 'dependabot[bot]',
          repoFullName: 'alice/repo',
          kind: 'pr_opened',
          createdAt: 1700000001000,
        ));
    // Unique (username, repoId, botLogin) — same numeric repo + bot rejects.
    expect(
      db2.into(db2.botThreads).insert(thread('t-2')),
      throwsA(isA<SqliteException>()),
    );
  });

  testWidgets('offline: cached Drift threads render; later sync reconciles', (tester) async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await db.into(db.bots).insert(BotsCompanion.insert(
          login: 'dependabot[bot]',
          displayName: 'Dependabot',
          createdAt: 1700000000000,
        ));
    await db.into(db.botThreads).insert(BotThreadsCompanion.insert(
          id: 'thread-1',
          username: 'alice',
          repoId: 123,
          repoFullName: 'alice/repo',
          botLogin: 'dependabot[bot]',
          lastMessageAt: const Value(1700000001000),
          createdAt: 1700000000000,
        ));

    var online = false;
    final adapter = FakeBotAdapter((options) {
      if (!online) throw StateError('network down');
      if (options.path == '/bots/threads') {
        final second = botThreadJson(id: 'thread-2')
          ..['repo_id'] = 456
          ..['repo_full_name'] = 'alice/other';
        return {
          'threads': [botThreadJson(), second],
        };
      }
      return {'messages': <dynamic>[], 'next_cursor': null, 'repos': <dynamic>[]};
    });
    // _container uses its own fake client; rebuild with this adapter instead.
    SharedPreferences.setMockInitialValues(<String, Object>{
      'access_token': 'test-jwt',
      'username': 'alice',
      'auth_kind': 'github',
      'github_id': 1001,
    });
    final prefs = await SharedPreferences.getInstance();
    final socket = FakeBotSocket();
    final dio = _clientWithAdapter(adapter);
    final container = ProviderContainer(overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      appDatabaseProvider.overrideWithValue(db),
      dioClientProvider.overrideWithValue(dio),
      botSocketConnectorProvider.overrideWithValue((uri) => socket),
    ]);
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: ThemeData(brightness: Brightness.dark),
          home: const Scaffold(
            body: SingleChildScrollView(
              child: BotsSection(colors: AppColors.dark, autoExpand: true),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 80));
    await tester.pump();

    // Offline sync threw, but the cached thread still renders.
    expect(find.text('alice/repo'), findsOneWidget);
    expect(find.text('alice/other'), findsNothing);

    online = true;
    await tester.runAsync(() async {
      await container.read(botRepositoryProvider)!.syncThreads();
    });
    await tester.pump(const Duration(milliseconds: 80));
    await tester.pump();
    expect(find.text('alice/other'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('sign-out: revoke attempted, Drift bot rows + preferences wiped', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final requests = <String>[];
    SharedPreferences.setMockInitialValues(<String, Object>{
      'access_token': 'test-jwt',
      'username': 'alice',
      'auth_kind': 'github',
      'github_id': 1001,
      'bot_muted_bots': <String>['dependabot[bot]'],
      'bot_digest': 'daily',
    });
    final prefs = await SharedPreferences.getInstance();
    final socket = FakeBotSocket();
    final adapter = FakeBotAdapter((options) {
      requests.add('${options.method} ${options.path}');
      return {
        'threads': [botThreadJson()],
        'messages': [botMessageJson()],
        'next_cursor': null,
        'repos': <dynamic>[],
        'ok': true,
        'revoked': 1,
      };
    });
    final container = ProviderContainer(overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      appDatabaseProvider.overrideWithValue(db),
      dioClientProvider.overrideWithValue(_clientWithAdapter(adapter)),
      botSocketConnectorProvider.overrideWithValue((uri) => socket),
    ]);
    addTearDown(container.dispose);

    // Activate the threads notifier (its auth listener guards sign-out).
    container.read(botThreadsProvider);
    await container.read(botRepositoryProvider)!.syncThreads();
    await container.read(botRepositoryProvider)!.syncMessages('thread-1');
    expect(await db.select(db.botThreads).get(), isNotEmpty);
    expect(prefs.getString('bot_digest'), 'daily');

    // Settings sign-out path: revoke (best effort) -> wipe -> signOut.
    final repo = container.read(botRepositoryProvider)!;
    await repo.revokeTokensOnSignOut();
    await repo.wipeAll();
    await container.read(authNotifierProvider.notifier).signOut();
    await Future<void>.delayed(const Duration(milliseconds: 80));

    expect(requests.any((r) => r == 'POST /bots/tokens/revoke'), isTrue);
    expect(await db.select(db.bots).get(), isEmpty);
    expect(await db.select(db.botThreads).get(), isEmpty);
    expect(await db.select(db.botMessages).get(), isEmpty);
    expect(prefs.getString('bot_digest'), isNull);
    expect(prefs.getStringList('bot_muted_bots'), isNull);
  });

  testWidgets('SSRF tap guard: malicious card urls never launch', (tester) async {
    for (final badUrl in <String>[
      'http://127.0.0.1/admin',
      'https://evil.example.com/phish',
      'http://169.254.169.254/latest/meta-data',
      'https://github.com.evil.example.com/x',
      'http://github.com/alice/repo/pull/7',
      'javascript:alert(1)',
    ]) {
      var opened = false;
      final message = BotMessageInfo(
        id: 'bad-1',
        threadId: 'thread-1',
        botLogin: 'dependabot[bot]',
        repoFullName: 'alice/repo',
        kind: 'pr_opened',
        title: 'Bump x',
        url: badUrl,
        number: 7,
        state: 'open',
        createdAt: 1700000001000,
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: Brightness.dark),
          home: Scaffold(
            body: BotMessageCard(
              message: message,
              colors: AppColors.dark,
              onOpenUrl: (_) => opened = true,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.text('Bump x'), warnIfMissed: false);
      await tester.pump();
      expect(opened, isFalse, reason: badUrl);
      expect(isSafeGitHubUrl(badUrl), isFalse, reason: badUrl);
    }
    expect(isSafeGitHubUrl('https://github.com/alice/repo/pull/7'), isTrue);
  });
}

DioClient _clientWithAdapter(FakeBotAdapter adapter) {
  final dio = Dio()..httpClientAdapter = adapter;
  return DioClient(
    baseUrl: 'https://test.local',
    dio: dio,
    token: 'test-jwt',
    username: 'alice',
  );
}
