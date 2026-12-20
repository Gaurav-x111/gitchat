// Detached, app-scoped call engine.
//
// The engine owns the RTCPeerConnection, local/remote MediaStreams,
// RTCVideoRenderers, timers and signaling for ONE call session. It lives in
// [CallEngineHub] (Riverpod app scope), NOT in CallScreen's State:
// disposing/rebuilding the screen — route transitions, theme rebuilds,
// CallKit UI dismissal — detaches the view only and NEVER tears down or
// hangs up a live call. Teardown happens only via explicit user end,
// remote terminal state, timeout, or unrecoverable media/ICE failure
// through the single idempotent [_teardown].
library;

import 'dart:async';

import 'package:audioplayers/audioplayers.dart' hide AndroidAudioMode;
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/widgets.dart'
    show AppLifecycleState, WidgetsBinding;
import 'package:flutter_callkit_incoming/flutter_callkit_incoming.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../core/api/dio_client.dart';
import '../../core/security/app_logger.dart';
import '../../core/utils/github_avatar_url.dart';
import 'call_state_machine.dart';

/// Avatar URL for a remote call participant.
String resolvePeerAvatarUrl({required String username, String explicit = ''}) =>
    explicit.trim().isNotEmpty
        ? explicit.trim()
        : githubAvatarUrl(username, size: 200);

/// Mobile platforms route flips through the native camera switcher.
bool isMobileCameraPlatform() =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS);

typedef CameraSwitcher = Future<bool> Function(MediaStreamTrack track);

/// Ringback-tone seam (see call_screen.dart history): all ops are serialized
/// and failure-swallowed by the engine's safe wrappers.
abstract class RingtonePlayer {
  Future<void> playLoop();
  Future<void> stop();
  Future<void> dispose();
}

class AudioPlayersRingtonePlayer implements RingtonePlayer {
  AudioPlayersRingtonePlayer([AudioPlayer? player]) : _injected = player;

  final AudioPlayer? _injected;
  AudioPlayer? _player;

  // Created lazily inside the engine's guarded ops: AudioPlayer's async
  // constructor init must never escape as an unhandled zone error.
  AudioPlayer get _p => _player ??= _injected ?? AudioPlayer();

  @override
  Future<void> playLoop() async {
    await _p.setReleaseMode(ReleaseMode.loop);
    await _p.play(AssetSource('audio/call_ringtone.wav'));
  }

  @override
  Future<void> stop() => _p.stop();

  @override
  Future<void> dispose() => _p.dispose();
}

Future<bool> flipCameraTrack(
  MediaStreamTrack track, {
  CameraSwitcher? switcher,
}) =>
    (switcher ?? Helper.switchCamera)(track);

/// Live progress of a call, for the status line above the tiles.
enum CallPhase { ringing, connecting, connected, ended }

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

/// Legacy/fallback media constraints (720p preference).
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

/// Preferred constraints (spec): 640x480 @24fps, attempted first with a
/// clean fallback to [buildMediaConstraints] on older hardware.
Map<String, dynamic> buildPreferredMediaConstraints({required bool isVideo}) =>
    <String, dynamic>{
      'audio': <String, dynamic>{
        'echoCancellation': true,
        'noiseSuppression': true,
        'autoGainControl': true,
      },
      'video': isVideo
          ? <String, dynamic>{
              'facingMode': 'user',
              'width': <String, dynamic>{'ideal': 640},
              'height': <String, dynamic>{'ideal': 480},
              'frameRate': <String, dynamic>{'ideal': 24, 'max': 30},
            }
          : false,
    };

/// Fallback ICE servers when `GET /calls/ice-servers` is unreachable:
/// free Cloudflare + Google STUN only (no TURN relay, no credentials).
const List<Map<String, dynamic>> kDefaultIceServers = [
  {
    'urls': [
      'stun:stun.cloudflare.com:3478',
      'stun:stun.l.google.com:19302',
      'stun:stun1.l.google.com:19302',
    ]
  },
];

/// Normalize a `/calls/ice-servers` payload into createPeerConnection form.
List<Map<String, dynamic>> parseIceServersJson(Object? data) =>
    parseIceConfigJson(data).servers;

/// Parses `{iceServers, hasTurn, iceProvider}` from the Worker payload,
/// falling back to the STUN-only defaults when the payload is missing.
({List<Map<String, dynamic>> servers, bool hasTurn, String iceProvider})
    parseIceConfigJson(Object? data) {
  constfallback(String provider) => provider.isNotEmpty ? provider : 'stun';
  if (data is! Map) {
    return (servers: kDefaultIceServers, hasTurn: false, iceProvider: 'stun');
  }
  final raw = data['iceServers'] ?? data['ice_servers'];
  final hasTurn = data['hasTurn'] == true;
  final iceProvider =
      constfallback(data['iceProvider']?.toString().trim() ?? '');
  if (raw is! List || raw.isEmpty) {
    return (
      servers: kDefaultIceServers,
      hasTurn: hasTurn,
      iceProvider: iceProvider
    );
  }
  final parsed = <Map<String, dynamic>>[];
  for (final entry in raw) {
    if (entry is! Map) continue;
    final urls = entry['urls'] ?? entry['url'];
    if (urls == null) continue;
    parsed.add(Map<String, dynamic>.from(entry)..['urls'] = urls);
  }
  if (parsed.isEmpty) {
    return (
      servers: kDefaultIceServers,
      hasTurn: hasTurn,
      iceProvider: iceProvider
    );
  }
  return (servers: parsed, hasTurn: hasTurn, iceProvider: iceProvider);
}

/// Configuration for createPeerConnection (unified-plan, small ICE pool).
Map<String, dynamic> peerConnectionConfig(List<Map<String, dynamic>> iceServers) =>
    <String, dynamic>{
      'iceServers': iceServers,
      'sdpSemantics': 'unified-plan',
      'iceTransportPolicy': 'all',
      'iceCandidatePoolSize': 4,
    };

/// Parsed view of one local `srflx` candidate.
typedef SrflxCandidateInfo = ({
  String foundation,
  int? relatedPort,
  int? mappedPort,
});

int? _candidateInt(Object? v) {
  if (v is num) return v.toInt();
  return int.tryParse(v?.toString() ?? '');
}

/// Parses a local ICE candidate (SDP string, or a flutter_webrtc
/// `toMap()`/plain map) into its srflx foundation/ports, or null when the
/// candidate is not `srflx`.
SrflxCandidateInfo? parseSrflxCandidate(Object? candidate) {
  String? text;
  String foundation = '';
  int? mappedPort;
  int? relatedPort;
  var isSrflx = false;
  if (candidate is String) {
    text = candidate;
  } else if (candidate is Map) {
    final m = candidate.cast<Object?, Object?>();
    final rawText = m['candidate'];
    if (rawText is String) text = rawText;
    foundation = m['foundation']?.toString() ?? '';
    mappedPort = _candidateInt(m['port'] ?? m['mappedPort']);
    relatedPort = _candidateInt(m['relatedPort'] ?? m['rport']);
    final type = (m['typ'] ?? m['type'] ?? m['candidateType'])?.toString();
    isSrflx = type == 'srflx';
  } else {
    return null;
  }
  if (text != null && text.trim().isNotEmpty) {
    final tokens = text.trim().split(RegExp(r'\s+'));
    if (tokens.isNotEmpty) {
      var first = tokens.first;
      if (first.startsWith('candidate:')) {
        first = first.substring('candidate:'.length);
      }
      if (foundation.isEmpty) foundation = first;
    }
    final typIndex = tokens.indexOf('typ');
    if (typIndex > 0) {
      isSrflx = tokens[typIndex + 1] == 'srflx';
      mappedPort ??= _candidateInt(tokens[typIndex - 1]);
    }
    for (var i = 0; i + 1 < tokens.length; i++) {
      if (tokens[i] == 'rport' || tokens[i] == 'relatedPort') {
        relatedPort ??= _candidateInt(tokens[i + 1]);
      }
    }
  }
  if (!isSrflx) return null;
  return (
    foundation: foundation,
    relatedPort: relatedPort,
    mappedPort: mappedPort,
  );
}

