// Riverpod wiring for GitHub Bots: Drift-backed thread/message streams,
// REST sync, sign-out wipe guard, local preferences, and the UserHub
// WebSocket (exponential-backoff reconnect, frame ingestion into Drift).
import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../../core/config/app_config.dart';
import '../../data/database/app_database.dart';
import '../di/message_providers.dart';
import '../di/providers.dart';
import 'bot_command.dart';
import 'bot_models.dart';
import 'bot_repository.dart';

export 'bot_command.dart';

const _mutedBotsKey = 'bot_muted_bots';
const _mutedReposKey = 'bot_muted_repos';
const _digestKey = 'bot_digest';

/// Deletes all local bot data (Drift rows + mute/digest preferences).
/// Called on sign-out and account switch; safe to call repeatedly.
Future<void> wipeBotData({
  required AppDatabase db,
  required SharedPreferences prefs,
}) async {
  await db.delete(db.botMessages).go();
  await db.delete(db.botThreads).go();
  await db.delete(db.bots).go();
  await prefs.remove(_mutedBotsKey);
  await prefs.remove(_mutedReposKey);
  await prefs.remove(_digestKey);
}

final botCommandControllerProvider = Provider<BotCommandController>((ref) {
  return HttpBotCommandController(
    client: ref.watch(dioClientProvider),
    db: ref.watch(appDatabaseProvider),
  );
});

final botRepositoryProvider = Provider<BotRepository?>((ref) {
  final auth = ref.watch(authNotifierProvider);
  final user = auth.user;
  if (!auth.isAuthenticated || user == null) return null;
  return BotRepository(
    db: ref.watch(appDatabaseProvider),
    client: ref.watch(dioClientProvider),
    username: user.username,
  );
});

// ── Threads ──────────────────────────────────────────────────────────
class BotThreadsNotifier extends StateNotifier<AsyncValue<List<BotThreadInfo>>> {
  BotThreadsNotifier(this._ref) : super(const AsyncValue.loading()) {
    _authSub = _ref.listen<AuthState>(authNotifierProvider, (prev, next) {
      final wasUser = prev?.user?.username;
      final isUser = next.user?.username;
      if (wasUser != null && wasUser != isUser) {
        // Sign-out or account switch: wipe previous user's bot cache.
        unawaited(_wipeAndRebind());
      }
    });
    _bind();
  }

  final Ref _ref;
  ProviderSubscription<AuthState>? _authSub;
  StreamSubscription<List<BotThreadInfo>>? _sub;
  BotRepository? _repo;

  void _bind() {
    _repo = _ref.read(botRepositoryProvider);
    final repo = _repo;
    if (repo == null) {
      state = const AsyncValue.data(<BotThreadInfo>[]);
      return;
    }
    _sub?.cancel();
    _sub = repo.watchThreads().listen(
          (threads) => state = AsyncValue.data(threads),
          onError: (Object e, StackTrace st) =>
              state = AsyncValue.error(e, st),
        );
    unawaited(repo.syncThreads().catchError((Object _) {}));
  }

  Future<void> _wipeAndRebind() async {
    await _repo?.revokeTokensOnSignOut();
    final db = _ref.read(appDatabaseProvider);
    final prefs = _ref.read(sharedPreferencesProvider);
    await wipeBotData(db: db, prefs: prefs);
    _ref.invalidate(botPreferencesProvider);
    _bind();
  }

  Future<void> refresh() async {
    await _repo?.syncThreads();
  }

  @override
  void dispose() {
    _sub?.cancel();
    _authSub?.close();
    super.dispose();
  }
}

final botThreadsProvider =
    StateNotifierProvider<BotThreadsNotifier, AsyncValue<List<BotThreadInfo>>>(
        (ref) => BotThreadsNotifier(ref));

// ── Messages (one thread) ────────────────────────────────────────────
class BotMessagesNotifier
    extends StateNotifier<AsyncValue<List<BotMessageInfo>>> {
  BotMessagesNotifier(this._ref, this.threadId)
      : super(const AsyncValue.loading()) {
    final repo = _ref.read(botRepositoryProvider);
    if (repo == null) {
      state = const AsyncValue.data(<BotMessageInfo>[]);
      return;
    }
    _sub = repo.watchMessages(threadId).listen(
          (messages) => state = AsyncValue.data(messages),
          onError: (Object e, StackTrace st) =>
              state = AsyncValue.error(e, st),
        );
    unawaited(repo.syncMessages(threadId).catchError((Object _) => 0));
    unawaited(repo.markRead(threadId));
  }

  final Ref _ref;
  final String threadId;
  StreamSubscription<List<BotMessageInfo>>? _sub;

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }
}

