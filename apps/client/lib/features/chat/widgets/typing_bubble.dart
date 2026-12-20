// apps/client/lib/features/chat/widgets/typing_bubble.dart
import 'dart:async';

import 'package:material_ui/material_ui.dart';

/// Ephemeral typing participant (never persisted; WS only).
class TypingParticipant {
  const TypingParticipant({
    required this.id,
    required this.name,
    this.avatarUrl,
  });

  final String id;
  final String name;
  final String? avatarUrl;
}

/// Tracks transient typing frames with a strict TTL (default 5s). Expired
/// entries are purged on read and via one-shot timers.
class TypingIndicatorTracker extends ChangeNotifier {
  TypingIndicatorTracker({
    this.ttl = const Duration(seconds: 5),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final Duration ttl;
  final DateTime Function() _clock;
  final Map<String, _TypingEntry> _entries = <String, _TypingEntry>{};
  final Map<String, Timer> _timers = <String, Timer>{};
  bool _disposed = false;

  void markTyping({
    required String id,
    required String name,
    String? avatarUrl,
  }) {
    if (id.isEmpty || name.isEmpty) return;
    final now = _clock();
    _entries[id] = _TypingEntry(
      participant: TypingParticipant(id: id, name: name, avatarUrl: avatarUrl),
      expiresAt: now.add(ttl),
    );
    _timers.remove(id)?.cancel();
    _timers[id] = Timer(ttl, () {
      _timers.remove(id);
      final entry = _entries[id];
      if (entry != null && !_clock().isBefore(entry.expiresAt)) {
        _entries.remove(id);
        if (!_disposed) notifyListeners();
      }
    });
    if (!_disposed) notifyListeners();
  }

  void clear(String id) {
    _timers.remove(id)?.cancel();
    if (_entries.remove(id) != null && !_disposed) notifyListeners();
  }

  void clearAll() {
    for (final timer in _timers.values) {
      timer.cancel();
    }
    _timers.clear();
    if (_entries.isNotEmpty) {
      _entries.clear();
      if (!_disposed) notifyListeners();
    }
  }

  /// Active (non-expired) participants, deterministic by first-seen order.
  List<TypingParticipant> get active {
    final now = _clock();
    final expired = <String>[];
    _entries.forEach((id, entry) {
      if (!now.isBefore(entry.expiresAt)) expired.add(id);
    });
    for (final id in expired) {
      _entries.remove(id);
      _timers.remove(id)?.cancel();
    }
    return _entries.values.map((e) => e.participant).toList(growable: false);
  }

  bool get isTyping => active.isNotEmpty;

  @override
  void dispose() {
    _disposed = true;
    for (final timer in _timers.values) {
      timer.cancel();
    }
    _timers.clear();
    super.dispose();
  }
}

class _TypingEntry {
  const _TypingEntry({required this.participant, required this.expiresAt});
  final TypingParticipant participant;
  final DateTime expiresAt;
}

/// Animated inline three-dot typing bubble rendered below the latest
/// message. In group chats it can show the sender's avatar/name.
class TypingBubble extends StatefulWidget {
  const TypingBubble({
    super.key,
    this.senderName,
    this.showAvatar = false,
    this.avatar,
    this.dotColor,
    this.backgroundColor,
  });

  final String? senderName;
  final bool showAvatar;
  final Widget? avatar;
  final Color? dotColor;
  final Color? backgroundColor;

  @override
  State<TypingBubble> createState() => _TypingBubbleState();
}

class _TypingBubbleState extends State<TypingBubble>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  double _dotOpacity(int index, double t) {
    final phase = (t + index * 0.2) % 1.0;
    // Triangular pulse: peak around the middle of each dot's cycle.
    final pulse = phase < 0.5 ? phase * 2 : (1 - phase) * 2;
    return 0.35 + 0.65 * pulse;
  }

  double _dotOffset(int index, double t) {
    final phase = (t + index * 0.2) % 1.0;
    final pulse = phase < 0.5 ? phase * 2 : (1 - phase) * 2;
    return -2.5 * pulse;
  }

  @override
  Widget build(BuildContext context) {
    final dotColor = widget.dotColor ?? const Color(0xFF8B949E);
    final bubbleColor = widget.backgroundColor ?? const Color(0xFF1E2530);
    return Align(
      key: const Key('typing-bubble'),
      alignment: Alignment.centerLeft,
      child: Padding(
        padding: const EdgeInsets.only(top: 2, bottom: 8, left: 4, right: 48),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            if (widget.showAvatar) ...[
              widget.avatar ??
                  CircleAvatar(
                    radius: 12,
                    backgroundColor: const Color(0xFF1A222E),
                    child: Text(
                      (widget.senderName?.trim().isNotEmpty ?? false)
                          ? widget.senderName!.trim()[0].toUpperCase()
                          : '?',
                      style: const TextStyle(
                          color: Colors.white, fontSize: 10),
                    ),
                  ),
              const SizedBox(width: 6),
            ],
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              decoration: BoxDecoration(
                color: bubbleColor,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0xFF263854)),
              ),
              child: AnimatedBuilder(
                animation: _controller,
                builder: (context, _) => Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < 3; i++) ...[
                      if (i > 0) const SizedBox(width: 4),
                      Transform.translate(
                        offset: Offset(0, _dotOffset(i, _controller.value)),
                        child: Opacity(
                          opacity: _dotOpacity(i, _controller.value),
                          child: Container(
                            width: 6,
                            height: 6,
                            decoration: BoxDecoration(
                              color: dotColor,
                              shape: BoxShape.circle,
                            ),
                          ),
                        ),
                      ),
                    ],
                    if (widget.showAvatar &&
                        widget.senderName != null &&
                        widget.senderName!.isNotEmpty) ...[
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          widget.senderName!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              color: dotColor, fontSize: 11),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