/// Classifies the local NAT from gathered `srflx` candidates:
/// `'symmetric'` when two srflx candidates share the same `relatedPort` /
/// `foundation` but map to different public ports, `'cone'` when the
/// mapping is consistent, `'blocked'` when gathering finished with zero
/// srflx candidates, and `'unknown'` otherwise.
String classifyNatType(Iterable<Object?> candidates,
    {bool gatheringComplete = true}) {
  final srflx = <SrflxCandidateInfo>[];
  for (final c in candidates) {
    final parsed = parseSrflxCandidate(c);
    if (parsed != null) srflx.add(parsed);
  }
  if (srflx.isEmpty) return gatheringComplete ? 'blocked' : 'unknown';
  for (var i = 0; i < srflx.length; i++) {
    for (var j = i + 1; j < srflx.length; j++) {
      final a = srflx[i];
      final b = srflx[j];
      final pa = a.mappedPort;
      final pb = b.mappedPort;
      if (pa == null || pb == null || pa == pb) continue;
      final sameFoundation =
          a.foundation.isNotEmpty && a.foundation == b.foundation;
      final sameRelatedPort =
          a.relatedPort != null && a.relatedPort == b.relatedPort;
      final noKeyBoth =
          a.foundation.isEmpty && b.foundation.isEmpty &&
              a.relatedPort == null && b.relatedPort == null;
      if (sameFoundation || sameRelatedPort || noKeyBoth) return 'symmetric';
    }
  }
  if (srflx.every((c) => c.mappedPort == null)) return 'unknown';
  return 'cone';
}

/// Alias for [classifyNatType].
String detectNatType(Iterable<Object?> candidates,
        {bool gatheringComplete = true}) =>
    classifyNatType(candidates, gatheringComplete: gatheringComplete);

/// Caution shown while a STUN-only call is stuck behind a strict NAT.
const String kStrictNatCautionMessage =
    'Strict Wi-Fi/NAT detected — direct calls work best on open home Wi-Fi (no TURN relay enabled).';

/// Caution shown when a STUN-only call failed even after an ICE restart.
const String kIceFailedCautionMessage =
    'Could not connect directly. Try the same Wi-Fi — mobile data & strict firewalls need a TURN relay.';

/// Decides the floating strict-network caution pill message (null hides
/// it). The pill never blocks/aborts a call: it stays hidden when a TURN
/// relay exists, once the call connected directly (`host`/`srflx`), or
/// when dismissed.
String? strictNetworkCautionMessage({
  required bool hasTurn,
  required String natType,
  required String phase,
  required String iceConnectionState,
  required Duration connectingFor,
  required bool connectedDirectly,
  bool iceRestartAttempted = false,
  bool dismissed = false,
  String selectedPairType = '',
}) {
  if (dismissed || hasTurn) return null;
  final phaseLower = phase.toLowerCase();
  if (phaseLower == 'connected' || connectedDirectly) return null;
  final pair = selectedPairType.toLowerCase();
  if (phaseLower == 'connected' &&
      (pair.contains('host') || pair.contains('srflx'))) {
    return null;
  }
  if (iceConnectionState.toLowerCase() == 'failed' && iceRestartAttempted) {
    return kIceFailedCautionMessage;
  }
  final stillConnecting = phaseLower == 'connecting' ||
      phaseLower == 'checking' ||
      iceConnectionState.toLowerCase() == 'checking' ||
      iceConnectionState.toLowerCase() == 'connecting';
  if (stillConnecting &&
      (natType == 'symmetric' || natType == 'blocked') &&
      connectingFor > const Duration(seconds: 4)) {
    return kStrictNatCautionMessage;
  }
  return null;
}

/// Alias for [strictNetworkCautionMessage].
String? cautionPillMessage({
  required bool hasTurn,
  required String natType,
  required String phase,
  required String iceConnectionState,
  required Duration connectingFor,
  required bool connectedDirectly,
  bool iceRestartAttempted = false,
  bool dismissed = false,
  String selectedPairType = '',
}) =>
    strictNetworkCautionMessage(
      hasTurn: hasTurn,
      natType: natType,
      phase: phase,
      iceConnectionState: iceConnectionState,
      connectingFor: connectingFor,
      connectedDirectly: connectedDirectly,
      iceRestartAttempted: iceRestartAttempted,
      dismissed: dismissed,
      selectedPairType: selectedPairType,
    );

bool shouldShowStrictNetworkCaution({
  required bool hasTurn,
  required String natType,
  required String phase,
  required String iceConnectionState,
  required Duration connectingFor,
  required bool connectedDirectly,
  bool iceRestartAttempted = false,
  bool dismissed = false,
  String selectedPairType = '',
}) =>
    strictNetworkCautionMessage(
      hasTurn: hasTurn,
      natType: natType,
      phase: phase,
      iceConnectionState: iceConnectionState,
      connectingFor: connectingFor,
      connectedDirectly: connectedDirectly,
      iceRestartAttempted: iceRestartAttempted,
      dismissed: dismissed,
      selectedPairType: selectedPairType,
    ) !=
    null;

/// Evaluates a permission status into granted / permanently-denied so the
/// UI can surface an "Open App Settings" action instead of looping a
/// request Android will silently auto-deny.
({bool granted, bool permanentlyDenied, bool shouldOpenSettings})
    evaluatePermissionStatus(PermissionStatus status) {
  final permanent = status.isPermanentlyDenied || status.isRestricted;
  return (
    granted: status.isGranted,
    permanentlyDenied: permanent,
    shouldOpenSettings: permanent && !status.isGranted,
  );
}

/// Whether capture may start for a lifecycle state (unknown = allow, so
/// desktop/tests without a binding never hang).
bool isAppInForeground([AppLifecycleState? state]) =>
    state == null || state == AppLifecycleState.resumed;

/// Buffers remote ICE candidates until `setRemoteDescription` resolves,
/// then flushes them in arrival order.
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
/// the microphone privacy indicator immediately (see engine _teardown).
Future<void> cleanupCallMedia({
  MediaStream? localStream,
  MediaStream? remoteStream,
  RTCVideoRenderer? localRenderer,
  RTCVideoRenderer? remoteRenderer,
  RTCPeerConnection? peerConnection,
  Future<void> Function(bool)? setSpeakerphoneOn,
  Future<void> Function()? endAllCalls,
}) async {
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
  try {
    await peerConnection?.close();
  } catch (_) {}
  try {
    await peerConnection?.dispose();
  } catch (_) {}
  try {
    await (setSpeakerphoneOn ?? Helper.setSpeakerphoneOn)(false);
  } catch (_) {}
  try {
    await (endAllCalls ?? FlutterCallkitIncoming.endAllCalls)();
  } catch (_) {}
}

// ───────────────────────── Diagnostics ─────────────────────────

/// Append-only, bounded (last 12) timestamped engine event log.
/// Labels are built by the engine and never embed SDP bodies or tokens;
/// [copyText] additionally runs the release-safe sanitizer per line.
class CallDiagnostics {
  final List<String> _events = <String>[];

  List<String> get events => List.unmodifiable(_events);

  void record(String label) {
    final now = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    final line = '[${two(now.hour)}:${two(now.minute)}:${two(now.second)}] $label';
    _events.add(line);
    while (_events.length > 12) {
      _events.removeAt(0);
    }
  }

  String copyText(String snapshot) {
    final buf = StringBuffer(snapshot);
    for (final e in _events) {
      buf.writeln(sanitizeErrorText(e));
    }
    return buf.toString();
  }
}

/// Immutable diagnostic snapshot for the in-call pill/sheet.
class CallDiagnosticSnapshot {
  const CallDiagnosticSnapshot({
    required this.callId,
    required this.role,
    required this.phase,
    required this.endReason,
    required this.hasTurn,
    required this.wsConnected,
    required this.iceConnectionState,
    required this.pcState,
    required this.signalingState,
    required this.selectedPairType,
    required this.localAudio,
    required this.remoteAudio,
    required this.localVideo,
    required this.remoteVideo,
    required this.speakerOn,
    this.iceProvider = 'stun',
    this.natType = 'unknown',
  });

  final String callId;
  final String role;
  final String phase;
  final String? endReason;
  final bool hasTurn;
  final bool wsConnected;
  final String iceConnectionState;
  final String pcState;
  final String signalingState;
  final String selectedPairType;
  final String localAudio;
  final String remoteAudio;
  final String localVideo;
  final String remoteVideo;
  final bool speakerOn;
  final String iceProvider;
  final String natType;

  String get headline {
    if (phase == 'connecting' || phase == 'accepting') return 'Connecting';
    final pair = selectedPairType.toLowerCase();
    if (pair.contains('relay')) return 'Relay';
    if (pair.contains('srflx')) return 'STUN';
    if (pair.contains('host')) return 'Direct';
    return 'Connecting';
  }

