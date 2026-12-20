// apps/client/lib/features/call/widgets/incoming_call_listener.dart
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../di/message_providers.dart'
    show realtimeSocketProvider, pushNotificationServiceProvider;
import '../../di/providers.dart';
import '../incoming_call_presentation.dart';

/// Watches the realtime socket for `call.invite` and shows the
/// full-screen incoming-call sheet. Also probes `GET /calls/pending` on
/// mount so a call that arrived while the socket was down (45s buffer)
/// still rings. Accept opens the call screen in incoming mode; Decline
/// sends `call.reject`.
class IncomingCallListener extends ConsumerStatefulWidget {
  const IncomingCallListener({
    super.key,
    required this.child,
    this.events,
    this.onAccept,
    this.onDecline,
  });

  final Widget child;

  /// Test seam: replace the realtime event stream.
  final Stream<Map<String, dynamic>>? events;

  /// Test seam: observe accept/decline without GoRouter/Dio.
  final void Function(Map<String, dynamic> invite)? onAccept;
  final void Function(Map<String, dynamic> invite)? onDecline;

  @override
  ConsumerState<IncomingCallListener> createState() =>
      _IncomingCallListenerState();
}

class _IncomingCallListenerState extends ConsumerState<IncomingCallListener> {
  StreamSubscription<Map<String, dynamic>>? _sub;
  final List<StreamSubscription<dynamic>> _pushSubs = [];
  bool _showing = false;
  OverlayEntry? _bannerEntry;
  Timer? _bannerTimer;
  bool _bannerShown = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      Stream<Map<String, dynamic>>? stream = widget.events;
      try {
        stream ??= ref.read(realtimeSocketProvider).events;
      } catch (_) {
        stream = widget.events;
      }
      _sub = stream?.listen((event) {
        if (event['type'] == 'call.invite') {
          unawaited(_showIncoming(event));
        }
      }, onError: (_) {});
      // Lock-screen CallKit accept + notification-tap intents.
      try {
        final push = ref.read(pushNotificationServiceProvider);
        _pushSubs.add(push.callAccepts.listen((params) {
          unawaited(_handleExternalAccept(params));
        }));
        _pushSubs.add(push.openChatRequests.listen((senderLogin) {
          if (!mounted || widget.onAccept != null) return;
          try {
            GoRouter.of(context).push(
              '/messages/dm/${Uri.encodeComponent(senderLogin)}',
            );
          } catch (_) {
            // No router in this subtree (tests).
          }
        }));
      } catch (_) {
        // Push service unavailable (tests): socket invites still work.
      }
      unawaited(_probePending());
    });
  }

  /// CallKit lock-screen Accept: dismiss any socket sheet, then open the
  /// call screen in incoming mode to complete the WebRTC handshake.
  Future<void> _handleExternalAccept(params) async {
    final extra = (params.extra ?? const <String, dynamic>{})
        .map((k, v) => MapEntry(k.toString(), v));
    final from = (extra['callerLogin'] ?? '').toString();
    final roomId = (extra['roomId'] ?? extra['room_id'] ?? from).toString();
    final isVideo = extra['isVideo']?.toString() == 'true';
    widget.onAccept?.call(<String, dynamic>{
      'type': 'call.invite',
      'from': from,
      'video': isVideo,
      'room_id': roomId,
      'call_id': extra['callId'] ?? '',
    });
    if (_bannerEntry != null) {
      _dismissBanner();
    } else if (_showing) {
      Navigator.of(context, rootNavigator: true).pop();
      _showing = false;
      await Future<void>.delayed(const Duration(milliseconds: 60));
    }
    if (!mounted || widget.onAccept != null) return;
    try {
      GoRouter.of(context).push(
        '/call/${Uri.encodeComponent(roomId)}'
        '?mode=${isVideo ? 'video' : 'voice'}'
        '&peer=${Uri.encodeComponent(from)}&incoming=true',
      );
    } catch (_) {
      // No router in this subtree (tests).
    }
  }

  Future<void> _probePending() async {
    if (widget.events != null) return; // tests drive the stream directly
    try {
      final client = ref.read(dioClientProvider);
      final response = await client.get<Map<String, dynamic>>('/calls/pending');
      final calls = response.data?['calls'] as List?;
      final first = (calls == null || calls.isEmpty) ? null : calls.first;
      if (first is Map && mounted) {
        await _showIncoming(<String, dynamic>{
          'type': 'call.invite',
          'from': first['caller'],
          'room_id': first['room_id'],
          'video': first['video'] == true,
          'call_id': first['id'],
        });
      }
    } catch (_) {
      // Offline / unauthenticated: socket invites still arrive live.
    }
  }

  Future<void> _sendSignal(Map<String, dynamic> payload) async {
    try {
      await ref.read(dioClientProvider).post<dynamic>(
            '/calls/signal',
            data: payload,
          );
    } catch (_) {
      // Decline/hangup is best-effort; the peer's ring times out anyway.
    }
  }

  void _dismissBanner() {
    _bannerTimer?.cancel();
    _bannerTimer = null;
    _bannerEntry?.remove();
    _bannerEntry = null;
    _showing = false;
  }

  /// Compact top banner while foregrounded/unlocked; falls back to the
  /// full modal sheet when backgrounded (or when no Overlay is found).
  Future<String?> _showBanner(
    String from,
    bool isVideo,
  ) async {
    final completer = Completer<String?>();
    late final OverlayEntry entry;
    void finish(String? value) {
      if (completer.isCompleted) return;
      _dismissBanner();
      completer.complete(value);
    }

    entry = OverlayEntry(
      builder: (overlayContext) => Positioned(
        top: 0,
        left: 0,
        right: 0,
        child: IncomingCallBanner(
          caller: from,
          isVideo: isVideo,
          onAccept: () => finish('accept'),
          onDecline: () => finish('decline'),
        ),
      ),
    );
    try {
      Overlay.of(context, rootOverlay: true).insert(entry);
    } on Object {
      return null;
    }
    _bannerEntry = entry;
    _bannerShown = true;
    _bannerTimer = Timer(const Duration(seconds: 45), () => finish(null));
    return completer.future;
  }

  Future<void> _showIncoming(Map<String, dynamic> invite) async {
    if (_showing || !mounted) return;
    _showing = true;
    final from = (invite['from'] ?? invite['caller'] ?? 'unknown').toString();
    final isVideo = invite['video'] == true;
    final roomId = (invite['room_id'] ?? invite['roomId'] ?? from).toString();
    final presentation = IncomingCallPresentationPolicy.decide(
      isAppResumed:
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed,
      // No device-lock query API is bundled; a backgrounded app reports
      // a non-resumed lifecycle state, which already forces fullScreen.
      isDeviceLocked: false,
    );
    String? action;
    if (presentation == IncomingCallPresentation.compactBanner) {
      _bannerShown = false;
      action = await _showBanner(from, isVideo);
      if (_bannerShown) {
        // Banner handled it (accept/decline/timeout): never also sheet.
        _showing = false;
        if (!mounted) return;
        await _handleIncomingAction(action, invite, from, roomId, isVideo);
        return;
      }
      if (!mounted) return;
      // No Overlay available: fall back to the full sheet.
    }
    action = await _showIncomingSheet(from, isVideo);
    _showing = false;
    if (!mounted) return;
    await _handleIncomingAction(action, invite, from, roomId, isVideo);
  }

  Future<String?> _showIncomingSheet(String from, bool isVideo) {
    return showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(isVideo ? Icons.video_call : Icons.call, size: 48),
              const SizedBox(height: 12),
              Text(
                isVideo ? 'Incoming video call' : 'Incoming call',
                style: Theme.of(sheetContext).textTheme.titleLarge,
              ),
              const SizedBox(height: 4),
              Text('@$from'),
              const SizedBox(height: 24),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  FilledButton.icon(
                    onPressed: () => Navigator.of(sheetContext).pop('decline'),
                    icon: const Icon(Icons.call_end),
                    label: const Text('Decline'),
                  ),
                  FilledButton.icon(
                    onPressed: () => Navigator.of(sheetContext).pop('accept'),
                    icon: Icon(isVideo ? Icons.videocam : Icons.call),
                    label: const Text('Accept'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _handleIncomingAction(
    String? action,
    Map<String, dynamic> invite,
    String from,
    String roomId,
    bool isVideo,
  ) async {
    if (action == 'accept') {
      widget.onAccept?.call(invite);
      await _sendSignal({
        'type': 'call.accept',
        'to': from,
        'room_id': roomId,
        'call_id': invite['call_id'],
        'video': isVideo,
      });
      if (!mounted || widget.onAccept != null) return;
      try {
        GoRouter.of(context).push(
          '/call/${Uri.encodeComponent(roomId)}'
          '?mode=${isVideo ? 'video' : 'voice'}'
          '&peer=${Uri.encodeComponent(from)}&incoming=true',
        );
      } catch (_) {
        // No router in this subtree (tests): the sheet already closed.
      }
    } else if (action == 'decline') {
      widget.onDecline?.call(invite);
      await _sendSignal({
        'type': 'call.reject',
        'to': from,
        'room_id': roomId,
        'call_id': invite['call_id'],
        'video': isVideo,
      });
    }
  }

  @override
  void dispose() {
    _dismissBanner();
    _sub?.cancel();
    for (final sub in _pushSubs) {
      unawaited(sub.cancel());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
