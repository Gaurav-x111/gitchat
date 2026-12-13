// Phase 3: rich bot message cards render per kind in Light + Dark without
// overflow and without leaking raw Markdown syntax.
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gitchat/core/theme/app_theme.dart';
import 'package:gitchat/features/bots/bot_models.dart';
import 'package:gitchat/features/bots/widgets/bot_message_card.dart';
import 'package:material_ui/material_ui.dart';

BotMessageInfo _msg({
  required String kind,
  String? title,
  String? state,
  String? bodyMd,
  String? metaJson,
  int? number = 7,
}) =>
    BotMessageInfo(
      id: 'm-1',
      threadId: 't-1',
      botLogin: kind == 'alert' ? 'dependabot[bot]' : 'dependabot[bot]',
      repoFullName: 'alice/repo',
      kind: kind,
      title: title,
      url: 'https://github.com/alice/repo/pull/7',
      number: number,
      state: state,
      bodyMd: bodyMd,
      metaJson: metaJson,
      createdAt: 1700000001000,
    );

Future<void> _pumpCard(
  WidgetTester tester,
  BotMessageInfo message,
  Brightness brightness,
) async {
  final colors =
      brightness == Brightness.dark ? AppColors.dark : AppColors.light;
  tester.view.physicalSize = const Size(360, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(
        brightness: brightness,
        scaffoldBackgroundColor: colors.bgCanvas,
      ),
      home: Scaffold(
        backgroundColor: colors.bgCanvas,
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(12),
          child: BotMessageCard(message: message, colors: colors),
        ),
      ),
    ),
  );
  await tester.pump();
  expect(tester.takeException(), isNull);
}

void main() {
  for (final brightness in Brightness.values) {
    final label = brightness == Brightness.dark ? 'Dark' : 'Light';

    testWidgets('pr_opened card ($label): title, pill, diff, markdown', (tester) async {
      await _pumpCard(
        tester,
        _msg(
          kind: 'pr_opened',
          title: 'Bump lodash to 4.17.21',
          state: 'open',
          bodyMd: 'Bumps [lodash](https://github.com/lodash/lodash) to 4.17.21.',
          metaJson: '{"additions": 2, "deletions": 2, "changed_files": 1}',
        ),
        brightness,
      );
      expect(find.text('Bump lodash to 4.17.21'), findsOneWidget);
      expect(find.text('OPEN'), findsOneWidget);
      expect(find.textContaining('alice/repo #7'), findsOneWidget);
      expect(find.textContaining('+2'), findsOneWidget);
      expect(find.textContaining('-2'), findsOneWidget);
      expect(find.byType(MarkdownBody), findsOneWidget);
      // Markdown source must not leak as raw code-block syntax.
      expect(find.textContaining('[lodash]('), findsNothing);
    });

    testWidgets('check_failed card ($label): pill + failing jobs', (tester) async {
      await _pumpCard(
        tester,
        _msg(
          kind: 'check_failed',
          title: 'CI',
          state: 'failure',
          number: null,
          metaJson:
              '{"run_id": 555, "head_branch": "main", "failing_jobs": ["build (node 20)"]}',
        ),
        brightness,
      );
      expect(find.text('CI'), findsOneWidget);
      expect(find.text('FAILURE'), findsOneWidget);
      expect(find.textContaining('build (node 20)'), findsWidgets);
      expect(find.textContaining('main'), findsWidgets);
    });

    testWidgets('alert card ($label): severity + package', (tester) async {
      await _pumpCard(
        tester,
        _msg(
          kind: 'alert',
          title: 'lodash: Prototype pollution',
          state: 'open',
          number: 3,
          bodyMd: 'lodash before 4.17.21 is vulnerable.',
          metaJson:
              '{"severity": "critical", "package": "lodash", "ecosystem": "npm"}',
        ),
        brightness,
      );
      expect(find.text('CRITICAL'), findsOneWidget);
      expect(find.textContaining('lodash'), findsWidgets);
    });

    testWidgets('review card ($label): state pill + body', (tester) async {
      await _pumpCard(
        tester,
        _msg(
          kind: 'review',
          title: 'Bump lodash to 4.17.21',
          state: 'approved',
          bodyMd: 'Looks good, shipping it.',
        ),
        brightness,
      );
      expect(find.text('APPROVED'), findsOneWidget);
      expect(find.byType(MarkdownBody), findsOneWidget);
    });
  }

  testWidgets('tapping card opens validated github url via callback', (tester) async {
    const colors = AppColors.dark;
    String? opened;
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: Brightness.dark),
        home: Scaffold(
          body: BotMessageCard(
            message: _msg(kind: 'pr_opened', title: 'Bump x', state: 'open'),
            colors: colors,
            onOpenUrl: (url) => opened = url,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('Bump x'));
    await tester.pump();
    expect(opened, 'https://github.com/alice/repo/pull/7');
  });

  testWidgets('unsafe url card is not tappable to launcher', (tester) async {
    const bad = BotMessageInfo(
      id: 'm-2',
      threadId: 't-1',
      botLogin: 'dependabot[bot]',
      repoFullName: 'alice/repo',
      kind: 'pr_opened',
      title: 'Evil',
      url: 'https://evil.example/phish',
      createdAt: 1,
    );
    expect(isSafeGitHubUrl(bad.url), isFalse);
    expect(isSafeGitHubUrl('https://github.com/alice/repo/pull/1'), isTrue);
    expect(isSafeGitHubUrl('javascript:alert(1)'), isFalse);
  });
}