final botMessagesProvider = StateNotifierProvider.family<BotMessagesNotifier,
    AsyncValue<List<BotMessageInfo>>, String>(
  (ref, threadId) => BotMessagesNotifier(ref, threadId),
);

// ── Linked repos (Settings) ──────────────────────────────────────────
class LinkedBotReposNotifier
    extends StateNotifier<AsyncValue<List<BotRepoLink>>> {
  LinkedBotReposNotifier(this._ref) : super(const AsyncValue.loading()) {
    refresh();
  }

  final Ref _ref;

  Future<void> refresh() async {
    final repo = _ref.read(botRepositoryProvider);
    if (repo == null) {
      state = const AsyncValue.data(<BotRepoLink>[]);
      return;
    }
    try {
      state = AsyncValue.data(await repo.fetchLinkedRepos());
    } on Object catch (e, st) {
      state = AsyncValue.error(e, st);
    }
  }

  Future<void> link(LinkableRepo linkable) async {
    final repo = _ref.read(botRepositoryProvider);
    if (repo == null) return;
    await repo.linkRepo(
      repoId: linkable.repoId,
      repoFullName: linkable.repoFullName,
      installationId: linkable.installationId,
    );
    await refresh();
    // The Worker backfilled bot threads on link: pull them into the
    // Messages -> Bots section immediately instead of waiting for a sync.
    try {
      await _ref.read(botThreadsProvider.notifier).refresh();
    } on Object catch (_) {
      // Thread sync is best-effort here; the socket/sync button will catch up.
    }
  }

  Future<void> unlink(String idOrRepoId) async {
    final repo = _ref.read(botRepositoryProvider);
    if (repo == null) return;
    await repo.unlinkRepo(idOrRepoId);
    await refresh();
    try {
      await _ref.read(botThreadsProvider.notifier).refresh();
    } on Object catch (_) {
      // Best-effort, see link().
    }
  }
}

final linkedBotReposProvider =
    StateNotifierProvider<LinkedBotReposNotifier, AsyncValue<List<BotRepoLink>>>(
        (ref) => LinkedBotReposNotifier(ref));

// ── Preferences: mute per bot / per repo, notification digest ───────
class BotPreferences {
  const BotPreferences({
    this.mutedBotLogins = const <String>{},
    this.mutedRepoIds = const <int>{},
    this.digest = 'realtime',
  });

  final Set<String> mutedBotLogins;
  final Set<int> mutedRepoIds;
  final String digest; // realtime | hourly | daily | off

  bool isBotMuted(String login) => mutedBotLogins.contains(login);
  bool isRepoMuted(int repoId) => mutedRepoIds.contains(repoId);
  bool isThreadMuted(BotThreadInfo t) =>
      isBotMuted(t.botLogin) || isRepoMuted(t.repoId) || t.isMuted;
}

class BotPreferencesNotifier extends StateNotifier<BotPreferences> {
  BotPreferencesNotifier(this._prefs) : super(const BotPreferences()) {
    _load();
  }

  final SharedPreferences _prefs;

  void _load() {
    final bots = _prefs.getStringList(_mutedBotsKey) ?? const <String>[];
    final repos = _prefs.getStringList(_mutedReposKey) ?? const <String>[];
    state = BotPreferences(
      mutedBotLogins: bots.toSet(),
      mutedRepoIds: repos.map(int.tryParse).whereType<int>().toSet(),
      digest: _prefs.getString(_digestKey) ?? 'realtime',
    );
  }

  Future<void> toggleBotMute(String login) async {
    final next = Set<String>.from(state.mutedBotLogins);
    next.contains(login) ? next.remove(login) : next.add(login);
    state = BotPreferences(
      mutedBotLogins: next,
      mutedRepoIds: state.mutedRepoIds,
      digest: state.digest,
    );
    await _prefs.setStringList(_mutedBotsKey, next.toList());
  }

  Future<void> toggleRepoMute(int repoId) async {
    final next = Set<int>.from(state.mutedRepoIds);
    next.contains(repoId) ? next.remove(repoId) : next.add(repoId);
    state = BotPreferences(
      mutedBotLogins: state.mutedBotLogins,
      mutedRepoIds: next,
      digest: state.digest,
    );
    await _prefs.setStringList(
        _mutedReposKey, next.map((e) => '$e').toList());
  }

  Future<void> setDigest(String digest) async {
    state = BotPreferences(
      mutedBotLogins: state.mutedBotLogins,
      mutedRepoIds: state.mutedRepoIds,
      digest: digest,
    );
    await _prefs.setString(_digestKey, digest);
  }
}

final botPreferencesProvider =
    StateNotifierProvider<BotPreferencesNotifier, BotPreferences>(
  (ref) => BotPreferencesNotifier(ref.watch(sharedPreferencesProvider)),
);

