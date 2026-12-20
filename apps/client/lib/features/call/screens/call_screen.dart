import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/dio_client.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/github_avatar.dart';
import '../../di/message_providers.dart' show realtimeSocketProvider;
import '../../di/providers.dart';
import '../call_engine_controller.dart';
import '../widgets/draggable_pip_overlay.dart';
export '../call_engine_controller.dart';

/// Rear cameras report a landscape sensor; in portrait the preview needs
/// a 90° correction. [manualQuarterTurns] is the user's failsafe offset.
int rearCameraQuarterTurns({
  required bool isFrontCamera,
  required bool isPortrait,
  int manualQuarterTurns = 0,
}) {
  final auto = (!isFrontCamera && isPortrait) ? 1 : 0;
  return (auto + manualQuarterTurns) % 4;
}

class CallScreen extends ConsumerStatefulWidget {
  const CallScreen({
    super.key,
    required this.username,
    required this.roomId,
    required this.jwtToken,
    this.video = false,
    this.avatarUrl = '',
    this.peerAvatarUrl = '',
    this.incoming = false,
    this.signalSender,
    this.iceServersLoader,
    this.events,
    this.ringtonePlayer,
  });

  final String username;
  final String roomId;
  final String jwtToken;
  final bool video;

  /// Signed-in user's own avatar (self tile).
  final String avatarUrl;

  /// Remote peer's avatar; empty derives `github.com/<username>.png?size=200`.
  final String peerAvatarUrl;

  /// True when opened by accepting an incoming invite (no new invite sent).
  final bool incoming;

  /// Test seam: replace the `/calls/signal` HTTP sender.
  final CallSignalSender? signalSender;

  /// Test seam: replace the `/calls/ice-servers` fetch.
  final Future<List<Map<String, dynamic>>> Function()? iceServersLoader;

  /// Test seam: replace the realtime event stream.
  final Stream<Map<String, dynamic>>? events;

  /// Test seam: replace the ringback-tone player (e.g. a throwing fake).
  final RingtonePlayer? ringtonePlayer;

  @override
  ConsumerState<CallScreen> createState() => _CallScreenState();
}

class _CallScreenState extends ConsumerState<CallScreen> {
  late final CallSessionEngine _engine;
  final List<String> _extraPeers = <String>[];
  bool _cautionDismissed = false;
  bool _endingUi = false;
  String _facingMode = 'user';
  bool _isFrontCamera = true;
  int _manualQuarterTurns = 0;

  @override
  void initState() {
    super.initState();
    final hub = ref.read(callEngineHubProvider);
    final existing = hub.activeEngine;
    if (existing != null &&
        !existing.ended &&
        (existing.roomId == widget.roomId ||
            (existing.callId != null && existing.callId == widget.roomId))) {
      _engine = existing;
    } else {
      final engine = CallSessionEngine(
        hub: hub,
        username: widget.username,
        roomId: widget.roomId,
        incoming: widget.incoming,
        videoRequested: widget.video,
        signalSender: widget.signalSender,
        iceServersLoader: widget.iceServersLoader,
        events: widget.events,
        ringtonePlayer: widget.ringtonePlayer,
      );
      hub.activeEngine = engine;
      _engine = engine;
    }
    _engine.attachView(
      dioGetter: _dioOrNull,
      wsSend: _wsSend,
      onChanged: _onEngineChanged,
      onRemoteEnd: _onRemoteEnd,
      onMediaNotice: _onMediaNotice,
      onPopRequested: _onPopRequested,
    );
    _engine.startIfNeeded();
  }

  @override
  void dispose() {
    // Detached-engine contract: disposing the route/view only detaches UI
    // listeners. A live call continues in the app-scoped engine.
    _engine.detachView();
    super.dispose();
  }

  DioClient? _dioOrNull() {
    try {
      return ref.read(dioClientProvider);
    } on Object {
      return null;
    }
  }

