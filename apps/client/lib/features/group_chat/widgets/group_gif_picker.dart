// GIF picker sheet: server Search/Trending (only when the Worker's
// optional KLIPY/GIPHY proxy reports enabled) + always-available
// Upload/Paste-URL with live preview. Local GIF bytes are never compressed.
library;

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/widgets/local_media_image.dart';
import '../group_theme.dart';

class GroupGifSelection {
  const GroupGifSelection({this.url, this.bytes, this.filename});

  /// Direct https .gif URL (paste-URL / provider pick).
  final String? url;

  /// Local .gif bytes (uploaded as-is; animation preserved).
  final List<int>? bytes;
  final String? filename;
}

/// Validate a pasted GIF URL: direct https .gif only.
String? validateGifUrl(String raw) {
  final url = raw.trim();
  final uri = Uri.tryParse(url);
  if (uri == null || uri.scheme != 'https') {
    return 'Enter a direct https .gif URL.';
  }
  if (!uri.path.toLowerCase().endsWith('.gif')) {
    return 'Enter a direct https .gif URL.';
  }
  return null;
}

Future<GroupGifSelection?> showGroupGifPickerSheet(
  BuildContext context, {
  Future<GroupGifSelection?> Function()? uploadPicker,
  bool gifSearchEnabled = false,
  Future<List<String>> Function(String query)? gifSearcher,
}) {
  return showModalBottomSheet<GroupGifSelection>(
    context: context,
    isScrollControlled: true,
    backgroundColor: GroupColors.banner,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      side: BorderSide(color: GroupColors.datePillBorder),
    ),
    builder: (_) => _GroupGifPickerSheet(
      uploadPicker: uploadPicker,
      gifSearchEnabled: gifSearchEnabled,
      gifSearcher: gifSearcher,
    ),
  );
}

class _GroupGifPickerSheet extends StatefulWidget {
  const _GroupGifPickerSheet({
    this.uploadPicker,
    this.gifSearchEnabled = false,
    this.gifSearcher,
  });

  final Future<GroupGifSelection?> Function()? uploadPicker;
  final bool gifSearchEnabled;
  final Future<List<String>> Function(String query)? gifSearcher;

  @override
  State<_GroupGifPickerSheet> createState() => _GroupGifPickerSheetState();
}

class _GroupGifPickerSheetState extends State<_GroupGifPickerSheet> {
  final TextEditingController _urlController = TextEditingController();
  final TextEditingController _searchController = TextEditingController();
  int _tab = 0; // 0 = upload/paste, 1 = search/trending
  String? _urlError;
  String? _previewUrl;
  List<String> _results = const [];
  bool _searching = false;