  String describe() {
    final buf = StringBuffer()
      ..writeln('callId: ${callId.length > 8 ? callId.substring(0, 8) : callId}')
      ..writeln('role: $role')
      ..writeln('phase: $phase')
      ..writeln('endReason: ${endReason ?? '-'}')
      ..writeln('hasTurn: $hasTurn')
      ..writeln('iceProvider: $iceProvider')
      ..writeln('natType: $natType')
      ..writeln('wsConnected: $wsConnected')
      ..writeln('iceConnectionState: $iceConnectionState')
      ..writeln('pcState: $pcState')
      ..writeln('signalingState: $signalingState')
      ..writeln('selectedPair: $selectedPairType')
      ..writeln('localAudio: $localAudio')
      ..writeln('remoteAudio: $remoteAudio')
      ..writeln('localVideo: $localVideo')
      ..writeln('remoteVideo: $remoteVideo')
      ..writeln('speakerOn: $speakerOn');
    if (!hasTurn) {
      buf.writeln('⚠ No TURN server configured — mobile data calls may fail');
    }
    return buf.toString();
  }
}

// ───────────────────────── Poll decoding (pure) ─────────────────────────

/// Effects decoded from one `GET /calls/:callId?sinceIce=` snapshot.
typedef CallPollEffects = ({
  String? state,
  String? endReason,
  String? answerSdp,
  String? offerSdp,
  List<({int id, String role, Map<String, dynamic> candidate})> remoteIce,
  int lastIceId,
  bool hasTurn,
  String iceProvider,
});

CallPollEffects decodeCallPoll(
  Map<String, dynamic> data, {
  required String myRole,
  required int lastIceId,
}) {
  var last = lastIceId;
  final remoteIce = <({int id, String role, Map<String, dynamic> candidate})>[];
  final rawIce = data['iceCandidates'];
  if (rawIce is List) {
    for (final raw in rawIce) {
      if (raw is! Map) continue;
      final m = raw.cast<String, dynamic>();
      final id = (m['id'] as num?)?.toInt() ?? 0;
      if (id > last) last = id;
      final role = m['role']?.toString() ?? '';
      final candidate = m['candidate'];
      if (role == myRole || candidate is! Map) continue;
      remoteIce.add((
        id: id,
        role: role,
        candidate: candidate.cast<String, dynamic>(),
      ));
    }
  }
  final serverLast = (data['lastIceId'] as num?)?.toInt();
  if (serverLast != null && serverLast > last) last = serverLast;
  return (
    state: data['state'] as String?,
    endReason: (data['endReason'] ?? data['end_reason']) as String?,
    answerSdp: (data['answerSdp'] ?? data['answer_sdp']) as String?,
    offerSdp: (data['offerSdp'] ?? data['offer_sdp']) as String?,
    remoteIce: remoteIce,
    lastIceId: last,
    hasTurn: data['hasTurn'] == true,
    iceProvider: (data['iceProvider']?.toString().trim().isNotEmpty ?? false)
        ? data['iceProvider'].toString().trim()
        : 'stun',
  );
}

// ───────────────────────── Hub (app-scoped) ─────────────────────────

/// A persisted "user tapped Accept" intent that fired before the router/UI
/// finished booting (cold start). Stale intents (>45s) are ignored.
class PendingAcceptIntent {
  const PendingAcceptIntent({required this.callId, required this.atMs});
  final String callId;
  final int atMs;
  bool isFresh(int nowMs) => nowMs - atMs <= 45000;
}

/// App-scoped owner of call-session control state. Survives every widget's
/// lifecycle for the life of the process.
class CallEngineHub {
  CallStateMachine machine = CallStateMachine();
  String? activeCallId;
  CallSessionEngine? activeEngine;
  PendingAcceptIntent? pendingAcceptIntent;
  final List<String> _terminalIds = <String>[];
  final CallDiagnostics diagnostics = CallDiagnostics();
  bool wsConnected = false;
  bool hasTurn = false;
  String iceProvider = 'stun';
  String natType = 'unknown';

  List<String> get terminalIds => List.unmodifiable(_terminalIds);

  bool isTerminal(String? callId) =>
      callId != null && _terminalIds.contains(callId);

  void markTerminal(String callId) {
    _terminalIds.remove(callId);
    _terminalIds.add(callId);
    while (_terminalIds.length > 50) {
      _terminalIds.removeAt(0);
    }
  }

  /// Idempotent accept: false when this callId was already accepted (or is
  /// terminal) — duplicate CallKit accept echoes become safe no-ops.
  bool claimAccept(String callId) {
    if (isTerminal(callId)) return false;
    final session = machine.sessionFor(callId);
    if (session != null &&
        (session.state == CallSessionState.accepting ||
            session.state == CallSessionState.connecting ||
            session.state == CallSessionState.connected)) {
      return false;
    }
    machine.beginAccept(callId);
    activeCallId = callId;
    diagnostics.record('accept claimed');
    return true;
  }

  /// True when a terminal frame for [callId] must be ignored because it is
  /// stale (belongs to a previous call) or already handled.
  bool shouldIgnoreTerminal(String? callId) {
    if (callId == null || callId.isEmpty) return false;
    if (isTerminal(callId)) return true;
    final active = activeCallId;
    return active != null && active != callId;
  }

  void recordPendingAccept(String callId, {int? nowMs}) {
    pendingAcceptIntent = PendingAcceptIntent(
      callId: callId,
      atMs: nowMs ?? DateTime.now().millisecondsSinceEpoch,
    );
    diagnostics.record('accept intent persisted');
  }

  PendingAcceptIntent? consumePendingAccept({int? nowMs}) {
    final intent = pendingAcceptIntent;
    pendingAcceptIntent = null;
    if (intent == null) return null;
    return intent.isFresh(nowMs ?? DateTime.now().millisecondsSinceEpoch)
        ? intent
        : null;
  }
}

/// Single app-scoped hub (never auto-disposed).
final callEngineHubProvider = Provider<CallEngineHub>((ref) => CallEngineHub());

/// Sends one signaling event; production POSTs `/calls/signal`.
typedef CallSignalSender = Future<Map<String, dynamic>?> Function(
    Map<String, dynamic> payload);

/// Loads the durable session snapshot; production GETs `/calls/:callId`.
typedef CallSessionLoader = Future<Map<String, dynamic>?> Function(
    String callId, int sinceIce);

typedef CallIceServersLoader = Future<List<Map<String, dynamic>>> Function();
typedef CallIceConfigLoader = Future<
    ({List<Map<String, dynamic>> servers, bool hasTurn, String iceProvider})>
    Function();

// ───────────────────────── Session engine ─────────────────────────

class CallSessionEngine {
  CallSessionEngine({
    required this.hub,
    required this.username,
    required this.roomId,
    required this.incoming,
    required this.videoRequested,
    this.initialCallId,
    this.signalSender,
    this.sessionLoader,
    this.iceServersLoader,
    this.iceConfigLoader,
    this.events,
    this.ringtonePlayer,
    this.micPermissionRequester,
    this.cameraPermissionRequester,
    this.micPermissionStatusRequester,
    this.cameraPermissionStatusRequester,
    this.foregroundChecker,
    this.appSettingsOpener,
  });

  final CallEngineHub hub;
  final String username;
  final String roomId;
  final bool incoming;
  final bool videoRequested;
  final String? initialCallId;
  final CallSignalSender? signalSender;
  final CallSessionLoader? sessionLoader;
  final CallIceServersLoader? iceServersLoader;
  final CallIceConfigLoader? iceConfigLoader;
  final Stream<Map<String, dynamic>>? events;
  final RingtonePlayer? ringtonePlayer;

  /// Permission seams (tests inject grant/deny without platform channels).
  final Future<bool> Function()? micPermissionRequester;
  final Future<bool> Function()? cameraPermissionRequester;

  /// Status seams: return the final [PermissionStatus] (after check +
  /// request) so permanently-denied can be surfaced without looping.
  final Future<PermissionStatus> Function()? micPermissionStatusRequester;
  final Future<PermissionStatus> Function()? cameraPermissionStatusRequester;

  /// Foreground gate seam: capture must not start while the Android
  /// Activity is backgrounded. Null = lifecycle-based default.
  final bool Function()? foregroundChecker;

  /// "Open App Settings" seam (defaults to permission_handler).
  final Future<void> Function()? appSettingsOpener;

  // Resolvers refreshed on every view attach (never capture a dead ref).
  DioClient? Function()? _dioGetter;
  bool Function(Map<String, dynamic>)? _wsSend;
  void Function()? _onChanged;
  void Function(String message)? _onRemoteEnd;
  void Function(String message)? _onMediaNotice;
  void Function()? _onPopRequested;

  void attachView({
    required DioClient? Function() dioGetter,
    bool Function(Map<String, dynamic>)? wsSend,
    void Function()? onChanged,
    void Function(String message)? onRemoteEnd,
    void Function(String message)? onMediaNotice,
    void Function()? onPopRequested,
  }) {
    _dioGetter = dioGetter;
    _wsSend = wsSend;
    _onChanged = onChanged;
    _onRemoteEnd = onRemoteEnd;
    _onMediaNotice = onMediaNotice;
    _onPopRequested = onPopRequested;
  }

