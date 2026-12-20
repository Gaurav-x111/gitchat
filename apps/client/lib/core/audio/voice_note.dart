// apps/client/lib/core/audio/voice_note.dart
import 'dart:async';

import 'package:flutter/foundation.dart';

/// Pluggable on-device transcription interface. No heavy Whisper/ML model
/// is bundled in the APK; when no engine is installed the UI shows
/// [kTranscriptionUnavailableMessage] cleanly.
abstract class VoiceTranscriber {
  Future<String?> transcribe(String localAudioPath);
}

class UnavailableVoiceTranscriber implements VoiceTranscriber {
  const UnavailableVoiceTranscriber();

  @override
  Future<String?> transcribe(String localAudioPath) async => null;
}

const String kTranscriptionUnavailableMessage =
    'On-device transcription not installed';

const String kTranscribeButtonLabel = 'Transcribe';

/// Runs [transcriber] and returns a displayable string: the transcript when
/// available, otherwise the honest unavailable message.
Future<String> transcribeVoiceNote(
  VoiceTranscriber? transcriber,
  String localAudioPath,
) async {
  if (transcriber == null) return kTranscriptionUnavailableMessage;
  try {
    final text = await transcriber.transcribe(localAudioPath);
    if (text != null && text.trim().isNotEmpty) return text.trim();
  } catch (_) {
    // Fall through to the honest unavailable copy.
  }
  return kTranscriptionUnavailableMessage;
}

class VoiceRecordingResult {
  const VoiceRecordingResult({
    required this.duration,
    required this.waveform,
    this.localPath,
  });

  final Duration duration;
  final List<double> waveform;
  final String? localPath;
}

/// Deterministic pause/resume-aware voice recording state controller.
/// Elapsed time excludes paused intervals; waveform samples are recorded
/// while active. The actual audio capture backend can be attached later
/// without changing this state machine or the UI.
class VoiceRecorderController extends ChangeNotifier {
  VoiceRecorderController({
    DateTime Function()? clock,
    this.tickInterval = const Duration(milliseconds: 100),
  }) : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;
  final Duration tickInterval;

  bool _recording = false;
  bool _paused = false;
  DateTime? _segmentStart;
  Duration _accumulated = Duration.zero;
  final List<double> _waveform = <double>[];
  Timer? _ticker;

  bool get isRecording => _recording;
  bool get isPaused => _paused;
  bool get canPause => _recording;
  bool get canResume => _recording && _paused;
  List<double> get waveform => List<double>.unmodifiable(_waveform);

  Duration get elapsed {
    if (!_recording || _paused || _segmentStart == null) return _accumulated;
    final delta = _clock().difference(_segmentStart!);
    return _accumulated + (delta.isNegative ? Duration.zero : delta);
  }

  void start() {
    if (_recording) return;
    _recording = true;
    _paused = false;
    _accumulated = Duration.zero;
    _waveform.clear();
    _segmentStart = _clock();
    _startTicker();
    notifyListeners();
  }

  void pause() {
    if (!_recording || _paused) return;
    _accumulated = elapsed;
    _paused = true;
    _segmentStart = null;
    _stopTicker();
    notifyListeners();
  }

  void resume() {
    if (!_recording || !_paused) return;
    _paused = false;
    _segmentStart = _clock();
    _startTicker();
    notifyListeners();
  }

  /// Append a normalized amplitude sample (0.0..1.0) while recording and
  /// not paused. Values are clamped.
  void addAmplitude(double value) {
    if (!_recording || _paused) return;
    final clamped = value.isNaN ? 0.0 : value.clamp(0.0, 1.0).toDouble();
    _waveform.add(clamped);
    if (_waveform.length > 512) _waveform.removeAt(0);
  }

  VoiceRecordingResult stop() {
    if (!_recording) {
      return VoiceRecordingResult(
        duration: _accumulated,
        waveform: List<double>.of(_waveform),
      );
    }
    final total = elapsed;
    _accumulated = total;
    _recording = false;
    _paused = false;
    _segmentStart = null;
    _stopTicker();
    notifyListeners();
    return VoiceRecordingResult(
      duration: total,
      waveform: List<double>.of(_waveform),
    );
  }

  void _startTicker() {
    _ticker?.cancel();
    _ticker = Timer.periodic(tickInterval, (_) {
      if (_recording && !_paused) notifyListeners();
    });
  }

  void _stopTicker() {
    _ticker?.cancel();
    _ticker = null;
  }

  @override
  void dispose() {
    _stopTicker();
    super.dispose();
  }
}
