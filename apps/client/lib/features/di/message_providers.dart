// apps/client/lib/features/di/message_providers.dart
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

export '../../engines/transport/chat_repository.dart';

import '../../data/database/app_database_instance.dart';
import '../../engines/transport/chat_repository.dart';
import 'pq_providers.dart';
import 'providers.dart';

final appDatabaseProvider = Provider<AppDatabase>((ref) {
  final db = openAppDatabase();
  ref.onDispose(db.close);
  return db;
});

final chatRepositoryProvider = FutureProvider<ChatRepository>((ref) async {
  final auth = ref.watch(authNotifierProvider);
  if (!auth.isAuthenticated || auth.user == null) {
    throw StateError('Chat repository requires an authenticated account');
  }
  final engine = ref.watch(transportEngineProvider);
  final repository = ChatRepository(
    db: ref.watch(appDatabaseProvider),
    transport: engine,
    decrypt: engine.decryptMessage,
    currentUser: auth.user!,
  );
  ref.onDispose(() => unawaited(repository.dispose()));
  // Don't gate first render on network sync: hand out the repository now
  // (Drift-backed reads work immediately) and drain the inbox/flush the
  // outbox in the background. InboxSyncService also ticks every 5s.
  unawaited(() async {
    try {
      await repository.syncInbox();
      await repository.flushOutgoing();
    } on Object catch (_) {
      // Retried by InboxSyncService ticks.
    }
  }());
  return repository;
});

final conversationMessagesProvider =
    StreamProvider.family<List<DbMessage>, String>((ref, peer) async* {
  final auth = ref.watch(authNotifierProvider);
  if (!auth.isAuthenticated) {
    yield <DbMessage>[];
    return;
  }
  final repository = await ref.watch(chatRepositoryProvider.future);
  yield* repository.watchConversation(peer);
});

final connectivityProvider = StreamProvider<ConnectivityState>((ref) async* {
  final auth = ref.watch(authNotifierProvider);
  if (!auth.isAuthenticated) {
    yield const ConnectivityState();
    return;
  }
  final repository = await ref.watch(chatRepositoryProvider.future);
  yield repository.connectivity;
  yield* repository.connectivityStream;
});

/// Polls the inbox and retries the outgoing queue. Reconnect triggers an
/// immediate drain in addition to the periodic tick.
class InboxSyncService {
  InboxSyncService(this._ref) {
    _timer = Timer.periodic(const Duration(seconds: 5), (_) => unawaited(tick()));
    _connectivity = _ref.listen<AuthState>(authNotifierProvider, (_, next) {
      if (next.isAuthenticated) unawaited(tick());
    });
  }

  final Ref _ref;
  late final Timer _timer;
  late final ProviderSubscription<AuthState> _connectivity;
  bool _syncing = false;

  Future<void> tick() async {
    if (_syncing) return;
    _syncing = true;
    try {
      final auth = _ref.read(authNotifierProvider);
      if (!auth.isAuthenticated) return;
      final repo = await _ref.read(chatRepositoryProvider.future);
      await repo.syncInbox();
      await repo.flushOutgoing();
    } on Object {
      // Transient network/DB failures are retried on the next tick.
    } finally {
      _syncing = false;
    }
  }

  void dispose() {
    _timer.cancel();
    _connectivity.close();
  }
}

final inboxSyncServiceProvider = Provider<InboxSyncService>((ref) {
  final service = InboxSyncService(ref);
  ref.onDispose(service.dispose);
  return service;
});

/// Called on sign-out / account switch to guarantee no message or inbox row
/// from the previous account survives into the next session.
Future<void> wipeChatData(WidgetRef ref) async {
  final db = ref.read(appDatabaseProvider);
  await db.delete(db.messages).go();
  await db.delete(db.offlineInbox).go();
}