  bool _wsSend(Map<String, dynamic> body) {
    try {
      return ref.read(realtimeSocketProvider).send(body);
    } on Object {
      return false;
    }
  }

  void _onEngineChanged() {
    if (!mounted) return;
    setState(() {});
  }

  void _onRemoteEnd(String message) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  void _onMediaNotice(String message) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  void _onPopRequested() {
    if (!mounted) return;
    final navigator = Navigator.of(context, rootNavigator: true);
    if (navigator.canPop()) navigator.pop();
  }

  Future<void> _toggleSpeaker() async {
    await _engine.toggleSpeaker();
  }

  void _toggleMic() => _engine.toggleMic();

  void _toggleCamera() => _engine.toggleCamera();

  Future<void> _stopStream(MediaStream stream) async {
    for (final track in stream.getTracks()) {
      await track.stop();
    }
    await stream.dispose();
  }

  Future<void> _flipCamera() async {
    final stream = _engine.localStream;
    if (stream == null || _engine.cameraOff) return;
    try {
      // Mobile (Android/iOS): switch the physical lens in place. Re-capturing
      // with a new facingMode does not toggle cameras on Android.
      if (isMobileCameraPlatform()) {
        final tracks = stream.getVideoTracks();
        if (tracks.isEmpty) return;
        final switched = await flipCameraTrack(tracks.first);
        if (switched && mounted) {
          setState(() {
            _isFrontCamera = !_isFrontCamera;
            _facingMode = _isFrontCamera ? 'user' : 'environment';
          });
        }
        return;
      }
      // Web/Desktop: pick the other enumerated camera when one exists.
      if (kIsWeb) {
        final tracks = stream.getVideoTracks();
        if (tracks.isNotEmpty) {
          final cameras = await Helper.cameras;
          if (cameras.length > 1) {
            final currentId = tracks.first.getSettings()['deviceId'];
            final nextCam = cameras.firstWhere(
              (cam) => cam.deviceId != currentId,
              orElse: () => cameras.first,
            );
            final switched = await Helper.switchCamera(
              tracks.first,
              nextCam.deviceId,
              stream,
            );
            if (switched && mounted) {
              setState(() => _isFrontCamera = !_isFrontCamera);
            }
            return;
          }
        }
      }
      final next = _facingMode == 'user' ? 'environment' : 'user';
      for (final track in stream.getVideoTracks()) {
        await track.stop();
      }
      final media = await navigator.mediaDevices.getUserMedia({
        'audio': false,
        'video': <String, dynamic>{
          'facingMode': next,
          'width': <String, dynamic>{'ideal': 1280},
          'height': <String, dynamic>{'ideal': 720},
        },
      });
      if (!mounted) {
        await _stopStream(media);
        return;
      }
      for (final track in media.getVideoTracks()) {
        await stream.addTrack(track);
      }
      if (_engine.rendererInitialized) {
        _engine.localRenderer.srcObject = stream;
      }
      setState(() {
        _facingMode = next;
        _isFrontCamera = next == 'user';
      });
    } on Object catch (_) {
      // Flip is best-effort: keep the existing camera state on failure.
    }
  }

