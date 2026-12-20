// Group message bubbles: incoming (avatar + colored name, #1E2530) and
// outgoing steel-blue (#263854) with inline time, delivery ticks, floating
// reaction pills, reply quotes, image/GIF/file/link attachments.
library;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/utils/chat_links.dart';
import '../../../core/widgets/chat_media_view.dart';
import '../../../core/widgets/local_media_image.dart';
import '../../di/providers.dart' show PostMediaItem;
import '../../explore/widgets/post_media_view.dart';
import '../group_theme.dart';
import '../models/group_message.dart';
import 'group_file_card.dart';

/// Outgoing delivery tick derived from local status + readers.
String groupOutgoingTick({
  required GroupMessage message,
  required bool seenByAnyone,
}) {
  if (message.status == 'sending') return 'sending';
  if (message.status == 'failed') return 'failed';
  if (seenByAnyone) return 'seen';
  return 'sent';
}

class GroupMessageBubble extends StatelessWidget {
  const GroupMessageBubble({
    super.key,
    required this.message,
    required this.mine,
    this.showSenderName = false,
    this.showAvatar = true,
    this.seenByAnyone = false,
    this.onReactionTap,
    this.onReactionLongPress,
    this.onLongPress,
    this.onAvatarTap,
    this.onRetry,
    this.onLinkTap,
    this.onAttachmentTap,
  });

  final GroupMessage message;
  final bool mine;

  /// True on the first bubble of an incoming cluster.
  final bool showSenderName;

  /// True on the last bubble of an incoming cluster.
  final bool showAvatar;
  final bool seenByAnyone;
  final void Function(String emoji)? onReactionTap;
  final void Function(String emoji)? onReactionLongPress;
  final VoidCallback? onLongPress;
  final VoidCallback? onAvatarTap;
  final VoidCallback? onRetry;
  final void Function(String url)? onLinkTap;
  final void Function(GroupMessage message)? onAttachmentTap;

  String get _senderKey =>
      message.senderId.isNotEmpty ? message.senderId : message.senderUsername;

  Widget _avatar() {
    final name = message.senderUsername;
    final initials = name.isEmpty
        ? '?'
        : name
            .split(RegExp(r'[\s_]+'))
            .where((p) => p.isNotEmpty)
            .take(2)
            .map((p) => p[0].toUpperCase())
            .join();
    return GestureDetector(
      onTap: onAvatarTap,
      child: CircleAvatar(
        radius: 17,
        backgroundColor: const Color(0xFF1A222E),
        child: Text(
          initials.isEmpty ? '?' : initials,
          style: const TextStyle(color: Colors.white, fontSize: 11),
        ),
      ),
    );
  }

  List<InlineSpan> _textSpans(BuildContext context, Color color) {
    final text = message.text;
    final urls = findChatUrls(text);
    if (urls.isEmpty) return [TextSpan(text: text)];
    final spans = <InlineSpan>[];
    var cursor = 0;
    for (final m in urls) {
      if (m.start > cursor) {
        spans.add(TextSpan(text: text.substring(cursor, m.start)));
      }
      final url = m.url;
      spans.add(TextSpan(
        text: url,
        style: const TextStyle(
          color: GroupColors.link,
          decoration: TextDecoration.underline,
        ),
        recognizer: TapGestureRecognizer()
          ..onTap = () {
            if (isSafeExternalUrl(url)) onLinkTap?.call(url);
          },
      ));
      cursor = m.end;
    }
    if (cursor < text.length) spans.add(TextSpan(text: text.substring(cursor)));
    return spans;
  }

