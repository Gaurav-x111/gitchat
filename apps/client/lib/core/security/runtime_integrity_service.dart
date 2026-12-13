// apps/client/lib/core/security/runtime_integrity_service.dart
/// Runtime tamper/integrity guard backed by the native Android
/// `gitchat/security` MethodChannel (see MainActivity.kt):
/// debugger attachment, FLAG_DEBUGGABLE in release, emulator/root
/// artifacts, and hooking-framework traces. Tampering blocks key
/// export; emulator/root signals only warn (legitimate dev devices).
library;

import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter/services.dart';

class RuntimeIntegrityReport {
  const RuntimeIntegrityReport({
    this.debuggerAttached = false,
    this.debuggable = false,
    this.emulatorSuspected = false,
    this.rootSuspected = false,
    this.hookingSuspected = false,
  });

  final bool debuggerAttached;
  final bool debuggable;
  final bool emulatorSuspected;
  final bool rootSuspected;
  final bool hookingSuspected;

  /// Active tampering (vs. mere environment oddities).
  bool isCompromised({bool? isRelease}) {
    final release = isRelease ?? kReleaseMode;
    if (debuggerAttached || hookingSuspected) return true;
    if (release && debuggable) return true;
    return false;
  }

  bool get hasWarning =>
      isCompromised() || emulatorSuspected || rootSuspected;
}

/// Pure parser for the native channel payload (unit-testable).
RuntimeIntegrityReport parseRuntimeIntegrityReport(Map<dynamic, dynamic>? raw) {
  bool flag(String key) => raw?[key] == true;
  return RuntimeIntegrityReport(
    debuggerAttached: flag('debuggerAttached'),
    debuggable: flag('debuggable'),
    emulatorSuspected: flag('emulatorSuspected'),
    rootSuspected: flag('rootSuspected'),
    hookingSuspected: flag('hookingSuspected'),
  );
}

class RuntimeIntegrityService {
  const RuntimeIntegrityService({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel('gitchat/security');

  final MethodChannel _channel;

  static const RuntimeIntegrityReport _clean = RuntimeIntegrityReport();

  /// Query the native side. Any failure (desktop/web/no channel) yields
  /// a clean report — never blocks the app on unsupported platforms.
  Future<RuntimeIntegrityReport> checkIntegrity() async {
    try {
      final raw =
          await _channel.invokeMapMethod<dynamic, dynamic>('checkIntegrity');
      return parseRuntimeIntegrityReport(raw);
    } on Object {
      return _clean;
    }
  }

  /// Key export is blocked only on active tampering signals.
  bool exportBlocked(RuntimeIntegrityReport report) =>
      report.isCompromised();

  Future<void> assertExportAllowed() async {
    final report = await checkIntegrity();
    if (exportBlocked(report)) {
      throw StateError(
          'Key export blocked: runtime tampering detected on this device.');
    }
  }
}

/// Apply/remove FLAG_SECURE via the native app_links channel (blocks
/// screenshots + screen recording and hides recents snapshots).
/// Best-effort: unsupported platforms silently no-op.
Future<void> applySecureFlag(bool enabled) async {
  try {
    await const MethodChannel('gitchat/app_links')
        .invokeMethod<dynamic>('setSecureFlag', {'enabled': enabled});
  } on Object {
    // Desktop/web/tests: nothing to secure.
  }
}
