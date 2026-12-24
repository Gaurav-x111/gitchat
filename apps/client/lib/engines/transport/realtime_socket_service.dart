// apps/client/lib/engines/transport/realtime_socket_service.dart
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:web_socket_channel/web_socket_channel.dart';

/// A peer's live presence as broadcast over USER_HUB.
class PeerPresence {
  const PeerPresence({required this.online, this.lastSeenMs});
  final bool online;
  final int? lastSeenMs;

  static PeerPresence? fromEvent(Map<String, dynamic> event) {
    final login = (event['login'] ?? event['username']) as String?;
    if (event['type'] != 'presence' || login == null || login.isEmpty) {
      return null;
    }
    return PeerPresence(
      online: event['online'] == true,
      lastSeenMs: (event['last_seen'] as num?)?.toInt(),
    );
  }
}

/// Persistent per-user realtime socket to `wss://.../ws?token=<jwt>`.
///
/// Connects as soon as a token is available, heartbeats `ping` every 20s,
/// and reconnects with exponential backoff (1s, 2s, 4s, ... capped) on
/// drop, network change, or app resume ([ensureConnected]). Fans every
/// decoded frame onto [events] (`message.new`, `message.status`,
/// `presence`, `call.*`, `bot_message`) and keeps a latest-wins
/// [presence] map for chat headers.
class RealtimeSocketService {
  RealtimeSocketService({
    required this.url,
    required this.tokenResolver,
    WebSocketChannel Function(Uri uri)? channelFactory,
    this.pingInterval = const Duration(seconds: 20),
    this.maxBackoff = const Duration(seconds: 30),
  }) : _channelFactory = channelFactory ?? WebSocketChannel.connect;

  /// Base ws URL derived from the API base, e.g. `wss://host/ws`.
  final String url;
  final String? Function() tokenResolver;
  final WebSocketChannel Function(Uri uri) _channelFactory;
  final Duration pingInterval;
  final Duration maxBackoff;

  static String wsUrlFor(String apiBaseUrl) {
    final swapped = apiBaseUrl.startsWith('https://')
        ? 'wss://${apiBaseUrl.substring('https://'.length)}'
        : apiBaseUrl.startsWith('http://')
            ? 'ws://${apiBaseUrl.substring('http://'.length)}'
            : apiBaseUrl;
    final trimmed =
        swapped.endsWith('/') ? swapped.substring(0, swapped.length - 1) : swapped;
    return trimmed.endsWith('/ws') ? trimmed : '$trimmed/ws';
  }

  final StreamController<Map<String, dynamic>> _events =
      StreamController<Map<String, dynamic>>.broadcast();
  final StreamController<Map<String, PeerPresence>> _presence =
      StreamController<Map<String, PeerPresence>>.broadcast();
  final StreamController<bool> _connection =
      StreamController<bool>.broadcast();

  final Map<String, PeerPresence> _presenceMap = <String, PeerPresence>{};

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _subscription;
  Timer? _pingTimer;
  Timer? _reconnectTimer;
  int _backoffSeconds = 1;
  bool _disposed = false;
  bool _connecting = false;

  Stream<Map<String, dynamic>> get events => _events.stream;
  Stream<Map<String, PeerPresence>> get presenceStream => _presence.stream;
  Stream<bool> get connectionStream => _connection.stream;
  Map<String, PeerPresence> get presenceMap => Map<String, PeerPresence>.of(_presenceMap);
  bool get isConnected => _channel != null;

  PeerPresence? presenceFor(String username) =>
      _presenceMap[username.toLowerCase()];

  void _emitConnection(bool connected) {
    if (!_connection.isClosed) _connection.add(connected);
  }

  /// Connect (idempotently) if a token is available. Also the app-resume /
  /// network-change entry point: drops a dead socket and reconnects now.
  Future<void> ensureConnected() async {
    if (_disposed || _connecting) return;
    final token = tokenResolver()?.trim();
    if (token == null || token.isEmpty) return;
    if (_channel != null) return;
    _connecting = true;
    _reconnectTimer?.cancel();
    try {
      final uri = Uri.parse('$url?token=${Uri.encodeQueryComponent(token)}');
      final channel = _channelFactory(uri);
      _channel = channel;
      _subscription = channel.stream.listen(
        _handleFrame,
        onError: (Object _) {
          if (identical(_channel, channel)) _scheduleReconnect();
        },
        onDone: () {
          if (identical(_channel, channel)) _scheduleReconnect();
        },
      );
      unawaited(
        channel.ready.then<void>(
          (_) {
            if (_disposed || !identical(_channel, channel)) return;
            _backoffSeconds = 1;
            _emitConnection(true);
            _pingTimer?.cancel();
            _pingTimer =
                Timer.periodic(pingInterval, (_) => send({'type': 'ping'}));
          },
          onError: (Object _) {
            if (identical(_channel, channel)) _scheduleReconnect();
          },
        ),
      );
    } on Object catch (_) {
      _scheduleReconnect();
    } finally {
      _connecting = false;
    }
  }

  void _scheduleReconnect() {
    _pingTimer?.cancel();
    _pingTimer = null;
    final channel = _channel;
    _channel = null;
    _subscription?.cancel();
    _subscription = null;
    if (channel != null) unawaited(channel.sink.close().catchError((_) {}));
    _emitConnection(false);
    if (_disposed) return;
    final delay = Duration(
      seconds: math.min(_backoffSeconds, maxBackoff.inSeconds),
    );
    _backoffSeconds = math.min(_backoffSeconds * 2, maxBackoff.inSeconds);
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(delay, () => unawaited(ensureConnected()));
  }

  /// Force an immediate reconnect attempt (app resume / network change).
  Future<void> reconnectNow() async {
    _reconnectTimer?.cancel();
    _backoffSeconds = 1;
    final channel = _channel;
    _channel = null;
    _subscription?.cancel();
    _subscription = null;
    if (channel != null) unawaited(channel.sink.close().catchError((_) {}));
    await ensureConnected();
  }

  bool send(Map<String, dynamic> payload) {
    final channel = _channel;
    if (channel == null) return false;
    try {
      channel.sink.add(jsonEncode(payload));
      return true;
    } on Object {
      _scheduleReconnect();
      return false;
    }
  }

  void _handleFrame(dynamic frame) {
    if (frame is! String) return;
    Object? decoded;
    try {
      decoded = jsonDecode(frame);
    } catch (_) {
      return;
    }
    if (decoded is! Map) return;
    final event = Map<String, dynamic>.from(decoded);
    if (event['type'] == 'presence') {
      final login = (event['login'] ?? event['username']) as String?;
      final presence = PeerPresence.fromEvent(event);
      if (login != null && presence != null) {
        _presenceMap[login.toLowerCase()] = presence;
        if (!_presence.isClosed) {
          _presence.add(Map<String, PeerPresence>.of(_presenceMap));
        }
      }
    }
    if (!_events.isClosed) _events.add(event);
  }

  Future<void> dispose() async {
    _disposed = true;
    _pingTimer?.cancel();
    _reconnectTimer?.cancel();
    await _subscription?.cancel();
    await _channel?.sink.close();
    _channel = null;
    await _events.close();
    await _presence.close();
    await _connection.close();
  }
}
