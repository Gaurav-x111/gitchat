// Phase 1 (GitHub Bots): local Drift mirror schema v4.
// Fresh-install path (onCreate/createAll) inserts + the one-thread-per-
// (user, repo, bot) uniqueness the server enforces in D1. The v3->v4
// upgrade path (Migrator.createTable) is exercised in Phase 5 with
// golden schema snapshots.
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:gitchat/data/database/app_database.dart';

void main() {
  test('schema v5 creates bot registry, threads and messages', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);

    expect(db.schemaVersion, 5);

    await db.into(db.bots).insert(BotsCompanion.insert(
          login: 'dependabot[bot]',
          displayName: 'Dependabot',
          supportedCommandsJson: const Value('["rebase"]'),
          createdAt: 1700000000000,
        ));
    await db.into(db.botThreads).insert(BotThreadsCompanion.insert(
          id: 't-1',
          username: 'alice',
          repoId: 99,
          repoFullName: 'alice/repo',
          botLogin: 'dependabot[bot]',
          createdAt: 1700000000000,
        ));
    await db.into(db.botMessages).insert(BotMessagesCompanion.insert(
          id: 'm-1',
          threadId: 't-1',
          botLogin: 'dependabot[bot]',
          repoFullName: 'alice/repo',
          kind: 'pr_opened',
          title: const Value('Bump x to 2.0'),
          number: const Value(7),
          state: const Value('open'),
          githubEventId: const Value('delivery-1'),
          createdAt: 1700000001000,
        ));

    final threads = await db.select(db.botThreads).get();
    expect(threads, hasLength(1));
    expect(threads.single.repoFullName, 'alice/repo');
    expect(threads.single.isMuted, isFalse);

    final messages = await db.select(db.botMessages).get();
    expect(messages.single.title, 'Bump x to 2.0');
    expect(messages.single.actionsJson, '[]');
  });

  test('duplicate (username, repo, bot) thread is rejected', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);

    await db.into(db.bots).insert(BotsCompanion.insert(
          login: 'github-actions[bot]',
          displayName: 'GitHub Actions',
          createdAt: 0,
        ));
    BotThreadsCompanion thread(String id) =>
        BotThreadsCompanion.insert(
          id: id,
          username: 'alice',
          repoId: 99,
          repoFullName: 'alice/repo',
          botLogin: 'github-actions[bot]',
          createdAt: 0,
        );
    await db.into(db.botThreads).insert(thread('t-1'));
    expect(
      db.into(db.botThreads).insert(thread('t-2')),
      throwsA(isA<SqliteException>()),
    );
  });
}