  /// View disposal detaches listeners ONLY — the engine (and any live
  /// call) survives the widget, per the detached-engine contract.
  void detachView() {
    _onChanged = null;
    _onRemoteEnd = null;
    _onMediaNotice = null;
    _onPopRequested = null;
    hub.diagnostics.record('view detached (engine alive)');
  }

  void _notify() => _onChanged?.call();

  // ── owned media/signaling state ──
  final RTCVideoRenderer localRenderer = RTCVideoRenderer();
  final RTCVideoRenderer remoteRenderer = RTCVideoRenderer();
  bool rendererInitialized = false;
  bool _localRendererReady = false;
  bool _remoteRendererReady = false;
  Future<bool>? _localRendererInitFuture;
  Future<bool>? _remoteRendererInitFuture;

  /// Idempotent, concurrency-safe renderer initialization. Never assigns
  /// `srcObject` before this future completes; callers re-check the call
  /// guard after awaiting so a hung-up/stale call can never bind video.
  Future<bool> _ensureLocalRendererInitialized() {
    if (_localRendererReady) return Future<bool>.value(true);
    final pending = _localRendererInitFuture;
    if (pending != null) return pending;
    final future = () async {
      try {
        await localRenderer.initialize();
        _localRendererReady = true;
        rendererInitialized = _localRendererReady || _remoteRendererReady;
        hub.diagnostics.record('local renderer ready');
        return true;
      } on Object catch (e) {
        AppLog.warn('local renderer initialize failed', e);
        return false;
      } finally {
        _localRendererInitFuture = null;
      }
    }();
    _localRendererInitFuture = future;
    return future;
  }

  Future<bool> _ensureRemoteRendererInitialized() {
    if (_remoteRendererReady) return Future<bool>.value(true);
    final pending = _remoteRendererInitFuture;
    if (pending != null) return pending;
    final future = () async {
      try {
        await remoteRenderer.initialize();
        _remoteRendererReady = true;
        rendererInitialized = _localRendererReady || _remoteRendererReady;
        return true;
      } on Object catch (e) {
        AppLog.warn('remote renderer initialize failed', e);
        return false;
      } finally {
        _remoteRendererInitFuture = null;
      }
    }();
    _remoteRendererInitFuture = future;
    return future;
  }
  MediaStream? localStream;
  MediaStream? remoteStream;
  RTCPeerConnection? peerConnection;

  String? callId;
  CallPhase phase = CallPhase.ringing;
  bool effectiveVideo = false;
  bool muted = false;
  bool cameraOff = true;
  bool speakerOn = false;
  bool speakerManual = false;
  bool mediaReady = false;
  bool remoteVideoReady = false;
  String? mediaError;
  String? endReason;
  bool ended = false;
  bool _cleanupDone = false;
  bool _started = false;
  bool _restartAttempted = false;
  bool _restartInFlight = false;
  bool _appliedAnswer = false;
  bool _legacyIceApplied = false;
  DateTime? connectedAt;
  Duration callDuration = Duration.zero;
  String iceConnectionState = 'new';
  String pcConnectionState = 'new';
  String signalingState = 'stable';
  String selectedPairType = '—';
  bool wsConnected = false;
  int lastIceId = 0;
  String iceProvider = 'stun';
  String natType = 'unknown';
  bool micPermissionPermanentlyDenied = false;
  bool cameraPermissionPermanentlyDenied = false;
  DateTime? connectingSince;
  final List<Object?> _localCandidates = <Object?>[];
  bool _localGatheringDone = false;

  bool get microphonePermanentlyDenied => micPermissionPermanentlyDenied;
  bool get cameraPermanentlyDenied => cameraPermissionPermanentlyDenied;
  bool get showOpenAppSettingsAction => micPermissionPermanentlyDenied;
  bool get hasAttemptedIceRestart => _restartAttempted;
  bool get localGatheringDone => _localGatheringDone;
  Duration get connectingFor => connectingSince == null
      ? Duration.zero
      : DateTime.now().difference(connectingSince!);
  bool get connectedDirectly {
    if (phase != CallPhase.connected) return false;
    if (selectedPairType.toLowerCase().contains('relay')) return false;
    return true;
  }

  /// Floating strict-network caution message, or null to stay hidden.
  String? get strictNetworkCaution => strictNetworkCautionMessage(
        hasTurn: hub.hasTurn,
        natType: natType,
        phase: phase.name,
        iceConnectionState: iceConnectionState,
        connectingFor: connectingFor,
        connectedDirectly: connectedDirectly,
        iceRestartAttempted: _restartAttempted,
        selectedPairType: selectedPairType,
      );

  final IceCandidateBuffer<RTCIceCandidate> _pendingCandidates =
      IceCandidateBuffer<RTCIceCandidate>();
  StreamSubscription<Map<String, dynamic>>? _eventSub;
  Timer? _durationTimer;
  Timer? _ringTimeout;
  Timer? _connectingTimeout;
  Timer? _pollTimer;
  Timer? _disconnectTimer;
  Timer? _speakerReassert;
  int _connectingTimeouts = 0;
  RingtonePlayer? _ringtone;
  bool _ringtoneDisposed = false;
  Future<void> _ringtoneChain = Future<void>.value();

  CallStateMachine get machine => hub.machine;
  String get role => incoming ? 'callee' : 'caller';
  String get roomKey => callId ?? roomId;
  bool get isLive => !ended && _started;

  Future<void> _enqueueRingtone(Future<void> Function() op) {
    final run = _ringtoneChain.then((_) async {
      try {
        await op();
      } on Object catch (e) {
        AppLog.warn('ringtone op failed (ignored)', e);
      }
    });
    _ringtoneChain = run;
    return run;
  }

  Future<void> _safeStopRingtone() async {
    hub.diagnostics.record('ringtone.stop');
    final player = _ringtone;
    if (player == null) return;
    await _enqueueRingtone(player.stop);
  }

  Future<void> _safePlayRingtone() {
    final player = _ringtone;
    if (player == null) return Future<void>.value();
    return _enqueueRingtone(player.playLoop);
  }

  Future<void> _safeDisposeRingtone() {
    if (_ringtoneDisposed) return Future<void>.value();
    _ringtoneDisposed = true;
    final player = _ringtone;
    if (player == null) return Future<void>.value();
    return _enqueueRingtone(player.dispose);
  }

  /// Starts the session exactly once. Re-attaching a view for the same
  /// call never restarts media.
  void startIfNeeded() {
    if (_started) return;
    _started = true;
    _ringtone = ringtonePlayer ?? AudioPlayersRingtonePlayer();
    muted = false;
    cameraOff = !videoRequested;
    effectiveVideo = videoRequested;
    speakerOn = videoRequested;
    connectingSince = DateTime.now();
    phase = incoming ? CallPhase.connecting : CallPhase.ringing;
    callId = initialCallId;
    if (callId != null && callId!.isNotEmpty) hub.activeCallId = callId;
    if (incoming && callId != null && callId!.isNotEmpty) {
      hub.claimAccept(callId!);
    }
    unawaited(_start());
  }

