// apps/client/lib/features/call/incoming_call_presentation.dart
import 'package:material_ui/material_ui.dart';

import '../../core/widgets/github_avatar.dart';

/// How an incoming 1:1 call should be presented.
enum IncomingCallPresentation {
  /// Foreground + unlocked: compact non-intrusive top banner.
  compactBanner,

  /// Backgrounded / locked / cold start: full-screen CallKit / activity.
  fullScreen,
}

/// Pure, testable presentation policy for incoming 1:1 calls.
class IncomingCallPresentationPolicy {
  const IncomingCallPresentationPolicy._();

  static IncomingCallPresentation decide({
    required bool isAppResumed,
    required bool isDeviceLocked,
  }) {
    if (!isAppResumed || isDeviceLocked) {
      return IncomingCallPresentation.fullScreen;
    }
    return IncomingCallPresentation.compactBanner;
  }
}

/// Compact top banner shown when an incoming call arrives while the app is
/// unlocked and foregrounded. Keeps the user's current screen in context
/// instead of hijacking it with a full-screen Activity.
class IncomingCallBanner extends StatelessWidget {
  const IncomingCallBanner({
    super.key,
    required this.caller,
    required this.isVideo,
    required this.onAccept,
    required this.onDecline,
    this.avatarUrl,
  });

  final String caller;
  final bool isVideo;
  final String? avatarUrl;
  final VoidCallback onAccept;
  final VoidCallback onDecline;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).brightness == Brightness.dark
        ? const _BannerPalette(
            background: Color(0xFF1E2530),
            text: Color(0xFFE6EDF3),
            border: Color(0xFF263854),
          )
        : const _BannerPalette(
            background: Color(0xFFFFFFFF),
            text: Color(0xFF0E131B),
            border: Color(0xFFD0D7DE),
          );
    return SafeArea(
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
        child: Material(
          key: const Key('incoming-call-banner'),
          color: colors.background,
          elevation: 6,
          borderRadius: BorderRadius.circular(16),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: colors.border),
            ),
            child: Row(
              children: [
                GithubAvatar(
                  username: caller,
                  url: avatarUrl,
                  radius: 20,
                  backgroundColor: const Color(0xFF263854),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '@$caller',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: colors.text,
                          fontWeight: FontWeight.w700,
                          fontSize: 14,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            isVideo ? Icons.videocam_outlined : Icons.call_outlined,
                            size: 13,
                            color: colors.text.withValues(alpha: 0.7),
                          ),
                          const SizedBox(width: 4),
                          Text(
                            isVideo ? 'Incoming video call' : 'Incoming audio call',
                            style: TextStyle(
                              color: colors.text.withValues(alpha: 0.7),
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                TextButton(
                  key: const Key('incoming-call-banner-decline'),
                  onPressed: onDecline,
                  style: TextButton.styleFrom(
                    foregroundColor: const Color(0xFFF85149),
                  ),
                  child: const Text('Decline'),
                ),
                const SizedBox(width: 4),
                FilledButton(
                  key: const Key('incoming-call-banner-accept'),
                  onPressed: onAccept,
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF3FB950),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    minimumSize: const Size(0, 36),
                  ),
                  child: Text(isVideo ? 'Accept video' : 'Accept'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _BannerPalette {
  const _BannerPalette({
    required this.background,
    required this.text,
    required this.border,
  });

  final Color background;
  final Color text;
  final Color border;
}
