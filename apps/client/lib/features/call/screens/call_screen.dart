import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_theme.dart';

class CallScreen extends StatefulWidget {
  const CallScreen({
    super.key,
    required this.username,
    required this.roomId,
    required this.jwtToken,
    this.video = false,
    this.avatarUrl = '',
  });

  final String username;
  final String roomId;
  final String jwtToken;
  final bool video;
  final String avatarUrl;

  @override
  State<CallScreen> createState() => _CallScreenState();
}

class _CallScreenState extends State<CallScreen> {
  late bool _muted;
  late bool _cameraOff;
  bool _ended = false;
  bool _mediaReady = false;
  bool _mediaDisposed = false;
  bool _rendererInitialized = false;
  String? _mediaError;
  final List<String> _extraPeers = <String>[];
  final RTCVideoRenderer _localRenderer = RTCVideoRenderer();
  final AudioPlayer _ringtonePlayer = AudioPlayer();
  MediaStream? _localStream;

  @override
  void initState() {
    super.initState();
    _muted = false;
    _cameraOff = !widget.video;
    unawaited(_startCall());
  }

  @override
  void dispose() {
    unawaited(_disposeMedia());
    super.dispose();
  }

  Future<void> _startCall() async {
    if (widget.video) {
      await _localRenderer.initialize();
      _rendererInitialized = true;
    }
    await _playRingtone();
    if (!mounted) return;
    final granted = await _requestPermissions();
    if (!mounted) return;
    if (!granted) {
      await _ringtonePlayer.stop();
      if (mounted) {
        setState(() => _mediaError = widget.video
            ? 'Camera and microphone access is required to join a call.'
            : 'Microphone access is required to join a call.');
      }
      return;
    }
    try {
      final stream = await navigator.mediaDevices.getUserMedia({
        'audio': true,
        'video': widget.video
            ? <String, dynamic>{
                'facingMode': 'user',
                'width': 640,
                'height': 480,
              }
            : false,
      });
      if (!mounted) {
        await _stopStream(stream);
        return;
      }
      setState(() {
        _localStream = stream;
        if (widget.video) _localRenderer.srcObject = stream;
        _mediaReady = true;
      });
    } on Object catch (error) {
      await _ringtonePlayer.stop();
      if (mounted) {
        setState(() => _mediaError = 'Could not start media: $error');
      }
    }
  }

  Future<bool> _requestPermissions() async {
    final permissions = <Permission>[Permission.microphone];
    if (widget.video) permissions.add(Permission.camera);
    final statuses = await permissions.request();
    return statuses.values.every((status) => status.isGranted);
  }

  Future<void> _playRingtone() async {
    try {
      await _ringtonePlayer.setReleaseMode(ReleaseMode.loop);
      await _ringtonePlayer.play(AssetSource('audio/call_ringtone.wav'));
    } on Object {
      if (mounted) {
        setState(() => _mediaError = 'Ringtone unavailable on this device.');
      }
    }
  }

  Future<void> _stopStream(MediaStream stream) async {
    for (final track in [
      ...stream.getAudioTracks(),
      ...stream.getVideoTracks()
    ]) {
      await track.stop();
    }
    await stream.dispose();
  }

  Future<void> _disposeMedia() async {
    if (_mediaDisposed) return;
    _mediaDisposed = true;
    await _ringtonePlayer.stop();
    final stream = _localStream;
    _localStream = null;
    if (stream != null) await _stopStream(stream);
    if (_rendererInitialized) await _localRenderer.dispose();
    await _ringtonePlayer.dispose();
  }

  void _toggleMic() {
    final muted = !_muted;
    for (final track
        in _localStream?.getAudioTracks() ?? <MediaStreamTrack>[]) {
      track.enabled = !muted;
    }
    setState(() => _muted = muted);
  }

  void _toggleCamera() {
    final off = !_cameraOff;
    for (final track
        in _localStream?.getVideoTracks() ?? <MediaStreamTrack>[]) {
      track.enabled = !off;
    }
    setState(() => _cameraOff = off);
  }

  Future<void> _addPerson() async {
    final username = await showDialog<String>(
      context: context,
      builder: (dialogContext) => const _AddPersonDialog(),
    );
    if (username == null || username.isEmpty) return;
    setState(() => _extraPeers.add(username));
  }

