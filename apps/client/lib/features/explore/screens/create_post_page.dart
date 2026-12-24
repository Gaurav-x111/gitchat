// apps/client/lib/features/explore/screens/create_post_page.dart
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/github_avatar_url.dart';
import '../../../core/utils/local_media.dart';
import '../../../core/widgets/local_media_image.dart';
import '../../../core/widgets/suggestion_field.dart';
import '../../di/providers.dart';
import '../state/explore_extras_providers.dart';

class CreatePostPage extends ConsumerStatefulWidget {
  const CreatePostPage({super.key});

  @override
  ConsumerState<CreatePostPage> createState() => _CreatePostPageState();
}

class _CreatePostPageState extends ConsumerState<CreatePostPage> {
  final _body = TextEditingController();
  final _imageUrl = TextEditingController();
  final _gifUrl = TextEditingController();
  final _linkUrl = TextEditingController();
  final _linkTitle = TextEditingController();
  final List<_StagedMedia> _stagedMedia = <_StagedMedia>[];
  bool _showExtras = false;
  String _previewUrl = '';

  static const _maxChars = 2000;
  static const _maxMediaItems = 10;

  void _onBodyChanged() => setState(() {});

  @override
  void initState() {
    super.initState();
    _body.addListener(_onBodyChanged);
  }

  @override
  void dispose() {
    _body.removeListener(_onBodyChanged);
    _body.dispose();
    _imageUrl.dispose();
    _gifUrl.dispose();
    _linkUrl.dispose();
    _linkTitle.dispose();
    super.dispose();
  }

  void _previewLink() {
    final url = _linkUrl.text.trim();
    if (url.isEmpty) return;
    setState(() => _previewUrl = url);
  }

