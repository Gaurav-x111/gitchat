// Single callId-keyed call state machine with idempotent transitions.
// Pure Dart (no widgets/platform) so cold-start accept, duplicate signaling
// frames, races and the 45s ringing timeout can be unit-tested directly.
library;

enum CallSessionState {
  idle,
  outgoingRinging,
  incomingRinging,
  accepting,
  connecting,
  connected,
  ending,
  ended,
}

/// Immutable snapshot of one call session.
class CallSession {
  const CallSession({
    required this.callId,
    required this.state,
    this.isVideo = true,
    this.offerSdp,
    this.answerSdp,
    this.endReason,
  });

  final String callId;
  final CallSessionState state;
  final bool isVideo;
  final String? offerSdp;
  final String? answerSdp;
  final String? endReason;

  bool get isEnded => state == CallSessionState.ended;
  bool get isLive => !isEnded && state != CallSessionState.idle;

  CallSession copyWith({
    CallSessionState? state,
    String? offerSdp,
    String? answerSdp,
    String? endReason,
    bool clearOffer = false,
  }) =>
      CallSession(
        callId: callId,
        state: state ?? this.state,
        isVideo: isVideo,
        offerSdp: clearOffer ? null : (offerSdp ?? this.offerSdp),
        answerSdp: answerSdp ?? this.answerSdp,
        endReason: endReason ?? this.endReason,
      );
}

/// Keyed store of call sessions. Duplicate events for an ended session are
/// ignored (idempotent), and the 45s outgoing ringing timeout is expressed
/// as a pure deadline check the UI drives with a Timer.
class CallStateMachine {
  CallStateMachine({this.ringingTimeout = const Duration(seconds: 45)});

  final Duration ringingTimeout;
  final Map<String, CallSession> _sessions = <String, CallSession>{};
  final Map<String, DateTime> _ringStartedAt = <String, DateTime>{};
  final List<Object> _pendingIce = <Object>[];
  String? _activeCallId;

  CallSession? sessionFor(String callId) => _sessions[callId];
  CallSession? get active => _activeCallId == null ? null : _sessions[_activeCallId];
  bool get hasActiveLiveCall => active?.isLive ?? false;

  /// ICE candidates that arrived before a remote description was set; the
  /// UI flushes (and clears) them right after setRemoteDescription.
  List<Object> drainPendingIce() {
    final drained = List<Object>.of(_pendingIce);
    _pendingIce.clear();
    return drained;
  }

  bool bufferIce(Object candidate) {
    if (active == null || active!.isEnded) return false;
    _pendingIce.add(candidate);
    return true;
  }

  /// Starts (or returns the existing) session for [callId]. Re-entering with
  /// the same callId is idempotent — never resets a live session.
  CallSession begin({
    required String callId,
    required bool outgoing,
    bool isVideo = true,
    String? offerSdp,
  }) {
    final existing = _sessions[callId];
    if (existing != null && existing.isLive) {
      _activeCallId = callId;
      return existing.copyWith(offerSdp: offerSdp ?? existing.offerSdp);
    }
    final session = CallSession(
      callId: callId,
      state: outgoing ? CallSessionState.outgoingRinging : CallSessionState.incomingRinging,
      isVideo: isVideo,
      offerSdp: offerSdp,
    );
    _sessions[callId] = session;
    _activeCallId = callId;
    _ringStartedAt[callId] = DateTime.now();
    return session;
  }

  /// Accept tapped (foreground banner or cold CallKit launch): moves to
  /// `accepting` immediately even if the socket/SDP has not arrived yet.
  bool beginAccept(String callId, {String? offerSdp}) {
    var session = _sessions[callId];
    session ??= begin(callId: callId, outgoing: false, offerSdp: offerSdp);
    if (session.isEnded) return false;
    _sessions[callId] = session.copyWith(
      state: CallSessionState.accepting,
      offerSdp: offerSdp ?? session.offerSdp,
    );
    _activeCallId = callId;
    return true;
  }

  /// Moves a live session to `ending` (teardown in flight). Idempotent.
  bool beginEnding(String callId) {
    final session = _sessions[callId];
    if (session == null || session.isEnded) return false;
    if (session.state == CallSessionState.ending) return false;
    _sessions[callId] = session.copyWith(state: CallSessionState.ending);
    return true;
  }

  bool markConnecting(String callId) => _transition(callId, CallSessionState.connecting);
  bool markConnected(String callId) => _transition(callId, CallSessionState.connected);

  bool _transition(String callId, CallSessionState next) {
    final session = _sessions[callId];
    if (session == null || session.isEnded) return false;
    if (session.state == CallSessionState.ending) return false;
    if (session.state == next) return false; // idempotent duplicate
    _sessions[callId] = session.copyWith(state: next);
    return true;
  }

  /// Ends the session idempotently; returns true only for the first end
  /// (callers use that edge to fire teardown signaling exactly once).
  bool end(String callId, {String reason = 'hangup'}) {
    final session = _sessions[callId];
    if (session == null || session.isEnded) return false;
    _sessions[callId] = session.copyWith(
      state: CallSessionState.ended,
      endReason: reason,
    );
    _pendingIce.clear();
    return true;
  }

  /// True when an outgoing call has rung past the timeout with no answer.
  bool hasTimedOut(String callId, {DateTime? now}) {
    final session = _sessions[callId];
    final started = _ringStartedAt[callId];
    if (session == null || started == null) return false;
    if (session.state != CallSessionState.outgoingRinging) return false;
    return (now ?? DateTime.now()).difference(started) >= ringingTimeout;
  }

  bool cancelTimedOut(String callId, {DateTime? now}) {
    if (!hasTimedOut(callId, now: now)) return false;
    return end(callId, reason: 'timeout');
  }
}
