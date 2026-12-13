// Prefilled single/multi-line text edit dialog with @mention
// autocomplete (SuggestionField). The dialog widget owns its
// TextEditingController (disposed in State.dispose, after the exit
// animation) — disposing right after showDialog pops races the animation.
import 'package:material_ui/material_ui.dart';

import 'suggestion_field.dart';

Future<String?> showEditTextDialog(
  BuildContext context, {
  required String title,
  required String initial,
  String hint = '',
}) =>
    showDialog<String>(
      context: context,
      builder: (_) => _EditTextDialog(title: title, initial: initial, hint: hint),
    );

class _EditTextDialog extends StatefulWidget {
  const _EditTextDialog({
    required this.title,
    required this.initial,
    this.hint = '',
  });

  final String title;
  final String initial;
  final String hint;

  @override
  State<_EditTextDialog> createState() => _EditTextDialogState();
}

class _EditTextDialogState extends State<_EditTextDialog> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.title),
        content: SuggestionField(
          controller: _controller,
          autofocus: true,
          maxLines: 4,
          minLines: 1,
          decoration: InputDecoration(hintText: widget.hint),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.of(context).pop(_controller.text.trim()),
            child: const Text('Save'),
          ),
        ],
      );
}