// ── UserHub WebSocket ────────────────────────────────────────────────
abstract class BotSocket {
  Stream<String> get stream;
  void add(String data);
  Future<void> close();
}

class ChannelBotSocket implements BotSocket {
  ChannelBotSocket(this._channel) {
    // Swallow the ready-future error duplicate: stream errors already
    // drive reconnect logic, and an unlistened ready future surfaces as
    // unhandled WebSocketChannelException noise in logs.
    unawaited(_channel.ready.catchError((Object _) {}));
  }

  final WebSocketChannel _channel;

  @override
  Stream<String> get stream =>
      _channel.stream.map((event) => event.toString());

  @override
  void add(String data) => _channel.sink.add(data);

  @override
  Future<void> close() => _channel.sink.close();
}

typedef BotSocketConnector = BotSocket Function(Uri uri);

final botSocketConnectorProvider = Provider<BotSocketConnector>(
  (ref) => (uri) => ChannelBotSocket(WebSocketChannel.connect(uri)),
);

class BotSocketState {
  const BotSocketState({this.connected = false, this.attempts = 0});

  final bool connected;
  final int attempts;

  BotSocketState copyWith({bool? connected, int? attempts}) => BotSocketState(
        connected: connected ?? this.connected,
        attempts: attempts ?? this.attempts,
      );
}

Uri botSocketUri({required String apiBaseUrl, required String token}) {
  final base = Uri.parse(apiBaseUrl);
  final scheme = base.scheme == 'https' ? 'wss' : 'ws';
  return base.replace(
    scheme: scheme,
    path: '/ws/bots',
    queryParameters: {'token': token},
  );
}

class BotSocketNotifier extends StateNotifier<BotSocketState> {
  BotSocketNotifier(this._ref) : super(const BotSocketState()) {
    _authSub = _ref.listen<AuthState>(authNotifierProvider, (prev, next) {
      if (next.isAuthenticated) {
        unawaited(_ensureRunning());
      } else {
        unawaited(_stop());
      }
    });
    if (_ref.read(authNotifierProvider).isAuthenticated) {
      unawaited(_ensureRunning());
    }
  }

  final Ref _ref;
  ProviderSubscription<AuthState>? _authSub;
  BotSocket? _socket;
  StreamSubscription<String>? _frameSub;
  bool _running = false;
  bool _disposed = false;
  int _backoffMs = 1000;

  Future<void> _ensureRunning() async {
    if (_running || _disposed) return;
    _running = true;
    _backoffMs = 1000;
    while (_running && !_disposed) {
      final auth = _ref.read(authNotifierProvider);
      final token = auth.accessToken;
      if (!auth.isAuthenticated || token == null || token.isEmpty) {
        await _stop();
        return;
      }
      try {
        final connector = _ref.read(botSocketConnectorProvider);
        final uri = botSocketUri(
            apiBaseUrl: AppConfig.apiBaseUrl, token: token);
        final socket = connector(uri);
        _socket = socket;
        state = state.copyWith(connected: true);
        final done = Completer<void>();
        void complete() {
          if (!done.isCompleted) done.complete();
        }
        _frameSub = socket.stream.listen(
          (raw) => unawaited(handleFrame(raw)),
          onError: (_) => complete(),
          onDone: complete,
        );
        // Wait until the socket closes/errors, then back off + reconnect.
        await done.future;
      } on Object catch (_) {
        // fall through to backoff
      }
      await _closeSocket();
      if (!_running || _disposed) return;
      state = state.copyWith(
          connected: false, attempts: state.attempts + 1);
      await Future<void>.delayed(Duration(milliseconds: _backoffMs));
      _backoffMs = _backoffMs >= 30000 ? 30000 : _backoffMs * 2;
    }
  }

  Future<void> _closeSocket() async {
    await _frameSub?.cancel();
    _frameSub = null;
    try {
      await _socket?.close();
    } on Object catch (_) {}
    _socket = null;
  }

  Future<void> _stop() async {
    _running = false;
    await _closeSocket();
    if (!_disposed) state = const BotSocketState();
  }

  /// Parses one raw frame and ingests bot_message payloads into Drift.
  /// Public for tests; also used by the live socket listener.
  Future<bool> handleFrame(String raw) async {
    Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on Object catch (_) {
      return false;
    }
    if (decoded is! Map) return false;
    final repo = _ref.read(botRepositoryProvider);
    if (repo == null) return false;
    return repo.ingestSocketFrame(decoded.map((k, v) => MapEntry('$k', v)));
  }

  @override
  void dispose() {
    _disposed = true;
    _running = false;
    unawaited(_closeSocket());
    _authSub?.close();
    super.dispose();
  }
}

final botSocketProvider =
    StateNotifierProvider<BotSocketNotifier, BotSocketState>(
  (ref) => BotSocketNotifier(ref),
);