  void _showCodeEditor() {
    // TODO: show inline monospace code editor + language selector
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Code snippet editor (placeholder)')),
    );
  }

  Future<void> _pickLocalMedia({required bool gif}) async {
    try {
      if (_stagedMedia.length >= _maxMediaItems) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('You can attach up to $_maxMediaItems images.'),
          ),
        );
        return;
      }
      final media = await pickLocalImage();
      if (media == null || !mounted) return;
      final isGif =
          gif || media.dataUri.toLowerCase().startsWith('data:image/gif');
      setState(() {
        _stagedMedia.add(_StagedMedia(
          source: media.dataUri,
          name: media.name,
          isGif: isGif,
          sizeLabel: media.sizeLabel,
        ));
      });
    } on Object catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString())),
        );
      }
    }
  }

  Future<String> _resolveMedia(String value) async {
    final trimmed = value.trim();
    if (!isDataImage(trimmed)) return trimmed;
    try {
      final match = RegExp(r'^data:([^;,]+)[^,]*,').firstMatch(trimmed);
      final contentType = match?.group(1) ?? 'image/jpeg';
      final comma = trimmed.indexOf(',');
      final dataBase64 = comma >= 0 ? trimmed.substring(comma + 1) : trimmed;
      final response =
          await ref.read(dioClientProvider).post<Map<String, dynamic>>(
        '/media/upload',
        data: {
          'data': trimmed,
          'dataBase64': dataBase64,
          'contentType': contentType,
        },
      );
      final url = response.data?['url'] ?? response.data?['media_url'];
      if (url is String && url.isNotEmpty) return url;
    } on Object catch (_) {
      // Older workers have no upload route; the data URI still renders inline.
    }
    return trimmed;
  }

  Future<void> _pickGif() async {
    final colors = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    final url = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: colors.bgSurface,
      isScrollControlled: true,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(
            top: Radius.circular(AppSpacing.cardRadius)),
        side: BorderSide(color: colors.borderSubtle),
      ),
      builder: (_) => _GifPickerSheet(colors: colors),
    );
    if (url != null && mounted) setState(() => _gifUrl.text = url);
  }

  Future<void> _publish() async {
    final text = _body.text.trim();
    if (text.isEmpty || text.length > _maxChars) return;

    final media = <PostMediaItem>[];
    for (final staged in _stagedMedia) {
      if (media.length >= _maxMediaItems) break;
      final resolved = await _resolveMedia(staged.source);
      if (resolved.isNotEmpty) {
        media.add(PostMediaItem(
          url: resolved,
          type: staged.isGif ? 'gif' : 'image',
        ));
      }
    }
    Future<void> appendUrl(String raw, String type) async {
      if (media.length >= _maxMediaItems) return;
      final value = raw.trim();
      if (value.isEmpty) return;
      final resolved = await _resolveMedia(value);
      if (resolved.isEmpty) return;
      if (media.any((item) => item.url == resolved)) return;
      media.add(PostMediaItem(url: resolved, type: type));
    }

    await appendUrl(_imageUrl.text, 'image');
    await appendUrl(_gifUrl.text, 'gif');
    String? image;
    String? gif;
    for (final item in media) {
      if (item.type == 'gif') {
        gif ??= item.url;
      } else {
        image ??= item.url;
      }
    }

    final linkUrl = _linkUrl.text.trim();
    final customTitle = _linkTitle.text.trim();
    LinkMeta? link;
    if (linkUrl.isNotEmpty) {
      final previewed = _previewUrl == linkUrl
          ? ref.read(exploreUnfurlProvider(linkUrl)).value
          : null;
      link = LinkMeta(
        url: previewed?.url ?? linkUrl,
        title:
            customTitle.isEmpty ? (previewed?.title ?? linkUrl) : customTitle,
        description: previewed?.description,
        imageUrl: previewed?.imageUrl,
      );
    }

    try {
      await ref.read(exploreFeedNotifierProvider.notifier).createPost(
            content: text,
            imageUrl: image,
            gifUrl: gif,
            media: media.isEmpty ? null : media,
            link: link,
          );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Post published to Explore.')),
        );
        context.pop();
        // Refresh feed from server so the new post appears with canonical data
        await ref
            .read(exploreFeedNotifierProvider.notifier)
            .fetchFeed(refresh: true);
      }
    } on Object catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not publish: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final feed = ref.watch(exploreFeedNotifierProvider);
    final colors = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    final canPublish = _body.text.trim().isNotEmpty &&
        _body.text.trim().length <= _maxChars &&
        !feed.isPublishing;
    final preview = _previewUrl.isEmpty
        ? null
        : ref.watch(exploreUnfurlProvider(_previewUrl));

    return Scaffold(
      backgroundColor: colors.bgCanvas,
      appBar: AppBar(
        title: const Text('Create Post'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          tooltip: 'Back',
          onPressed: () => context.pop(),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: AppSpacing.sm),
            child: TextButton(
              onPressed: canPublish ? _publish : null,
              child: feed.isPublishing
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Publish'),
            ),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: AppSpacing.feedMaxWidth),
          child: SingleChildScrollView(
            padding: EdgeInsets.symmetric(
              horizontal: pagePadding(context),
              vertical: AppSpacing.xl,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('What are you working on?',
                    style: Theme.of(context).textTheme.headlineSmall),
                const SizedBox(height: AppSpacing.sm),
                Text(
                  'Share code, ideas or project updates with developers.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: AppSpacing.xl),
                _Card(
                  colors: colors,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SuggestionField(
                        controller: _body,
                        maxLines: 8,
                        minLines: 5,
                        autofocus: true,
                        decoration: const InputDecoration(
                          hintText:
                              'Share your thoughts, or use @username to mention someone...',
                          border: InputBorder.none,
                          filled: false,
                          contentPadding: EdgeInsets.all(AppSpacing.md),
                        ),
                      ),
                      const SizedBox(height: AppSpacing.md),
                      _ActionChips(
                        colors: colors,
                        onImageTap: () => _pickLocalMedia(gif: false),
                        onGifTap: () => _pickLocalMedia(gif: true),
                        onCodeTap: () => _showCodeEditor(),
                      ),
                      if (_stagedMedia.isNotEmpty) ...[
                        const SizedBox(height: AppSpacing.md),
                        Text(
                          '${_stagedMedia.length}/$_maxMediaItems attached — tap an image to add more',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        const SizedBox(height: AppSpacing.sm),
                        Wrap(
                          spacing: AppSpacing.sm,
                          runSpacing: AppSpacing.sm,
                          children: [
                            for (var i = 0; i < _stagedMedia.length; i++)
                              _StagedMediaPreview(
                                media: _stagedMedia[i],
                                onRemove: () =>
                                    setState(() => _stagedMedia.removeAt(i)),
                              ),
                          ],
                        ),
                      ],
                      Row(
                        children: [
                          Text('${_body.text.length}/$_maxChars',
                              style: Theme.of(context).textTheme.bodySmall),
                          const Spacer(),
                          Text(
                            'Supports @mentions',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: AppSpacing.lg),
                _Card(
                  colors: colors,
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Icon(Icons.attach_file_outlined,
                              size: 18, color: colors.textSecondary),
                          const SizedBox(width: AppSpacing.md),
                          Expanded(
                            child: Text('Add media or a link',
                                style: Theme.of(context).textTheme.bodyMedium),
                          ),
                          IconButton(
                            icon: Icon(_showExtras
                                ? Icons.expand_less
                                : Icons.expand_more),
                            onPressed: () =>
                                setState(() => _showExtras = !_showExtras),
                          ),
                        ],
                      ),
                      if (_showExtras) ...[
                        const SizedBox(height: AppSpacing.lg),
                        Row(
                          children: [
                            OutlinedButton.icon(
                              onPressed: () => _pickLocalMedia(gif: false),
                              icon: const Icon(Icons.image_outlined, size: 18),
                              label: Text(_stagedMedia.isEmpty
                                  ? 'Upload image'
                                  : 'Upload another image'),
                            ),
                            const SizedBox(width: AppSpacing.sm),
                            OutlinedButton.icon(
                              onPressed: () => _pickLocalMedia(gif: true),
                              icon:
                                  const Icon(Icons.gif_box_outlined, size: 18),
                              label: const Text('Upload GIF'),
                            ),
                          ],
                        ),
                        if (isDataImage(_imageUrl.text)) ...[
                          const SizedBox(height: AppSpacing.sm),
                          _LocalMediaPreview(
                            source: _imageUrl.text,
                            label: 'Local image',
                            onRemove: () => setState(() => _imageUrl.clear()),
                          ),
                        ],
                        if (isDataImage(_gifUrl.text)) ...[
                          const SizedBox(height: AppSpacing.sm),
                          _LocalMediaPreview(
                            source: _gifUrl.text,
                            label: 'Local GIF',
                            onRemove: () => setState(() => _gifUrl.clear()),
                          ),
                        ],
                        const SizedBox(height: AppSpacing.md),
                        _Field(
                          controller: _imageUrl,
                          label: 'Image URL (WebP recommended)',
                          icon: Icons.image_outlined,
                        ),
                        const SizedBox(height: AppSpacing.md),
                        _Field(
                          controller: _gifUrl,
                          label: 'GIF URL (Tenor / Giphy)',
                          icon: Icons.gif_box_outlined,
                        ),
                        const SizedBox(height: AppSpacing.sm),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: OutlinedButton.icon(
                            onPressed: _pickGif,
                            icon: const Icon(Icons.gif_box_outlined, size: 18),
                            label: const Text('Pick a GIF'),
                          ),
                        ),
                        const SizedBox(height: AppSpacing.md),
                        _Field(
                          controller: _linkUrl,
                          label: 'Link URL',
                          icon: Icons.link,
                        ),
                        const SizedBox(height: AppSpacing.sm),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: OutlinedButton.icon(
                            onPressed: _previewLink,
                            icon:
                                const Icon(Icons.visibility_outlined, size: 18),
                            label: const Text('Preview'),
                          ),
                        ),
                        if (_previewUrl.isNotEmpty) ...[
                          const SizedBox(height: AppSpacing.md),
                          _LinkPreviewCard(
                            preview: preview,
                            colors: colors,
                          ),
                        ],
                        const SizedBox(height: AppSpacing.md),
                        _Field(
                          controller: _linkTitle,
                          label: 'Link title (optional)',
                          icon: Icons.title,
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: AppSpacing.xl),
                _ActionBar(
                    colors: colors, onPublish: canPublish ? _publish : null),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _StagedMedia {
  const _StagedMedia({
    required this.source,
    required this.name,
    required this.isGif,
    required this.sizeLabel,
  });

  final String source;
  final String name;
  final bool isGif;
  final String sizeLabel;
}

class _StagedMediaPreview extends StatelessWidget {
  const _StagedMediaPreview({
    required this.media,
    required this.onRemove,
  });

  final _StagedMedia media;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: 72,
        child: Stack(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(AppSpacing.xs),
              child: LocalMediaImage(
                source: media.source,
                width: 72,
                height: 72,
                fit: BoxFit.cover,
              ),
            ),
            if (media.isGif)
              const Positioned(
                left: 4,
                bottom: 4,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Colors.black54,
                    borderRadius: BorderRadius.all(Radius.circular(4)),
                  ),
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                    child: Text('GIF',
                        style: TextStyle(color: Colors.white, fontSize: 9)),
                  ),
                ),
              ),
            Positioned(
              top: 0,
              right: 0,
              child: IconButton(
                tooltip: 'Remove ${media.name} (${media.sizeLabel})',
                constraints:
                    const BoxConstraints.tightFor(width: 24, height: 24),
                padding: EdgeInsets.zero,
                icon: const Icon(Icons.close, size: 14, color: Colors.white),
                style: IconButton.styleFrom(backgroundColor: Colors.black54),
                onPressed: onRemove,
              ),
            ),
          ],
        ),
      );
}

