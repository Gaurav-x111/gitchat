import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kIsWeb;
import 'package:flutter_callkit_incoming/flutter_callkit_incoming.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../di/providers.dart';
import '../../di/message_providers.dart' show realtimeSocketProvider;

import '../../../core/api/dio_client.dart';
import '../../../core/security/app_logger.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/github_avatar_url.dart';
import '../../../core/widgets/github_avatar.dart';

/// Avatar URL for a remote call participant: explicit URL wins, otherwise
/// GitHub's username endpoint (`https://github.com/<user>.png?size=200`).
String resolvePeerAvatarUrl({required String username, String explicit = ''}) =>
    explicit.trim().isNotEmpty
        ? explicit.trim()
        : githubAvatarUrl(username, size: 200);

/// Mobile platforms route flips through the native camera switcher.
/// `defaultTargetPlatform` is used instead of `dart:io` Platform so this
/// file stays web-safe to compile.
bool isMobileCameraPlatform() =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS);

typedef CameraSwitcher = Future<bool> Function(MediaStreamTrack track);

/// Ringback-tone seam. Production wraps `audioplayers`' [AudioPlayer];
/// tests inject a player whose every call throws [PlatformException]
/// (`AndroidAudioError / IllegalStateException` from
/// `MediaPlayerWrapper.prepare` / `WrappedPlayer.stop`) to prove call
/// setup continues without an error banner or stack trace on screen.
abstract class RingtonePlayer {
  Future<void> playLoop();
  Future<void> stop();
  Future<void> dispose();
}

/// Default [RingtonePlayer] over a real [AudioPlayer]. Callers must go
/// through the serialized safe wrappers in [_CallScreenState] — never
/// call this directly while a `prepareAsync` may be in flight.
class AudioPlayersRingtonePlayer implements RingtonePlayer {
  AudioPlayersRingtonePlayer([AudioPlayer? player])
      : _player = player ?? AudioPlayer();

  final AudioPlayer _player;

  @override
  Future<void> playLoop() async {
    await _player.setReleaseMode(ReleaseMode.loop);
    await _player.play(AssetSource('audio/call_ringtone.wav'));
  }

  @override
  Future<void> stop() => _player.stop();

  @override
  Future<void> dispose() => _player.dispose();
}

/// Flip seam: production uses flutter_webrtc's [Helper.switchCamera]
/// (required on Android to toggle the physical front/back lenses);
/// tests inject a recording switcher.
Future<bool> flipCameraTrack(
  MediaStreamTrack track, {
  CameraSwitcher? switcher,
}) =>
    (switcher ?? Helper.switchCamera)(track);

/// Live progress of a call, for the status line above the tiles.
enum CallPhase { ringing, connecting, connected, ended }

/// `00:01`-style duration for the connected timer (mm:ss, h:mm:ss past 1h).
String formatCallDuration(Duration d) {
  String two(int n) => n.toString().padLeft(2, '0');
  final totalSeconds = d.inSeconds < 0 ? 0 : d.inSeconds;
  final hours = totalSeconds ~/ 3600;
  final minutes = (totalSeconds % 3600) ~/ 60;
  final seconds = totalSeconds % 60;
  return hours > 0
      ? '$hours:${two(minutes)}:${two(seconds)}'
      : '${two(minutes)}:${two(seconds)}';
}

/// Status line text: Ringing @user... -> Connecting audio/video... ->
/// Connected · 00:01.
String callStatusLabel({
  required CallPhase phase,
  required String username,
  required bool isVideo,
  required Duration duration,
}) =>
    switch (phase) {
      CallPhase.ringing => 'Ringing @$username...',
      CallPhase.connecting =>
        'Connecting ${isVideo ? 'audio/video' : 'audio'}...',
      CallPhase.connected => 'Connected · ${formatCallDuration(duration)}',
      CallPhase.ended => 'Call ended',
    };

/// Media constraints with echo cancellation / noise suppression / AGC on
/// audio and a 720p front-camera preference on video.
Map<String, dynamic> buildMediaConstraints({required bool isVideo}) =>
    <String, dynamic>{
      'audio': <String, dynamic>{
        'echoCancellation': true,
        'noiseSuppression': true,
        'autoGainControl': true,
      },
      'video': isVideo
          ? <String, dynamic>{
              'facingMode': 'user',
              'width': <String, dynamic>{'ideal': 1280},
              'height': <String, dynamic>{'ideal': 720},
            }
          : false,
    };

/// Fallback ICE servers when `GET /calls/ice-servers` is unreachable:
/// Google + Cloudflare STUN (TURN relay comes from the Worker secrets).
const List<Map<String, dynamic>> kDefaultIceServers = [
  {'urls': 'stun:stun.l.google.com:19302'},
  {'urls': 'stun:stun.cloudflare.com:3478'},
];

/// Normalize a `/calls/ice-servers` payload into createPeerConnection form.
List<Map<String, dynamic>> parseIceServersJson(Object? data) {
  final raw = data is Map ? data['iceServers'] ?? data['ice_servers'] : null;
  if (raw is! List || raw.isEmpty) return kDefaultIceServers;
  final parsed = <Map<String, dynamic>>[];
  for (final entry in raw) {
    if (entry is! Map) continue;
    final urls = entry['urls'] ?? entry['url'];
    if (urls == null) continue;
    parsed.add(Map<String, dynamic>.from(entry)..['urls'] = urls);
  }
  return parsed.isEmpty ? kDefaultIceServers : parsed;
}

