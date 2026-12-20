// apps/client/lib/features/di/feature_providers.dart
import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/network/rate_limit_breaker.dart';
import '../../core/storage/local_db.dart';
import '../../core/telemetry/local_perf_telemetry.dart';
import '../../core/theme/smooth_mode.dart';
import '../../engines/transport/outbox_worker.dart';
import '../chat/scheduled_message_service.dart';
import '../privacy/privacy_preferences.dart';
import '../security/app_lock_service.dart';
import '../updates/update_service.dart';
import 'message_providers.dart' show chatRepositoryProvider;
import 'pq_providers.dart';
import 'providers.dart';

/// Global free-tier protection breaker shared by HTTP, WebSocket and all
/// background loops.
final rateLimitBreakerProvider = Provider<RateLimitBreaker>(
  (ref) => sharedRateLimitBreaker,
);

/// Lazily opened local SQLite store. Reuses the existing bundled sqlite3
/// native library. Bridges legacy SharedPreferences drafts/group caches
/// without wiping anything.
final localDbProvider = FutureProvider<LocalDb>((ref) async {
  LocalDb db;
  try {
    final dir = await getApplicationSupportDirectory();
    await dir.create(recursive: true);
    db = LocalDb.open('${dir.path}/gitchat_local.sqlite');
  } catch (_) {
    db = LocalDb.inMemory();
  }
  try {
    final prefs = await SharedPreferences.getInstance();
    final entries = <String, Object?>{};
    for (final key in prefs.getKeys()) {
      if (key.startsWith('chat_draft_') || key.startsWith('group_cache_')) {
        entries[key] = prefs.get(key);
      }
    }
    if (entries.isNotEmpty) db.bridgeLegacyEntries(entries);
  } catch (_) {
    // SharedPreferences unavailable (tests): continue with empty bridge.
  }
  ref.onDispose(db.close);
  return db;
});

/// Outbox drain sender. Group rows post to `/groups/:id/messages`; DM rows
/// use the transport engine (idempotent `client_temp_id`).
final outboxWorkerProvider = FutureProvider<OutboxWorker>((ref) async {
  final db = await ref.read(localDbProvider.future);
  final breaker = ref.watch(rateLimitBreakerProvider);
  return OutboxWorker(
    db: db,
    breaker: breaker,
    sender: (message) async {
      final auth = ref.read(authNotifierProvider);
      if (!auth.isAuthenticated || auth.user == null) {
        return const OutboxSendOutcome.retryable(error: 'not signed in');
      }
      try {
        if (message.conversationType == 'group') {
          final payload = message.payload;
          if (payload.isEmpty) {
            return const OutboxSendOutcome.permanent(error: 'empty payload');
          }
          await ref.read(dioClientProvider).post<dynamic>(
                '/groups/${Uri.encodeComponent(message.conversationId)}/messages',
                data: {
                  ...payload,
                  'client_temp_id': message.clientTempId,
                },
              );
          return const OutboxSendOutcome.sent();
        }
        final payload = message.payload;
        final content = '${payload['content'] ?? payload['text'] ?? ''}';
        final engine = ref.read(transportEngineProvider);
        final receipt = await engine.sendMessage(
          recipientUsername: message.conversationId,
          senderUsername: auth.user!.username,
          content: content,
          clientMessageId: message.clientTempId,
        );
        if (receipt.delivered || receipt.status == 'queued') {
          return const OutboxSendOutcome.sent();
        }
        return const OutboxSendOutcome.retryable(error: 'queued');
      } on DioException catch (e) {
        final status = e.response?.statusCode;
        if (OutboxPolicy.isPermanentStatus(status)) {
          return OutboxSendOutcome.permanent(
            statusCode: status,
            error: e.type.name,
          );
        }
        return OutboxSendOutcome.retryable(
          statusCode: status,
          error: e.type.name,
        );
      } on Object {
        return const OutboxSendOutcome.retryable(error: 'network');
      }
    },
  );
});

/// Foreground/resume dispatcher for scheduled messages.
final scheduledMessageServiceProvider =
    FutureProvider<ScheduledMessageService>((ref) async {
  final db = await ref.read(localDbProvider.future);
  final breaker = ref.watch(rateLimitBreakerProvider);
  final service = ScheduledMessageService(
    db: db,
    breaker: breaker,
    sender: (message) async {
      final auth = ref.read(authNotifierProvider);
      if (!auth.isAuthenticated || auth.user == null) return false;
      try {
        if (message.conversationType == 'group') {
          await ref.read(dioClientProvider).post<dynamic>(
                '/groups/${Uri.encodeComponent(message.conversationId)}/messages',
                data: {
                  'ciphertext': message.body,
                  'text': message.body,
                  'nonce': 'group-plain',
                  'client_temp_id': message.id,
                  'msg_type': 'text',
                },
              );
          return true;
        }
        final repo = await ref.read(chatRepositoryProvider.future);
        await repo.send(
          recipientUsername: message.conversationId,
          content: message.body,
          clientMessageId: message.id,
        );
        return true;
      } on Object {
        return false;
      }
    },
  );
  service.start();
  ref.onDispose(service.stop);
  return service;
});

final smoothModeProvider =
    StateNotifierProvider<SmoothModeController, SmoothMode>((ref) {
  SharedPreferences? prefs;
  try {
    prefs = ref.read(sharedPreferencesProvider);
  } on Object {
    prefs = null;
  }
  return SmoothModeController(prefs);
});

class SmoothModeController extends StateNotifier<SmoothMode> {
  SmoothModeController(this._prefs)
      : super(SmoothMode.parse(_prefs?.getString(kSmoothModePrefsKey)));

  final SharedPreferences? _prefs;

  void setMode(SmoothMode mode) {
    state = mode;
    unawaited(_prefs?.setString(kSmoothModePrefsKey, mode.storageValue));
  }
}

final privacyPreferencesProvider = StateNotifierProvider<
    PrivacyPreferencesController, PrivacyPreferences>((ref) {
  SharedPreferences? prefs;
  try {
    prefs = ref.read(sharedPreferencesProvider);
  } on Object {
    prefs = null;
  }
  return PrivacyPreferencesController(prefs);
});

final updateServiceProvider = Provider<UpdateService>((ref) {
  return UpdateService(breaker: ref.watch(rateLimitBreakerProvider));
});

final appLockProvider = Provider<AppLockService>((ref) {
  SharedPreferences? prefs;
  try {
    prefs = ref.read(sharedPreferencesProvider);
  } on Object {
    prefs = null;
  }
  final service = AppLockService(prefs: prefs);
  ref.onDispose(service.dispose);
  return service;
});

final localPerfTelemetryProvider = Provider<LocalPerfTelemetry>((ref) {
  return LocalPerfTelemetry(attachFrameCallbacks: true);
});

/// Last breaker state as a stream-like notifier for subtle UI banners.
final rateLimitActiveProvider = Provider<bool>((ref) {
  final breaker = ref.watch(rateLimitBreakerProvider);
  return breaker.isOpen;
});

/// Helper used by tests/tools to open an isolated in-memory database.
Future<LocalDb> openTestLocalDb() async => LocalDb.inMemory();

/// IO helper to check whether a local media file still exists.
bool localMediaFileExists(String path) {
  try {
    return File(path).existsSync();
  } catch (_) {
    return false;
  }
}
