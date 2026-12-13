// Double-tap-guarded navigation button (e.g. "Message @user").
//
// Rapid double-taps used to fire two push/go calls in the same frame,
// stacking duplicate Page keys on a navigator and throwing
// '!keyReservation.contains(key)'. The first tap locks the button until
// navigation settles (or a short cooldown elapses when returning to the
// hosting screen via back).
import 'dart:async';

import 'package:material_ui/material_ui.dart';

class GuardedNavButton extends StatefulWidget {
  const GuardedNavButton({
    super.key,
    required this.label,
    required this.path,
    required this.onNavigate,
    this.icon = Icons.chat_bubble_outline,
    this.filled = true,
  });

  final String label;
  final String path;
  final ValueChanged<String> onNavigate;
  final IconData icon;
  final bool filled;

  @override
  State<GuardedNavButton> createState() => _GuardedNavButtonState();
}

class _GuardedNavButtonState extends State<GuardedNavButton> {
  bool _navigating = false;
  Timer? _releaseTimer;

  void _press() {
    if (_navigating) return;
    setState(() => _navigating = true);
    widget.onNavigate(widget.path);
    // Release after the transition frame settles so returning via back
    // re-enables the button, but a same-frame double-tap is ignored.
    _releaseTimer =
        Timer(const Duration(milliseconds: 800), () {
      if (mounted) setState(() => _navigating = false);
    });
  }

  @override
  void dispose() {
    _releaseTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final icon = Icon(widget.icon, size: 16);
    final label = Text(widget.label);
    if (widget.filled) {
      return FilledButton.icon(
        onPressed: _navigating ? null : _press,
        icon: icon,
        label: label,
      );
    }
    return OutlinedButton.icon(
      onPressed: _navigating ? null : _press,
      icon: icon,
      label: label,
    );
  }
}
