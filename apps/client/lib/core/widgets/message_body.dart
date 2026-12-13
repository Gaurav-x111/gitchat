// apps/client/lib/core/widgets/message_body.dart
import 'package:flutter/gestures.dart' show TapGestureRecognizer;
import 'package:material_ui/material_ui.dart';

import '../../features/chat/widgets/github_chat_card.dart';
import '../theme/app_spacing.dart';
import '../utils/chat_links.dart';
import 'local_media_image.dart';

/// Splits message text from inline local media (data URIs) so attachments sent
/// over the text transport render as images on both ends. Plain text is
/// linkified: http(s) URLs are tappable (github.com routes inside GitChat)
/// and the first GitHub URL gets an inline preview card.
class MessageBody extends StatefulWidget {
  const MessageBody({
    super.key,
    required this.content,
    required this.color,
  });

  final String content;
  final Color color;

  @override
  State<MessageBody> createState() => _MessageBodyState();
}

class _MessageBodyState extends State<MessageBody> {
  static final RegExp _mediaPattern = RegExp(
    r'data:image/[A-Za-z0-9.+-]+;base64,[A-Za-z0-9+/=]+',
  );

  List<TapGestureRecognizer> _recognizers = <TapGestureRecognizer>[];

  List<TapGestureRecognizer> _buildRecognizers(String content) {
    return <TapGestureRecognizer>[
      for (final match in findChatUrls(content))
        TapGestureRecognizer()
          ..onTap = () {
            if (mounted) openChatUrl(context, match.url);
          },
    ];
  }

  @override
  void initState() {
    super.initState();
    _recognizers = _buildRecognizers(widget.content);
  }

  @override
  void didUpdateWidget(MessageBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.content != widget.content) {
      for (final r in _recognizers) {
        r.dispose();
      }
      _recognizers = _buildRecognizers(widget.content);
    }
  }

  @override
  void dispose() {
    for (final r in _recognizers) {
      r.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final parts = <Widget>[];
    var start = 0;
    var urlIndex = 0;
    final urls = findChatUrls(widget.content);
    final githubUrl = firstGitHubUrl(widget.content);
    for (final match in _mediaPattern.allMatches(widget.content)) {
      if (match.start > start) {
        parts.add(_text(widget.content.substring(start, match.start), start,
            urls.skip(urlIndex).toList()));
        urlIndex += urls.where((u) => u.end <= match.start).length;
      }
      parts.add(Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
        child: LayoutBuilder(
          builder: (context, constraints) => ClipRRect(
            borderRadius: BorderRadius.circular(AppSpacing.sm),
            child: LocalMediaImage(
              source: match.group(0)!,
              width: constraints.constrainWidth(400),
              height: 220,
              fit: BoxFit.contain,
            ),
          ),
        ),
      ));
      start = match.end;
    }
    if (start < widget.content.length) {
      parts.add(_text(widget.content.substring(start), start,
          urls.skip(urlIndex).toList()));
    }
    if (githubUrl != null) {
      parts.add(GitHubChatCard(url: githubUrl));
    }
    if (parts.isEmpty) parts.add(const SizedBox.shrink());
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: parts,
    );
  }

  /// Linkified text for one plain-text segment between media attachments.
  /// [segmentUrls] are the URLs inside this segment with absolute offsets;
  /// recognizers are matched from the state's flat list by global index.
  Widget _text(
      String value, int segmentStart, List<ChatUrlMatch> segmentUrls) {
    if (segmentUrls.isEmpty) {
      return Text(value, style: TextStyle(color: widget.color));
    }
    final spans = <InlineSpan>[];
    var cursor = 0;
    for (final url in segmentUrls) {
      final localStart = url.start - segmentStart;
      final localEnd = url.end - segmentStart;
      if (localStart < cursor || localStart < 0 || localEnd > value.length) {
        continue;
      }
      if (localStart > cursor) {
        spans.add(TextSpan(text: value.substring(cursor, localStart)));
      }
      final globalIndex = findChatUrls(widget.content).indexOf(url);
      spans.add(TextSpan(
        text: value.substring(localStart, localEnd),
        style: TextStyle(
          color: Theme.of(context).colorScheme.primary,
          decoration: TextDecoration.underline,
        ),
        recognizer: globalIndex >= 0 && globalIndex < _recognizers.length
            ? _recognizers[globalIndex]
            : null,
        mouseCursor: SystemMouseCursors.click,
      ));
      cursor = localEnd;
    }
    if (cursor < value.length) {
      spans.add(TextSpan(text: value.substring(cursor)));
    }
    return Text.rich(TextSpan(
      style: TextStyle(color: widget.color),
      children: spans,
    ));
  }
}
