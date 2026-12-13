// Phase 4 Flutter: confirmation sheets gate destructive commands, cancel
// makes zero network calls, confirm dispatches + renders the status card,
// request_changes requires feedback, in-flight state blocks duplicates,
// error status cards render in both themes.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gitchat/core/api/dio_client.dart';
import 'package:gitchat/core/theme/app_theme.dart';
import 'package:gitchat/data/database/app_database.dart';
import 'package:gitchat/features/bots/bot_models.dart';
import 'package:gitchat/features/bots/bot_providers.dart';
import 'package:gitchat/features/bots/screens/bot_thread_screen.dart';
import 'package:gitchat/features/bots/widgets/bot_message_card.dart';
import 'package:gitchat/features/di/message_providers.dart';
import 'package:gitchat/features/di/providers.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'bot_test_fakes.dart';

class _RecordingAdapter implements HttpClientAdapter {
  _RecordingAdapter(this.handler);

  final Map<String, dynamic> Function(RequestOptions options) handler;
  final List<RequestOptions> requests = <RequestOptions>[];
  Completer<void>? gate;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    if (options.path.contains('/command')) {
      await gate?.future;
    }
    return ResponseBody.fromString(
      jsonEncode(handler(options)),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Map<String, dynamic> _statusCard(String title, {String state = 'success', String code = 'ok'}) =>
    <String, dynamic>{
      'id': 'card-${DateTime.now().microsecondsSinceEpoch}',
      'thread_id': 'thread-1',
      'repo_id': 123,
      'bot_login': 'dependabot[bot]',
      'repo_full_name': 'alice/repo',
      'kind': 'status',
      'title': title,
      'url': null,
      'number': null,
      'state': state,
      'body_md': null,
      'meta_json': jsonEncode({'code': code}),
      'actions': <dynamic>[],
      'github_event_id': null,
      'created_at': 1700000005000,
    };

Future<void> _seed(
  AppDatabase db, {
  String botLogin = 'dependabot[bot]',
  required String actionsJson,
}) async {
  await db.into(db.bots).insert(BotsCompanion.insert(
        login: botLogin,
        displayName: botLogin,
        createdAt: 1700000000000,
      ));
  await db.into(db.botThreads).insert(BotThreadsCompanion.insert(
        id: 'thread-1',
        username: 'alice',
        repoId: 123,
        repoFullName: 'alice/repo',
        botLogin: botLogin,
        createdAt: 1700000000000,
      ));
  await db.into(db.botMessages).insert(BotMessagesCompanion.insert(
        id: 'msg-1',
        threadId: 'thread-1',
        botLogin: botLogin,
        repoFullName: 'alice/repo',
        kind: 'pr_opened',
        title: const Value('Bump lodash to 4.17.21'),
        url: const Value('https://github.com/alice/repo/pull/7'),
        number: const Value(7),
        state: const Value('open'),
        actionsJson: Value(actionsJson),
        metaJson: const Value('{"run_id": 555}'),
        createdAt: 1700000001000,
      ));
}

const _actionsJson =
    '[{"id":"rebase","label":"Rebase","command":"rebase","destructive":false},'
    '{"id":"rerun","label":"Re-run Failed","command":"rerun_failed_jobs","destructive":false},'
    '{"id":"merge","label":"Merge","command":"merge","destructive":true},'
    '{"id":"close","label":"Close","command":"close","destructive":true},'
    '{"id":"request_changes","label":"Request changes","command":"request_changes","destructive":true}]';

Future<ProviderContainer> _container(AppDatabase db, DioClient client) async {
  SharedPreferences.setMockInitialValues(<String, Object>{
    'access_token': 'test-jwt',
    'username': 'alice',
    'auth_kind': 'github',
    'github_id': 1001,
  });
  final prefs = await SharedPreferences.getInstance();
  final socket = FakeBotSocket();
  return ProviderContainer(overrides: [
    sharedPreferencesProvider.overrideWithValue(prefs),
    appDatabaseProvider.overrideWithValue(db),
    dioClientProvider.overrideWithValue(client),
    botSocketConnectorProvider.overrideWithValue((uri) => socket),
  ]);
}

Future<void> _pumpScreen(WidgetTester tester, ProviderContainer container) async {
  tester.view.physicalSize = const Size(390, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: ThemeData(brightness: Brightness.light),
        home: const BotThreadScreen(threadId: 'thread-1'),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 80));
  await tester.pump();
}

Map<String, dynamic> Function(RequestOptions) _handler({
  required Map<String, dynamic> Function(RequestOptions) onCommand,
}) =>
    (options) {
      if (options.path.contains('/messages')) {
        final msg = botMessageJson()
          ..['actions'] = <Map<String, dynamic>>[
            {'id': 'rebase', 'label': 'Rebase', 'command': 'rebase', 'destructive': false},
            {'id': 'rerun', 'label': 'Re-run Failed', 'command': 'rerun_failed_jobs', 'destructive': false},
            {'id': 'merge', 'label': 'Merge', 'command': 'merge', 'destructive': true},
            {'id': 'close', 'label': 'Close', 'command': 'close', 'destructive': true},
            {'id': 'request_changes', 'label': 'Request changes', 'command': 'request_changes', 'destructive': true},
          ];
        return {'messages': [msg], 'next_cursor': null};
      }
      if (options.path.contains('/command')) return onCommand(options);
      if (options.path == '/bots/threads') {
        return {'threads': [botThreadJson()]};
      }
      return {'repos': <dynamic>[]};
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('parseBotComposerText maps mentions and slash commands', () {
    expect(parseBotComposerText('@dependabot rebase')?.command, 'rebase');
    expect(parseBotComposerText('@dependabot ignore this dependency')?.command,
        'ignore_dependency');
    final copilot = parseBotComposerText('@copilot fix the flaky test');
    expect(copilot?.command, 'ask_copilot');
    expect(copilot?.args['instruction'], 'fix the flaky test');
    expect(parseBotComposerText('/merge')?.command, 'merge');
    expect(parseBotComposerText('/rerun')?.command, 'rerun_failed_jobs');
    final rc = parseBotComposerText('/request-changes please guard null');
    expect(rc?.command, 'request_changes');
    expect(rc?.args['body'], 'please guard null');
    expect(parseBotComposerText('just a comment')?.command, 'comment');
    expect(parseBotComposerText('/nope'), isNull);
  });

  testWidgets('merge Cancel makes zero command network calls', (tester) async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await _seed(db, actionsJson: _actionsJson);
    final adapter = _RecordingAdapter(_handler(
      onCommand: (_) => {'ok': true, 'message': 'Merged PR #7', 'card': _statusCard('Merged PR #7')},
    ));
    final dio = Dio()..httpClientAdapter = adapter;
    final container = await _container(
      db,
      DioClient(baseUrl: 'https://test.local', dio: dio, token: 't', username: 'alice'),
    );
    addTearDown(container.dispose);
    await _pumpScreen(tester, container);

    await tester.ensureVisible(find.text('Merge'));
    await tester.pump();
    await tester.tap(find.text('Merge'));
    await tester.pumpAndSettle();
    expect(find.text('Merge pull request'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pump(const Duration(milliseconds: 80));
    await tester.pump();
    expect(
      adapter.requests.where((r) => r.path.contains('/command')),
      isEmpty,
    );
  });

  testWidgets('merge Confirm dispatches and renders status card', (tester) async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await _seed(db, actionsJson: _actionsJson);
    Map<String, dynamic>? sentBody;
    final adapter = _RecordingAdapter(_handler(
      onCommand: (options) {
        sentBody = (options.data as Map).cast<String, dynamic>();
        return {
          'ok': true,
          'message': 'Merged PR #7',
          'card': _statusCard('Merged PR #7'),
        };
      },
    ));
    final dio = Dio()..httpClientAdapter = adapter;
    final container = await _container(
      db,
      DioClient(baseUrl: 'https://test.local', dio: dio, token: 't', username: 'alice'),
    );
    addTearDown(container.dispose);
    await _pumpScreen(tester, container);

    await tester.ensureVisible(find.text('Merge'));
    await tester.pump();
    await tester.tap(find.text('Merge'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Confirm'));
    await tester.pump(const Duration(milliseconds: 120));
    await tester.pump();

    expect(sentBody?['command'], 'merge');
    expect(sentBody?['target_number'], 7);
    expect(find.text('Merged PR #7'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('request_changes sheet requires feedback before Confirm', (tester) async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await _seed(db, actionsJson: _actionsJson);
    Map<String, dynamic>? sentBody;
    final adapter = _RecordingAdapter(_handler(
      onCommand: (options) {
        sentBody = (options.data as Map).cast<String, dynamic>();
        return {
          'ok': true,
          'message': 'Requested changes on PR #7',
          'card': _statusCard('Requested changes on PR #7'),
        };
      },
    ));
    final dio = Dio()..httpClientAdapter = adapter;
    final container = await _container(
      db,
      DioClient(baseUrl: 'https://test.local', dio: dio, token: 't', username: 'alice'),
    );
    addTearDown(container.dispose);
    await _pumpScreen(tester, container);

    await tester.ensureVisible(find.text('Request changes'));
    await tester.pump();
    await tester.tap(find.text('Request changes'));
    await tester.pumpAndSettle();
    expect(find.text('Request changes'), findsWidgets);

    FilledButton confirmButton() =>
        tester.widget(find.widgetWithText(FilledButton, 'Confirm'));
    expect(confirmButton().onPressed, isNull);

    final sheetField = find.ancestor(
      of: find.text('Review feedback (required)'),
      matching: find.byType(TextField),
    );
    await tester.enterText(sheetField, 'Please handle null');
    await tester.pump(const Duration(milliseconds: 50));
    expect(confirmButton().onPressed, isNotNull);

    await tester.tap(find.widgetWithText(FilledButton, 'Confirm'));
    await tester.pump(const Duration(milliseconds: 120));
    await tester.pump();
    expect(sentBody?['command'], 'request_changes');
    expect((sentBody?['args'] as Map)['body'], 'Please handle null');
  });

  testWidgets('rebase dispatches directly with in-flight spinner, no double-send', (tester) async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await _seed(db, actionsJson: _actionsJson);
    final adapter = _RecordingAdapter(_handler(
      onCommand: (_) => {
        'ok': true,
        'message': 'Dispatched @dependabot rebase on #7',
        'card': _statusCard('Dispatched @dependabot rebase on #7'),
      },
    ));
    adapter.gate = Completer<void>();
    final dio = Dio()..httpClientAdapter = adapter;
    final container = await _container(
      db,
      DioClient(baseUrl: 'https://test.local', dio: dio, token: 't', username: 'alice'),
    );
    addTearDown(container.dispose);
    await _pumpScreen(tester, container);

    await tester.tap(find.text('Rebase'));
    await tester.pump(const Duration(milliseconds: 60));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsWidgets);

    // Tapping again while in flight must not dispatch twice.
    await tester.tap(find.text('Rebase'), warnIfMissed: false);
    await tester.pump(const Duration(milliseconds: 30));
    expect(
      adapter.requests.where((r) => r.path.contains('/command')).length,
      1,
    );

    adapter.gate!.complete();
    await tester.pump(const Duration(milliseconds: 120));
    await tester.pump();
    expect(find.text('Dispatched @dependabot rebase on #7'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Ask Copilot chip prefills composer with @copilot', (tester) async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await _seed(
      db,
      botLogin: 'copilot-swe-agent[bot]',
      actionsJson:
          '[{"id":"ask_copilot","label":"Ask Copilot","command":"ask_copilot","destructive":false}]',
    );
    final copilotThread = botThreadJson()
      ..['bot_login'] = 'copilot-swe-agent[bot]'
      ..['display_name'] = 'GitHub Copilot';
    final copilotMsg = botMessageJson()
      ..['bot_login'] = 'copilot-swe-agent[bot]'
      ..['actions'] = <Map<String, dynamic>>[
        {'id': 'ask_copilot', 'label': 'Ask Copilot', 'command': 'ask_copilot', 'destructive': false},
      ];
    final adapter = _RecordingAdapter((options) {
      if (options.path.contains('/messages')) {
        return {'messages': [copilotMsg], 'next_cursor': null};
      }
      if (options.path.contains('/command')) {
        return {'ok': true, 'message': 'Sent', 'card': _statusCard('Sent')};
      }
      if (options.path == '/bots/threads') {
        return {'threads': [copilotThread]};
      }
      return {'repos': <dynamic>[]};
    });
    final dio = Dio()..httpClientAdapter = adapter;
    final container = await _container(
      db,
      DioClient(baseUrl: 'https://test.local', dio: dio, token: 't', username: 'alice'),
    );
    addTearDown(container.dispose);
    await _pumpScreen(tester, container);

    await tester.tap(find.text('Ask Copilot'));
    await tester.pump(const Duration(milliseconds: 60));
    await tester.pump();
    final field = tester.widget<TextField>(find.byType(TextField).last);
    expect(field.controller?.text, startsWith('@copilot'));
    expect(
      adapter.requests.where((r) => r.path.contains('/command')),
      isEmpty,
    );
  });

  for (final brightness in Brightness.values) {
    final label = brightness == Brightness.dark ? 'Dark' : 'Light';
    for (final entry in <(String, String)>[
      ('403', "You don't have permission to run merge."),
      ('422', 'GitHub could not apply that action (merge conflict).'),
      ('429', 'GitHub rate limit reached. Try again shortly.'),
    ]) {
      testWidgets('error status card ${entry.$1} renders ($label)', (tester) async {
        final colors =
            brightness == Brightness.dark ? AppColors.dark : AppColors.light;
        final message = BotMessageInfo(
          id: 'err-1',
          threadId: 'thread-1',
          botLogin: 'dependabot[bot]',
          repoFullName: 'alice/repo',
          kind: 'status',
          title: entry.$2,
          state: 'error',
          metaJson: '{"code": "error_${entry.$1}"}',
          createdAt: 1700000001000,
        );
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(
              brightness: brightness,
              scaffoldBackgroundColor: colors.bgCanvas,
            ),
            home: Scaffold(
              body: SingleChildScrollView(
                child: BotMessageCard(message: message, colors: colors),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(find.text(entry.$2), findsOneWidget);
        expect(find.text('ERROR'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  }
}
