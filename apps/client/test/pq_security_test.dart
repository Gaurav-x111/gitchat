// Tests for the post-quantum UI helpers and chat security pill.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:gitchat/core/utils/pq_fingerprint.dart';
import 'package:gitchat/features/auth/models/user.dart';
import 'package:gitchat/features/chat/widgets/chat_pane.dart';
import 'package:gitchat/features/di/pq_providers.dart';
import 'package:gitchat/features/di/providers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('PQ fingerprints are stable, compact and distinct', () {
    const key = 'QUJDREVGR0hJSktMTU5PUFFSU1RVVldYWVo';
    expect(pqFingerprint(key), pqFingerprint(key));
    expect(pqFingerprint(key).length, 16);
    expect(pqFingerprint(key), isNot(pqFingerprint('other-key')));
    expect(pqFingerprint(''), '—');
    expect(truncateKey(key, head: 4, tail: 4), 'QUJD…YWVo');
  });

  testWidgets('Chat header shows PQ pill for a PQ peer', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    const peer = User(
      githubId: 1,
      username: 'bob',
      irohNodeId: 'node-bob-1234',
      publicKey: 'x25519-key',
      mlkem768PublicKeyB64: 'mlkem-key',
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          peerProvider('bob').overrideWith((ref) async => peer),
        ],
        child: const MaterialApp(home: ChatPane(username: 'bob')),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('PQ Encrypted (ML-KEM-768)'), findsOneWidget);
    await tester.tap(find.text('PQ Encrypted (ML-KEM-768)'));
    await tester.pumpAndSettle();
    expect(find.text('Encryption details'), findsOneWidget);
    expect(find.text('ML-KEM-768 fingerprint'), findsOneWidget);
  });

  testWidgets('Chat header falls back to classical E2E', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          peerProvider('bob').overrideWith(
            (ref) async => const User(githubId: 2, username: 'bob'),
          ),
        ],
        child: const MaterialApp(home: ChatPane(username: 'bob')),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Classical E2E'), findsOneWidget);
  });
}
