// Collapsible "Seen by N • time" receipt pill under the latest outgoing
// message. Tap expands a compact avatar + read-timestamp drawer.
library;

import 'package:material_ui/material_ui.dart';

import '../../../core/widgets/github_avatar.dart';
import '../group_theme.dart';

class SeenByEntry {
  const SeenByEntry({
    required this.name,
    this.avatarUrl = '',
    this.readAt,
  });

  final String name;
  final String avatarUrl;
  final DateTime? readAt;
}

class GroupSeenByBar extends StatefulWidget {
  const GroupSeenByBar({super.key, required this.readers, this.latestReadAt});

  final List<SeenByEntry> readers;
  final DateTime? latestReadAt;

  @override
  State<GroupSeenByBar> createState() => _GroupSeenByBarState();
}

class _GroupSeenByBarState extends State<GroupSeenByBar> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    if (widget.readers.isEmpty) return const SizedBox.shrink();
    final latest = widget.latestReadAt ??
        widget.readers
            .map((r) => r.readAt)
            .whereType<DateTime>()
            .fold<DateTime?>(null, (a, b) => a == null || b.isAfter(a) ? b : a);
    final label = latest == null
        ? '✓ Seen by ${widget.readers.length}'
        : '✓ Seen by ${widget.readers.length} • ${formatGroupBubbleTime(latest)}';
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        InkWell(
          onTap: () => setState(() => _expanded = !_expanded),
          borderRadius: BorderRadius.circular(999),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: GroupColors.seenPill,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: GroupColors.datePillBorder),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  style: const TextStyle(
                      color: GroupColors.dateText, fontSize: 11.5),
                ),
                const SizedBox(width: 4),
                AnimatedRotation(
                  turns: _expanded ? 0.5 : 0,
                  duration: const Duration(milliseconds: 180),
                  child: const Icon(Icons.keyboard_arrow_down_rounded,
                      size: 14, color: GroupColors.dateText),
                ),
              ],
            ),
          ),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
          child: _expanded
              ? Container(
            margin: const EdgeInsets.only(top: 6),
            constraints: const BoxConstraints(maxWidth: 300),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: GroupColors.banner,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: GroupColors.datePillBorder),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final r in widget.readers)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        GithubAvatar(
                          username: r.name,
                          url: r.avatarUrl,
                          radius: 11,
                          backgroundColor: const Color(0xFF1A222E),
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            r.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                color: GroupColors.incomingText, fontSize: 12.5),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          r.readAt == null
                              ? ''
                              : formatGroupBubbleTime(r.readAt!),
                          style: const TextStyle(
                              color: GroupColors.timestamp, fontSize: 11),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
                )
              : const SizedBox.shrink(),
        ),
      ],
    );
  }
}
