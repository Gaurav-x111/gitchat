// apps/client/lib/core/telemetry/local_perf_telemetry.dart
import 'dart:collection';

import 'package:flutter/scheduler.dart';

/// One local-only telemetry entry. Never includes PII, tokens, SDP bodies,
/// message text, or file paths.
class PerfEntry {
  const PerfEntry({
    required this.kind,
    required this.label,
    required this.elapsedMs,
    required this.atMs,
  });

  final String kind;
  final String label;
  final int elapsedMs;
  final int atMs;

  Map<String, Object?> toJson() => <String, Object?>{
        'kind': kind,
        'label': label,
        'elapsedMs': elapsedMs,
        'atMs': atMs,
      };
}

/// Local performance & latency telemetry kept strictly in memory (ring
/// buffer of ~100 entries + aggregate frame timings). Zero network upload.
class LocalPerfTelemetry {
  LocalPerfTelemetry({
    this.capacity = 100,
    DateTime Function()? clock,
    this.slowFrameThresholdMs = 16.6,
    bool attachFrameCallbacks = false,
  }) : _clock = clock ?? DateTime.now {
    if (attachFrameCallbacks) startFrameMonitoring();
  }

  final int capacity;
  final DateTime Function() _clock;
  final double slowFrameThresholdMs;
  final Queue<PerfEntry> _entries = Queue<PerfEntry>();

  int totalFrames = 0;
  int slowFrames = 0;
  double worstFrameMs = 0;

  final Map<String, int> _threadOpenStartsMs = <String, int>{};

  bool _frameMonitoring = false;

  List<PerfEntry> get entries => List<PerfEntry>.unmodifiable(_entries);

  void startFrameMonitoring() {
    if (_frameMonitoring) return;
    _frameMonitoring = true;
    try {
      SchedulerBinding.instance.addTimingsCallback(_onTimings);
    } catch (_) {
      _frameMonitoring = false;
    }
  }

  void stopFrameMonitoring() {
    if (!_frameMonitoring) return;
    _frameMonitoring = false;
    try {
      SchedulerBinding.instance.removeTimingsCallback(_onTimings);
    } catch (_) {}
  }

  void _onTimings(List<FrameTiming> timings) {
    for (final timing in timings) {
      final total = timing.totalSpan.inMicroseconds / 1000.0;
      totalFrames += 1;
      if (total > slowFrameThresholdMs) slowFrames += 1;
      if (total > worstFrameMs) worstFrameMs = total;
    }
  }

  /// Feed synthetic timing in tests without a real frame pipeline.
  void recordFrameTimingsMs(Iterable<double> frameTotalsMs) {
    for (final total in frameTotalsMs) {
      if (total.isNaN || total.isInfinite) continue;
      totalFrames += 1;
      if (total > slowFrameThresholdMs) slowFrames += 1;
      if (total > worstFrameMs) worstFrameMs = total;
    }
  }

  void _add({
    required String kind,
    required String label,
    required int elapsedMs,
  }) {
    _entries.addLast(PerfEntry(
      kind: kind,
      label: _sanitizeLabel(label),
      elapsedMs: elapsedMs < 0 ? 0 : elapsedMs,
      atMs: _clock().millisecondsSinceEpoch,
    ));
    while (_entries.length > capacity) {
      _entries.removeFirst();
    }
  }

  static String _sanitizeLabel(String input) {
    // Labels are fixed short identifiers; aggressively strip anything
    // resembling secrets, SDP blobs, URLs with query strings, or paths.
    var out = input.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (out.length > 64) out = out.substring(0, 64);
    out = out.replaceAll(RegExp(r'(token|auth|bearer|password)=?\S*', caseSensitive: false), 'redacted');
    return out;
  }

  /// Record the timestamp when a chat route begins pushing.
  void markRoutePush(String routeKey) {
    _threadOpenStartsMs[routeKey] = _clock().millisecondsSinceEpoch;
    _add(kind: 'route_push', label: routeKey, elapsedMs: 0);
  }

