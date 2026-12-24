/// Concrete implementation of [CallEngine] using WebSocket signaling
/// through the Cloudflare Durable Object `CallRoom` at `/ws/call/:roomId`.
/// Handles call lifecycle, media-state broadcasts, and ring-user events.
library;

import 'dart:async';
import 'dart:convert';

import 'package:web_socket_channel/web_socket_channel.dart';

import 'call_engine.dart';

/// WebSocket-backed [CallEngine] for the Durable Object call room.
class DurableObjectCallEngine implements CallEngine {
  DurableObjectCallEngine({
    this.baseUrl = 'wss://gitchat-server.080bei018.workers.dev',
  });

  final String baseUrl;

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _subscription;
  String _roomId = '';
  String? _jwtToken;
  bool _video = true;
  bool _muted = false;
  bool _cameraOff = false;

  final List<RemoteParticipant> _participants = <RemoteParticipant>[];

  final StreamController<List<RemoteParticipant>> _participantsController =
      StreamController<List<RemoteParticipant>>.broadcast();
  final StreamController<LocalStreamState> _localController =
      StreamController<LocalStreamState>.broadcast();
  final StreamController<CallState> _stateController =
      StreamController<CallState>.broadcast();
  final StreamController<Map<String, dynamic>> _incomingController =
      StreamController<Map<String, dynamic>>.broadcast();

  @override
  Stream<List<RemoteParticipant>> get participantsStream =>
      _participantsController.stream;

  @override
  Stream<LocalStreamState> get localStreamStream => _localController.stream;

  @override
  Stream<CallState> get callStateStream => _stateController.stream;

  Stream<Map<String, dynamic>> get incomingCallStream =>
      _incomingController.stream;

  @override
  Future<void> joinRoom(
    String roomId, {
    bool video = true,
    String? jwtToken,
  }) async {
    await leaveRoom();
    _roomId = roomId;
    _video = video;
    _jwtToken = jwtToken;
    _emitState(CallState.connecting);

    try {
      final channel = WebSocketChannel.connect(
        Uri.parse('$baseUrl/ws/call/${Uri.encodeComponent(roomId)}'),
      );
      _channel = channel;
      channel.ready.ignore();
      _subscription = channel.stream.listen(
        _handleMessage,
        onError: (Object _) => _emitState(CallState.error),
        onDone: () {
          _channel = null;
          _emitState(CallState.disconnected);
        },
      );
      _send(<String, dynamic>{
        'type': 'join',
        'jwt': _jwtToken ?? '',
        'room': _roomId,
        'video': _video,
      });
      _emitState(CallState.connected);
      _emitLocal();
    } on Object catch (_) {
      _emitState(CallState.error);
      rethrow;
    }
  }

  @override
  Future<void> leaveRoom() async {
    await _subscription?.cancel();
    _subscription = null;

    final channel = _channel;
    if (channel != null) {
      _send(<String, dynamic>{'type': 'leave', 'room': _roomId});
      try {
        await channel.sink.close();
      } on Object catch (_) {
        _channel = null;
      }
    }
    _channel = null;
    _roomId = '';
    _jwtToken = null;
    _muted = false;
    _cameraOff = false;
    _participants.clear();
    _emitParticipants();
    _emitLocal();
    _emitState(CallState.idle);
  }

  @override
  Future<void> addParticipant(String githubUsername) async {
    _send(<String, dynamic>{
      'type': 'ring-user',
      'to': githubUsername,
      'room': _roomId,
    });
    _emitIncoming(<String, dynamic>{
      'type': 'ring-user',
      'to': githubUsername,
      'room': _roomId,
    });
  }

  @override
  Future<void> toggleMic() async {
    _muted = !_muted;
    _emitLocal();
    _send(<String, dynamic>{
      'type': 'media-state',
      'muted': _muted,
      'videoOff': _cameraOff,
      'room': _roomId,
    });
  }

  @override
  Future<void> toggleCamera() async {
    _cameraOff = !_cameraOff;
    _emitLocal();
    _send(<String, dynamic>{
      'type': 'media-state',
      'muted': _muted,
      'videoOff': _cameraOff,
      'room': _roomId,
    });
  }

  void dispose() {
    unawaited(leaveRoom());
    _participantsController.close();
    _localController.close();
    _stateController.close();
    _incomingController.close();
  }

  void _send(Map<String, dynamic> message) {
    final channel = _channel;
    if (channel == null) return;
    try {
      channel.sink.add(json.encode(message));
    } on Object catch (_) {
      _channel = null;
    }
  }

  void _emitState(CallState state) {
    if (!_stateController.isClosed) _stateController.add(state);
  }

  void _emitParticipants() {
    if (!_participantsController.isClosed) {
      _participantsController.add(List<RemoteParticipant>.of(_participants));
    }
  }

  void _emitLocal() {
    if (_localController.isClosed) return;
    _localController.add(
      LocalStreamState(
        hasVideo: _video && !_cameraOff,
        hasAudio: true,
        isMuted: _muted,
        isVideoEnabled: !_cameraOff,
        mediaStream: null,
      ),
    );
  }

  void _emitIncoming(Map<String, dynamic> event) {
    if (!_incomingController.isClosed) _incomingController.add(event);
  }

  void _handleMessage(dynamic message) {
    if (message is! String) return;
    final decoded = json.decode(message);
    if (decoded is! Map) return;
    final map = Map<String, dynamic>.from(decoded);

    switch (map['type']) {
      case 'join':
        final username = map['username'] as String?;
        if (username != null &&
            username.isNotEmpty &&
            !_participants.any((p) => p.username == username)) {
          _participants.add(
            RemoteParticipant(id: username, username: username),
          );
          _emitParticipants();
        }
        _emitState(CallState.connected);
        break;

      case 'leave':
        final left = map['username'] as String?;
        _participants.removeWhere((p) => p.username == left);
        _emitParticipants();
        if (_participants.isEmpty) _emitState(CallState.idle);
        break;

      case 'media-state':
        final from = map['from'] as String?;
        if (from == null || from.isEmpty) break;
        final muted = map['muted'] as bool? ?? false;
        final videoOff = map['videoOff'] as bool? ?? false;
        final idx = _participants.indexWhere((p) => p.username == from);
        final previous = idx >= 0 ? _participants[idx] : null;
        final updated = RemoteParticipant(
          id: previous?.id ?? from,
          username: from,
          avatarUrl: previous?.avatarUrl,
          hasVideo: previous?.hasVideo ?? false,
          hasAudio: previous?.hasAudio ?? false,
          isMuted: muted,
          isVideoEnabled: !videoOff,
        );
        if (idx >= 0) {
          _participants[idx] = updated;
        } else {
          _participants.add(updated);
        }
        _emitParticipants();
        break;

      case 'ring-user':
        _emitIncoming(<String, dynamic>{
          'type': 'ring-user',
          'from': map['from'],
          'to': map['to'],
        });
        break;
    }
  }
}