/// Configuration for createPeerConnection (unified-plan, small ICE pool).
Map<String, dynamic> peerConnectionConfig(List<Map<String, dynamic>> iceServers) =>
    <String, dynamic>{
      'iceServers': iceServers,
      'sdpSemantics': 'unified-plan',
      'iceCandidatePoolSize': 4,
    };

/// Buffers remote ICE candidates until `setRemoteDescription` resolves,
/// then flushes them in arrival order. [add] returns the candidates to
/// apply immediately (empty while buffering).
class IceCandidateBuffer<T> {
  final List<T> _pending = <T>[];
  bool _remoteDescriptionSet = false;

  bool get hasRemoteDescription => _remoteDescriptionSet;
  int get pendingCount => _pending.length;

  List<T> add(T candidate) {
    if (!_remoteDescriptionSet) {
      _pending.add(candidate);
      return const [];
    }
    return [candidate];
  }

  List<T> markRemoteDescriptionSet() {
    _remoteDescriptionSet = true;
    final flushed = List<T>.of(_pending);
    _pending.clear();
    return flushed;
  }
}

/// Tear down a call's media in the exact order Android needs to drop
/// the microphone privacy indicator immediately:
///   1. local tracks stopped (disabled first), stream disposed;
///   2. remote tracks stopped, stream disposed;
///   3. renderer `srcObject`s nulled BEFORE renderer disposal;
///   4. peer connection closed, then disposed;
///   5. audio routing reset + CallKit session dismissed.
/// Every step is best-effort isolated: one failing platform call never
/// skips the rest. Idempotency is the caller's guard (see
/// `_CallScreenState._cleanupMedia`).
Future<void> cleanupCallMedia({
  MediaStream? localStream,
  MediaStream? remoteStream,
  RTCVideoRenderer? localRenderer,
  RTCVideoRenderer? remoteRenderer,
  RTCPeerConnection? peerConnection,
  Future<void> Function(bool)? setSpeakerphoneOn,
  Future<void> Function()? endAllCalls,
}) async {
  // 1. Local tracks first — this is what releases the hardware mic.
  try {
    for (final track in localStream?.getTracks() ??
        const <MediaStreamTrack>[]) {
      track.enabled = false;
      await track.stop();
    }
  } catch (_) {}
  try {
    await localStream?.dispose();
  } catch (_) {}
  // 2. Remote tracks/streams.
  try {
    for (final track in remoteStream?.getTracks() ??
        const <MediaStreamTrack>[]) {
      track.enabled = false;
      await track.stop();
    }
  } catch (_) {}
  try {
    await remoteStream?.dispose();
  } catch (_) {}
  // 3. Detach renderers before disposing them.
  try {
    localRenderer?.srcObject = null;
  } catch (_) {}
  try {
    remoteRenderer?.srcObject = null;
  } catch (_) {}
  try {
    await localRenderer?.dispose();
  } catch (_) {}
  try {
    await remoteRenderer?.dispose();
  } catch (_) {}
  // 4. Peer connection: close, then dispose.
  try {
    await peerConnection?.close();
  } catch (_) {}
  try {
    await peerConnection?.dispose();
  } catch (_) {}
  // 5. Audio routing reset + dismiss any CallKit session.
  try {
    await (setSpeakerphoneOn ?? Helper.setSpeakerphoneOn)(false);
  } catch (_) {}
  try {
    await (endAllCalls ?? FlutterCallkitIncoming.endAllCalls)();
  } catch (_) {}
}

/// Rear cameras report a landscape sensor; in portrait the preview needs
/// a 90° correction. [manualQuarterTurns] is the user's failsafe offset.
int rearCameraQuarterTurns({
  required bool isFrontCamera,
  required bool isPortrait,
  int manualQuarterTurns = 0,
}) {
  final auto = (!isFrontCamera && isPortrait) ? 1 : 0;
  return (auto + manualQuarterTurns) % 4;
}

/// Sends one signaling event; production POSTs `/calls/signal`.
typedef CallSignalSender = Future<Map<String, dynamic>?> Function(
    Map<String, dynamic> payload);

class CallScreen extends ConsumerStatefulWidget {
  const CallScreen({
    super.key,
    required this.username,
    required this.roomId,
    required this.jwtToken,
    this.video = false,
    this.avatarUrl = '',
    this.peerAvatarUrl = '',
    this.incoming = false,
    this.signalSender,
    this.iceServersLoader,
    this.events,
    this.ringtonePlayer,
  });

  final String username;
  final String roomId;
  final String jwtToken;
  final bool video;

  /// Signed-in user's own avatar (self tile).
  final String avatarUrl;

  /// Remote peer's avatar; empty derives `github.com/<username>.png?size=200`.
  final String peerAvatarUrl;

  /// True when opened by accepting an incoming invite (no new invite sent).
  final bool incoming;

  /// Test seam: replace the `/calls/signal` HTTP sender.
  final CallSignalSender? signalSender;

