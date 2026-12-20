// apps/client/lib/features/security/app_lock_gate.dart
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../di/feature_providers.dart';

/// Wraps the routed app content with a biometric/PIN lock wall. Sits
/// INSIDE [IncomingCallListener] in main.dart so incoming-call banners and
/// CallKit accept/decline remain usable while locked; call screens also set
/// `callRouteActive` to bypass the wall for the active call only.
class AppLockGate extends ConsumerStatefulWidget {
  const AppLockGate({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<AppLockGate> createState() => _AppLockGateState();
}

class _AppLockGateState extends ConsumerState<AppLockGate>
    with WidgetsBindingObserver {
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final lock = ref.read(appLockProvider);
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.inactive) {
      lock.markBackgrounded();
    } else if (state == AppLifecycleState.resumed) {
      lock.markResumed();
    }
  }

  Future<void> _unlock() async {
    setState(() => _error = null);
    final result = await ref.read(appLockProvider).unlock();
    if (!mounted) return;
    if (!result.ok && !result.cancelled) {
      setState(() => _error = result.message ?? 'Authentication failed');
    }
  }

  @override
  Widget build(BuildContext context) {
    final lock = ref.watch(appLockProvider);
    final showWall = lock.shouldShowLockWall;
    if (!showWall) return widget.child;
    return Stack(
      children: [
        // Keep the app tree mounted (dialogs/routes state preserved) but
        // inaccessible underneath the opaque lock wall.
        Offstage(offstage: true, child: widget.child),
        Positioned.fill(
          child: Material(
            key: const Key('app-lock-wall'),
            color: const Color(0xFF0E131B),
            child: SafeArea(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 360),
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.lock_outline,
                            size: 52, color: Color(0xFF5CAEFF)),
                        const SizedBox(height: 16),
                        const Text(
                          'GitChat is locked',
                          style: TextStyle(
                            color: Color(0xFFE6EDF3),
                            fontSize: 20,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          'Unlock with biometrics or your device PIN/passcode.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Color(0xFF8B949E)),
                        ),
                        if (_error != null) ...[
                          const SizedBox(height: 12),
                          Text(
                            _error!,
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: Color(0xFFF85149)),
                          ),
                        ],
                        const SizedBox(height: 20),
                        FilledButton.icon(
                          key: const Key('app-unlock-button'),
                          onPressed: lock.authenticating ? null : _unlock,
                          icon: const Icon(Icons.fingerprint),
                          label: Text(
                            lock.authenticating ? 'Authenticating…' : 'Unlock',
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
