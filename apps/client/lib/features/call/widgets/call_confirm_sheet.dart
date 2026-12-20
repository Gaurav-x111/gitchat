// apps/client/lib/features/call/widgets/call_confirm_sheet.dart
import 'package:material_ui/material_ui.dart';

/// Lightweight confirmation sheet preventing accidental pocket/tap dials.
/// One tap confirms; Cancel is one tap. Returns true when the call should
/// start.
Future<bool> showCallConfirmSheet(
  BuildContext context, {
  required String peerName,
  required bool isVideo,
}) async {
  final result = await showModalBottomSheet<bool>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) => CallConfirmSheet(
      peerName: peerName,
      isVideo: isVideo,
      onCancel: () => Navigator.of(sheetContext).pop(false),
      onConfirm: () => Navigator.of(sheetContext).pop(true),
    ),
  );
  return result == true;
}

class CallConfirmSheet extends StatelessWidget {
  const CallConfirmSheet({
    super.key,
    required this.peerName,
    required this.isVideo,
    required this.onCancel,
    required this.onConfirm,
  });

  final String peerName;
  final bool isVideo;
  final VoidCallback onCancel;
  final VoidCallback onConfirm;

  @override
  Widget build(BuildContext context) {
    final label = isVideo ? 'video' : 'audio';
    final clean = peerName.startsWith('@') ? peerName : '@$peerName';
    return SafeArea(
      key: const Key('call-confirm-sheet'),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircleAvatar(
              radius: 26,
              backgroundColor: const Color(0xFF263854),
              child: Icon(
                isVideo ? Icons.videocam_outlined : Icons.call_outlined,
                color: const Color(0xFF5CAEFF),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'Start $label call with $clean?',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    key: const Key('call-confirm-cancel'),
                    onPressed: onCancel,
                    child: const Text('Cancel'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton.icon(
                    key: const Key('call-confirm-start'),
                    onPressed: onConfirm,
                    icon: Icon(
                      isVideo ? Icons.videocam : Icons.call,
                      size: 18,
                    ),
                    label: Text(isVideo ? 'Start video call' : 'Start audio call'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Compact call-history card for the 1:1 timeline (missed / incoming /
/// outgoing / duration / video vs audio). Never used in Group Chat.
class CallHistoryCard extends StatelessWidget {
  const CallHistoryCard({
    super.key,
    required this.direction,
    required this.isVideo,
    this.duration,
    this.timestampLabel,
    this.peerName,
    this.onTap,
  });

  /// 'incoming' | 'outgoing' | 'missed'
  final String direction;
  final bool isVideo;
  final Duration? duration;
  final String? timestampLabel;
  final String? peerName;
  final VoidCallback? onTap;

  bool get _missed => direction == 'missed';

  String get label {
    final kind = isVideo ? 'Video call' : 'Audio call';
    final lower = '${kind[0].toLowerCase()}${kind.substring(1)}';
    if (_missed) return 'Missed $lower';
    final dir = direction == 'incoming' ? 'Incoming' : 'Outgoing';
    return '$dir $lower';
  }

  String get durationLabel {
    final d = duration;
    if (_missed || d == null) return '';
    final mins = d.inMinutes;
    final secs = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$mins:$secs';
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).brightness == Brightness.dark
        ? const _CardColors(
            surface: Color(0xFF1E2530),
            border: Color(0xFF263854),
            text: Color(0xFFE6EDF3),
            muted: Color(0xFF8B949E),
            danger: Color(0xFFF85149),
            accent: Color(0xFF5CAEFF),
          )
        : const _CardColors(
            surface: Color(0xFFFFFFFF),
            border: Color(0xFFD0D7DE),
            text: Color(0xFF0E131B),
            muted: Color(0xFF57606A),
            danger: Color(0xFFCF222E),
            accent: Color(0xFF0969DA),
          );
    final iconColor = _missed ? colors.danger : colors.accent;
    return Align(
      alignment: Alignment.center,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: InkWell(
          key: const Key('call-history-card'),
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Container(
            margin: const EdgeInsets.symmetric(vertical: 4),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: colors.surface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: colors.border),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  _missed
                      ? Icons.phone_missed
                      : isVideo
                          ? Icons.videocam_outlined
                          : Icons.call_outlined,
                  size: 18,
                  color: iconColor,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        label,
                        style: TextStyle(
                          color: _missed ? colors.danger : colors.text,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (timestampLabel != null ||
                          (peerName != null && peerName!.isNotEmpty) ||
                          durationLabel.isNotEmpty)
                        Text(
                          [
                            if (peerName != null && peerName!.isNotEmpty)
                              '@$peerName',
                            if (durationLabel.isNotEmpty) durationLabel,
                            if (timestampLabel != null &&
                                timestampLabel!.isNotEmpty)
                              timestampLabel!,
                          ].join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: colors.muted, fontSize: 11),
                        ),
                    ],
                  ),
                ),
                if (onTap != null)
                  Icon(Icons.call_outlined, size: 17, color: colors.accent),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CardColors {
  const _CardColors({
    required this.surface,
    required this.border,
    required this.text,
    required this.muted,
    required this.danger,
    required this.accent,
  });

  final Color surface;
  final Color border;
  final Color text;
  final Color muted;
  final Color danger;
  final Color accent;
}
