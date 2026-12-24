// apps/client/lib/features/di/pq_providers.dart
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../engines/transport/hybrid_transport_engine.dart';
import '../../src/rust/core_service.dart';
import '../auth/models/user.dart';
import 'providers.dart';

final Map<String, User> _peerCache = <String, User>{};

/// Called on sign-out / account switch so account B can never observe
/// account A's cached peers or keys.
void clearPeerCache() => _peerCache.clear();

/// Drop any cached record for [username] (any casing) so the next
/// `peerProvider` read re-fetches the peer's current key bundle
/// (`GET /keys/:peer` via `/users/:username`). Called on chat open.
void evictPeerCache(String username) {
  final key = username.trim().toLowerCase();
  _peerCache.removeWhere((k, _) => k.trim().toLowerCase() == key);
}

/// Platform app-data dir. Web has no filesystem, so use an inert fallback.
Future<String> resolveAppDataDir() async {
  try {
    final dir = await getApplicationSupportDirectory();
    return dir.path;
  } on Object {
    return '.';
  }
}

/// Per-account Rust identity directory: account B cannot read account A's
/// private ML-KEM decapsulation key after an account switch.
final accountDataDirProvider = FutureProvider<String>((ref) async {
  final username = ref.watch(authNotifierProvider).user?.username ?? 'anonymous';
  return '${await resolveAppDataDir()}/$username';
});

/// Initialize the Rust node once and register its X25519 + ML-KEM-768 keys.
final pqIdentityProvider = FutureProvider<IdentityInfo>((ref) async {
  // A plain FutureProvider is persistent; keepAlive makes the intent explicit
  // and prevents repeated initNode() calls during rebuilds / re-login.
  ref.keepAlive();
  final ready = await initCoreService();
  if (!ready) {
    // Web/stub builds have no native node; fall back to the HTTP inbox.
    return const IdentityInfo(
      nodeId: '',
      x25519PublicKeyB64: '',
      mlkem768PublicKeyB64: '',
      pqEnabled: false,
    );
  }
  final auth = ref.read(authNotifierProvider);
  final username = auth.user?.username;
  if (username == null || username.isEmpty) {
    throw StateError('PQ identity requires an authenticated account.');
  }
  final dir = await ref.read(accountDataDirProvider.future);
  final info = await coreService.initNode(dir);
  if (info.nodeId.isEmpty) {
    throw StateError('Rust node failed to initialize for $username.');
  }
  await ref.read(dioClientProvider).put('/users/node', data: {
    'iroh_node_id': info.nodeId,
    'x25519_public_key_b64': info.x25519PublicKeyB64,
    'mlkem768_public_key_b64': info.mlkem768PublicKeyB64,
  });
  return info;
});

/// Fetched-and-cached peer record, including its PQ public key.
final peerProvider = FutureProvider.family<User?, String>((ref, username) async {
  // Cache key is case-insensitive: 'ANDSNAP', 'andsnap' and the canonical
  // casing must all hit the same record (and a stale-key entry evicted
  // under one casing must not survive under another).
  final cacheKey = username.trim().toLowerCase();
  final cached = _peerCache[username] ?? _peerCache[cacheKey];
  if (cached != null) return cached;
  try {
    final response =
        await ref.read(dioClientProvider).get<Map<String, dynamic>>(
              '/users/$username',
            );
    final raw = (response.data?['user'] as Map?)?.cast<String, dynamic>();
    if (raw == null) return cached;
    final peer = User.fromJson(raw);
    if (peer.username.isNotEmpty) _peerCache[cacheKey] = peer;
    return peer;
  } on Object {
    return cached;
  }
});

/// Concrete transport used by chat: iroh first, PQ-encrypted D1 inbox fallback.
final transportEngineProvider = Provider<HybridTransportEngine>((ref) {
  return HybridTransportEngine(
    client: ref.watch(dioClientProvider),
    core: coreService,
    appDataDir: () => ref.read(accountDataDirProvider.future),
    fetchPeer: (username) => ref.read(peerProvider(username).future),
    bridgeInitializer: ensureRustBridgeInitialized,
  );
});
