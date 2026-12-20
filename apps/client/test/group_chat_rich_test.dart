// Group chat overhaul: zero call buttons, clustered bubbles with colored
// names, reaction pills, collapsible Seen-by, deterministic ordering,
// date dividers, admin status card, composer/attachment sheet, GIF rules,
// link scheme guard, camera permission + lifecycle handling.
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';

import 'package:gitchat/features/di/providers.dart';
import 'package:gitchat/features/group_chat/group_theme.dart';
import 'package:gitchat/features/group_chat/models/group_message.dart';
import 'package:gitchat/features/group_chat/screens/group_camera_screen.dart';
import 'package:gitchat/features/group_chat/screens/group_chat_screen.dart';
import 'package:gitchat/features/group_chat/screens/group_info_screen.dart';
import 'package:gitchat/features/group_chat/widgets/group_gif_picker.dart';
import 'package:gitchat/features/group_chat/widgets/group_seen_by.dart';

GroupMessage msg({
  required String id,
  String? tempId,
  int? seq,
  String sender = 'alice',
  String senderId = 'u-alice',
  String text = 'hello',
  String type = 'text',
  Map<String, dynamic>? attachment,
  DateTime? at,
  String status = 'sent',
  List<GroupReaction> reactions = const [],
}) =>
    GroupMessage(
      id: id,
      clientTempId: tempId,
      groupSeq: seq,
      senderId: senderId,
      senderUsername: sender,
      text: text,
      msgType: type,
      attachment: attachment,
      createdAt: at ?? DateTime.now().subtract(const Duration(minutes: 5)),
      status: status,
      reactions: reactions,
    );

const members = [
  GroupMember(userId: 'u-alice', username: 'alice', role: 'owner'),
  GroupMember(userId: 'u-bob', username: 'bob', role: 'member', lastReadSeq: 9),
  GroupMember(userId: 'u-rina', username: 'rina', role: 'member', lastReadSeq: 9),
];

GroupInfoData makeGroupInfo({
  String role = 'owner',
  String? statusText = 'Focus week',
  String? statusBy = 'alice',
}) =>
    GroupInfoData(
      id: 'g1',
      name: 'Weekend Hikers',
      statusText: statusText,
      statusUpdatedBy: 'u-alice',
      statusUpdatedByUsername: statusBy,
      statusUpdatedAt: DateTime.now().subtract(const Duration(minutes: 12)),
      settings: const {'onlyAdminsEditInfo': true},
      memberCount: 3,
      myRole: role,
    );