  Future<void> _endCall() async {
    await _disposeMedia();
    if (!mounted) return;
    setState(() => _ended = true);
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;

    return Scaffold(
      backgroundColor: colors.bgCanvas,
      appBar: AppBar(
        title: Text(_ended ? 'Call ended' : 'Call'),
        backgroundColor: colors.bgCanvas,
        foregroundColor: colors.textPrimary,
        elevation: 0,
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: AppSpacing.lg),
              if (_mediaError != null)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.md,
                    vertical: AppSpacing.sm,
                  ),
                  child: Text(
                    _mediaError!,
                    style: TextStyle(fontSize: 12, color: colors.dangerRed),
                  ),
                ),
              _ParticipantGrid(
                tiles: [
                  _Tile(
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
                    hasVideo: widget.video && _mediaReady && !_cameraOff,
                    hasAudio: !_muted,
                    videoView: widget.video && _mediaReady && !_cameraOff
                        ? RTCVideoView(
                            _localRenderer,
                            mirror: true,
                            objectFit: RTCVideoViewObjectFit
                                .RTCVideoViewObjectFitCover,
                          )
                        : null,
                  ),
                  _Tile(
                    isMe: false,
                    username: '@${widget.username}',
                    avatar: CircleAvatar(
                      backgroundColor: Colors.grey[800],
                      child: Icon(Icons.person, color: Colors.grey[300]),
                    ),
                    hasVideo: widget.video,
                    hasAudio: true,
                  ),
                  for (final peer in _extraPeers)
                    _Tile(
                      isMe: false,
                      username: '@$peer',
                      avatar: CircleAvatar(
                        backgroundColor: Colors.grey[800],
                        child: Icon(Icons.person, color: Colors.grey[300]),
                      ),
                      hasVideo: false,
                      hasAudio: true,
                    ),
                ],
              ),
              const Spacer(),
              _ControlBar(
                colors: colors,
                muted: _muted,
                cameraOff: _cameraOff,
                showCamera: widget.video,
                onMute: _toggleMic,
                onCamera: _toggleCamera,
                onAdd: _addPerson,
                onEnd: _endCall,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AddPersonDialog extends StatefulWidget {
  const _AddPersonDialog();

  @override
  State<_AddPersonDialog> createState() => _AddPersonDialogState();
}

class _AddPersonDialogState extends State<_AddPersonDialog> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Add person'),
        content: TextField(
          controller: _controller,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'GitHub username'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(_controller.text.trim()),
            child: const Text('Add'),
          ),
        ],
      );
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
      width: 80,
      height: 96,
      decoration: BoxDecoration(
        color: colors.bgElevated,
        borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
        border: Border.all(color: colors.borderSubtle),
      ),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (videoView != null)
              SizedBox(width: 78, height: 56, child: videoView)
            else
              avatar,
            const SizedBox(height: AppSpacing.xs),
            Text(
              username,
              style: TextStyle(
                fontSize: 10,
                color: colors.textPrimary,
                fontWeight: FontWeight.w600,
              ),
            ),
            if (hasVideo || hasAudio) const SizedBox(height: 2),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (hasVideo)
                  const Icon(Icons.video_call, size: 12, color: Colors.green),
                if (hasVideo && hasAudio) const SizedBox(width: 4),
                if (hasAudio)
                  const Icon(Icons.mic, size: 12, color: Colors.amber),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ParticipantGrid extends StatelessWidget {
  const _ParticipantGrid({required this.tiles});

  final List<Widget> tiles;

  @override
  Widget build(BuildContext context) => Wrap(
        alignment: WrapAlignment.center,
        spacing: AppSpacing.sm,
        runSpacing: AppSpacing.sm,
        children: tiles,
      );
}

class _ControlBar extends StatelessWidget {
  const _ControlBar({
    required this.colors,
    required this.muted,
    required this.cameraOff,
    required this.showCamera,
    required this.onMute,
    required this.onCamera,
    required this.onAdd,
    required this.onEnd,
  });

  final AppColors colors;
  final bool muted;
  final bool cameraOff;
  final bool showCamera;
  final VoidCallback onMute;
  final VoidCallback onCamera;
  final VoidCallback onAdd;
  final VoidCallback onEnd;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(AppSpacing.lg),
        decoration: BoxDecoration(
          color: colors.bgSurface,
          border: Border(top: BorderSide(color: colors.borderSubtle)),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _ControlButton(
              icon: muted ? Icons.mic_off : Icons.mic,
              label: 'Mute',
              colors: colors,
              onTap: onMute,
            ),
            if (showCamera) ...[
              const SizedBox(width: AppSpacing.md),
              _ControlButton(
                icon: cameraOff ? Icons.videocam_off : Icons.videocam,
                label: 'Camera',
                colors: colors,
                onTap: onCamera,
              ),
            ],
            const SizedBox(width: AppSpacing.md),
            _ControlButton(
              icon: Icons.person_add,
              label: 'Add person',
              colors: colors,
              onTap: onAdd,
            ),
            const Spacer(),
            _ControlButton(
              icon: Icons.call_end,
              label: 'End call',
              colors: colors,
              onTap: onEnd,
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
  });

  final IconData icon;
  final String label;
  final AppColors colors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
          decoration: BoxDecoration(
            color: colors.bgElevated,
            borderRadius: BorderRadius.circular(AppSpacing.inputRadius),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 20, color: colors.textSecondary),
              const SizedBox(height: AppSpacing.xs),
              Text(
                label,
                style: TextStyle(fontSize: 11, color: colors.textSecondary),
              ),
            ],
          ),
        ),
      );
}