  /// Record first rendered frame with messages for the thread. Returns
  /// latency in ms (or null if no matching route_push was recorded).
  int? markThreadFirstFrame(String routeKey) {
    final start = _threadOpenStartsMs.remove(routeKey);
    if (start == null) return null;
    final elapsed = _clock().millisecondsSinceEpoch - start;
    _add(kind: 'thread_open', label: routeKey, elapsedMs: elapsed);
    return elapsed;
  }

  void recordLatency(String label, int elapsedMs) =>
      _add(kind: 'latency', label: label, elapsedMs: elapsedMs);

  void reset() {
    _entries.clear();
    _threadOpenStartsMs.clear();
    totalFrames = 0;
    slowFrames = 0;
    worstFrameMs = 0;
  }

  bool get suggestsSmoothMode {
    if (totalFrames < 30) return false;
    return slowFrames / totalFrames >= 0.25;
  }

  /// Compact redacted summary block for the existing Copy Debug Log action.
  String summary({
    String? natType,
    String? iceProvider,
    bool? hasTurn,
    String? candidatePair,
    String? trackStates,
  }) {
    final buf = StringBuffer();
    buf.writeln('Perf (local only, no upload)');
    buf.writeln(
      'frames=$totalFrames slow(>${slowFrameThresholdMs}ms)=$slowFrames '
      'worst=${worstFrameMs.toStringAsFixed(1)}ms',
    );
    if (natType != null) buf.writeln('natType=${_safe(natType)}');
    if (iceProvider != null) buf.writeln('iceProvider=${_safe(iceProvider)}');
    if (hasTurn != null) buf.writeln('hasTurn=$hasTurn');
    if (candidatePair != null) {
      buf.writeln('candidatePair=${_safe(candidatePair)}');
    }
    if (trackStates != null) buf.writeln('trackStates=${_safe(trackStates)}');
    for (final entry in _entries) {
      buf.writeln(
        '${entry.kind} ${entry.label} ${entry.elapsedMs}ms',
      );
    }
    return buf.toString().trimRight();
  }

  static String _safe(String value) {
    final cleaned = value.replaceAll(RegExp(r'[\r\n]+'), ' ').trim();
    return cleaned.length > 80 ? cleaned.substring(0, 80) : cleaned;
  }
}

/// Redacts secrets from arbitrary debug-log text: bearer tokens, auth
/// headers, private key blocks, SDP bodies, and long base64 blobs.
String redactDebugText(String input) {
  var out = input;
  out = out.replaceAll(
    RegExp(
      r'-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?-----END [A-Z ]*PRIVATE KEY-----',
      dotAll: true,
    ),
    '[redacted-private-key]',
  );
  out = out.replaceAllMapped(
    RegExp(
      r'(authorization\s*[:=]\s*)(bearer\s+)?[A-Za-z0-9._~+/\-=]+',
      caseSensitive: false,
    ),
    (m) => '${m.group(1)}[redacted]',
  );
  out = out.replaceAllMapped(
    RegExp(r'(bearer\s+)[A-Za-z0-9._~+/\-=]+', caseSensitive: false),
    (m) => '${m.group(1)}[redacted]',
  );
  out = out.replaceAllMapped(
    RegExp(
      r'(access_token|refresh_token|id_token|password|secret|token)\s*[:=]\s*[^\s&,;]+',
      caseSensitive: false,
    ),
    (m) => '${m.group(1)}=[redacted]',
  );
  out = out.replaceAll(
    RegExp(
      r'v=0[\s\S]*?(?:\r?\n){2,}|v=0[\s\S]*$',
      caseSensitive: false,
    ),
    '[redacted-sdp]',
  );
  out = out.replaceAll(
    RegExp(r'([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}'),
    '[redacted-hwaddr]',
  );
  out = out.replaceAllMapped(
    RegExp("(/(?:home|Users|storage|data)/)[^\\s\"']+"),
    (m) => '${m.group(1)}[redacted]',
  );
  return out;
}