  /// Test seam: replace the `/calls/ice-servers` fetch.
  final Future<List<Map<String, dynamic>>> Function()? iceServersLoader;

  /// Test seam: replace the realtime event stream.
  final Stream<Map<String, dynamic>>? events;

  /// Test seam: replace the ringback-tone player (e.g. a throwing fake).
  final RingtonePlayer? ringtonePlayer;

  @override
  ConsumerState<CallScreen> createState() => _CallScreenState();
}

class _CallScreenState extends ConsumerState<CallScreen> {
  late bool _muted;
  late bool _cameraOff;
  bool _ended = false;
  bool _mediaReady = false;
  bool _rendererInitialized = false;
  String? _mediaError;
  final List<String> _extraPeers = <String>[];
  final RTCVideoRenderer _localRenderer = RTCVideoRenderer();
  final RTCVideoRenderer _remoteRenderer = RTCVideoRenderer();
  late final RingtonePlayer _ringtonePlayer;
  bool _ringtoneDisposed = false;

  /// Serializes every ringtone op so `stop()` can never race an in-flight
  /// `prepareAsync()` inside audioplayers (the IllegalStateException
  /// crash). The chain itself never completes with an error.
  Future<void> _ringtoneChain = Future<void>.value();

  Future<void> _enqueueRingtone(Future<void> Function() op) {
    final run = _ringtoneChain.then((_) async {
      try {
        await op();
      } on Object catch (e) {
        // Non-blocking by contract: log and swallow. A ringback failure
        // must never set _mediaError, show a banner, or abort WebRTC.
        AppLog.warn('ringtone op failed (ignored)', e);
      }
    });
    _ringtoneChain = run;
    return run;
  }

  /// Play the ringback loop, serialized and fully failure-swallowed.
  Future<void> _safePlayRingtone() => _enqueueRingtone(_ringtonePlayer.playLoop);

  /// Stop the ringback tone, serialized after any in-flight play and
  /// fully failure-swallowed (never throws PlatformException upward).
  Future<void> _safeStopRingtone() => _enqueueRingtone(_ringtonePlayer.stop);

  Future<void> _safeDisposeRingtone() {
    if (_ringtoneDisposed) return Future<void>.value();
    _ringtoneDisposed = true;
    return _enqueueRingtone(_ringtonePlayer.dispose);
  }
  MediaStream? _localStream;
  MediaStream? _remoteStream;
  RTCPeerConnection? _peerConnection;
  bool _cleanupDone = false;
  String _facingMode = 'user';
  bool _isFrontCamera = true;
  int _manualQuarterTurns = 0;

  bool _effectiveVideo = false;
  bool _speakerOn = false;
  bool _remoteVideoReady = false;
  CallPhase _phase = CallPhase.ringing;
  Duration _callDuration = Duration.zero;
  DateTime? _connectedAt;
  Timer? _durationTimer;
  String? _callId;
  bool _restartAttempted = false;
  final IceCandidateBuffer<RTCIceCandidate> _pendingCandidates =
      IceCandidateBuffer<RTCIceCandidate>();
  StreamSubscription<Map<String, dynamic>>? _eventSub;

  @override
  void initState() {
    super.initState();
    _ringtonePlayer = widget.ringtonePlayer ?? AudioPlayersRingtonePlayer();
    _muted = false;
    _cameraOff = !widget.video;
    _effectiveVideo = widget.video;
    _speakerOn = widget.video;
    _phase = widget.incoming ? CallPhase.connecting : CallPhase.ringing;
    unawaited(_startCall());
  }

  @override
  void dispose() {
    _durationTimer?.cancel();
    _eventSub?.cancel();
    unawaited(_cleanupMedia());
    super.dispose();
  }

