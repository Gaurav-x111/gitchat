// apps/client/lib/features/call/widgets/draggable_pip_overlay.dart
import 'package:material_ui/material_ui.dart';

/// Draggable 1:1 video-call self-preview PiP bounded strictly inside the
/// available area (caller passes SafeArea-adjusted top/bottom insets so it
/// never overlaps the top bar or bottom call controls). On drag end it
/// snaps to the nearest of the four corners with easeOutCubic physics.
///
/// The [child] is never rebuilt into a new tree identity: a stable
/// [GlobalKey] / unchanged child widget keeps the RTCVideoView texture alive
/// while dragging (no renderer re-initialization).
class DraggablePipOverlay extends StatefulWidget {
  const DraggablePipOverlay({
    super.key,
    required this.child,
    this.width = 104,
    this.height = 148,
    this.topInset = 0,
    this.bottomInset = 0,
    this.horizontalInset = 8,
    this.snapDuration = const Duration(milliseconds: 260),
  });

  final Widget child;
  final double width;
  final double height;
  final double topInset;
  final double bottomInset;
  final double horizontalInset;
  final Duration snapDuration;

  /// Pure helper: snap [position] (top-left of the PiP) to the nearest of
  /// the 4 corners within the inset bounds.
  static Offset snapToNearestCorner({
    required Offset position,
    required Size bounds,
    required Size pipSize,
    double topInset = 0,
    double bottomInset = 0,
    double horizontalInset = 8,
  }) {
    final left = horizontalInset;
    final right = (bounds.width - pipSize.width - horizontalInset)
        .clamp(left, double.infinity);
    final top = topInset + horizontalInset;
    final bottom = (bounds.height - pipSize.height - bottomInset - horizontalInset)
        .clamp(top, double.infinity);
    final cx = (position.dx - left).abs() <= (position.dx - right).abs()
        ? left
        : right;
    final cy = (position.dy - top).abs() <= (position.dy - bottom).abs()
        ? top
        : bottom;
    return Offset(cx, cy);
  }

  /// Pure helper: clamp a dragged position inside the inset bounds.
  static Offset clampPosition({
    required Offset position,
    required Size bounds,
    required Size pipSize,
    double topInset = 0,
    double bottomInset = 0,
    double horizontalInset = 8,
  }) {
    final minX = horizontalInset;
    final maxX = (bounds.width - pipSize.width - horizontalInset)
        .clamp(minX, double.infinity);
    final minY = topInset + horizontalInset;
    final maxY = (bounds.height - pipSize.height - bottomInset - horizontalInset)
        .clamp(minY, double.infinity);
    return Offset(
      position.dx.clamp(minX, maxX),
      position.dy.clamp(minY, maxY),
    );
  }

  @override
  State<DraggablePipOverlay> createState() => _DraggablePipOverlayState();
}

class _DraggablePipOverlayState extends State<DraggablePipOverlay> {
  Offset? _position;
  bool _dragging = false;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final bounds = Size(constraints.maxWidth, constraints.maxHeight);
        final pipSize = Size(widget.width, widget.height);
        final boundsValid = bounds.width > 0 && bounds.height > 0;
        var position = _position;
        if (!boundsValid) {
          return const SizedBox.shrink();
        }
        if (position == null) {
          // Default: top-right corner inside the safe area.
          position = DraggablePipOverlay.snapToNearestCorner(
            position: Offset(bounds.width - widget.width, widget.topInset),
            bounds: bounds,
            pipSize: pipSize,
            topInset: widget.topInset,
            bottomInset: widget.bottomInset,
            horizontalInset: widget.horizontalInset,
          );
        } else {
          position = DraggablePipOverlay.clampPosition(
            position: position,
            bounds: bounds,
            pipSize: pipSize,
            topInset: widget.topInset,
            bottomInset: widget.bottomInset,
            horizontalInset: widget.horizontalInset,
          );
        }
        final current = position;
        return Stack(
          children: [
            AnimatedPositioned(
              key: const Key('draggable-pip'),
              duration: _dragging ? Duration.zero : widget.snapDuration,
              curve: Curves.easeOutCubic,
              left: current.dx,
              top: current.dy,
              width: widget.width,
              height: widget.height,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanStart: (_) {
                  setState(() {
                    _dragging = true;
                    _position ??= current;
                  });
                },
                onPanUpdate: (details) {
                  final next = DraggablePipOverlay.clampPosition(
                    position: (_position ?? current) + details.delta,
                    bounds: bounds,
                    pipSize: pipSize,
                    topInset: widget.topInset,
                    bottomInset: widget.bottomInset,
                    horizontalInset: widget.horizontalInset,
                  );
                  setState(() => _position = next);
                },
                onPanEnd: (_) {
                  final snapped = DraggablePipOverlay.snapToNearestCorner(
                    position: _position!,
                    bounds: bounds,
                    pipSize: pipSize,
                    topInset: widget.topInset,
                    bottomInset: widget.bottomInset,
                    horizontalInset: widget.horizontalInset,
                  );
                  setState(() {
                    _dragging = false;
                    _position = snapped;
                  });
                },
                onPanCancel: () {
                  final snapped = DraggablePipOverlay.snapToNearestCorner(
                    position: _position!,
                    bounds: bounds,
                    pipSize: pipSize,
                    topInset: widget.topInset,
                    bottomInset: widget.bottomInset,
                    horizontalInset: widget.horizontalInset,
                  );
                  setState(() {
                    _dragging = false;
                    _position = snapped;
                  });
                },
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: Material(
                    color: const Color(0xFF0E131B),
                    elevation: 8,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        widget.child,
                        Positioned(
                          top: 2,
                          right: 4,
                          child: Icon(
                            Icons.drag_indicator,
                            size: 14,
                            color: Colors.white.withValues(alpha: 0.65),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