  Future<void> _start() async {
    // 1) Stop/release any ringtone BEFORE WebRTC audio configuration.
    await _safeStopRingtone();
    hub.diagnostics.record('ringtone stopped');

    // Outgoing ringback (serialized after the stop above, so no
    // prepare/stop race); incoming ringtone is owned by CallKit/native.
    if (!incoming) {
      unawaited(_safePlayRingtone());
      hub.diagnostics.record('ringback.play');
    }
    // 2) Android audio configuration BEFORE getUserMedia/PC creation.
    await _configureAndroidAudio(videoRequested);
    hub.diagnostics.record('audio.config');

    // 3) Renderers before attaching streams.
    await _ensureLocalRendererInitialized();
    await _ensureRemoteRendererInitialized();

    // 4) Permissions. Never request or capture while the Android Activity
    // is backgrounded: the permission dialog / foreground service needs a
    // resumed Activity, otherwise the flow sticks on "Acquire
    // microphone/camera permissions" even after the user grants.
    if (!await _waitForForeground()) {
      await _safeStopRingtone();
      mediaError = 'Waiting for the app to come to the foreground…';
      hub.diagnostics.record('capture deferred: app not foreground');
      _notify();
      return;
    }
    final mic = await _resolveMicPermission();
    micPermissionPermanentlyDenied = mic.permanentlyDenied;
    await _requestBluetoothPermission();
    if (!mic.granted) {
      await _safeStopRingtone();
      if (incoming) {
        await _signal({
          'type': 'call.reject',
          'end_reason': 'permission_denied',
        });
        hub.markTerminal(roomKey);
      }
      mediaError = 'Microphone access is required to join a call.';
      hub.diagnostics.record('mic denied -> permission_denied');
      _notify();
      return;
    }
    var wantVideo = videoRequested;
    if (videoRequested) {
      final cam = await _resolveCameraPermission();
      cameraPermissionPermanentlyDenied = cam.permanentlyDenied;
      if (!cam.granted) {
        wantVideo = false; // degrade to audio-only, never kill the call
        hub.diagnostics.record('camera denied -> audio-only');
        _onMediaNotice?.call(
            'Camera permission denied — continuing audio-only');
      }
    }
    effectiveVideo = wantVideo;
    cameraOff = !effectiveVideo;
    speakerOn = effectiveVideo;
    speakerManual = false;
    await _configureAndroidAudio(effectiveVideo);
    hub.diagnostics.record('audio.config (final)');

    // 5) Media with preferred constraints, clean fallbacks. Re-check the
    // foreground gate: returning from the permission dialog must leave the
    // Activity resumed before any mic/camera capture starts.
    if (!await _waitForForeground()) {
      mediaError = 'Waiting for the app to come to the foreground…';
      hub.diagnostics.record('capture deferred: app not foreground');
      _notify();
      return;
    }

    MediaStream stream;
    try {
      stream = await navigator.mediaDevices.getUserMedia(
        buildPreferredMediaConstraints(isVideo: effectiveVideo),
      );
    } on Object catch (_) {
      try {
        stream = await navigator.mediaDevices.getUserMedia(
          buildMediaConstraints(isVideo: effectiveVideo),
        );
      } on Object catch (_) {
        try {
          stream = await navigator.mediaDevices.getUserMedia(
            buildMediaConstraints(isVideo: false),
          );
          effectiveVideo = false;
          cameraOff = true;
        } on Object catch (e) {
          AppLog.warn('getUserMedia failed on all fallbacks', e);
          mediaError = 'Could not start media: ${userVisibleError(e)}';
          hub.diagnostics.record('media.error');
          _notify();
          return;
        }
      }
    }
    for (final track in stream.getAudioTracks()) {
      track.enabled = !muted;
    }
    for (final track in stream.getVideoTracks()) {
      track.enabled = !cameraOff;
    }
    // Guard against a hangup/replacement that raced getUserMedia: release
    // the camera immediately instead of binding it to a dead session.
    final expectedCallId = callId;
    if (_isCallStale(expectedCallId)) {
      await _releaseUnusedStream(stream);
      return;
    }
    // Always await renderer init BEFORE binding srcObject, then re-check
    // the guard so local preview renders immediately (before offer/answer
    // and signaling) without racing teardown.
    final rendererReady = await _ensureLocalRendererInitialized();
    if (_isCallStale(expectedCallId)) {
      await _releaseUnusedStream(stream);
      return;
    }
    localStream = stream;
    if (rendererReady) localRenderer.srcObject = stream;
    mediaReady = true;
    hub.diagnostics.record('local media ready');
    _notify();

    await _setupPeerConnection(stream, effectiveVideo);
  }

  /// True when this engine ended/cleaned up or another call became active.
  bool _isCallStale(String? expectedCallId) {
    if (ended || _cleanupDone) return true;
    if (expectedCallId != null &&
        expectedCallId.isNotEmpty &&
        callId != expectedCallId) {
      return true;
    }
    final active = hub.activeCallId;
    if (active != null &&
        active.isNotEmpty &&
        expectedCallId != null &&
        expectedCallId.isNotEmpty &&
        active != expectedCallId) {
      return true;
    }
    return false;
  }

  Future<void> _releaseUnusedStream(MediaStream stream) async {
    try {
      for (final track in stream.getTracks()) {
        track.enabled = false;
        await track.stop();
      }
    } catch (_) {}
    try {
      await stream.dispose();
    } catch (_) {}
  }

  Future<void> _configureAndroidAudio(bool video) async {
    try {
      await Helper.setAndroidAudioConfiguration(
        AndroidAudioConfiguration(
          androidAudioMode: AndroidAudioMode.inCommunication,
          androidAudioFocusMode: AndroidAudioFocusMode.gain,
          androidAudioStreamType: AndroidAudioStreamType.voiceCall,
          manageAudioFocus: true,
        ),
      );
    } on Object catch (_) {}
    try {
      await Helper.setSpeakerphoneOn(video);
    } on Object catch (_) {}
    speakerOn = video;
  }

  /// Speaker routing assertion: after config, on connected, and once more
  /// 500ms later (unless the user manually toggled) so Android's
  /// AudioManager does not snap back to the earpiece.
  Future<void> _assertSpeakerRouting() async {
    if (speakerManual) return;
    try {
      await Helper.setSpeakerphoneOn(effectiveVideo);
      speakerOn = effectiveVideo;
    } on Object catch (_) {}
  }

  void _scheduleSpeakerReassert() {
    _speakerReassert?.cancel();
    _speakerReassert = Timer(const Duration(milliseconds: 500), () {
      unawaited(_assertSpeakerRouting());
    });
  }

  bool _isForegroundNow() {
    final checker = foregroundChecker;
    if (checker != null) {
      try {
        return checker();
      } on Object {
        return true;
      }
    }
    try {
      return isAppInForeground(WidgetsBinding.instance.lifecycleState);
    } on Object {
      return true;
    }
  }

  /// Waits (bounded, interruptible by teardown) until the app Activity is
  /// resumed before any permission dialog or mic/camera capture starts.
  Future<bool> _waitForForeground() async {
    if (_isForegroundNow()) return true;
    for (var i = 0; i < 150 && !ended; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
      if (_isForegroundNow()) return true;
    }
    return _isForegroundNow();
  }

  /// Opens system App Settings (after a permanent denial). Never loops:
  /// one best-effort call, failures swallowed.
  Future<void> openAppSettingsAction() async {
    try {
      final opener = appSettingsOpener;
      if (opener != null) {
        await opener();
      } else {
        await openAppSettings();
      }
    } on Object catch (_) {}
  }

  Future<({bool granted, bool permanentlyDenied})> _resolvePermission(
    Future<PermissionStatus> Function()? statusSeam,
    Future<bool> Function()? boolSeam,
    Permission permission,
  ) async {
    try {
      if (statusSeam != null) {
        final s = evaluatePermissionStatus(await statusSeam());
        return (
          granted: s.granted,
          permanentlyDenied: s.permanentlyDenied
        );
      }
      if (boolSeam != null) {
        return (granted: await boolSeam(), permanentlyDenied: false);
      }
      // Check before requesting: already-granted skips the dialog, and a
      // permanently-denied status must never re-request (Android would
      // silently auto-deny and the flow would stick).
      var status = await permission.status;
      if (status.isGranted) return (granted: true, permanentlyDenied: false);
      if (status.isPermanentlyDenied || status.isRestricted) {
        return (granted: false, permanentlyDenied: true);
      }
      status = await permission.request();
      final evaluated = evaluatePermissionStatus(status);
      return (
        granted: evaluated.granted,
        permanentlyDenied: evaluated.permanentlyDenied
      );
    } on Object {
      return (granted: false, permanentlyDenied: false);
    }
  }

  Future<({bool granted, bool permanentlyDenied})> _resolveMicPermission() =>
      _resolvePermission(
          micPermissionStatusRequester, micPermissionRequester,
          Permission.microphone);

  Future<({bool granted, bool permanentlyDenied})>
      _resolveCameraPermission() =>
          _resolvePermission(
              cameraPermissionStatusRequester, cameraPermissionRequester,
              Permission.camera);


  Future<void> _requestBluetoothPermission() async {
    // Android 12+ needs BLUETOOTH_CONNECT to enumerate BT audio devices.
    // Best-effort only: denial never blocks a call.
    try {
      await Permission.bluetoothConnect.request();
    } on Object catch (_) {}
  }

  DioClient? _dioOrNull() {
    try {
      return _dioGetter?.call();
    } on Object {
      return null;
    }
  }