Widget scopedApp(Widget child) => ProviderScope(
      overrides: [
        githubFollowingProvider
            .overrideWith((ref) async* { yield const <FollowingUser>[]; }),
      ],
      child: MaterialApp(home: child),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('pure helpers', () {
    test('sender color is deterministic per userId', () {
      expect(senderColorForUserId('u-alice'),
          senderColorForUserId('u-alice'));
      expect(kGroupSenderPalette, contains(senderColorForUserId('u-alice')));
    });

    test('date dividers: Today/Yesterday/Mon, Aug 17 in local tz', () {
      final now = DateTime(2026, 8, 19, 10, 0);
      expect(formatGroupDateDivider(now, now), 'Today');
      expect(
          formatGroupDateDivider(
              now.subtract(const Duration(days: 1)), now),
          'Yesterday');
      expect(formatGroupDateDivider(DateTime(2026, 8, 17), now), 'Mon, Aug 17');
    });

    test('sorting by groupSeq and dedupe by clientTempId', () {
      final server = msg(id: 'srv-1', tempId: 't1', seq: 5, text: 'confirmed');
      final optimistic =
          msg(id: 'local-t1', tempId: 't1', text: 'confirmed', status: 'sending');
      final later = msg(id: 'srv-2', tempId: 't2', seq: 6);
      final older = msg(id: 'srv-0', tempId: 't0', seq: 4);
      final out = sortAndDedupeGroupMessages([later, optimistic, older, server]);
      expect(out.map((m) => m.groupSeq), [4, 5, 6]);
      expect(out[1].id, 'srv-1', reason: 'server row wins over optimistic');
      expect(out.length, 3);
    });

    test('link guard blocks non-http(s); GIF skips compression', () {
      expect(isSafeExternalUrl('https://example.com/x'), isTrue);
      expect(isSafeExternalUrl('http://example.com/x'), isTrue);
      expect(isSafeExternalUrl('javascript:alert(1)'), isFalse);
      expect(isSafeExternalUrl('intent://scan'), isFalse);
      expect(isSafeExternalUrl('file:///etc/passwd'), isFalse);
      expect(isSafeExternalUrl('data:text/html;base64,SGk='), isFalse);
      expect(groupImageNeedsCompression('image/gif'), isFalse);
      expect(groupImageNeedsCompression('photo.gif'), isFalse);
      expect(groupImageNeedsCompression('image/jpeg'), isTrue);
    });
  });

  group('GroupChatScreen', () {
    testWidgets('no call buttons; clustered bubbles; reactions; seen-by',
        (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final now = DateTime.now();
      final messages = [
        msg(
          id: 'm1',
          seq: 7,
          sender: 'bob',
          senderId: 'u-bob',
          text: 'trail is clear',
          at: now.subtract(const Duration(minutes: 4)),
          reactions: const [
            GroupReaction(emoji: '❤️', count: 3, users: ['u-a', 'u-b', 'u-c']),
          ],
        ),
        msg(
          id: 'm2',
          seq: 8,
          sender: 'bob',
          senderId: 'u-bob',
          text: 'bring water',
          at: now.subtract(const Duration(minutes: 3)),
        ),
        msg(
          id: 's1',
          seq: 9,
          sender: 'alice',
          text: 'alice set the status',
          type: 'system',
          at: now.subtract(const Duration(minutes: 2)),
        ),
        msg(
          id: 'm3',
          seq: 9,
          sender: 'alice',
          text: 'see you at dawn',
          at: now.subtract(const Duration(minutes: 1)),
        ),
      ];
      // Note: bob lastReadSeq 9 >= alice's seq 9 -> seen by them.
      await tester.pumpWidget(scopedApp(GroupChatScreen(
        groupId: 'g1',
        loadRemote: false,
        currentUsername: 'alice',
        initialGroup: makeGroupInfo(),
        initialMembers: members,
        initialMessages: messages,
      )));
      await tester.pump();

      // ZERO audio/video call buttons in app bar / body.
      expect(find.byIcon(Icons.call), findsNothing);
      expect(find.byIcon(Icons.videocam), findsNothing);
      expect(find.byIcon(Icons.call_end), findsNothing);
      expect(find.text('Voice call'), findsNothing);
      expect(find.text('Video call'), findsNothing);

      // App bar essentials.
      expect(find.byIcon(Icons.arrow_back_rounded), findsOneWidget);
      expect(find.byIcon(Icons.info_outline_rounded), findsOneWidget);
      expect(find.byIcon(Icons.more_vert_rounded), findsOneWidget);
      expect(find.text('Weekend Hikers'), findsOneWidget);
      expect(find.textContaining('3 members • Active'), findsOneWidget);

      // Privacy banner (honest non-E2EE copy) + Today divider + system pill.
      expect(find.textContaining('Only members can read messages here'),
          findsOneWidget);
      expect(find.text('Today'), findsOneWidget);
      expect(find.text('alice set the status'), findsOneWidget);

      // Clustered incoming: colored name once (cluster start), both texts.
      expect(find.text('bob'), findsOneWidget);
      expect(find.text('trail is clear'), findsOneWidget);
      expect(find.text('bring water'), findsOneWidget);

      // Outgoing steel-blue bubble present.
      expect(
        find.byWidgetPredicate((w) =>
            w is Container &&
            w.decoration is BoxDecoration &&
            (w.decoration as BoxDecoration).color ==
                const Color(0xFF263854)),
        findsWidgets,
      );

      // Reaction pill.
      expect(find.textContaining('❤️ 3'), findsOneWidget);

      // Seen-by pill collapsed (reader name hidden until expanded).
      expect(find.textContaining('Seen by 2'), findsOneWidget);
      expect(find.text('rina'), findsNothing);
      await tester.tap(find.textContaining('Seen by 2'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('rina'), findsOneWidget);

      // Composer: paperclip, in-pill camera, GIF (empty), blue send.
      expect(find.byIcon(Icons.attach_file_rounded), findsOneWidget);
      expect(find.byIcon(Icons.camera_alt_outlined), findsOneWidget);
      expect(find.byIcon(Icons.gif_box_outlined), findsOneWidget);
      expect(find.byIcon(Icons.send_rounded), findsOneWidget);
      expect(find.widgetWithText(TextField, 'Message Weekend Hikers'),
          findsOneWidget);

      // Overflow menu: Group Info/Search/Mute, still no calls.
      await tester.tap(find.byIcon(Icons.more_vert_rounded));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Group Info'), findsOneWidget);
      expect(find.text('Search messages'), findsOneWidget);
      expect(find.text('Mute notifications'), findsOneWidget);
      expect(find.byIcon(Icons.call), findsNothing);
      expect(find.byIcon(Icons.videocam), findsNothing);
      await tester.tapAt(const Offset(10, 10));
      await tester.pump(const Duration(milliseconds: 300));

      // Attachment sheet: Camera / Gallery / GIF / File tiles.
      await tester.tap(find.byIcon(Icons.attach_file_rounded));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Camera'), findsOneWidget);
      expect(find.text('Gallery'), findsOneWidget);
      expect(find.text('GIF'), findsOneWidget);
      expect(find.text('File'), findsOneWidget);
      expect(find.byIcon(Icons.call), findsNothing);
    });

    testWidgets('standalone Seen-by pill expands to reader drawer',
        (tester) async {
      await tester.pumpWidget(scopedApp(const Scaffold(
        body: Center(
          child: GroupSeenByBar(
            readers: [SeenByEntry(name: 'rina')],
            latestReadAt: null,
          ),
        ),
      )));
      await tester.pump();
      expect(find.textContaining('Seen by 1'), findsOneWidget);
      expect(find.text('rina'), findsNothing);
      await tester.tap(find.textContaining('Seen by 1'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('rina'), findsOneWidget);
    });
  });

  group('GroupInfoScreen', () {
    testWidgets('admin sees Edit status with author+time; zero call buttons',
        (tester) async {
      tester.view.physicalSize = const Size(1080, 2600);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(scopedApp(GroupInfoScreen(
        groupId: 'g1',
        loadRemote: false,
        initialGroup: makeGroupInfo(role: 'admin'),
        initialMembers: members,
      )));
      await tester.pump();
      expect(find.text('Edit status'), findsOneWidget);
      expect(find.text('Focus week'), findsOneWidget);
      expect(find.text('History'), findsOneWidget);
      expect(find.textContaining('Updated by alice'), findsOneWidget);
      for (final tab in ['Media', 'GIFs', 'Files', 'Links']) {
        expect(find.text(tab), findsOneWidget);
      }
      await tester.dragUntilVisible(
          find.textContaining('Members (3)'), find.byType(ListView), const Offset(0, -220));
      await tester.pump();
      expect(find.textContaining('Members (3)'), findsOneWidget);
      expect(find.text('Owner'), findsOneWidget);
      await tester.dragUntilVisible(
          find.text('Leave Group'), find.byType(ListView), const Offset(0, -220));
      await tester.pump();
      expect(find.text('Leave Group'), findsOneWidget);
      expect(find.byIcon(Icons.call), findsNothing);
      expect(find.byIcon(Icons.videocam), findsNothing);
    });

    testWidgets('regular member sees read-only status', (tester) async {
      tester.view.physicalSize = const Size(1080, 2600);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(scopedApp(GroupInfoScreen(
        groupId: 'g1',
        loadRemote: false,
        initialGroup: makeGroupInfo(role: 'member'),
        initialMembers: members,
      )));
      await tester.pump();
      expect(find.text('Focus week'), findsOneWidget);
      expect(find.text('Edit status'), findsNothing);
    });
  });

  group('GIF picker', () {
    test('validateGifUrl requires direct https .gif', () {
      expect(validateGifUrl('https://x.com/a.gif'), isNull);
      expect(validateGifUrl('http://x.com/a.gif'), isNotNull);
      expect(validateGifUrl('javascript:alert(1)'), isNotNull);
      expect(validateGifUrl('https://x.com/page'), isNotNull);
    });

    testWidgets('paste URL flow previews then sends; bad scheme rejected',
        (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      GroupGifSelection? result;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: FilledButton(
                onPressed: () async {
                  result = await showGroupGifPickerSheet(context);
                },
                child: const Text('Open GIF picker'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('Open GIF picker'));
      await tester.pumpAndSettle();
      expect(find.text('Upload / Paste URL'), findsOneWidget);
      expect(find.text('Search / Trending'), findsNothing);

      await tester.enterText(find.byType(TextField), 'javascript:alert(1)');
      await tester.ensureVisible(find.text('Preview'));
      await tester.pump();
      await tester.tap(find.text('Preview'));
      await tester.pump();
      expect(find.text('Enter a direct https .gif URL.'), findsOneWidget);

      await tester.enterText(
          find.byType(TextField), 'https://example.com/cat.gif');
      await tester.ensureVisible(find.text('Preview'));
      await tester.pump();
      await tester.tap(find.text('Preview'));
      await tester.pump();
      expect(find.text('Send GIF'), findsOneWidget);
      await tester.ensureVisible(find.text('Send GIF'));
      await tester.pump();
      await tester.tap(find.text('Send GIF'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(result?.url, 'https://example.com/cat.gif');
    });
  });

  group('camera screen', () {
    test('lifecycle helper + zoom clamp', () {
      expect(shouldDisposeCameraForLifecycle(AppLifecycleState.paused), isTrue);
      expect(
          shouldDisposeCameraForLifecycle(AppLifecycleState.inactive), isTrue);
      expect(shouldDisposeCameraForLifecycle(AppLifecycleState.resumed),
          isFalse);
      expect(clampCameraZoom(99, 1, 8), 8);
      expect(clampCameraZoom(0.5, 1, 8), 1);
    });

    testWidgets('permanent denial shows Open App Settings, disposes cleanly',
        (tester) async {
      var settingsCalls = 0;
      await tester.pumpWidget(MaterialApp(
        home: GroupCameraScreen(
          permissionStatusChecker: () async =>
              PermissionStatus.permanentlyDenied,
          appSettingsOpener: () async => settingsCalls++,
        ),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Open App Settings'), findsOneWidget);
      await tester.tap(find.text('Open App Settings'));
      await tester.pump();
      expect(settingsCalls, 1);
      // Dispose cleanly (remove from tree).
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(find.text('Open App Settings'), findsNothing);
    });
  });
}
