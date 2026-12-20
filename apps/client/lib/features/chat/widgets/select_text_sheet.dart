// apps/client/lib/features/chat/widgets/select_text_sheet.dart
import 'package:flutter/gestures.dart' show TapGestureRecognizer;
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';

import '../../../core/utils/chat_links.dart';

bool isSafeExternalUrl(String url) {
  final uri = Uri.tryParse(url.trim());
  if (uri == null) return false;
  return (uri.scheme == 'http' || uri.scheme == 'https') && uri.host.isNotEmpty;
}

/// Opens a bottom sheet with the message body wrapped in [SelectableText]
/// so users can copy partial code snippets, URLs, or addresses. Only
/// http(s) links are tappable.
Future<void> showSelectTextSheet(
  BuildContext context,
  String text, {
  String title = 'Select text',
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheetContext) => SelectTextSheet(text: text, title: title),
  );
}

class SelectTextSheet extends StatefulWidget {
  const SelectTextSheet({
    super.key,
    required this.text,
    this.title = 'Select text',
    this.onLinkTap,
  });

  final String text;
  final String title;
  final void Function(String url)? onLinkTap;

  @override
  State<SelectTextSheet> createState() => _SelectTextSheetState();
}

class _SelectTextSheetState extends State<SelectTextSheet> {
  final List<TapGestureRecognizer> _recognizers = <TapGestureRecognizer>[];

  @override
  void initState() {
    super.initState();
    for (final match in findChatUrls(widget.text)) {
      final recognizer = TapGestureRecognizer();
      recognizer.onTap = () {
        if (!isSafeExternalUrl(match.url)) return;
        if (widget.onLinkTap != null) {
          widget.onLinkTap!(match.url);
        } else if (mounted) {
          openChatUrl(context, match.url);
        }
      };
      _recognizers.add(recognizer);
    }
  }

  @override
  void dispose() {
    for (final r in _recognizers) {
      r.dispose();
    }
    super.dispose();
  }

  List<InlineSpan> _buildSpans(BuildContext context) {
    final text = widget.text;
    final urls = findChatUrls(text);
    if (urls.isEmpty) return <InlineSpan>[TextSpan(text: text)];
    final spans = <InlineSpan>[];
    var cursor = 0;
    for (var i = 0; i < urls.length; i++) {
      final match = urls[i];
      if (match.start < cursor) continue;
      if (match.start > cursor) {
        spans.add(TextSpan(text: text.substring(cursor, match.start)));
      }
      final safe = isSafeExternalUrl(match.url);
      spans.add(TextSpan(
        text: text.substring(match.start, match.end),
        style: safe
            ? TextStyle(
                color: Theme.of(context).colorScheme.primary,
                decoration: TextDecoration.underline,
              )
            : null,
        recognizer: safe && i < _recognizers.length ? _recognizers[i] : null,
      ));
      cursor = match.end;
    }
    if (cursor < text.length) {
      spans.add(TextSpan(text: text.substring(cursor)));
    }
    return spans;
  }

  @override
  Widget build(BuildContext context) {
    final maxHeight = MediaQuery.sizeOf(context).height * 0.72;
    return SafeArea(
      key: const Key('select-text-sheet'),
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.title,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  TextButton.icon(
                    key: const Key('select-text-copy'),
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: widget.text));
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Copied')),
                        );
                      }
                    },
                    icon: const Icon(Icons.copy_outlined, size: 16),
                    label: const Text('Copy'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Flexible(
                child: SingleChildScrollView(
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.surfaceContainerHighest
                          .withValues(alpha: 0.5),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: SelectableText.rich(
                      TextSpan(children: _buildSpans(context)),
                      key: const Key('select-text-body'),
                    ),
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
