import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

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
  final List<String> _extraPeers = <String>[];

  @override
  void initState() {
    super.initState();
    _muted = false;
    _cameraOff = !widget.video;
  }

  void _toggleMic() => setState(() => _muted = !_muted);

  void _toggleCamera() => setState(() => _cameraOff = !_cameraOff);

  Future<void> _addPerson() async {
    final username = await showDialog<String>(
      context: context,
      builder: (dialogContext) => const _AddPersonDialog(),
    );
    if (username == null || username.isEmpty) return;
    setState(() => _extraPeers.add(username));
  }

  void _endCall() => setState(() => _ended = true);

  @override
  Widget build(BuildContext context) {
    const colors = AppColors.dark;

    return Scaffold(
      backgroundColor: colors.bgCanvas,
      appBar: AppBar(
        title: Text(_ended ? 'Call ended' : 'Call'),
        backgroundColor: colors.bgCanvas,
        foregroundColor: Colors.white,
        elevation: 0,
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: AppSpacing.lg),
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
                    hasVideo: widget.video && !_cameraOff,
                    hasAudio: !_muted,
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
  });

  final bool isMe;
  final String username;
  final Widget avatar;
  final bool hasVideo;
  final bool hasAudio;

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
            if (hasVideo) ...[
              const SizedBox(width: 4),
              const Icon(Icons.video_call, size: 12, color: Colors.green),
            ],
            if (hasAudio) ...[
              const SizedBox(width: 4),
              const Icon(Icons.mic, size: 12, color: Colors.amber),
            ],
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
    required this.onMute,
    required this.onCamera,
    required this.onAdd,
    required this.onEnd,
  });

  final AppColors colors;
  final bool muted;
  final bool cameraOff;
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
            const SizedBox(width: AppSpacing.md),
            _ControlButton(
              icon: cameraOff ? Icons.videocam_off : Icons.videocam,
              label: 'Camera',
              colors: colors,
              onTap: onCamera,
            ),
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
            color: const Color(0xFF161B22),
            borderRadius: BorderRadius.circular(AppSpacing.inputRadius),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 20, color: const Color(0xFF8B949E)),
              const SizedBox(height: AppSpacing.xs),
              Text(
                label,
                style: const TextStyle(
                  fontSize: 11,
                  color: Color(0xFF8B949E),
                ),
              ),
            ],
          ),
        ),
      );
}