  @override
  void dispose() {
    _urlController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _upload() async {
    GroupGifSelection? selection;
    final picker = widget.uploadPicker;
    if (picker != null) {
      selection = await picker();
    } else {
      try {
        final result = await FilePicker.platform.pickFiles(
          type: FileType.custom,
          allowedExtensions: const ['gif'],
          allowMultiple: false,
          withData: true,
        );
        final file = result?.files.firstOrNull;
        if (file?.bytes != null) {
          selection =
              GroupGifSelection(bytes: file!.bytes, filename: file.name);
        }
      } catch (_) {
        selection = null;
      }
    }
    if (!mounted) return;
    if (selection != null && selection.bytes != null) {
      Navigator.of(context).pop(selection);
    } else if (mounted) {
      setState(() => _urlError = 'Could not read that GIF.');
    }
  }

  void _previewPasted() {
    final err = validateGifUrl(_urlController.text);
    setState(() {
      _urlError = err;
      _previewUrl = err == null ? _urlController.text.trim() : null;
    });
  }

  Future<void> _search(String query) async {
    final searcher = widget.gifSearcher;
    if (searcher == null) return;
    setState(() => _searching = true);
    try {
      final results = await searcher(query);
      if (!mounted) return;
      setState(() {
        _results = results;
        _searching = false;
      });
    } catch (_) {
      if (mounted) setState(() => _searching = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final inset = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 14, 16, inset + 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text('GIF',
                    style: TextStyle(
                        color: GroupColors.incomingText,
                        fontSize: 16,
                        fontWeight: FontWeight.w700)),
              ),
              IconButton(
                tooltip: 'Close',
                icon: const Icon(Icons.close_rounded,
                    color: GroupColors.subtitle),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              _tabChip('Upload / Paste URL', 0),
              if (widget.gifSearchEnabled) ...[
                const SizedBox(width: 8),
                _tabChip('Search / Trending', 1),
              ],
            ],
          ),
          const SizedBox(height: 14),
          if (_tab == 1 && widget.gifSearchEnabled)
            _searchTab()
          else
            _uploadTab(),
        ],
      ),
    );
  }

  Widget _tabChip(String label, int index) {
    final selected = _tab == index;
    return InkWell(
      onTap: () => setState(() => _tab = index),
      borderRadius: BorderRadius.circular(999),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? GroupColors.accent : GroupColors.composerPill,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
              color: selected
                  ? GroupColors.accent
                  : GroupColors.composerBorder),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? Colors.white : GroupColors.dateText,
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }

  Widget _uploadTab() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        OutlinedButton.icon(
          icon: const Icon(Icons.upload_rounded),
          label: const Text('Upload GIF from device'),
          onPressed: _upload,
        ),
        const SizedBox(height: 14),
        TextField(
          controller: _urlController,
          style: const TextStyle(color: GroupColors.incomingText),
          decoration: InputDecoration(
            hintText: 'Paste a direct https://… .gif URL',
            hintStyle: const TextStyle(color: GroupColors.subtitle),
            filled: true,
            fillColor: GroupColors.composerPill,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: const BorderSide(color: GroupColors.composerBorder),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: const BorderSide(color: GroupColors.composerBorder),
            ),
          ),
          onSubmitted: (_) => _previewPasted(),
        ),
        if (_urlError != null) ...[
          const SizedBox(height: 6),
          Text(_urlError!,
              style: const TextStyle(
                  color: GroupColors.danger, fontSize: 12)),
        ],
        const SizedBox(height: 10),
        OutlinedButton(
          onPressed: _previewPasted,
          child: const Text('Preview'),
        ),
        if (_previewUrl != null) ...[
          const SizedBox(height: 12),
          Center(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: SizedBox(
                width: 220,
                height: 160,
                child: LocalMediaImage(source: _previewUrl!, fit: BoxFit.cover),
              ),
            ),
          ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: () => Navigator.of(context)
                .pop(GroupGifSelection(url: _previewUrl)),
            child: const Text('Send GIF'),
          ),
        ],
      ],
    );
  }

  Widget _searchTab() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        TextField(
          controller: _searchController,
          style: const TextStyle(color: GroupColors.incomingText),
          decoration: InputDecoration(
            hintText: 'Search GIFs…',
            hintStyle: const TextStyle(color: GroupColors.subtitle),
            filled: true,
            fillColor: GroupColors.composerPill,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: const BorderSide(color: GroupColors.composerBorder),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: const BorderSide(color: GroupColors.composerBorder),
            ),
          ),
          onSubmitted: (q) => _search(q),
        ),
        const SizedBox(height: 10),
        if (_searching)
          const Center(child: CircularProgressIndicator())
        else if (_results.isEmpty)
          const Text('Trending GIFs will appear here.',
              style: TextStyle(color: GroupColors.subtitle, fontSize: 12.5))
        else
          GridView.builder(
            shrinkWrap: true,
            itemCount: _results.length,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              crossAxisSpacing: 8,
              mainAxisSpacing: 8,
            ),
            itemBuilder: (context, i) => InkWell(
              onTap: () =>
                  Navigator.of(context).pop(GroupGifSelection(url: _results[i])),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: LocalMediaImage(
                    source: _results[i], fit: BoxFit.cover),
              ),
            ),
          ),
      ],
    );
  }
}
