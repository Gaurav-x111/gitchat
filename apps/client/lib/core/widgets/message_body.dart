// apps/client/lib/core/widgets/message_body.dart
import 'package:material_ui/material_ui.dart';

import '../theme/app_spacing.dart';
import 'local_media_image.dart';

/// Splits message text from inline local media (data URIs) so attachments sent
/// over the text transport render as images on both ends.
class MessageBody extends StatelessWidget {
  const MessageBody({
    super.key,
    required this.content,
    required this.color,
  });

  final String content;
  final Color color;

  static final RegExp _mediaPattern = RegExp(
    r'data:image/[A-Za-z0-9.+-]+;base64,[A-Za-z0-9+/=]+',
  );

  @override
  Widget build(BuildContext context) {
    final parts = <Widget>[];
    var start = 0;
    for (final match in _mediaPattern.allMatches(content)) {
      if (match.start > start) {
        parts.add(_text(content.substring(start, match.start)));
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
    if (start < content.length) parts.add(_text(content.substring(start)));
    if (parts.isEmpty) parts.add(const SizedBox.shrink());
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: parts,
    );
  }

  Widget _text(String value) => Text(
        value,
        style: TextStyle(color: color),
      );
}
