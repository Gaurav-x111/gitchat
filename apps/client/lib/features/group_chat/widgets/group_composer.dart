// Bottom group composer: paperclip, wide pill input with in-pill camera +
// GIF quick buttons, circular blue send. Reply banner and @mention popup
// slide in directly above the pill. Also the attachment bottom sheet.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../group_theme.dart';

class GroupReplyBanner extends StatelessWidget {
  const GroupReplyBanner({
    super.key,
    required this.sender,
    required this.preview,
    required this.onClear,
  });

  final String sender;
  final String preview;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(10, 8, 10, 0),
      padding: const EdgeInsets.fromLTRB(12, 7, 4, 7),
      decoration: BoxDecoration(
        color: GroupColors.composerPill,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: GroupColors.composerBorder),
      ),
      child: Row(
        children: [
          Container(
            width: 3,
            height: 28,
            decoration: BoxDecoration(
              color: GroupColors.accent,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  sender,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      color: GroupColors.accent,
                      fontSize: 12,
                      fontWeight: FontWeight.w600),
                ),
                Text(
                  preview,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      color: GroupColors.dateText, fontSize: 12),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Cancel reply',
            icon: const Icon(Icons.close_rounded,
                color: GroupColors.subtitle, size: 18),
            onPressed: onClear,
          ),
        ],
      ),
    );
  }
}

class GroupMentionPopup extends StatelessWidget {
  const GroupMentionPopup({
    super.key,
    required this.candidates,
    required this.onPick,
  });

  final List<String> candidates;
  final void Function(String username) onPick;

  @override
  Widget build(BuildContext context) {
    if (candidates.isEmpty) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.fromLTRB(10, 8, 10, 0),
      constraints: const BoxConstraints(maxHeight: 168),
      decoration: BoxDecoration(
        color: GroupColors.banner,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: GroupColors.datePillBorder),
      ),
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.symmetric(vertical: 4),
        children: [
          for (final name in candidates)
            ListTile(
              dense: true,
              leading: CircleAvatar(
                radius: 14,
                backgroundColor: const Color(0xFF1A222E),
                child: Text(
                  name.isEmpty ? '?' : name[0].toUpperCase(),
                  style: const TextStyle(color: Colors.white, fontSize: 11),
                ),
              ),
              title: Text(
                '@$name',
                style: const TextStyle(
                    color: GroupColors.incomingText, fontSize: 13.5),
              ),
              onTap: () => onPick(name),
            ),
        ],
      ),
    );
  }
}

class GroupComposer extends StatefulWidget {
  const GroupComposer({
    super.key,
    required this.controller,
    required this.groupName,
    required this.onSend,
    this.onSendLongPress,
    this.onAttach,
    this.onCamera,
    this.onGif,
    this.replyBanner,
    this.mentionPopup,
    this.staging,
    this.hasStagedMedia = false,
  });

  final TextEditingController controller;
  final String groupName;
  final VoidCallback onSend;
  final VoidCallback? onSendLongPress;
  final VoidCallback? onAttach;
  final VoidCallback? onCamera;
  final VoidCallback? onGif;
  final Widget? replyBanner;
  final Widget? mentionPopup;
  final Widget? staging;
  final bool hasStagedMedia;

  @override
  State<GroupComposer> createState() => _GroupComposerState();
}

class _GroupComposerState extends State<GroupComposer> {
  bool _hasText = false;

  @override
  void initState() {
    super.initState();
    _hasText = widget.controller.text.trim().isNotEmpty;
    widget.controller.addListener(_onText);
  }

