// Hardening regression: release error sanitization, OAuth state
// verification, secure-storage legacy migration, EXIF stripping + media
// magic validation, runtime-integrity parsing, and privacy toggles.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gitchat/core/security/app_logger.dart';
import 'package:gitchat/core/security/runtime_integrity_service.dart';
import 'package:gitchat/core/utils/local_media.dart';
import 'package:gitchat/features/auth/auth_service.dart';
import 'package:gitchat/features/di/providers.dart';
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';

class _FakeSecureStorage extends FlutterSecureStorage {
  _FakeSecureStorage(this.map);
  final Map<String, String> map;

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async =>
      map[key];

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (value == null) {
      map.remove(key);
    } else {
      map[key] = value;
    }
  }

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async =>
      map.remove(key);

  @override
  Future<void> deleteAll({
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async =>
      map.clear();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('release error sanitization', () {
    test('release mode returns a generic message with no internals', () {
      final out = userVisibleError(
        Exception('PlatformException token=abc123 https://internal.workers.dev/x'),
        release: true,
      );
      expect(out, 'Something went wrong. Please try again.');
      expect(out, isNot(contains('workers.dev')));
    });

    test('debug mode strips URLs, tokens, and stack lines', () {
      final out = userVisibleError(
        Exception(
            'HttpException: GET https://gitchat-server.080bei018.workers.dev/messages failed Bearer sekret-token-1234567890\n#0      main (package:gitchat/main.dart:42)'),
        release: false,
      );
      expect(out, isNot(contains('workers.dev')));
      expect(out, isNot(contains('sekret')));
      expect(out, isNot(contains('package:')));
      expect(out, contains('HttpException'));
    });

    test('sanitizeErrorText redacts long secret-looking blobs', () {
      final out = sanitizeErrorText('token ${'a1B2' * 16} value');
      expect(out, isNot(contains('a1B2a1B2')));
      expect(out, contains('[redacted]'));
    });
  });

  group('OAuth state verification', () {
    test('accepts matching nonce and Linux port composite', () {
      expect(verifyOAuthState('abc123', 'abc123'), isTrue);
      expect(verifyOAuthState('8080::abc123', 'abc123'), isTrue);
    });

    test('rejects mismatch, missing, and empty state', () {
      expect(verifyOAuthState('evil', 'abc123'), isFalse);
      expect(verifyOAuthState(null, 'abc123'), isFalse);
      expect(verifyOAuthState('', 'abc123'), isFalse);
      expect(verifyOAuthState('8080::evil', 'abc123'), isFalse);
    });

    test('constantTimeEquals handles length differences', () {
      expect(constantTimeEquals('same', 'same'), isTrue);
      expect(constantTimeEquals('same', 'samf'), isFalse);
      expect(constantTimeEquals('short', 'shorter'), isFalse);
    });
  });

  group('secure storage migration', () {
    test('legacy plaintext tokens move to secure storage and are deleted', () async {
      SharedPreferences.setMockInitialValues({
        'access_token': 'jwt-123',
        'github_access_token': 'gh-456',
        'username': 'alice',
      });
      final prefs = await SharedPreferences.getInstance();
      final backing = <String, String>{};
      final store = SecureSessionStore(storage: _FakeSecureStorage(backing));

      final moved = await store.migrateLegacy(prefs);
      expect(moved, 2);
      expect(backing['access_token'], 'jwt-123');
      expect(store.cached('github_access_token'), 'gh-456');
      expect(prefs.getString('access_token'), isNull);
      expect(prefs.getString('github_access_token'), isNull);
      // Non-secret prefs survive.
      expect(prefs.getString('username'), 'alice');

      // Idempotent second run.
      expect(await store.migrateLegacy(prefs), 0);
    });
  });

  group('runtime integrity parsing', () {
    test('debugger in release is compromising; clean report is not', () {
      final tampered = parseRuntimeIntegrityReport({
        'debuggerAttached': true,
        'debuggable': true,
      });
      expect(tampered.isCompromised(isRelease: true), isTrue);
      expect(const RuntimeIntegrityService().exportBlocked(tampered), isTrue);

      final clean = parseRuntimeIntegrityReport(null);
      expect(clean.isCompromised(isRelease: true), isFalse);
      expect(clean.hasWarning, isFalse);
    });

    test('emulator signal warns without blocking export', () {
      final emu = parseRuntimeIntegrityReport({'emulatorSuspected': true});
      expect(emu.hasWarning, isTrue);
      expect(emu.isCompromised(isRelease: true), isFalse);
    });
  });

  group('privacy settings state', () {
    test('block-screenshots and hide-preview persist to prefs', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final notifier = SettingsNotifier(prefs);
      expect(notifier.state.blockScreenshots, isFalse);
      expect(notifier.state.hideMessagePreview, isFalse);

      await notifier.setBlockScreenshots(true);
      await notifier.setHideMessagePreview(true);
      expect(prefs.getBool('block_screenshots'), isTrue);
      expect(prefs.getBool('hide_message_preview'), isTrue);
      expect(notifier.state.blockScreenshots, isTrue);
      expect(notifier.state.hideMessagePreview, isTrue);
      notifier.dispose();
    });
  });

  group('media validation + EXIF stripping', () {
    test('magic-byte validation accepts real signatures, rejects fakes', () {
      final png = Uint8List.fromList(
          [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 1, 2, 3]);
      expect(validateUploadMedia(png, 'image/png'), isNull);
      expect(
        validateUploadMedia(png, 'image/jpeg'),
        'File content does not match its type.',
      );
      expect(
        validateUploadMedia(
            Uint8List.fromList('<svg onload=x>'.codeUnits), 'image/svg+xml'),
        'Unsupported file type.',
      );
      expect(matchesMediaMagicBytes(png, 'image/png'), isTrue);
      expect(validateUploadMedia(png, 'image/jpg'),
          'File content does not match its type.');
    });

    test('compression strips EXIF/GPS metadata via re-encode', () {
      final image = img.Image(width: 8, height: 8);
      img.fill(image, color: img.ColorRgb8(200, 30, 30));
      final jpg = img.encodeJpg(image);
      // Splice a valid APP1 Exif segment right after SOI, as a camera
      // would write (payload includes a fake GPS marker string).
      const exifPayload = 'ExifII*FAKEGPSMARKER';
      final payloadBytes = Uint8List.fromList(exifPayload.codeUnits);
      final segLen = payloadBytes.length + 2;
      final withExif = Uint8List.fromList([
        0xff, 0xd8, // SOI
        0xff, 0xe1, segLen >> 8, segLen & 0xff, // APP1 + length
        ...payloadBytes,
        ...jpg.sublist(2),
      ]);
      final uri = compressImageBytesToDataUri(withExif);
      expect(uri, startsWith('data:image/jpeg;base64,'));
      final outBytes = base64Decode(uri.split(',').last);
      expect(outBytes[0], 0xff);
      expect(outBytes[1], 0xd8);
      expect(String.fromCharCodes(outBytes), isNot(contains('Exif')));
      expect(String.fromCharCodes(outBytes), isNot(contains('FAKEGPSMARKER')));
    });
  });
}