  Future<void> _startCall() async {
    // Ringback first (serialized + failure-swallowed): the callee hears
    // ringing immediately, and a slow/failing renderer init or a throwing
    // audioplayers prepare can never block or break call setup.
    await _safePlayRingtone();
    // Renderers next: initializing after srcObject attach races the
    // native surface (and remote video needs its renderer up front).
    try {
      await _localRenderer.initialize();
      await _remoteRenderer.initialize();
      _rendererInitialized = true;
    } on Object catch (_) {
      // No native WebRTC (tests/desktop stub): local UI still renders.
    }
    if (!mounted) return;
    final micGranted = await _requestMicPermission();
    if (!mounted) return;
    if (!micGranted) {
      await _safeStopRingtone();
      if (mounted) {
        setState(() => _mediaError =
            'Microphone access is required to join a call.');
      }
      return;
    }
    var effectiveVideo = widget.video;
    if (widget.video) {
      effectiveVideo = await _requestCameraPermission();
      if (!effectiveVideo && mounted) {
        // Denied camera on a video call: snackbar + audio-only fallback
        // instead of aborting the call.
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Camera permission denied — continuing audio-only'),
          ),
        );
      }
    }
    _effectiveVideo = effectiveVideo;
    _cameraOff = !effectiveVideo;
    _speakerOn = effectiveVideo;
    try {
      await Helper.setSpeakerphoneOn(effectiveVideo);
    } on Object catch (_) {
      // Audio routing is best-effort off-device.
    }
    try {
      final stream = await navigator.mediaDevices.getUserMedia(
        buildMediaConstraints(isVideo: effectiveVideo),
      );
      if (!mounted) {
        await _stopStream(stream);
        return;
      }
      setState(() {
        _localStream = stream;
        if (_rendererInitialized) {
          _localRenderer.srcObject = stream;
        }
        _mediaReady = true;
      });
      await _safeStopRingtone();
      await _setupPeerConnection(stream, effectiveVideo);
    } on Object catch (error) {
      await _safeStopRingtone();
      if (mounted) {
        setState(() => _mediaError = 'Could not start media: ${userVisibleError(error)}');
      }
    }
  }

  Future<bool> _requestMicPermission() async {
    try {
      final status = await Permission.microphone.request();
      return status.isGranted;
    } on Object {
      return false;
    }
  }

  Future<bool> _requestCameraPermission() async {
    try {
      final status = await Permission.camera.request();
      return status.isGranted;
    } on Object {
      return false;
    }
  }

  DioClient? _dioClientOrNull() {
    try {
      return ref.read(dioClientProvider);
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>?> _signal(Map<String, dynamic> payload) async {
    final body = <String, dynamic>{
      ...payload,
      'to': widget.username,
      'room_id': widget.roomId,
      if (_callId != null) 'call_id': _callId,
    };
    try {
      if (widget.signalSender != null) return await widget.signalSender!(body);
      final client = _dioClientOrNull();
      if (client == null) return null;
      final response = await client.post<Map<String, dynamic>>(
        '/calls/signal',
        data: body,
      );
      return response.data;
    } on Object {
      return null;
    }
  }

  Future<List<Map<String, dynamic>>> _loadIceServers() async {
    try {
      if (widget.iceServersLoader != null) return await widget.iceServersLoader!();
      final client = _dioClientOrNull();
      if (client == null) return kDefaultIceServers;
      final response = await client.get<dynamic>('/calls/ice-servers');
      return parseIceServersJson(response.data);
    } on Object {
      return kDefaultIceServers;
    }
  }

  Stream<Map<String, dynamic>>? _eventsOrNull() {
    if (widget.events != null) return widget.events;
    try {
      return ref.read(realtimeSocketProvider).events;
    } catch (_) {
      return null;
    }
  }

  Future<void> _setupPeerConnection(
      MediaStream stream, bool effectiveVideo) async {
    final pc = await _createPeerConnection();
    if (pc == null || !mounted) return;
    pc.onIceCandidate = (candidate) {
      unawaited(_signal({
        'type': 'call.ice',
        'candidate': candidate.toMap(),
      }));
    };
    pc.onTrack = (event) {
      if (event.streams.isNotEmpty) {
        _remoteStream = event.streams.first;
        if (_rendererInitialized) {
          _remoteRenderer.srcObject = event.streams.first;
        }
        if (mounted) setState(() => _remoteVideoReady = true);
      }
    };
    pc.onIceConnectionState = (state) {
      if (state == RTCIceConnectionState.RTCIceConnectionStateConnected ||
          state == RTCIceConnectionState.RTCIceConnectionStateCompleted) {
        _markConnected();
      } else if ((state == RTCIceConnectionState.RTCIceConnectionStateDisconnected ||
              state == RTCIceConnectionState.RTCIceConnectionStateFailed) &&
          !_restartAttempted &&
          !_ended) {
        _restartAttempted = true;
        unawaited(_restartIceAndReoffer(pc));
      }
    };
    final events = _eventsOrNull();
    _eventSub = events?.listen(_onSignalEvent, onError: (_) {});
    // Tracks BEFORE createOffer (order matters for m-line negotiation).
    for (final track in [
      ...stream.getAudioTracks(),
      ...stream.getVideoTracks(),
    ]) {
      await pc.addTrack(track, stream);
    }
    if (widget.incoming) return; // answer arrives via call.offer below
    final invite = await _signal({
      'type': 'call.invite',
      'video': effectiveVideo,
    });
    _callId = invite?['call_id'] as String? ?? _callId;
    final offer = await pc.createOffer();
    await pc.setLocalDescription(offer);
    await _signal({
      'type': 'call.offer',
      'sdp': offer.sdp,
      'video': effectiveVideo,
    });
    if (mounted && _phase == CallPhase.ringing) {
      setState(() => _phase = CallPhase.connecting);
    }
  }

  Future<RTCPeerConnection?> _createPeerConnection() async {
    try {
      final iceServers = await _loadIceServers();
      final pc = await createPeerConnection(peerConnectionConfig(iceServers));
      if (mounted) setState(() => _peerConnection = pc);
      return pc;
    } on Object {
      return null;
    }
  }

  Future<void> _restartIceAndReoffer(RTCPeerConnection pc) async {
    try {
      await pc.restartIce();
      final offer = await pc.createOffer();
      await pc.setLocalDescription(offer);
      await _signal({'type': 'call.offer', 'sdp': offer.sdp});
    } on Object catch (_) {
      // Next ICE state change / hangup tears down cleanly.
    }
  }

  void _markConnected() {
    if (_connectedAt != null) return;
    _connectedAt = DateTime.now();
    if (mounted) {
      setState(() {
        _phase = CallPhase.connected;
        _callDuration = Duration.zero;
      });
    }
    unawaited(_safeStopRingtone());
    _durationTimer?.cancel();
    _durationTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || _connectedAt == null) return;
      setState(() =>
          _callDuration = DateTime.now().difference(_connectedAt!));
    });
  }

  Future<void> _applyRemoteDescription(RTCSessionDescription description) async {
    final pc = _peerConnection;
    if (pc == null) return;
    await pc.setRemoteDescription(description);
    for (final candidate in _pendingCandidates.markRemoteDescriptionSet()) {
      try {
        await pc.addCandidate(candidate);
      } on Object catch (_) {}
    }
  }

  Future<void> _onSignalEvent(Map<String, dynamic> event) async {
    final type = event['type'] as String?;
    if (type == null || !type.startsWith('call.')) return;
    final pc = _peerConnection;
    switch (type) {
      case 'call.ringing':
        if (mounted && _phase == CallPhase.ringing) {
          setState(() => _phase = CallPhase.connecting);
        }
      case 'call.offer':
        final sdp = event['sdp'] as String?;
        if (pc == null || sdp == null) return;
        await _applyRemoteDescription(RTCSessionDescription(sdp, 'offer'));
        final answer = await pc.createAnswer();
        await pc.setLocalDescription(answer);
        await _signal({
          'type': 'call.answer',
          'sdp': answer.sdp,
          'video': _effectiveVideo,
        });
        if (mounted) setState(() => _phase = CallPhase.connecting);
      case 'call.answer':
        final sdp = event['sdp'] as String?;
        if (pc == null || sdp == null) return;
        await _applyRemoteDescription(RTCSessionDescription(sdp, 'answer'));
      case 'call.ice':
        final raw = event['candidate'];
        if (raw is! Map) return;
        final candidate = RTCIceCandidate(
          raw['candidate'] as String? ?? '',
          raw['sdpMid'] as String?,
          (raw['sdpMLineIndex'] as num?)?.toInt(),
        );
        if (pc == null) return;
        for (final ready in _pendingCandidates.add(candidate)) {
          try {
            await pc.addCandidate(ready);
          } on Object catch (_) {}
        }
      case 'call.accept':
        if (mounted) setState(() => _phase = CallPhase.connecting);
      case 'call.reject':
      case 'call.hangup':
      case 'call.ended':
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(type == 'call.reject'
                  ? '@${widget.username} declined the call'
                  : '@${widget.username} ended the call'),
            ),
          );
          _endCall();
        }
    }
  }

  Future<void> _toggleSpeaker() async {
    final on = !_speakerOn;
    setState(() => _speakerOn = on);
    try {
      await Helper.setSpeakerphoneOn(on);
    } on Object catch (_) {
      // Best-effort off-device.
    }
  }

  Future<void> _stopStream(MediaStream stream) async {
    for (final track in [
      ...stream.getAudioTracks(),
      ...stream.getVideoTracks()
    ]) {
      await track.stop();
    }
    await stream.dispose();
  }

  /// Idempotent full media teardown: safe to call from End Call, remote
  /// hangup/reject/ended, and [dispose] — only the first call runs, in
  /// [cleanupCallMedia]'s exact order (mic tracks first).
  Future<void> _cleanupMedia() async {
    if (_cleanupDone) return;
    _cleanupDone = true;
    _durationTimer?.cancel();
    await _eventSub?.cancel();
    _eventSub = null;
    await _safeStopRingtone();
    final localStream = _localStream;
    _localStream = null;
    final remoteStream = _remoteStream;
    _remoteStream = null;
    final peerConnection = _peerConnection;
    _peerConnection = null;
    await cleanupCallMedia(
      localStream: localStream,
      remoteStream: remoteStream,
      localRenderer: _rendererInitialized ? _localRenderer : null,
      remoteRenderer: _rendererInitialized ? _remoteRenderer : null,
      peerConnection: peerConnection,
    );
    await _safeDisposeRingtone();
  }

  void _toggleMic() {
    final muted = !_muted;
    for (final track
        in _localStream?.getAudioTracks() ?? <MediaStreamTrack>[]) {
      track.enabled = !muted;
    }
    setState(() => _muted = muted);
  }

  void _toggleCamera() {
    final off = !_cameraOff;
    for (final track
        in _localStream?.getVideoTracks() ?? <MediaStreamTrack>[]) {
      track.enabled = !off;
    }
    setState(() => _cameraOff = off);
  }

  Future<void> _flipCamera() async {
    final stream = _localStream;
    if (stream == null || _cameraOff) return;
    try {
      // Mobile (Android/iOS): switch the physical lens in place. Re-capturing
      // with a new facingMode does not toggle cameras on Android.
      if (isMobileCameraPlatform()) {
        final tracks = stream.getVideoTracks();
        if (tracks.isEmpty) return;
        final switched = await flipCameraTrack(tracks.first);
        if (switched && mounted) {
          setState(() {
            _isFrontCamera = !_isFrontCamera;
            _facingMode = _isFrontCamera ? 'user' : 'environment';
          });
        }
        return;
      }
      // Web/Desktop: pick the other enumerated camera when one exists.
      if (kIsWeb) {
        final tracks = stream.getVideoTracks();
        if (tracks.isNotEmpty) {
          final cameras = await Helper.cameras;
          if (cameras.length > 1) {
            final currentId = tracks.first.getSettings()['deviceId'];
            final nextCam = cameras.firstWhere(
              (cam) => cam.deviceId != currentId,
              orElse: () => cameras.first,
            );
            final switched = await Helper.switchCamera(
              tracks.first,
              nextCam.deviceId,
              stream,
            );
            if (switched && mounted) {
              setState(() => _isFrontCamera = !_isFrontCamera);
            }
            return;
          }
        }
      }
      final next = _facingMode == 'user' ? 'environment' : 'user';
      for (final track in stream.getVideoTracks()) {
        await track.stop();
      }
      final media = await navigator.mediaDevices.getUserMedia({
        'audio': false,
        'video': <String, dynamic>{
          'facingMode': next,
          'width': <String, dynamic>{'ideal': 1280},
          'height': <String, dynamic>{'ideal': 720},
        },
      });
      if (!mounted) {
        await _stopStream(media);
        return;
      }
      for (final track in media.getVideoTracks()) {
        await stream.addTrack(track);
      }
      if (_rendererInitialized) _localRenderer.srcObject = stream;
      setState(() {
        _facingMode = next;
        _isFrontCamera = next == 'user';
      });
    } on Object catch (_) {
      // Flip is best-effort: keep the existing camera state on failure.
    }
  }

  Future<void> _addPerson() async {
    final username = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => const _AddPersonSheet(),
    );
    if (username == null || username.isEmpty || !mounted) return;
    if (!_extraPeers.contains(username)) {
      setState(() => _extraPeers.add(username));
    }
  }

  void _endCall() {
    if (_ended) return;
    _ended = true;
    if (mounted) setState(() => _phase = CallPhase.ended);
    unawaited(_signal({'type': 'call.hangup'}));
    // Pop FIRST so the user can always hang up; media/signaling teardown
    // runs asynchronously afterwards and can never trap the screen.
    final navigator = Navigator.of(context, rootNavigator: true);
    if (navigator.canPop()) {
      navigator.pop();
    } else {
      Navigator.of(context).maybePop();
    }
    unawaited(_cleanupAfterEnd());
  }

  Future<void> _cleanupAfterEnd() async {
    try {
      await _cleanupMedia().timeout(const Duration(seconds: 3));
    } on Object catch (_) {
      // Best-effort teardown after the route has already popped.
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;

    return Scaffold(
      backgroundColor: colors.bgCanvas,
      appBar: AppBar(
        title: const Text('Call'),
        backgroundColor: colors.bgCanvas,
        foregroundColor: colors.textPrimary,
        elevation: 0,
      ),
      body: Column(
        children: [
          if (_mediaError != null)
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.md,
                vertical: AppSpacing.sm,
              ),
              child: Text(
                _mediaError!,
                style: TextStyle(fontSize: 12, color: colors.dangerRed),
              ),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.md,
              vertical: AppSpacing.xs,
            ),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                callStatusLabel(
                  phase: _phase,
                  username: widget.username,
                  isVideo: _effectiveVideo,
                  duration: _callDuration,
                ),
                style: TextStyle(fontSize: 12, color: colors.textSecondary),
              ),
            ),
          ),
          Expanded(
            child: CallParticipantGrid(
              tiles: [
                _Tile(
                  isMe: true,
                  username: 'You',
                  avatar: widget.avatarUrl.isNotEmpty
                      ? CircleAvatar(
                          radius: 24,
                          backgroundColor: colors.bgElevated,
                          backgroundImage: NetworkImage(widget.avatarUrl),
                        )
                      : SvgPicture.asset(
                          'assets/images/gitchat-logo.svg',
                          width: 48,
                          height: 48,
                          fit: BoxFit.contain,
                        ),
                  hasVideo: _effectiveVideo && _mediaReady && !_cameraOff,
                  hasAudio: !_muted,
                  videoView: _effectiveVideo && _mediaReady && !_cameraOff
                      ? Stack(
                          fit: StackFit.expand,
                          children: [
                            Builder(
                              builder: (context) {
                                final turns = rearCameraQuarterTurns(
                                  isFrontCamera: _isFrontCamera,
                                  isPortrait:
                                      MediaQuery.orientationOf(context) ==
                                          Orientation.portrait,
                                  manualQuarterTurns: _manualQuarterTurns,
                                );
                                final view = RTCVideoView(
                                  _localRenderer,
                                  mirror: _isFrontCamera,
                                  objectFit: RTCVideoViewObjectFit
                                      .RTCVideoViewObjectFitCover,
                                );
                                return turns == 0
                                    ? view
                                    : RotatedBox(
                                        quarterTurns: turns, child: view);
                              },
                            ),
                            Positioned(
                              top: AppSpacing.sm,
                              left: AppSpacing.sm,
                              child: IconButton(
                                tooltip: 'Rotate preview 90°',
                                icon: const Icon(Icons.rotate_right,
                                    color: Colors.white),
                                onPressed: () => setState(() =>
                                    _manualQuarterTurns =
                                        (_manualQuarterTurns + 1) % 4),
                              ),
                            ),
                          ],
                        )
                      : null,
                ),
                _Tile(
                  isMe: false,
                  username: '@${widget.username}',
                  avatar: GithubAvatar(
                    username: widget.username,
                    url: resolvePeerAvatarUrl(
                      username: widget.username,
                      explicit: widget.peerAvatarUrl,
                    ),
                    radius: 24,
                    backgroundColor: colors.bgElevated,
                  ),
                  hasVideo: _effectiveVideo && _remoteVideoReady,
                  hasAudio: true,
                  videoView: _effectiveVideo && _remoteVideoReady &&
                          _rendererInitialized
                      ? RTCVideoView(
                          _remoteRenderer,
                          objectFit:
                              RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
                        )
                      : null,
                ),
                for (final peer in _extraPeers)
                  _Tile(
                    isMe: false,
                    username: '@$peer',
                    avatar: GithubAvatar(
                      username: peer,
                      url: resolvePeerAvatarUrl(username: peer),
                      radius: 24,
                      backgroundColor: colors.bgElevated,
                    ),
                    hasVideo: false,
                    hasAudio: true,
                  ),
              ],
            ),
          ),
          _ControlBar(
            colors: colors,
            muted: _muted,
            cameraOff: _cameraOff,
            speakerOn: _speakerOn,
            showCamera: _effectiveVideo,
            showFlip: _effectiveVideo && !_cameraOff,
            onMute: _toggleMic,
            onCamera: _toggleCamera,
            onSpeaker: () => unawaited(_toggleSpeaker()),
            onFlip: () => unawaited(_flipCamera()),
            onAdd: _addPerson,
            onEnd: _endCall,
          ),
        ],
      ),
    );
  }
}