  @override
  void didUpdateWidget(GroupComposer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onText);
      widget.controller.addListener(_onText);
      _hasText = widget.controller.text.trim().isNotEmpty;
    }
  }

  bool get _hasContent => _hasText || widget.hasStagedMedia;

  void _onText() {
    final has = widget.controller.text.trim().isNotEmpty;
    if (has != _hasText && mounted) setState(() => _hasText = has);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onText);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final inset = MediaQuery.viewInsetsOf(context).bottom;
    return AnimatedPadding(
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOut,
      padding: EdgeInsets.only(bottom: inset),
      child: Container(
        decoration: const BoxDecoration(
          color: GroupColors.composer,
          border: Border(
            top: BorderSide(color: GroupColors.hairline),
          ),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.replyBanner != null) widget.replyBanner!,
              if (widget.mentionPopup != null) widget.mentionPopup!,
              if (widget.staging != null) widget.staging!,
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    IconButton(
                      tooltip: 'Attach',
                      icon: const Icon(Icons.attach_file_rounded,
                          color: GroupColors.subtitle),
                      onPressed: widget.onAttach,
                    ),
                    Expanded(
                      child: Container(
                        decoration: BoxDecoration(
                          color: GroupColors.composerPill,
                          borderRadius: BorderRadius.circular(26),
                          border: Border.all(color: GroupColors.composerBorder),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: widget.controller,
                                minLines: 1,
                                maxLines: 5,
                                textInputAction: TextInputAction.send,
                                onSubmitted: (_) => widget.onSend(),
                                style: const TextStyle(
                                    color: GroupColors.incomingText,
                                    fontSize: 15),
                                decoration: InputDecoration(
                                  hintText: 'Message ${widget.groupName}',
                                  hintStyle: const TextStyle(
                                      color: GroupColors.subtitle),
                                  border: InputBorder.none,
                                  enabledBorder: InputBorder.none,
                                  focusedBorder: InputBorder.none,
                                  isDense: true,
                                  contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 14, vertical: 10),
                                ),
                              ),
                            ),
                            if (widget.onCamera != null)
                              IconButton(
                                tooltip: 'Camera',
                                icon: const Icon(Icons.camera_alt_outlined,
                                    color: GroupColors.subtitle, size: 20),
                                onPressed: widget.onCamera,
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(
                                    minWidth: 36, minHeight: 36),
                              ),
                            if (!_hasContent && widget.onGif != null)
                              IconButton(
                                tooltip: 'GIF',
                                icon: const Icon(Icons.gif_box_outlined,
                                    color: GroupColors.subtitle, size: 20),
                                onPressed: widget.onGif,
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(
                                    minWidth: 36, minHeight: 36),
                              ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    GestureDetector(
                      onLongPress: widget.onSendLongPress,
                      child: AnimatedOpacity(
                        opacity: _hasContent ? 1 : 0.55,
                        duration: const Duration(milliseconds: 150),
                        child: Container(
                          width: 44,
                          height: 44,
                          decoration: const BoxDecoration(
                            color: GroupColors.accent,
                            shape: BoxShape.circle,
                          ),
                          child: IconButton(
                            tooltip: 'Send',
                            icon: const Icon(Icons.send_rounded,
                                color: Colors.white, size: 20),
                            onPressed: widget.onSend,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Dark attachment sheet: Camera / Gallery / GIF / File tiles. Returns the
/// tapped action key (`camera`|`gallery`|`gif`|`file`) or null.
Future<String?> showGroupAttachmentSheet(
  BuildContext context, {
  VoidCallback? onCamera,
  VoidCallback? onGallery,
  VoidCallback? onGif,
  VoidCallback? onFile,
}) {
  void pick(String key, VoidCallback? cb) {
    Navigator.of(context).pop(key);
    if (cb != null) unawaited(Future<void>.delayed(Duration.zero, cb));
  }

  Widget tile(IconData icon, String label, VoidCallback? cb, String key) {
    return Expanded(
      child: InkWell(
        onTap: () => pick(key, cb),
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: GroupColors.composerPill,
                  shape: BoxShape.circle,
                  border: Border.all(color: GroupColors.composerBorder),
                ),
                child: Icon(icon, color: GroupColors.accent, size: 24),
              ),
              const SizedBox(height: 8),
              Text(
                label,
                style: const TextStyle(
                    color: GroupColors.incomingText, fontSize: 12.5),
              ),
            ],
          ),
        ),
      ),
    );
  }

  return showModalBottomSheet<String>(
    context: context,
    backgroundColor: GroupColors.banner,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      side: BorderSide(color: GroupColors.datePillBorder),
    ),
    builder: (sheetContext) => SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
        child: Row(
          children: [
            tile(Icons.photo_camera_rounded, 'Camera', onCamera, 'camera'),
            tile(Icons.photo_library_rounded, 'Gallery', onGallery, 'gallery'),
            tile(Icons.gif_box_outlined, 'GIF', onGif, 'gif'),
            tile(Icons.description_rounded, 'File', onFile, 'file'),
          ],
        ),
      ),
    ),
  );
}