  Widget _tickRow(BuildContext context) {
    final tick = groupOutgoingTick(message: message, seenByAnyone: seenByAnyone);
    final time = message.createdAt == null
        ? ''
        : formatGroupBubbleTime(message.createdAt!);
    final ts = Text(
      time,
      style: const TextStyle(color: GroupColors.timestamp, fontSize: 11),
    );
    switch (tick) {
      case 'sending':
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ts,
            const SizedBox(width: 4),
            const Icon(Icons.schedule_rounded,
                size: 13, color: GroupColors.timestamp),
          ],
        );
      case 'failed':
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ts,
            const SizedBox(width: 4),
            InkWell(
              onTap: onRetry,
              borderRadius: BorderRadius.circular(999),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: GroupColors.danger.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: GroupColors.danger),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.refresh_rounded,
                        size: 11, color: GroupColors.danger),
                    SizedBox(width: 3),
                    Text('Retry',
                        style: TextStyle(
                            color: GroupColors.danger, fontSize: 10)),
                  ],
                ),
              ),
            ),
          ],
        );
      case 'seen':
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ts,
            const SizedBox(width: 4),
            const Icon(Icons.done_all_rounded,
                size: 14, color: GroupColors.accent),
          ],
        );
      case 'delivered':
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ts,
            const SizedBox(width: 4),
            const Icon(Icons.done_all_rounded,
                size: 14, color: GroupColors.timestamp),
          ],
        );
      default:
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ts,
            const SizedBox(width: 4),
            const Icon(Icons.check_rounded,
                size: 14, color: GroupColors.timestamp),
          ],
        );
    }
  }

  Widget _replyQuote() {
    if (message.replyToId == null && (message.replyToPreview ?? '').isEmpty) {
      return const SizedBox.shrink();
    }
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.22),
        borderRadius: BorderRadius.circular(8),
        border: const Border(
          left: BorderSide(color: GroupColors.accent, width: 2),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if ((message.replyToSender ?? '').isNotEmpty)
            Text(message.replyToSender!,
                style: const TextStyle(
                    color: GroupColors.accent,
                    fontSize: 11,
                    fontWeight: FontWeight.w600)),
          Text(
            message.replyToPreview ?? '',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
                color: GroupColors.dateText, fontSize: 11.5),
          ),
        ],
      ),
    );
  }

  Widget _imageAttachment(BuildContext context) {
    final att = message.attachment!;
    final itemsRaw = att['items'];
    final items = <PostMediaItem>[];
    if (itemsRaw is List) {
      for (final raw in itemsRaw) {
        if (raw is Map) {
          final url = resolveGroupMediaUrl(
              (raw['url'] ?? raw['media_url'] ?? '').toString());
          if (url.isNotEmpty) {
            items.add(PostMediaItem(
              url: url,
              type: (raw['type'] ?? 'image').toString(),
              width: (raw['width'] as num?)?.toInt(),
              height: (raw['height'] as num?)?.toInt(),
            ));
          }
        }
      }
    }
    final isGif = message.msgType == 'gif' ||
        att['mime'] == 'image/gif' ||
        resolveGroupMediaUrl(att['url']?.toString() ?? '')
            .toLowerCase()
            .contains('.gif');
    final heroPrefix = 'group-media-${message.id}';
    if (items.length > 1) {
      final carousel = PostMediaCarousel(
        media: items,
        heroTagPrefix: heroPrefix,
      );
      if (!isGif) return carousel;
      return Stack(
        children: [
          carousel,
          const Positioned(
            left: 8,
            bottom: 8,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Colors.black54,
                borderRadius: BorderRadius.all(Radius.circular(6)),
              ),
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                child: Text('GIF',
                    style: TextStyle(
                        color: Colors.white,
                        fontSize: 10,
                        fontWeight: FontWeight.w700)),
              ),
            ),
          ),
        ],
      );
    }
    final url = resolveGroupMediaUrl(att['url']?.toString() ?? '');
    final width = (att['width'] as num?)?.toInt();
    final height = (att['height'] as num?)?.toInt();
    final thumb = ChatMediaThumbnail(
      source: url,
      width: width,
      height: height,
      maxHeight: 320,
      isGif: isGif,
      heroTag: '$heroPrefix-0',
      onTap: () => onAttachmentTap?.call(message),
    );
    return SizedBox(
      width: 260,
      child: Stack(
        children: [
          thumb,
          if (isGif)
            const Positioned(
              left: 8,
              bottom: 8,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.black54,
                  borderRadius: BorderRadius.all(Radius.circular(6)),
                ),
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  child: Text('GIF',
                      style: TextStyle(
                          color: Colors.white,
                          fontSize: 10,
                          fontWeight: FontWeight.w700)),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _linkPreview() {
    final att = message.attachment;
    final lp = att?['linkPreview'];
    if (lp is! Map) return const SizedBox.shrink();
    final m = lp.cast<String, dynamic>();
    final image = resolveGroupMediaUrl((m['image'] ?? '').toString());
    return Container(
      margin: const EdgeInsets.only(top: 8),
      constraints: const BoxConstraints(maxWidth: 300),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.22),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  Uri.tryParse((m['url'] ?? '').toString())?.host ?? '',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      color: GroupColors.link, fontSize: 10.5),
                ),
                Text(
                  (m['title'] ?? '').toString(),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      color: GroupColors.incomingText,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600),
                ),
                if (((m['description'] ?? '').toString()).isNotEmpty)
                  Text(
                    (m['description'] ?? '').toString(),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        color: GroupColors.dateText, fontSize: 11),
                  ),
              ],
            ),
          ),
          if (image.isNotEmpty) ...[
            const SizedBox(width: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SizedBox(
                width: 52,
                height: 52,
                child: LocalMediaImage(source: image, fit: BoxFit.cover),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _attachment(BuildContext context) {
    final att = message.attachment;
    if (att == null) return const SizedBox.shrink();
    if (message.msgType == 'file') {
      return GroupFileCard(
        filename: (att['filename'] ?? att['name'] ?? 'File').toString(),
        byteSize: (att['byteSize'] as num?)?.toInt(),
        uploading: message.status == 'sending',
        failed: message.status == 'failed',
        onTap: () => onAttachmentTap?.call(message),
        onRetry: onRetry,
      );
    }
    if (message.msgType == 'image' || message.msgType == 'gif') {
      return _imageAttachment(context);
    }
    return const SizedBox.shrink();
  }

  List<Widget> _reactionPills() {
    if (message.reactions.isEmpty) return const [];
    return [
      for (final r in message.reactions)
        GestureDetector(
          onTap: () => onReactionTap?.call(r.emoji),
          onLongPress: () => onReactionLongPress?.call(r.emoji),
          child: Container(
            margin: const EdgeInsets.only(left: 4),
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
            decoration: BoxDecoration(
              color: GroupColors.reactionPill,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: r.reactedByMe
                    ? GroupColors.accent
                    : GroupColors.reactionBorder,
              ),
            ),
            child: Text(
              '${r.emoji} ${r.count}',
              style: const TextStyle(color: Colors.white, fontSize: 11.5),
            ),
          ),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final fill = mine ? GroupColors.outgoingBubble : GroupColors.incomingBubble;
    final fg = mine ? GroupColors.outgoingText : GroupColors.incomingText;
    final radius = BorderRadius.only(
      topLeft: Radius.circular(!mine && showSenderName ? 6 : 18),
      topRight: Radius.circular(mine && showSenderName ? 6 : 18),
      bottomLeft: const Radius.circular(18),
      bottomRight: const Radius.circular(18),
    );
    final bubble = GestureDetector(
      onLongPress: onLongPress,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 320),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(color: fill, borderRadius: radius),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            _replyQuote(),
            if (message.attachment != null) _attachment(context),
            if (message.text.isNotEmpty) ...[
              if (message.attachment != null) const SizedBox(height: 6),
              if (message.isDeleted)
                Text(
                  'This message was deleted',
                  style: TextStyle(
                      color: fg.withValues(alpha: 0.7),
                      fontSize: 13,
                      fontStyle: FontStyle.italic),
                )
              else
                SelectableText.rich(
                  TextSpan(
                    style: TextStyle(color: fg, fontSize: 15, height: 1.25),
                    children: _textSpans(context, fg),
                  ),
                ),
            ],
            _linkPreview(),
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerRight,
              child: mine
                  ? _tickRow(context)
                  : Text(
                      message.createdAt == null
                          ? ''
                          : formatGroupBubbleTime(message.createdAt!),
                      style: const TextStyle(
                          color: GroupColors.timestamp, fontSize: 11),
                    ),
            ),
          ],
        ),
      ),
    );

    final withReactions = Stack(
      clipBehavior: Clip.none,
      children: [
        bubble,
        if (message.reactions.isNotEmpty)
          Positioned(
            right: 6,
            bottom: -12,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: _reactionPills(),
            ),
          ),
      ],
    );

    if (mine) {
      return Padding(
        padding: EdgeInsets.only(
            bottom: message.reactions.isEmpty ? 10 : 18),
        child: Align(
          alignment: Alignment.centerRight,
          child: withReactions,
        ),
      );
    }
    return Padding(
      padding: EdgeInsets.only(
          bottom: message.reactions.isEmpty ? 10 : 18),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          SizedBox(
            width: 34,
            child: showAvatar ? _avatar() : const SizedBox.shrink(),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (showSenderName)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 3, left: 2),
                    child: Text(
                      message.senderUsername,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: senderColorForUserId(_senderKey),
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                withReactions,
              ],
            ),
          ),
        ],
      ),
    );
  }
}