  Future<void> _addPerson() async {
    final username = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => const _AddPersonSheet(),
    );
    if (username == null || username.isEmpty || !mounted) return;
    if (!_extraPeers.contains(username)) {
      setState(() => _extraPeers.add(username));
    }
  }

  void _endCall() {
    if (_endingUi) return;
    _endingUi = true;
    // Pop FIRST so the user can always hang up; media/signaling teardown
    // runs asynchronously afterwards and can never trap the screen.
    final navigator = Navigator.of(context, rootNavigator: true);
    if (navigator.canPop()) {
      navigator.pop();
    } else {
      Navigator.of(context).maybePop();
    }
    unawaited(_teardownAfterEnd());
  }

  Future<void> _teardownAfterEnd() async {
    try {
      await _engine.userHangup().timeout(const Duration(seconds: 3));
    } on Object catch (_) {
      // Best-effort teardown after the route has already popped.
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    final engine = _engine;
    final effectiveVideo = engine.effectiveVideo;
    final cameraOff = engine.cameraOff;
    final muted = engine.muted;
    final speakerOn = engine.speakerOn;
    final caution = _cautionDismissed ? null : engine.strictNetworkCaution;
    final showPermissionAction = engine.micPermissionPermanentlyDenied ||
        engine.cameraPermissionPermanentlyDenied;

    return Scaffold(
      backgroundColor: colors.bgCanvas,
      appBar: AppBar(
        title: const Text('Call'),
        backgroundColor: colors.bgCanvas,
        foregroundColor: colors.textPrimary,
        elevation: 0,
      ),
      body: Column(
        children: [
          if (engine.mediaError != null)
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.md,
                vertical: AppSpacing.sm,
              ),
              child: Text(
                engine.mediaError!,
                style: TextStyle(fontSize: 12, color: colors.dangerRed),
              ),
            ),
          if (showPermissionAction)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
              child: Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: () => unawaited(engine.openAppSettingsAction()),
                  child: const Text('Open App Settings'),
                ),
              ),
            ),
          if (caution != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.md,
                AppSpacing.xs,
                AppSpacing.sm,
                0,
              ),
              child: Container(
                padding: const EdgeInsets.only(left: AppSpacing.sm),
                decoration: BoxDecoration(
                  color: colors.bgElevated,
                  borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
                  border: Border.all(color: colors.borderSubtle),
                ),
                child: Row(
                  children: [
                    Icon(Icons.wifi_tethering_error_rounded,
                        size: 18, color: colors.accentPurple),
                    const SizedBox(width: AppSpacing.xs),
                    Expanded(
                      child: Text(
                        caution,
                        style: TextStyle(
                          fontSize: 12,
                          color: colors.textPrimary,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Dismiss',
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.close, size: 18),
                      onPressed: () => setState(() => _cautionDismissed = true),
                    ),
                  ],
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.md,
              vertical: AppSpacing.xs,
            ),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                callStatusLabel(
                  phase: engine.phase,
                  username: widget.username,
                  isVideo: effectiveVideo,
                  duration: engine.callDuration,
                ),
                style: TextStyle(fontSize: 12, color: colors.textSecondary),
              ),
            ),
          ),
          Expanded(
            child: Builder(builder: (context) {
              final localVideoReady =
                  effectiveVideo && engine.mediaReady && !cameraOff;
              final myTile = _Tile(
                isMe: true,
                username: 'You',
                avatar: widget.avatarUrl.isNotEmpty
                    ? CircleAvatar(
                        radius: 24,
                        backgroundColor: colors.bgElevated,
                        backgroundImage: NetworkImage(widget.avatarUrl),
                      )
                    : SvgPicture.asset(
                        'assets/images/gitchat-logo.svg',
                        width: 48,
                        height: 48,
                        fit: BoxFit.contain,
                      ),
                hasVideo: localVideoReady,
                hasAudio: !muted,
                videoView: localVideoReady
                    ? Stack(
                        fit: StackFit.expand,
                        children: [
                          Builder(
                            builder: (context) {
                              final turns = rearCameraQuarterTurns(
                                isFrontCamera: _isFrontCamera,
                                isPortrait: MediaQuery.orientationOf(context) ==
                                    Orientation.portrait,
                                manualQuarterTurns: _manualQuarterTurns,
                              );
                              final view = RTCVideoView(
                                engine.localRenderer,
                                mirror: _isFrontCamera,
                                objectFit: RTCVideoViewObjectFit
                                    .RTCVideoViewObjectFitCover,
                              );
                              return turns == 0
                                  ? view
                                  : RotatedBox(
                                      quarterTurns: turns, child: view);
                            },
                          ),
                          Positioned(
                            top: AppSpacing.sm,
                            left: AppSpacing.sm,
                            child: IconButton(
                              tooltip: 'Rotate preview 90°',
                              icon: const Icon(Icons.rotate_right,
                                  color: Colors.white),
                              onPressed: () => setState(() =>
                                  _manualQuarterTurns =
                                      (_manualQuarterTurns + 1) % 4),
                            ),
                          ),
                        ],
                      )
                    : null,
              );
              final remoteTiles = <Widget>[
                _Tile(
                  isMe: false,
                  username: '@${widget.username}',
                  avatar: GithubAvatar(
                    username: widget.username,
                    url: resolvePeerAvatarUrl(
                      username: widget.username,
                      explicit: widget.peerAvatarUrl,
                    ),
                    radius: 24,
                    backgroundColor: colors.bgElevated,
                  ),
                  hasVideo: effectiveVideo && engine.remoteVideoReady,
                  hasAudio: true,
                  videoView: effectiveVideo &&
                          engine.remoteVideoReady &&
                          engine.rendererInitialized
                      ? RTCVideoView(
                          engine.remoteRenderer,
                          objectFit:
                              RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
                        )
                      : null,
                ),
                for (final peer in _extraPeers)
                  _Tile(
                    isMe: false,
                    username: '@$peer',
                    avatar: GithubAvatar(
                      username: peer,
                      url: resolvePeerAvatarUrl(username: peer),
                      radius: 24,
                      backgroundColor: colors.bgElevated,
                    ),
                    hasVideo: false,
                    hasAudio: true,
                  ),
              ];
              // Active video: remote fills the screen and the local
              // preview floats as a draggable corner PiP. The renderer
              // guards above (mediaReady / rendererInitialized) and the
              // engine teardown order are unchanged.
              if (localVideoReady) {
                return Stack(
                  fit: StackFit.expand,
                  children: [
                    CallParticipantGrid(tiles: remoteTiles),
                    DraggablePipOverlay(
                      topInset: 8,
                      bottomInset: 8,
                      child: myTile,
                    ),
                  ],
                );
              }
              return CallParticipantGrid(tiles: [myTile, ...remoteTiles]);
            }),
          ),
          _ControlBar(
            colors: colors,
            muted: muted,
            cameraOff: cameraOff,
            speakerOn: speakerOn,
            showCamera: effectiveVideo,
            showFlip: effectiveVideo && !cameraOff,
            onMute: _toggleMic,
            onCamera: _toggleCamera,
            onSpeaker: () => unawaited(_toggleSpeaker()),
            onFlip: () => unawaited(_flipCamera()),
            onAdd: _addPerson,
            onEnd: _endCall,
          ),
        ],
      ),
    );
  }
}