class _AddPersonSheet extends ConsumerStatefulWidget {
  const _AddPersonSheet();

  @override
  ConsumerState<_AddPersonSheet> createState() => _AddPersonSheetState();
}

class _AddPersonSheetState extends ConsumerState<_AddPersonSheet> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submitManual() {
    final value = _controller.text.trim().replaceFirst('@', '');
    if (value.isNotEmpty) Navigator.of(context).pop(value);
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    final following = ref.watch(githubFollowingProvider).valueOrNull ??
        const <FollowingUser>[];
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          AppSpacing.lg,
          AppSpacing.md,
          AppSpacing.lg,
          AppSpacing.lg + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Add person',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: colors.textPrimary,
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: _controller,
              autofocus: true,
              decoration: const InputDecoration(
                hintText: 'GitHub username',
                prefixIcon: Icon(Icons.person_search_outlined),
              ),
              onSubmitted: (_) => _submitManual(),
            ),
            const SizedBox(height: AppSpacing.sm),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton(
                onPressed: _submitManual,
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                ),
                child: const Text('Add'),
              ),
            ),
            if (following.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.md),
              Text(
                'Your GitHub contacts',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: colors.textSecondary,
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 320),
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final user in following)
                      Semantics(
                        button: true,
                        label: 'Invite @${user.username}',
                        child: InkWell(
                          onTap: () =>
                              Navigator.of(context).pop(user.username),
                          child: Container(
                            constraints: const BoxConstraints(minHeight: 56),
                            padding: const EdgeInsets.symmetric(
                                vertical: AppSpacing.sm),
                            child: Row(
                              children: [
                                CircleAvatar(
                                  radius: 18,
                                  backgroundColor: colors.bgElevated,
                                  child: Icon(Icons.person,
                                      size: 18, color: colors.textSecondary),
                                ),
                                const SizedBox(width: AppSpacing.md),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        '@${user.username}',
                                        style: TextStyle(
                                            color: colors.textPrimary,
                                            fontWeight: FontWeight.w600),
                                      ),
                                      if ((user.displayName ?? '').isNotEmpty)
                                        Text(
                                          user.displayName!,
                                          style: TextStyle(
                                              fontSize: 12,
                                              color: colors.textSecondary),
                                        ),
                                    ],
                                  ),
                                ),
                                Icon(Icons.person_add_outlined,
                                    color: colors.accentBlue),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({
    required this.isMe,
    required this.username,
    required this.avatar,
    required this.hasVideo,
    required this.hasAudio,
    this.videoView,
  });

  final bool isMe;
  final String username;
  final Widget avatar;
  final bool hasVideo;
  final bool hasAudio;
  final Widget? videoView;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    return Container(
      margin: const EdgeInsets.all(AppSpacing.sm),
      decoration: BoxDecoration(
        color: colors.bgElevated,
        borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
        border: Border.all(color: colors.borderSubtle),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (videoView != null)
              videoView!
            else
              Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Flexible + scaleDown: on compact/short tiles the
                    // avatar shrinks instead of overflowing the Column
                    // ("BOTTOM OVERFLOWED BY 5.2 PIXELS").
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: avatar,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    Flexible(
                      child: Text(
                        username,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          color: colors.textPrimary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            Positioned(
              left: AppSpacing.sm,
              bottom: AppSpacing.sm,
              child: Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.sm, vertical: 3),
                decoration: BoxDecoration(
                  color: colors.bgCanvas.withValues(alpha: 0.72),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 168),
                  child: Text(
                    username,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      color: colors.textPrimary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              top: AppSpacing.sm,
              right: AppSpacing.sm,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (!hasAudio)
                    Icon(Icons.mic_off, size: 16, color: colors.dangerRed)
                  else
                    Icon(Icons.mic, size: 16, color: colors.textSecondary)
                  ,const SizedBox(width: 4),
                  if (hasVideo)
                    Icon(Icons.videocam, size: 16, color: colors.successGreen),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Full-viewport responsive participant grid:
/// 1 tile = full screen; 2 tiles = 50/50 split (portrait column,
/// landscape row); 3+ tiles = equal 2-column grid filling the area.
class CallParticipantGrid extends StatelessWidget {
  const CallParticipantGrid({super.key, required this.tiles});

  final List<Widget> tiles;

  @override
  Widget build(BuildContext context) {
    if (tiles.isEmpty) return const SizedBox.shrink();
    return LayoutBuilder(
      builder: (context, constraints) {
        if (tiles.length == 1) return tiles.first;
        final isPortrait = constraints.maxHeight >= constraints.maxWidth;
        if (tiles.length == 2) {
          final children = [
            Expanded(child: tiles[0]),
            Expanded(child: tiles[1]),
          ];
          return isPortrait
              ? Column(children: children)
              : Row(children: children);
        }
        final rows = <Widget>[];
        for (var i = 0; i < tiles.length; i += 2) {
          final rowTiles = tiles.sublist(i, (i + 2).clamp(0, tiles.length));
          rows.add(
            Expanded(
              child: Row(
                children: [
                  Expanded(child: rowTiles[0]),
                  if (rowTiles.length > 1)
                    Expanded(child: rowTiles[1])
                  else
                    const Expanded(child: SizedBox.shrink()),
                ],
              ),
            ),
          );
        }
        return Column(children: rows);
      },
    );
  }
}

class _ControlBar extends StatelessWidget {
  const _ControlBar({
    required this.colors,
    required this.muted,
    required this.cameraOff,
    required this.speakerOn,
    required this.showCamera,
    required this.showFlip,
    required this.onMute,
    required this.onCamera,
    required this.onSpeaker,
    required this.onFlip,
    required this.onAdd,
    required this.onEnd,
  });

  final AppColors colors;
  final bool muted;
  final bool cameraOff;
  final bool speakerOn;
  final bool showCamera;
  final bool showFlip;
  final VoidCallback onMute;
  final VoidCallback onCamera;
  final VoidCallback onSpeaker;
  final VoidCallback onFlip;
  final VoidCallback onAdd;
  final VoidCallback onEnd;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: AppSpacing.md),
        decoration: BoxDecoration(
          color: colors.bgSurface,
          border: Border(top: BorderSide(color: colors.borderSubtle)),
        ),
        child: Row(
          children: [
            Expanded(
              child: _ControlButton(
                icon: muted ? Icons.mic_off : Icons.mic,
                label: 'Mute',
                colors: colors,
                active: muted,
                onTap: onMute,
              ),
            ),
            if (showCamera) ...[
              const SizedBox(width: AppSpacing.xs),
              Expanded(
                child: _ControlButton(
                  icon: cameraOff ? Icons.videocam_off : Icons.videocam,
                  label: 'Camera',
                  colors: colors,
                  active: cameraOff,
                  onTap: onCamera,
                ),
              ),
            ],
            if (showFlip) ...[
              const SizedBox(width: AppSpacing.xs),
              Expanded(
                child: _ControlButton(
                  icon: Icons.cameraswitch_outlined,
                  label: 'Flip',
                  colors: colors,
                  onTap: onFlip,
                ),
              ),
            ],
            const SizedBox(width: AppSpacing.xs),
            Expanded(
              child: _ControlButton(
                icon: speakerOn ? Icons.volume_up : Icons.volume_down,
                label: 'Speaker',
                colors: colors,
                active: speakerOn,
                onTap: onSpeaker,
              ),
            ),
            const SizedBox(width: AppSpacing.xs),
            Expanded(
              child: _ControlButton(
                icon: Icons.person_add,
                label: 'Invite',
                colors: colors,
                onTap: onAdd,
              ),
            ),
            const SizedBox(width: AppSpacing.xs),
            Expanded(
              child: _ControlButton(
                icon: Icons.call_end,
                label: 'End call',
                colors: colors,
                active: true,
                onTap: onEnd,
              ),
            ),
          ],
        ),
      );
}

class _ControlButton extends StatelessWidget {
  const _ControlButton({
    required this.icon,
    required this.label,
    required this.colors,
    required this.onTap,
    this.active = false,
  });

  final IconData icon;
  final String label;
  final AppColors colors;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final fg = active ? Colors.white : colors.textSecondary;
    return Semantics(
      button: true,
      label: label,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppSpacing.inputRadius),
        child: Container(
          constraints: const BoxConstraints(minWidth: 48, minHeight: 56),
          padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.xs, vertical: AppSpacing.md),
          decoration: BoxDecoration(
            color: active ? colors.dangerRed : colors.bgElevated,
            borderRadius: BorderRadius.circular(AppSpacing.inputRadius),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 20, color: fg),
              const SizedBox(height: AppSpacing.xs),
              // scaleDown (not ellipsis alone): every label — Mute,
              // Camera, Flip, Speaker, Invite, End call — fits on one
              // line at 360dp wide instead of truncating to 'Add pe...'.
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.fade,
                    softWrap: false,
                    style: TextStyle(fontSize: 11, color: fg),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