class _LocalMediaPreview extends StatelessWidget {
  const _LocalMediaPreview({
    required this.source,
    required this.label,
    required this.onRemove,
  });

  final String source;
  final String label;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) => Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(AppSpacing.xs),
            child: LocalMediaImage(
              source: source,
              width: 56,
              height: 56,
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
              child: Text(label, style: Theme.of(context).textTheme.bodySmall)),
          IconButton(
            tooltip: 'Remove',
            icon: const Icon(Icons.close, size: 16),
            onPressed: onRemove,
          ),
        ],
      );
}

class _Card extends StatelessWidget {
  const _Card({required this.colors, required this.child});
  final AppColors colors;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.all(AppSpacing.lg),
        decoration: BoxDecoration(
          color: colors.bgSurface,
          borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
          border: Border.all(color: colors.borderSubtle),
        ),
        child: child,
      );
}

class _GifPickerSheet extends ConsumerWidget {
  const _GifPickerSheet({required this.colors});

  final AppColors colors;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final gifs = ref.watch(gifPickerProvider);
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.7,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Choose a GIF',
                    style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: AppSpacing.xs),
                Text(gifPickerLabel,
                    style: Theme.of(context).textTheme.bodySmall),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: gifs.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (error, _) => Center(
                child: Text('Could not load GIFs: $error'),
              ),
              data: (urls) => GridView.builder(
                padding: const EdgeInsets.all(AppSpacing.lg),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  mainAxisSpacing: AppSpacing.md,
                  crossAxisSpacing: AppSpacing.md,
                  childAspectRatio: 1.3,
                ),
                itemCount: urls.length,
                itemBuilder: (context, index) {
                  final url = urls[index];
                  return InkWell(
                    onTap: () => Navigator.of(context).pop(url),
                    borderRadius: BorderRadius.circular(AppSpacing.inputRadius),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: ClipRRect(
                            borderRadius:
                                BorderRadius.circular(AppSpacing.inputRadius),
                            child: Container(
                              color: colors.bgElevated,
                              child: Image.network(
                                url,
                                width: double.infinity,
                                height: double.infinity,
                                fit: BoxFit.cover,
                                cacheWidth: 800,
                                errorBuilder: (context, error, stack) => Icon(
                                  Icons.gif_box_outlined,
                                  color: colors.textSecondary,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: AppSpacing.xs),
                        Text('GIF ${index + 1}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _LinkPreviewCard extends StatelessWidget {
  const _LinkPreviewCard({required this.preview, required this.colors});

  final AsyncValue<LinkMeta>? preview;
  final AppColors colors;

  @override
  Widget build(BuildContext context) {
    final state = preview;
    if (state == null) return const SizedBox.shrink();
    if (state.isLoading) {
      return const Padding(
        padding: EdgeInsets.all(AppSpacing.md),
        child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
      );
    }
    if (state.hasError) {
      return Text('Could not preview this link.',
          style: Theme.of(context).textTheme.bodySmall);
    }
    final meta = state.value;
    if (meta == null) return const SizedBox.shrink();

    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: colors.bgElevated,
        borderRadius: BorderRadius.circular(AppSpacing.inputRadius),
        border: Border.all(color: colors.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (meta.imageUrl != null && meta.imageUrl!.isNotEmpty) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(AppSpacing.xs),
              child: SizedBox(
                height: 140,
                width: double.infinity,
                child: Image.network(
                  meta.imageUrl!,
                  fit: BoxFit.cover,
                  cacheWidth: 800,
                  errorBuilder: (context, error, stack) => Icon(
                    Icons.image_not_supported_outlined,
                    color: colors.textSecondary,
                  ),
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
          ],
          Text(
            meta.title.isEmpty ? meta.url : meta.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleSmall,
          ),
          if (meta.description != null && meta.description!.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.xs),
            Text(
              meta.description!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
          const SizedBox(height: AppSpacing.xs),
          Text(
            meta.url,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context)
                .textTheme
                .bodySmall
                ?.copyWith(color: colors.accentBlue),
          ),
        ],
      ),
    );
  }
}

class _ActionChips extends StatelessWidget {
  const _ActionChips({
    required this.colors,
    required this.onImageTap,
    required this.onGifTap,
    required this.onCodeTap,
  });

  final AppColors colors;
  final VoidCallback onImageTap;
  final VoidCallback onGifTap;
  final VoidCallback onCodeTap;

  @override
  Widget build(BuildContext context) => Row(
        children: [
          _ActionChip(
            icon: Icons.image_outlined,
            label: 'Image',
            onTap: onImageTap,
            colors: colors,
          ),
          const SizedBox(width: AppSpacing.sm),
          _ActionChip(
            icon: Icons.gif_box_outlined,
            label: 'GIF',
            onTap: onGifTap,
            colors: colors,
          ),
          const SizedBox(width: AppSpacing.sm),
          _ActionChip(
            icon: Icons.code_outlined,
            label: 'Code',
            onTap: onCodeTap,
            colors: colors,
          ),
        ],
      );
}

class _ActionChip extends StatelessWidget {
  const _ActionChip({
    required this.icon,
    required this.label,
    required this.onTap,
    required this.colors,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final AppColors colors;

  @override
  Widget build(BuildContext context) => FilterChip(
        label: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: colors.textPrimary),
            const SizedBox(width: 4),
            Text(label,
                style: TextStyle(fontSize: 11, color: colors.textPrimary)),
          ],
        ),
        selected: true,
        showCheckmark: false,
        onSelected: (_) => onTap(),
        backgroundColor: colors.bgElevated,
        checkmarkColor: colors.accentBlue,
        labelPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      );
}

class _ActionBar extends StatelessWidget {
  const _ActionBar({
    required this.colors,
    required this.onPublish,
  });

  final AppColors colors;
  final VoidCallback? onPublish;

  @override
  Widget build(BuildContext context) => Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          FilledButton.icon(
            onPressed: onPublish,
            icon: const Icon(Icons.send, size: 18),
            label: Text(onPublish != null ? 'Publish' : ''),
          ),
        ],
      );
}

class _Field extends StatelessWidget {
  const _Field({
    required this.controller,
    required this.label,
    required this.icon,
  });

  final TextEditingController controller;
  final String label;
  final IconData icon;

  @override
  Widget build(BuildContext context) => TextField(
        controller: controller,
        decoration: InputDecoration(
          labelText: label,
          prefixIcon: Icon(icon, size: 18),
          isDense: true,
        ),
      );
}
