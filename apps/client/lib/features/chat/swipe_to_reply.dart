// Swipe-right-to-reply wrapper: damped horizontal drag with spring-back,
// a reply arrow revealed behind the bubble, and a single haptic tick once
// past the ~56dp trigger threshold. Pure gesture logic uses the Draggable
// offsets exposed via [SwipeToReply.onReply] for testability.
library;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

class SwipeToReply extends StatefulWidget {
  const SwipeToReply({
    super.key,
    required this.child,
    required this.onReply,
    this.threshold = 56,
    this.hapticTick,
  });

  final Widget child;
  final VoidCallback onReply;
  final double threshold;

  /// Test seam; defaults to a light impact haptic.
  final VoidCallback? hapticTick;

  @override
  State<SwipeToReply> createState() => _SwipeToReplyState();
}

class _SwipeToReplyState extends State<SwipeToReply>
    with SingleTickerProviderStateMixin {
  double _offset = 0;
  bool _ticked = false;
  AnimationController? _spring;
  double _springFrom = 0;
  Animation<double>? _springAnim;

  AnimationController _makeSpring() {
    final controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
    );
    _spring = controller;
    controller.addListener(() {
      setState(() {
        _offset = _springAnim?.value ?? 0;
      });
    });
    return controller;
  }

  @override
  void dispose() {
    _spring?.dispose();
    super.dispose();
  }

  void _springBack() {
    _ticked = false;
    if (_offset == 0) return;
    _springFrom = _offset;
    final controller = _makeSpring();
    _springAnim = Tween<double>(begin: _springFrom, end: 0)
        .animate(CurvedAnimation(parent: controller, curve: Curves.easeOut));
    controller.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    final progress = (_offset / widget.threshold).clamp(0.0, 1.0);
    return GestureDetector(
      behavior: HitTestBehavior.deferToChild,
      onHorizontalDragUpdate: (details) {
        // Damped: raw drag scaled down so the bubble lags the finger.
        final next = (_offset + details.delta.dx * 0.55).clamp(0.0, 140.0);
        if (!_ticked && next >= widget.threshold) {
          _ticked = true;
          (widget.hapticTick ?? () => HapticFeedback.lightImpact())();
        }
        setState(() => _offset = next);
      },
      onHorizontalDragEnd: (details) {
        final trigger = _offset >= widget.threshold ||
            (details.primaryVelocity ?? 0) > 300;
        _springBack();
        if (trigger) widget.onReply();
      },
      onHorizontalDragCancel: _springBack,
      child: Stack(
        children: [
          Positioned(
            left: 4,
            top: 0,
            bottom: 0,
            child: Center(
              child: Opacity(
                opacity: progress,
                child: Icon(
                  Icons.reply,
                  size: 18,
                  color: Theme.of(context).colorScheme.primary,
                ),
              ),
            ),
          ),
          Transform.translate(offset: Offset(_offset, 0), child: widget.child),
        ],
      ),
    );
  }
}

/// Pure trigger predicate (unit-tested): drag distance or fling velocity.
bool swipeShouldReply(double offset, double? velocity, {double threshold = 56}) =>
    offset >= threshold || (velocity ?? 0) > 300;
