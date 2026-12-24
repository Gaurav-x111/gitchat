// apps/client/lib/features/di/message_providers.dart
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

export '../../engines/transport/chat_repository.dart';
export '../../engines/transport/realtime_socket_service.dart';

import '../../core/notifications/push_notification_service.dart';
import '../../data/database/app_database_instance.dart';
import '../../engines/transport/chat_repository.dart';
import '../../engines/transport/realtime_socket_service.dart';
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
      // Register this device's E2EE keys now (PUT /users/node) so peers
      // stop seeing us as key-less sign-in limbo.
      unawaited(ref
          .read(pqIdentityProvider.future)
          .then((_) {}, onError: (Object _) {}));
      await repository.syncInbox();
      await repository.flushOutgoing(force: true);
    } on Object catch (_) {
      // Retried by InboxSyncService ticks.
    }
  }());
  return repository;
});

/// Persistent USER_HUB socket service. Connects on auth-token load,
/// heartbeats/reconnects internally, and routes `message.new` /
/// `message.status` frames straight into the Drift repository.
final realtimeSocketProvider = Provider<RealtimeSocketService>((ref) {
  final client = ref.watch(dioClientProvider);
  final service = RealtimeSocketService(
    url: RealtimeSocketService.wsUrlFor(client.baseUrl),
    tokenResolver: () {
      final token = ref.read(authNotifierProvider).accessToken?.trim();
      if (token != null && token.isNotEmpty) return token;
      try {
        return ref.read(secureSessionStoreProvider).cached('access_token') ??
            ref.read(sharedPreferencesProvider).getString('access_token');
      } on Object {
        return null;
      }
    },
  );
  final eventSub = service.events.listen((event) async {
    try {
      final repo = await ref.read(chatRepositoryProvider.future);
      switch (event['type']) {
        case 'message.new':
          await repo.ingestHubMessage(event);
          await repo.flushOutgoing(force: true);
        case 'message.status':
          await repo.applyServerStatus(event);
      }
    } on Object catch (_) {
      // Delta poll / inbox sync reconciles anything missed.
    }
  });
  final connSub = service.connectionStream.listen((connected) {
    if (connected) {
      unawaited(ref.read(inboxSyncServiceProvider).tick());
    }
  });
  final authSub = ref.listen<AuthState>(authNotifierProvider, (_, next) {
    if (next.isAuthenticated) {
      unawaited(service.ensureConnected());
      unawaited(ref.read(inboxSyncServiceProvider).tick());
    }
  });
  final observer = _ResumeObserver(
    service,
    () => unawaited(ref.read(inboxSyncServiceProvider).tick()),
  );
  WidgetsBinding.instance.addObserver(observer);
  ref.onDispose(() async {
    WidgetsBinding.instance.removeObserver(observer);
    authSub.close();
    await connSub.cancel();
    await eventSub.cancel();
    await service.dispose();
  });
  ref.read(inboxSyncServiceProvider);
  if (ref.read(authNotifierProvider).isAuthenticated) {
    unawaited(service.ensureConnected());
  }
  return service;
});

class _ResumeObserver with WidgetsBindingObserver {
  _ResumeObserver(this._service, this._onResume);
  final RealtimeSocketService _service;
  final VoidCallback _onResume;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_service.reconnectNow());
      _onResume();
    }
  }
}

/// Foreground/background push orchestration (FCM + local notifications +
/// CallKit). Binds the shared DioClient for token sync and initializes on
/// sign-in; safe no-op when Firebase is unconfigured.
final pushNotificationServiceProvider = Provider<PushNotificationService>((ref) {
  final service = PushNotificationService(
    onMessageReceived: () async {
      if (!ref.read(authNotifierProvider).isAuthenticated) return;
      await ref.read(inboxSyncServiceProvider).tick();
    },
  );
  service.bindClient(ref.watch(dioClientProvider));
  final authSub = ref.listen<AuthState>(authNotifierProvider, (_, next) {
    if (next.isAuthenticated) {
      unawaited(service.initialize());
    }
  });
  ref.onDispose(() async {
    authSub.close();
    await service.dispose();
  });
  if (ref.read(authNotifierProvider).isAuthenticated) {
    unawaited(service.initialize());
  }
  return service;
});

/// Latest presence map (`login.lowercase -> PeerPresence`) for headers,
/// avatars, and the Messages list.
final presenceProvider = StreamProvider<Map<String, PeerPresence>>((ref) async* {
  final service = ref.watch(realtimeSocketProvider);
  yield service.presenceMap;
  yield* service.presenceStream;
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
