// apps/client/lib/features/chat/widgets/voice_note_widgets.dart
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../core/audio/voice_note.dart';

/// Waveform bars with tap-to-seek. Tapping anywhere along the bar reports
/// a 0..1 fraction to [onSeek] (used to scrub playback).
class VoiceWaveformBars extends StatelessWidget {
  const VoiceWaveformBars({
    super.key,
    required this.samples,
    required this.progress,
    this.onSeek,
    this.activeColor = const Color(0xFF5CAEFF),
    this.inactiveColor = const Color(0xFF263854),
    this.height = 28,
  });

  final List<double> samples;
  final double progress;
  final ValueChanged<double>? onSeek;
  final Color activeColor;
  final Color inactiveColor;
  final double height;

  @override
  Widget build(BuildContext context) {
    final normalized = progress.clamp(0.0, 1.0).toDouble();
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        return GestureDetector(
          key: const Key('voice-waveform'),
          behavior: HitTestBehavior.opaque,
          onTapDown: (details) {
            if (onSeek == null || width <= 0) return;
            final fraction = (details.localPosition.dx / width)
                .clamp(0.0, 1.0)
                .toDouble();
            onSeek!(fraction);
          },
          onHorizontalDragUpdate: (details) {
            if (onSeek == null || width <= 0) return;
            final fraction = (details.localPosition.dx / width)
                .clamp(0.0, 1.0)
                .toDouble();
            onSeek!(fraction);
          },
          child: CustomPaint(
            size: Size(width, height),
            painter: _WaveformPainter(
              samples: samples,
              progress: normalized,
              activeColor: activeColor,
              inactiveColor: inactiveColor,
            ),
          ),
        );
      },
    );
  }
}

class _WaveformPainter extends CustomPainter {
  _WaveformPainter({
    required this.samples,
    required this.progress,
    required this.activeColor,
    required this.inactiveColor,
  });

  final List<double> samples;
  final double progress;
  final Color activeColor;
  final Color inactiveColor;

  @override
  void paint(Canvas canvas, Size size) {
    final data = samples.isEmpty
        ? List<double>.generate(24, (i) => 0.35 + ((i * 7) % 10) / 20)
        : samples;
    const gap = 2.0;
    final count = data.length > 48 ? 48 : data.length;
    final barWidth = ((size.width - gap * (count - 1)) / count)
        .clamp(1.0, 6.0)
        .toDouble();
    final totalWidth = count * barWidth + (count - 1) * gap;
    final startX = (size.width - totalWidth) / 2;
    for (var i = 0; i < count; i++) {
      final sampleIndex = count == data.length
          ? i
          : (i * (data.length - 1) / (count - 1)).round();
      final amp = data[sampleIndex].clamp(0.08, 1.0).toDouble();
      final h = (size.height * amp).clamp(2.0, size.height);
      final left = startX + i * (barWidth + gap);
      final rect = Rect.fromLTWH(
        left,
        (size.height - h) / 2,
        barWidth,
        h,
      );
      final fraction = (i + 0.5) / count;
      final paint = Paint()
        ..color = fraction <= progress ? activeColor : inactiveColor
        ..strokeCap = StrokeCap.round;
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, Radius.circular(barWidth / 2)),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _WaveformPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.samples != samples ||
      oldDelegate.activeColor != activeColor ||
      oldDelegate.inactiveColor != inactiveColor;
}

/// Compact voice-note playback row: play/pause, waveform tap-to-seek, and
/// an optional Transcribe action showing the honest unavailable message
/// when no on-device engine is installed.
class VoiceNoteTile extends StatefulWidget {
  const VoiceNoteTile({
    super.key,
    required this.duration,
    required this.waveform,
    this.localPath = '',
    this.transcriber,
    this.onFinished,
  });

  final Duration duration;
  final List<double> waveform;
  final String localPath;
  final VoiceTranscriber? transcriber;
  final VoidCallback? onFinished;

  @override
  State<VoiceNoteTile> createState() => _VoiceNoteTileState();
}

class _VoiceNoteTileState extends State<VoiceNoteTile> {
  bool _playing = false;
  Duration _position = Duration.zero;
  String? _transcript;
  bool _transcribing = false;
  Timer? _playbackTimer;
  DateTime? _playbackStartedAt;
  Duration _playbackStartPosition = Duration.zero;

  double get _progress {
    if (widget.duration.inMilliseconds <= 0) return 0;
    return (_position.inMilliseconds / widget.duration.inMilliseconds)
        .clamp(0.0, 1.0)
        .toDouble();
  }

  void _startPlaybackTimer() {
    _playbackTimer?.cancel();
    _playbackStartedAt = DateTime.now();
    _playbackStartPosition = _position;
    _playbackTimer = Timer.periodic(const Duration(milliseconds: 80), (_) {
      if (!_playing || !mounted) return;
      final started = _playbackStartedAt;
      if (started == null) return;
      final elapsed = DateTime.now().difference(started);
      var next = _playbackStartPosition + elapsed;
      if (next >= widget.duration) {
        next = widget.duration;
        _playbackTimer?.cancel();
        _playbackTimer = null;
        setState(() {
          _position = next;
          _playing = false;
        });
        widget.onFinished?.call();
        return;
      }
      setState(() => _position = next);
    });
  }

  void _togglePlay() {
    if (_playing) {
      _playbackTimer?.cancel();
      _playbackTimer = null;
      setState(() => _playing = false);
      widget.onFinished?.call();
      return;
    }
    if (widget.duration.inMilliseconds <= 0) return;
    setState(() {
      _playing = true;
      if (_position >= widget.duration) _position = Duration.zero;
    });
    _startPlaybackTimer();
  }

  @override
  void dispose() {
    _playbackTimer?.cancel();
    super.dispose();
  }

  Future<void> _transcribe() async {
    if (_transcribing) return;
    setState(() => _transcribing = true);
    final text = await transcribeVoiceNote(widget.transcriber, widget.localPath);
    if (!mounted) return;
    setState(() {
      _transcript = text;
      _transcribing = false;
    });
  }

  String _fmt(Duration d) {
    final m = d.inMinutes;
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      key: const Key('voice-note-tile'),
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            IconButton(
              key: const Key('voice-note-play'),
              icon: Icon(_playing ? Icons.pause_circle : Icons.play_circle,
                  color: const Color(0xFF5CAEFF)),
              tooltip: _playing ? 'Pause' : 'Play',
              onPressed: _togglePlay,
              constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
              padding: EdgeInsets.zero,
            ),
            Expanded(
              child: VoiceWaveformBars(
                samples: widget.waveform,
                progress: _progress,
                onSeek: (fraction) {
                  final next = Duration(
                    milliseconds:
                        (widget.duration.inMilliseconds * fraction).round(),
                  );
                  setState(() => _position = next);
                  if (_playing) {
                    _playbackStartPosition = next;
                    _playbackStartedAt = DateTime.now();
                  }
                },
              ),
            ),
            const SizedBox(width: 8),
            Text(
              _fmt(_position > Duration.zero ? _position : widget.duration),
              style: const TextStyle(fontSize: 11, color: Color(0xFF8B949E)),
            ),
          ],
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: const Key('voice-note-transcribe'),
            onPressed: _transcribing ? null : _transcribe,
            icon: const Icon(Icons.notes_rounded, size: 14),
            label: Text(_transcribing ? 'Transcribing…' : kTranscribeButtonLabel),
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              minimumSize: const Size(0, 28),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
          ),
        ),
        if (_transcript != null)
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 4),
            child: Text(
              _transcript!,
              key: const Key('voice-note-transcript'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
      ],
    );
  }
}