  /// Dual-channel signaling: WebSocket (when open) AND HTTP POST, with one
  /// short retry on transient HTTP failure. Returns the HTTP response data
  /// (invite responses carry the server call_id).
  Future<Map<String, dynamic>?> _signal(Map<String, dynamic> payload) async {
    final body = <String, dynamic>{
      ...payload,
      'to': username,
      'room_id': roomId,
      if (callId != null && callId!.isNotEmpty) 'call_id': callId,
    };
    hub.diagnostics.record('tx ${body['type']}');
    final ws = _wsSend;
    if (ws != null) {
      try {
        wsConnected = ws(body);
        hub.wsConnected = wsConnected;
      } on Object {
        wsConnected = false;
      }
    }
    Map<String, dynamic>? data;
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        if (signalSender != null) {
          data = await signalSender!(body);
        } else {
          final client = _dioOrNull();
          if (client == null) return body['type'] == 'call.invite' ? null : data;
          final response = await client.post<Map<String, dynamic>>(
            '/calls/signal',
            data: body,
          );
          data = response.data;
        }
        if (data != null) break;
        // Null result = transport failure in seams: one retry, then give up.
        if (attempt == 0) {
          await Future<void>.delayed(const Duration(milliseconds: 250));
        }
      } on Object catch (e) {
        AppLog.warn('signal ${body['type']} failed (attempt $attempt)', e);
        if (attempt == 0) {
          await Future<void>.delayed(const Duration(milliseconds: 250));
        }
      }
    }
    final id = data?['call_id'] as String?;
    if (id != null && id.isNotEmpty && (callId == null || callId!.isEmpty)) {
      callId = id;
      hub.activeCallId = id;
    }
    return data;
  }

  Future<
      ({List<Map<String, dynamic>> servers, bool hasTurn, String iceProvider})>
      _loadIceConfig() async {
    try {
      if (iceConfigLoader != null) {
        final cfg = await iceConfigLoader!();
        hub.hasTurn = cfg.hasTurn;
        hub.iceProvider = cfg.iceProvider;
        iceProvider = cfg.iceProvider;
        return cfg;
      }
      if (iceServersLoader != null) {
        final servers = await iceServersLoader!();
        return (
          servers: servers,
          hasTurn: hub.hasTurn,
          iceProvider: hub.iceProvider
        );
      }
      final client = _dioOrNull();
      if (client == null) {
        return (
          servers: kDefaultIceServers,
          hasTurn: false,
          iceProvider: 'stun'
        );
      }
      final response = await client.get<dynamic>('/calls/ice-servers');
      final cfg = parseIceConfigJson(response.data);
      hub.hasTurn = cfg.hasTurn;
      hub.iceProvider = cfg.iceProvider;
      iceProvider = cfg.iceProvider;
      return cfg;
    } on Object {
      // Offline/unreachable: STUN-only defaults are always safe.
      return (
        servers: kDefaultIceServers,
        hasTurn: hub.hasTurn,
        iceProvider: hub.iceProvider
      );
    }
  }

  Future<void> _setupPeerConnection(
      MediaStream stream, bool effectiveVideo) async {
    final pc = await _createPeerConnection();
    if (pc == null) return;
    pc.onIceCandidate = (candidate) {
      final map = candidate.toMap();
      final text = map['candidate']?.toString() ?? '';
      if (text.isEmpty) {
        // End-of-candidates: finalize NAT classification (zero srflx
        // collected by now means the network is blocked for STUN).
        _localGatheringDone = true;
        natType = classifyNatType(_localCandidates, gatheringComplete: true);
        hub.natType = natType;
        hub.diagnostics.record('ice gathering done nat=$natType');
      } else {
        _localCandidates.add(text);
        natType =
            classifyNatType(_localCandidates, gatheringComplete: false);
        hub.natType = natType;
        hub.diagnostics.record('nat=$natType');
      }
      hub.diagnostics.record('ice tx');
      unawaited(_signal({'type': 'call.ice', 'candidate': map}));
    };
    pc.onConnectionState = (state) {
      pcConnectionState = state.name;
      if (state == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
        _markConnected();
      }
      _notify();
    };
    pc.onSignalingState = (state) {
      signalingState = state.name;
      _notify();
    };
    pc.onTrack = (event) {
      unawaited(_handleRemoteTrack(event));
    };
    pc.onIceConnectionState = (state) {
      iceConnectionState = state.name;
      hub.diagnostics.record('ice $iceConnectionState');
      if (state == RTCIceConnectionState.RTCIceConnectionStateConnected ||
          state == RTCIceConnectionState.RTCIceConnectionStateCompleted) {
        _disconnectTimer?.cancel();
        unawaited(_assertSpeakerRouting());
        _scheduleSpeakerReassert();
        _markConnected();
      } else if (state ==
          RTCIceConnectionState.RTCIceConnectionStateDisconnected) {
        _disconnectTimer?.cancel();
        _disconnectTimer = Timer(const Duration(seconds: 4), () {
          if (ended) return;
          hub.diagnostics.record('ice disconnected >4s');
          unawaited(_restartIceOnce(pc, reason: 'disconnected'));
        });
      } else if (state ==
          RTCIceConnectionState.RTCIceConnectionStateFailed) {
        unawaited(_restartIceOnce(pc, reason: 'failed'));
      }
      _notify();
    };
    _eventSub = events?.listen(_onSignalEvent, onError: (Object e, StackTrace _) {
      AppLog.warn('call signal stream error', e);
    });
    for (final track in [
      ...stream.getAudioTracks(),
      ...stream.getVideoTracks(),
    ]) {
      await pc.addTrack(track, stream);
    }
    _startPoll();
    if (incoming) {
      // Cold-start accept: recover durable offer/ICE over HTTP.
      _startConnectingTimeout();
      await _recoverRemoteOffer();
      return;
    }
    await _signal({
      'type': 'call.invite',
      'video': effectiveVideo,
    });
    if (callId != null && callId!.isNotEmpty) {
      hub.activeCallId = callId;
      machine.begin(callId: callId!, outgoing: true, isVideo: effectiveVideo);
    }
    _startRingTimeout();
    final offer = await pc.createOffer();
    await pc.setLocalDescription(offer);
    await _signal({
      'type': 'call.offer',
      'sdp': offer.sdp,
      'video': effectiveVideo,
    });
    hub.diagnostics.record('offer tx');
    if (phase == CallPhase.ringing) {
      phase = CallPhase.connecting;
      _startConnectingTimeout();
      _notify();
    }
  }

  Future<void> _handleRemoteTrack(RTCTrackEvent event) async {
    try {
      event.track.enabled = true;
    } on Object catch (_) {}
    remoteVideoReady = true;
    if (event.streams.isNotEmpty) {
      remoteStream = event.streams.first;
    } else {
      // Unified-plan on some Android stacks fires onTrack with an empty
      // streams list: dedupe into a dedicated remote MediaStream so
      // remote audio/video is never silently dropped.
      var remote = remoteStream;
      if (remote == null) {
        try {
          remote = await createLocalMediaStream('remote');
          remoteStream = remote;
        } on Object catch (e) {
          AppLog.warn('create remote media stream failed', e);
          hub.diagnostics.record('remote stream create failed');
          remote = null;
        }
      }
      if (remote != null) {
        try {
          await remote.addTrack(event.track);
        } on Object catch (_) {
          // Duplicate track add (retransmitted onTrack): keep the first.
        }
      }
    }
    if (_remoteRendererReady && remoteStream != null) {
      remoteRenderer.srcObject = remoteStream;
    }
    hub.diagnostics.record(
        'track rx ${event.track.kind} streams=${event.streams.length}');
    _notify();
  }

  Future<void> _restartIceOnce(RTCPeerConnection pc,
      {required String reason}) async {
    if (ended || _restartInFlight) return;
    if (_restartAttempted) {
      // The one automatic restart already failed: end cleanly instead of
      // stranding either phone.
      hub.diagnostics.record('ice restart exhausted -> ice_failed');
      await _teardownWithSignal(
        endReason: 'ice_failed',
        signalType: 'call.error',
        signalReason: 'ice_failed',
      );
      return;
    }
    _restartAttempted = true;
    _restartInFlight = true;
    hub.diagnostics.record('ice restart ($reason)');
    try {
      await pc.restartIce();
      if (!incoming) {
        final offer = await pc.createOffer();
        await pc.setLocalDescription(offer);
        await _signal({'type': 'call.offer', 'sdp': offer.sdp});
      } else {
        // Callee cannot re-offer: ask the durable session for a fresh one.
        await _recoverRemoteOffer(force: true);
      }
      _startConnectingTimeout();
    } on Object catch (e) {
      AppLog.warn('ICE restart failed', e);
      await _teardownWithSignal(
        endReason: 'ice_failed',
        signalType: 'call.error',
        signalReason: 'ice_failed',
      );
    } finally {
      _restartInFlight = false;
    }
  }

  void _markConnected() {
    if (connectedAt != null) return;
    _ringTimeout?.cancel();
    _connectingTimeout?.cancel();
    if (callId != null && callId!.isNotEmpty) {
      machine.markConnected(callId!);
      hub.activeCallId = callId;
      unawaited(_signal({'type': 'call.connected'}));
    }
    unawaited(_assertSpeakerRouting());
    _scheduleSpeakerReassert();
    connectedAt = DateTime.now();
    phase = CallPhase.connected;
    hub.diagnostics.record('ice connected');
    unawaited(_safeStopRingtone());
    _durationTimer?.cancel();
    _durationTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (connectedAt == null) return;
      callDuration = DateTime.now().difference(connectedAt!);
      _notify();
    });
    _restartPollHeartbeat();
    unawaited(_refreshStats());
    _notify();
  }

  Future<void> _refreshStats() async {
    final pc = peerConnection;
    if (pc == null) return;
    try {
      final report = await pc.getStats();
      for (final stat in report) {
        final type = stat.type;
        if (type == 'candidate-pair') {
          final values = stat.values;
          final nominated = values['nominated'] == true ||
              values['nominated'] == 'true' ||
              values['state'] == 'succeeded';
          if (!nominated) continue;
          final localId = values['localCandidateId']?.toString();
          final remoteId = values['remoteCandidateId']?.toString();
          String kindOf(String? id) {
            for (final s in report) {
              if (s.id == id && s.type == 'local-candidate') {
                return s.values['candidateType']?.toString() ?? '';
              }
              if (s.id == id && s.type == 'remote-candidate') {
                return s.values['candidateType']?.toString() ?? '';
              }
            }
            return '';
          }

          final local = kindOf(localId);
          final remote = kindOf(remoteId);
          selectedPairType = [local, remote].where((s) => s.isNotEmpty).join('/');
          if (selectedPairType.isNotEmpty) break;
        }
      }
    } on Object catch (_) {}
  }

  Future<void> _applyRemoteDescription(
      RTCSessionDescription description) async {
    final pc = peerConnection;
    if (pc == null) return;
    await pc.setRemoteDescription(description);
    for (final candidate in _pendingCandidates.markRemoteDescriptionSet()) {
      _applyCandidate(pc, candidate);
    }
  }

  void _applyCandidate(RTCPeerConnection pc, RTCIceCandidate candidate) {
    if ((candidate.candidate ?? '').isEmpty) return; // malformed/empty: ignore
    unawaited(() async {
      try {
        await pc.addCandidate(candidate);
      } on Object catch (_) {}
    }());
  }

  Future<void> _answerOffer(String sdp) async {
    final pc = peerConnection;
    if (pc == null || _appliedAnswer) return;
    _appliedAnswer = true;
    await _applyRemoteDescription(RTCSessionDescription(sdp, 'offer'));
    final answer = await pc.createAnswer();
    await pc.setLocalDescription(answer);
    await _signal({
      'type': 'call.answer',
      'sdp': answer.sdp,
      'video': effectiveVideo,
    });
    hub.diagnostics.record('answer tx');
    if (phase != CallPhase.connected) {
      phase = CallPhase.connecting;
      _notify();
    }
  }

  /// Recovers the durable offer (+ buffered caller ICE rows) over HTTP.
  Future<void> _recoverRemoteOffer({bool force = false}) async {
    final id = callId;
    if (id == null || id.isEmpty) return;
    try {
      final data = await _loadSession(id, lastIceId);
      if (data == null) return;
      _applyPollSnapshot(data, fromPoll: false);
      if (!force && _appliedAnswer) return;
      final offer = (data['offerSdp'] ?? data['offer_sdp']) as String?;
      if (offer != null && offer.isNotEmpty) {
        await _answerOffer(offer);
      }
    } on Object catch (e) {
      AppLog.warn('offer recovery failed', e);
    }
  }

  Future<Map<String, dynamic>?> _loadSession(
      String id, int sinceIce) async {
    try {
      if (sessionLoader != null) return await sessionLoader!(id, sinceIce);
      final client = _dioOrNull();
      if (client == null) return null;
      final response = await client.get<dynamic>(
        '/calls/$id',
        queryParameters: {'sinceIce': '$sinceIce'},
      );
      final raw = response.data;
      return raw is Map ? raw.cast<String, dynamic>() : null;
    } on Object {
      return null;
    }
  }

  // ── HTTP poll safety net ──

  void _startPoll() {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(const Duration(milliseconds: 1200), (_) {
      unawaited(_pollTick());
    });
  }

  void _restartPollHeartbeat() {
    // Connected + (usually) healthy WS: slow heartbeat to catch late
    // terminal states without hammering the Worker.
    _pollTimer?.cancel();
    if (ended) return;
    _pollTimer = Timer.periodic(const Duration(seconds: 4), (_) {
      unawaited(_pollTick());
    });
  }

  /// One poll cycle (also the timer body): public for watchdog/tests.
  Future<void> pollNow() => _pollTick();

  /// OS network switch (wlan <-> cellular): keep the UI in the non-fatal
  /// Reconnecting… state while running the existing single ICE restart and
  /// fast 1.2s HTTP poll fallback. A transient flicker never hangs up.
  void onOsNetworkChanged() {
    if (ended || !_started) return;
    hub.diagnostics.record('os network change');
    if (phase != CallPhase.connected) return;
    _startPoll();
    final pc = peerConnection;
    if (pc == null) return;
    if (!_restartAttempted && !_restartInFlight) {
      unawaited(_restartIceOnce(pc, reason: 'network-change'));
    }
  }

  Future<void> _pollTick() async {
    final id = callId;
    if (id == null || id.isEmpty || ended) return;
    final data = await _loadSession(id, lastIceId);
    if (data == null || ended) return;
    _applyPollSnapshot(data, fromPoll: true);
  }

  /// Applies one durable session snapshot. Returns true when a terminal
  /// state was applied. Pure decoding lives in [decodeCallPoll].
  bool _applyPollSnapshot(Map<String, dynamic> data, {required bool fromPoll}) {
    final effects = decodeCallPoll(data,
        myRole: role, lastIceId: lastIceId);
    if (effects.hasTurn) hub.hasTurn = true;
    if (effects.iceProvider.isNotEmpty) {
      hub.iceProvider = effects.iceProvider;
      iceProvider = effects.iceProvider;
    }
    lastIceId = effects.lastIceId;
    if (effects.state == 'ended') {
      final reason = effects.endReason ?? 'hangup';
      hub.diagnostics.record('poll ended ($reason)');
      unawaited(_remoteEnded(reason));
      return true;
    }
    if (effects.state == 'accepted' && phase == CallPhase.ringing) {
      phase = CallPhase.connecting;
      _notify();
    }
    final pc = peerConnection;
    for (final ice in effects.remoteIce) {
      final raw = ice.candidate;
      final candidate = RTCIceCandidate(
        raw['candidate'] as String? ?? '',
        raw['sdpMid'] as String?,
        (raw['sdpMLineIndex'] as num?)?.toInt(),
      );
      // Buffer even before the PC/codec exists: flushed by
      // _applyRemoteDescription. Zero lost candidates.
      final ready = _pendingCandidates.add(candidate);
      if (pc != null) {
        for (final c in ready) {
          _applyCandidate(pc, c);
        }
      }
    }
    // Legacy JSON-array ICE (pre-0013 sessions), applied exactly once.
    if (!_legacyIceApplied) {
      final legacyKey = role == 'caller' ? 'callee_ice' : 'caller_ice';
      final legacyAlt = role == 'caller' ? 'calleeIce' : 'callerIce';
      final legacy = (data[legacyKey] ?? data[legacyAlt]) as List?;
      if (legacy != null && legacy.isNotEmpty) {
        _legacyIceApplied = true;
        for (final raw in legacy) {
          if (raw is! Map) continue;
          final candidate = RTCIceCandidate(
            raw['candidate'] as String? ?? '',
            raw['sdpMid'] as String?,
            (raw['sdpMLineIndex'] as num?)?.toInt(),
          );
          _pendingCandidates.add(candidate);
        }
        hub.diagnostics.record('legacy ice arrays buffered');
      }
    }
    if (!incoming &&
        effects.answerSdp != null &&
        effects.answerSdp!.isNotEmpty &&
        !_appliedAnswer) {
      _appliedAnswer = true;
      unawaited(_applyRemoteDescription(
          RTCSessionDescription(effects.answerSdp!, 'answer')));
    }
    // Callee poll recovery: an offer that landed after the initial
    // _recoverRemoteOffer (slow caller PC creation, WS down) is answered
    // from the next poll instead of waiting for the ICE-restart path.
    if (incoming &&
        effects.offerSdp != null &&
        effects.offerSdp!.isNotEmpty &&
        !_appliedAnswer) {
      unawaited(_answerOffer(effects.offerSdp!));
    }
    if (fromPoll) _notify();
    return false;
  }

  // ── Timeouts ──

  void _startRingTimeout() {
    _ringTimeout?.cancel();
    _ringTimeout = Timer(const Duration(seconds: 45), () async {
      if (ended || connectedAt != null) return;
      hub.diagnostics.record('ring timeout 45s');
      await _signal({'type': 'call.cancel', 'end_reason': 'timeout'});
      _onRemoteEnd?.call('No answer');
      await _teardownWithSignal(
        endReason: 'timeout',
        alreadySignaled: true,
      );
    });
  }

  void _startConnectingTimeout() {
    _connectingTimeout?.cancel();
    connectingSince = DateTime.now();
    _connectingTimeouts = 0;
    _connectingTimeout = Timer(const Duration(seconds: 20), _onConnectingTimeout);
  }

  Future<void> _onConnectingTimeout() async {
    if (ended || connectedAt != null) return;
    _connectingTimeouts++;
    hub.diagnostics.record('connecting timeout #$_connectingTimeouts');
    if (_connectingTimeouts == 1 && !_restartAttempted) {
      final pc = peerConnection;
      if (pc != null) {
        await _restartIceOnce(pc, reason: 'connecting-timeout');
        if (!ended) {
          _connectingTimeout =
              Timer(const Duration(seconds: 20), _onConnectingTimeout);
        }
        return;
      }
    }
    await _teardownWithSignal(
      endReason: 'timeout',
      signalType: 'call.error',
      signalReason: 'timeout',
    );
  }

  // ── Inbound signaling ──

  Future<void> _onSignalEvent(Map<String, dynamic> event) async {
    final type = event['type'] as String?;
    if (type == null || !type.startsWith('call.')) return;
    final eventCallId =
        (event['call_id'] ?? event['callId'])?.toString();
    // Anti-echo: stale frames for a previous call never touch this one.
    if (hub.shouldIgnoreTerminal(eventCallId)) {
      hub.diagnostics.record('ignored stale $type');
      return;
    }
    if (eventCallId != null &&
        eventCallId.isNotEmpty &&
        (callId == null || callId!.isEmpty)) {
      callId = eventCallId;
      hub.activeCallId = eventCallId;
    }
    hub.diagnostics.record('rx $type');
    switch (type) {
      case 'call.ringing':
        if (phase == CallPhase.ringing) {
          phase = CallPhase.connecting;
          _notify();
        }
      case 'call.accept':
        if (phase == CallPhase.ringing) {
          phase = CallPhase.connecting;
          _startConnectingTimeout();
          _notify();
        }
      case 'call.connected':
        _markConnected();
      case 'call.offer':
        final sdp = event['sdp'] as String?;
        if (sdp == null || sdp.isEmpty) return;
        await _answerOffer(sdp);
      case 'call.answer':
        final sdp = event['sdp'] as String?;
        if (sdp == null || sdp.isEmpty || _appliedAnswer) return;
        _appliedAnswer = true;
        await _applyRemoteDescription(RTCSessionDescription(sdp, 'answer'));
      case 'call.ice':
        final raw = event['candidate'];
        if (raw is! Map) return;
        final candidate = RTCIceCandidate(
          raw['candidate'] as String? ?? '',
          raw['sdpMid'] as String?,
          (raw['sdpMLineIndex'] as num?)?.toInt(),
        );
        // Buffer BEFORE the pc check: cold-accept ICE must never be lost
        // just because createPeerConnection has not resolved yet.
        final ready = _pendingCandidates.add(candidate);
        final pc = peerConnection;
        if (pc == null) return;
        for (final c in ready) {
          _applyCandidate(pc, c);
        }
      case 'call.reject':
      case 'call.hangup':
      case 'call.cancel':
      case 'call.busy':
      case 'call.error':
      case 'call.end':
      case 'call.ended':
        final reason =
            (event['end_reason'] ?? event['endReason'] ?? event['reason'])
                ?.toString();
        await _remoteEnded(reason ?? _defaultEndReason(type));
    }
  }

  String _defaultEndReason(String type) => switch (type) {
        'call.reject' => 'rejected',
        'call.cancel' => 'cancelled',
        'call.busy' => 'busy',
        'call.error' => 'client_error',
        _ => 'hangup',
      };

  Future<void> _remoteEnded(String reason) async {
    if (hub.shouldIgnoreTerminal(callId)) return;
    if (callId != null && callId!.isNotEmpty) hub.markTerminal(callId!);
    final label = reason == 'rejected'
        ? '@$username declined the call'
        : reason == 'timeout'
            ? 'No answer'
            : '@$username ended the call';
    _onRemoteEnd?.call(label);
    await _teardownWithSignal(
      endReason: reason,
      alreadySignaled: true,
      notifyPop: true,
    );
  }

  // ── Outgoing actions used by the view ──

  Future<void> userHangup() async {
    await _teardownWithSignal(endReason: 'hangup', signalType: 'call.hangup');
  }

  Future<void> userReject() async {
    await _teardownWithSignal(
        endReason: 'rejected', signalType: 'call.reject');
  }

  void toggleMic() {
    muted = !muted;
    for (final track in localStream?.getAudioTracks() ?? []) {
      track.enabled = !muted;
    }
    _notify();
  }

  void toggleCamera() {
    cameraOff = !cameraOff;
    for (final track in localStream?.getVideoTracks() ?? []) {
      track.enabled = !cameraOff;
    }
    _notify();
  }

  Future<void> toggleSpeaker() async {
    final on = !speakerOn;
    speakerOn = on;
    speakerManual = true;
    try {
      await Helper.setSpeakerphoneOn(on);
    } on Object catch (_) {}
    hub.diagnostics.record('speaker manual=$on');
    _notify();
  }

  // ── Teardown ──

  Future<void> _teardownWithSignal({
    required String endReason,
    String? signalType,
    String? signalReason,
    bool alreadySignaled = false,
    bool notifyPop = false,
  }) async {
    if (ended) return;
    ended = true;
    this.endReason = endReason;
    phase = CallPhase.ended;
    _ringTimeout?.cancel();
    _connectingTimeout?.cancel();
    _pollTimer?.cancel();
    _disconnectTimer?.cancel();
    _speakerReassert?.cancel();
    _durationTimer?.cancel();
    if (callId != null && callId!.isNotEmpty) {
      machine.beginEnding(callId!);
      machine.end(callId!, reason: endReason);
      hub.markTerminal(callId!);
    }
    hub.diagnostics.record('teardown $endReason');
    if (!alreadySignaled && signalType != null) {
      await _signal({
        'type': signalType,
        if (signalReason != null) 'end_reason': signalReason,
      });
    }
    await _cleanupMedia();
    _notify();
    if (notifyPop) _onPopRequested?.call();
  }

  Future<void> _cleanupMedia() async {
    if (_cleanupDone) return;
    _cleanupDone = true;
    _durationTimer?.cancel();
    await _eventSub?.cancel();
    _eventSub = null;
    await _safeStopRingtone();
    final local = localStream;
    localStream = null;
    final remote = remoteStream;
    remoteStream = null;
    final pc = peerConnection;
    peerConnection = null;
    await cleanupCallMedia(
      localStream: local,
      remoteStream: remote,
      localRenderer: _localRendererReady ? localRenderer : null,
      remoteRenderer: _remoteRendererReady ? remoteRenderer : null,
      peerConnection: pc,
    );
    _localRendererReady = false;
    _remoteRendererReady = false;
    rendererInitialized = false;
    await _safeDisposeRingtone();
    _ringtoneDisposed = true;
  }

  Future<RTCPeerConnection?> _createPeerConnection() async {
    try {
      final cfg = await _loadIceConfig();
      final pc = await createPeerConnection(peerConnectionConfig(cfg.servers));
      peerConnection = pc;
      hub.diagnostics.record(
          'pc created hasTurn=${cfg.hasTurn} iceProvider=${cfg.iceProvider}');
      _notify();
      return pc;
    } on Object catch (e) {
      AppLog.warn('createPeerConnection failed', e);
      return null;
    }
  }

  // ── Diagnostics snapshot ──

  CallDiagnosticSnapshot snapshot() {
    String tracks(MediaStream? stream, bool video) {
      if (stream == null) return 'none';
      final list = video ? stream.getVideoTracks() : stream.getAudioTracks();
      if (list.isEmpty) return 'none';
      return list.map((t) => t.enabled ? 'on' : 'off').join(',');
    }

    return CallDiagnosticSnapshot(
      callId: callId ?? roomId,
      role: role,
      phase: phase.name,
      endReason: endReason,
      hasTurn: hub.hasTurn,
      wsConnected: wsConnected,
      iceConnectionState: iceConnectionState,
      pcState: pcConnectionState,
      signalingState: signalingState,
      selectedPairType: selectedPairType,
      localAudio: tracks(localStream, false),
      remoteAudio: tracks(remoteStream, false),
      localVideo: tracks(localStream, true),
      remoteVideo: tracks(remoteStream, true),
      speakerOn: speakerOn,
      iceProvider: iceProvider,
      natType: natType,
    );
  }

  Future<CallDiagnosticSnapshot> refreshSnapshot() async {
    await _refreshStats();
    _notify();
    return snapshot();
  }
}