class _AddPersonSheet extends ConsumerStatefulWidget {
  const _AddPersonSheet();

  @override
  ConsumerState<_AddPersonSheet> createState() => _AddPersonSheetState();
}

class _AddPersonSheetState extends ConsumerState<_AddPersonSheet> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submitManual() {
    final value = _controller.text.trim().replaceFirst('@', '');
    if (value.isNotEmpty) Navigator.of(context).pop(value);
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    final following = ref.watch(githubFollowingProvider).valueOrNull ??
        const <FollowingUser>[];
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          AppSpacing.lg,
          AppSpacing.md,
          AppSpacing.lg,
          AppSpacing.lg + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Add person',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: colors.textPrimary,
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: _controller,
              autofocus: true,
              decoration: const InputDecoration(
                hintText: 'GitHub username',
                prefixIcon: Icon(Icons.person_search_outlined),
              ),
              onSubmitted: (_) => _submitManual(),
            ),
            const SizedBox(height: AppSpacing.sm),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton(
                onPressed: _submitManual,
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                ),
                child: const Text('Add'),
              ),
            ),
            if (following.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.md),
              Text(
                'Your GitHub contacts',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: colors.textSecondary,
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 320),
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final user in following)
                      Semantics(
                        button: true,
                        label: 'Invite @${user.username}',
                        child: InkWell(
                          onTap: () => Navigator.of(context).pop(user.username),
                          child: Container(
                            constraints: const BoxConstraints(minHeight: 56),
                            padding: const EdgeInsets.symmetric(
                                vertical: AppSpacing.sm),
                            child: Row(
                              children: [
                                CircleAvatar(
                                  radius: 18,
                                  backgroundColor: colors.bgElevated,
                                  child: Icon(Icons.person,
                                      size: 18, color: colors.textSecondary),
                                ),
                                const SizedBox(width: AppSpacing.md),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        '@${user.username}',
                                        style: TextStyle(
                                            color: colors.textPrimary,
                                            fontWeight: FontWeight.w600),
                                      ),
                                      if ((user.displayName ?? '').isNotEmpty)
                                        Text(
                                          user.displayName!,
                                          style: TextStyle(
                                              fontSize: 12,
                                              color: colors.textSecondary),
                                        ),
                                    ],
                                  ),
                                ),
                                Icon(Icons.person_add_outlined,
                                    color: colors.accentBlue),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({
    required this.isMe,
    required this.username,
    required this.avatar,
    required this.hasVideo,
    required this.hasAudio,
    this.videoView,
  });

  final bool isMe;
  final String username;
  final Widget avatar;
  final bool hasVideo;
  final bool hasAudio;
  final Widget? videoView;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    return Container(
      margin: const EdgeInsets.all(AppSpacing.sm),
      decoration: BoxDecoration(
        color: colors.bgElevated,
        borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
        border: Border.all(color: colors.borderSubtle),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (videoView != null)
              videoView!
            else
              Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Flexible + scaleDown: on compact/short tiles the
                    // avatar shrinks instead of overflowing the Column
                    // ("BOTTOM OVERFLOWED BY 5.2 PIXELS").
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: avatar,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    Flexible(
                      child: Text(
                        username,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          color: colors.textPrimary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            Positioned(
              left: AppSpacing.sm,
              bottom: AppSpacing.sm,
              child: Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.sm, vertical: 3),
                decoration: BoxDecoration(
                  color: colors.bgCanvas.withValues(alpha: 0.72),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 168),
                  child: Text(
                    username,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      color: colors.textPrimary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              top: AppSpacing.sm,
              right: AppSpacing.sm,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (!hasAudio)
                    Icon(Icons.mic_off, size: 16, color: colors.dangerRed)
                  else
                    Icon(Icons.mic, size: 16, color: colors.textSecondary),
                  const SizedBox(width: 4),
                  if (hasVideo)
                    Icon(Icons.videocam, size: 16, color: colors.successGreen),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Full-viewport responsive participant grid:
/// 1 tile = full screen; 2 tiles = 50/50 split (portrait column,
/// landscape row); 3+ tiles = equal 2-column grid filling the area.
class CallParticipantGrid extends StatelessWidget {
  const CallParticipantGrid({super.key, required this.tiles});

  final List<Widget> tiles;

  @override
  Widget build(BuildContext context) {
    if (tiles.isEmpty) return const SizedBox.shrink();
    return LayoutBuilder(
      builder: (context, constraints) {
        if (tiles.length == 1) return tiles.first;
        final isPortrait = constraints.maxHeight >= constraints.maxWidth;
        if (tiles.length == 2) {
          final children = [
            Expanded(child: tiles[0]),
            Expanded(child: tiles[1]),
          ];
          return isPortrait
              ? Column(children: children)
              : Row(children: children);
        }
        final rows = <Widget>[];
        for (var i = 0; i < tiles.length; i += 2) {
          final rowTiles = tiles.sublist(i, (i + 2).clamp(0, tiles.length));
          rows.add(
            Expanded(
              child: Row(
                children: [
                  Expanded(child: rowTiles[0]),
                  if (rowTiles.length > 1)
                    Expanded(child: rowTiles[1])
                  else
                    const Expanded(child: SizedBox.shrink()),
                ],
              ),
            ),
          );
        }
        return Column(children: rows);
      },
    );
  }
}

class _ControlBar extends StatelessWidget {
  const _ControlBar({
    required this.colors,
    required this.muted,
    required this.cameraOff,
    required this.speakerOn,
    required this.showCamera,
    required this.showFlip,
    required this.onMute,
    required this.onCamera,
    required this.onSpeaker,
    required this.onFlip,
    required this.onAdd,
    required this.onEnd,
  });

  final AppColors colors;
  final bool muted;
  final bool cameraOff;
  final bool speakerOn;
  final bool showCamera;
  final bool showFlip;
  final VoidCallback onMute;
  final VoidCallback onCamera;
  final VoidCallback onSpeaker;
  final VoidCallback onFlip;
  final VoidCallback onAdd;
  final VoidCallback onEnd;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.sm, vertical: AppSpacing.md),
        decoration: BoxDecoration(
          color: colors.bgSurface,
          border: Border(top: BorderSide(color: colors.borderSubtle)),
        ),
        child: Row(
          children: [
            Expanded(
              child: _ControlButton(
                icon: muted ? Icons.mic_off : Icons.mic,
                label: 'Mute',
                colors: colors,
                active: muted,
                onTap: onMute,
              ),
            ),
            if (showCamera) ...[
              const SizedBox(width: AppSpacing.xs),
              Expanded(
                child: _ControlButton(
                  icon: cameraOff ? Icons.videocam_off : Icons.videocam,
                  label: 'Camera',
                  colors: colors,
                  active: cameraOff,
                  onTap: onCamera,
                ),
              ),
            ],
            if (showFlip) ...[
              const SizedBox(width: AppSpacing.xs),
              Expanded(
                child: _ControlButton(
                  icon: Icons.cameraswitch_outlined,
                  label: 'Flip',
                  colors: colors,
                  onTap: onFlip,
                ),
              ),
            ],
            const SizedBox(width: AppSpacing.xs),
            Expanded(
              child: _ControlButton(
                icon: speakerOn ? Icons.volume_up : Icons.volume_down,
                label: 'Speaker',
                colors: colors,
                active: speakerOn,
                onTap: onSpeaker,
              ),
            ),
            const SizedBox(width: AppSpacing.xs),
            Expanded(
              child: _ControlButton(
                icon: Icons.person_add,
                label: 'Invite',
                colors: colors,
                onTap: onAdd,
              ),
            ),
            const SizedBox(width: AppSpacing.xs),
            Expanded(
              child: _ControlButton(
                icon: Icons.call_end,
                label: 'End call',
                colors: colors,
                active: true,
                onTap: onEnd,
              ),
            ),
          ],
        ),
      );
}

class _ControlButton extends StatelessWidget {
  const _ControlButton({
    required this.icon,
    required this.label,
    required this.colors,
    required this.onTap,
    this.active = false,
  });

  final IconData icon;
  final String label;
  final AppColors colors;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final fg = active ? Colors.white : colors.textSecondary;
    return Semantics(
      button: true,
      label: label,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppSpacing.inputRadius),
        child: Container(
          constraints: const BoxConstraints(minWidth: 48, minHeight: 56),
          padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.xs, vertical: AppSpacing.md),
          decoration: BoxDecoration(
            color: active ? colors.dangerRed : colors.bgElevated,
            borderRadius: BorderRadius.circular(AppSpacing.inputRadius),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 20, color: fg),
              const SizedBox(height: AppSpacing.xs),
              // scaleDown (not ellipsis alone): every label — Mute,
              // Camera, Flip, Speaker, Invite, End call — fits on one
              // line at 360dp wide instead of truncating to 'Add pe...'.
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.fade,
                    softWrap: false,
                    style: TextStyle(fontSize: 11, color: fg),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
