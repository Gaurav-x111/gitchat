// apps/client/lib/features/explore/screens/post_detail_page.dart
import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/api/dio_client.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/local_media.dart';
import '../../../core/widgets/github_avatar.dart';
import '../../../core/widgets/local_media_image.dart';
import '../../../core/widgets/suggestion_field.dart';
import '../../di/providers.dart';
import '../widgets/post_card.dart';
import '../widgets/post_media_view.dart';

/// A picked-but-not-yet-posted comment attachment. Exactly one of
/// [dataUri] (local image/GIF), [fileBase64] (generic file), or
/// [remoteUrl] (pasted GIF/image link) is set.
class _CommentAttachment {
  const _CommentAttachment({
    required this.name,
    required this.mediaType,
    this.dataUri,
    this.fileBase64,
    this.contentType,
    this.remoteUrl,
  });

  final String name;
  final String mediaType; // image | gif | file
  final String? dataUri;
  final String? fileBase64;
  final String? contentType;
  final String? remoteUrl;

  String get previewSource => dataUri ?? remoteUrl ?? '';
}

String _contentTypeForExtension(String ext) => switch (ext.toLowerCase()) {
      'png' => 'image/png',
      'jpg' || 'jpeg' => 'image/jpeg',
      'gif' => 'image/gif',
      'webp' => 'image/webp',
      'pdf' => 'application/pdf',
      'txt' => 'text/plain',
      'md' => 'text/markdown',
      'zip' => 'application/zip',
      _ => 'application/octet-stream',
    };

class PostDetailPage extends ConsumerStatefulWidget {
  const PostDetailPage({
    required this.postId,
    required this.authorUsername,
    this.initialCommentId,
    this.highlightPost = false,
    this.contextData,
    super.key,
  });

  final String postId;
  final String authorUsername;

  /// Notification deep link: scroll to and pulse this comment on load.
  final String? initialCommentId;

  /// Notification deep link: pulse the post card on open (~1.5s fade).
  final bool highlightPost;

  /// Pre-fetched `/posts/:id/context` payload from the navigator.
  final PostContextData? contextData;

  @override
  ConsumerState<PostDetailPage> createState() => _PostDetailPageState();
}

class _PostDetailPageState extends ConsumerState<PostDetailPage> {
  final _comment = TextEditingController();
  final _scrollController = ScrollController();
  bool _submitting = false;
  _CommentAttachment? _attachment;

  /// Server-created comments shown immediately (deduped against the
  /// refetched list by id) so a slow refresh never hides what was posted.
  final List<PostComment> _pendingComments = [];

  final Map<String, GlobalKey> _commentKeys = <String, GlobalKey>{};
  Timer? _postHighlightTimer;
  Timer? _commentHighlightTimer;
  bool _postHighlight = false;
  String? _highlightCommentId;
  bool _focusScheduled = false;

  String? get _targetCommentId =>
      widget.initialCommentId ?? widget.contextData?.comment?.id;

  bool get _contextUnavailable {
    final data = widget.contextData;
    if (data == null) return false;
    return data.unavailable || data.comment == null;
  }

  GlobalKey _commentKey(String commentId) =>
      _commentKeys.putIfAbsent(commentId, GlobalKey.new);

  @override
  void initState() {
    super.initState();
    _postHighlight = widget.highlightPost;
    if (_postHighlight) {
      _postHighlightTimer = Timer(const Duration(milliseconds: 1500), () {
        if (mounted) setState(() => _postHighlight = false);
      });
    }
  }

  /// Scrolls the deep-linked comment into view and pulses it briefly.
  /// The (flat) comment list renders every comment, so a nested reply
  /// target is always present once [comments] has loaded.
  void _scheduleFocusVisibility(List<PostComment> comments) {
    final targetId = _targetCommentId;
    if (targetId == null || targetId.isEmpty || _focusScheduled) return;
    if (!comments.any((c) => c.id == targetId)) return;
    _focusScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctx = _commentKeys[targetId]?.currentContext;
      if (ctx != null) {
        unawaited(Scrollable.ensureVisible(
          ctx,
          duration: const Duration(milliseconds: 400),
          curve: Curves.easeOut,
          alignment: 0.25,
        ));
      }
      setState(() => _highlightCommentId = targetId);
      _commentHighlightTimer?.cancel();
      _commentHighlightTimer = Timer(const Duration(milliseconds: 1500), () {
        if (mounted) setState(() => _highlightCommentId = null);
      });
    });
  }

  @override
  void dispose() {
    _postHighlightTimer?.cancel();
    _commentHighlightTimer?.cancel();
    _comment.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _editComment(PostComment comment) async {
    final edited = await showTextEditDialog(
      context,
      title: 'Edit comment',
      initial: comment.content,
      hint: 'Comment',
    );
    if (edited == null || !mounted) return;
    try {
      await ref
          .read(exploreFeedNotifierProvider.notifier)
          .editComment(widget.postId, comment.id, edited);
      if (mounted) _scrollToComments();
    } on Object catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not edit comment: $e')),
        );
      }
    }
  }

  Future<void> _deleteComment(PostComment comment) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete comment?'),
        content: const Text('This permanently deletes your comment.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _pendingComments.removeWhere((c) => c.id == comment.id));
    try {
      await ref
          .read(exploreFeedNotifierProvider.notifier)
          .deleteComment(widget.postId, comment.id);
    } on Object catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not delete comment: $e')),
        );
      }
    }
  }

  void _scrollToComments() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      _scrollController.animateTo(
        _scrollController.position.maxScrollExtent,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
      );
    });
  }

  Future<void> _pickImage({required bool gif}) async {
    try {
      final media = await pickLocalImage();
      if (media == null || !mounted) return;
      setState(() => _attachment = _CommentAttachment(
            name: media.name,
            mediaType: gif || media.dataUri.startsWith('data:image/gif')
                ? 'gif'
                : 'image',
            dataUri: media.dataUri,
          ));
    } on Object catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not attach image: $e')),
        );
      }
    }
  }

  Future<void> _pickGifUrl() async {
    final controller = TextEditingController();
    final url = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Paste GIF / image URL'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: 'https://…/animation.gif',
          ),
          onSubmitted: (v) => Navigator.of(dialogContext).pop(v.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.of(dialogContext).pop(controller.text.trim()),
            child: const Text('Attach'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (url == null || url.isEmpty || !mounted) return;
    final uri = Uri.tryParse(url);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter a valid http(s) media URL.')),
      );
      return;
    }
    setState(() => _attachment = _CommentAttachment(
          name: uri.pathSegments.isEmpty ? 'GIF' : uri.pathSegments.last,
          mediaType: url.toLowerCase().contains('.gif') ? 'gif' : 'image',
          remoteUrl: url,
        ));
  }

  Future<void> _pickFile() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        allowMultiple: false,
        withData: true,
      );
      if (result == null || result.files.isEmpty || !mounted) return;
      final file = result.files.first;
      final bytes = file.bytes;
      if (bytes == null || bytes.isEmpty) {
        throw const LocalMediaException('Could not read this file.');
      }
      if (bytes.length > 4 * 1024 * 1024) {
        throw const LocalMediaException('File is larger than 4 MB.');
      }
      final ext = (file.extension ?? '').toLowerCase();
      setState(() => _attachment = _CommentAttachment(
            name: file.name,
            mediaType: 'file',
            fileBase64: base64Encode(bytes),
            contentType: _contentTypeForExtension(ext),
          ));
    } on Object catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not attach file: $e')),
        );
      }
    }
  }

  Future<void> _submitComment() async {
    final text = _comment.text.trim();
    final attachment = _attachment;
    if ((text.isEmpty && attachment == null) || _submitting) return;
    setState(() => _submitting = true);
    try {
      String? mediaUrl;
      String? mediaType;
      String? mediaName;
      if (attachment != null) {
        mediaType = attachment.mediaType;
        mediaName = attachment.name;
        if (attachment.remoteUrl != null) {
          mediaUrl = attachment.remoteUrl;
        } else if (attachment.dataUri != null) {
          final uri = attachment.dataUri!;
          final mime = uri.startsWith('data:')
              ? uri.substring(5, uri.indexOf(';'))
              : 'image/jpeg';
          final b64 =
              uri.contains(',') ? uri.substring(uri.indexOf(',') + 1) : uri;
          mediaUrl =
              await ref.read(exploreFeedNotifierProvider.notifier).uploadMedia(
                    dataBase64: b64,
                    contentType: mime,
                    fileName: attachment.name,
                  );
        } else if (attachment.fileBase64 != null) {
          mediaUrl =
              await ref.read(exploreFeedNotifierProvider.notifier).uploadMedia(
                    dataBase64: attachment.fileBase64!,
                    contentType:
                        attachment.contentType ?? 'application/octet-stream',
                    fileName: attachment.name,
                  );
        }
      }
      final created =
          await ref.read(exploreFeedNotifierProvider.notifier).addComment(
                widget.postId,
                text,
                mediaUrl: mediaUrl,
                mediaType: mediaType,
                mediaName: mediaName,
              );
      if (mounted) {
        _comment.clear();
        setState(() => _attachment = null);
        if (created != null &&
            !_pendingComments.any((c) => c.id == created.id)) {
          setState(() => _pendingComments.add(created));
        }
        // Bring the new comment into view (it sits below the post card).
        _scrollToComments();
        Future<void>.delayed(const Duration(milliseconds: 450)).then((_) {
          if (mounted) _scrollToComments();
        });
      }
    } on Object catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not post comment: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    final postAsync = ref.watch(postDetailProvider(widget.postId));
    final commentsAsync = ref.watch(postCommentsProvider(widget.postId));
    final feed = ref.watch(exploreFeedNotifierProvider);

    final localPost = feed.posts
        .where((p) => p.id == widget.postId)
        .cast<ExplorePost?>()
        .firstOrNull;

    return Scaffold(
      backgroundColor: colors.bgCanvas,
      appBar: AppBar(
        title: const Text('Post'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          tooltip: 'Back',
          onPressed: () => context.pop(),
        ),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: AppSpacing.feedMaxWidth),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: pagePadding(context),
              vertical: AppSpacing.lg,
            ),
            // Render instantly from the in-memory feed post when available;
            // only block on the network when the post isn't cached locally.
            child: (() {
              final post = localPost ?? postAsync.valueOrNull;
              if (post == null) {
                if (_contextUnavailable) {
                  return const _UnavailableBanner();
                }
                return postAsync.when(
                  loading: () =>
                      const Center(child: CircularProgressIndicator()),
                  error: (error, stack) =>
                      _ErrorState(message: error.toString()),
                  data: (_) =>
                      const _ErrorState(message: 'This post was not found.'),
                );
              }
              return Column(
                children: [
                  Expanded(
                    child: ListView(
                      controller: _scrollController,
                      children: [
                        if (_contextUnavailable) const _UnavailableBanner(),
                        PostCard(
                          post: post,
                          expanded: true,
                          highlightPost: _postHighlight,
                          onLike: () => ref
                              .read(exploreFeedNotifierProvider.notifier)
                              .toggleLike(post.id),
                          onComment: () {},
                          onSave: () async {
                            await toggleSavePost(context, ref, post.id);
                            ref.invalidate(postDetailProvider(widget.postId));
                          },
                          onEdit: post.isAuthoredBy(
                                  userId: ref
                                      .read(authNotifierProvider)
                                      .user
                                      ?.githubId
                                      .toString(),
                                  login: ref
                                          .read(authNotifierProvider)
                                          .user
                                          ?.username ??
                                      '')
                              ? () => promptEditPost(context, ref, post)
                              : null,
                          onDelete: post.isAuthoredBy(
                                  userId: ref
                                      .read(authNotifierProvider)
                                      .user
                                      ?.githubId
                                      .toString(),
                                  login: ref
                                          .read(authNotifierProvider)
                                          .user
                                          ?.username ??
                                      '')
                              ? () async {
                                  try {
                                    await ref
                                        .read(exploreFeedNotifierProvider
                                            .notifier)
                                        .deletePost(post.id);
                                    if (context.mounted) context.pop();
                                  } on Object catch (e) {
                                    if (context.mounted) {
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                        SnackBar(
                                            content: Text(
                                                'Could not delete post: ${describeApiError(e)}')),
                                      );
                                    }
                                  }
                                }
                              : null,
                        ),
                        const SizedBox(height: AppSpacing.lg),
                        Text(
                          'Comments',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: AppSpacing.md),
                        // Never blank the list while refreshing: keep
                        // showing loaded comments (+ just-posted ones)
                        // until the refetch lands.
                        Builder(builder: (context) {
                          final serverComments = commentsAsync.valueOrNull ??
                              const <PostComment>[];
                          final contextComment = widget.contextData?.comment;
                          final merged = <PostComment>[
                            ...serverComments,
                            if (contextComment != null &&
                                !serverComments
                                    .any((c) => c.id == contextComment.id))
                              contextComment,
                            for (final pending in _pendingComments)
                              if (!serverComments
                                  .any((c) => c.id == pending.id))
                                pending,
                          ];
                          _scheduleFocusVisibility(merged);
                          if (merged.isEmpty && commentsAsync.isLoading) {
                            return const Padding(
                              padding: EdgeInsets.all(AppSpacing.xl),
                              child: Center(child: CircularProgressIndicator()),
                            );
                          }
                          if (merged.isEmpty && commentsAsync.hasError) {
                            return _ErrorState(
                                message: commentsAsync.error.toString());
                          }
                          if (merged.isEmpty) {
                            return _EmptyComments(colors: colors);
                          }
                          final currentUsername =
                              ref.read(authNotifierProvider).user?.username ??
                                  '';
                          return Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              for (final comment in merged)
                                _CommentTile(
                                  key: _commentKey(comment.id),
                                  comment: comment,
                                  colors: colors,
                                  highlighted:
                                      _highlightCommentId == comment.id,
                                  isOwn:
                                      comment.authorUsername == currentUsername,
                                  onEdit:
                                      comment.authorUsername == currentUsername
                                          ? () => _editComment(comment)
                                          : null,
                                  onDelete:
                                      comment.authorUsername == currentUsername
                                          ? () => _deleteComment(comment)
                                          : null,
                                ),
                            ],
                          );
                        }),
                      ],
                    ),
                  ),
                  const SizedBox(height: AppSpacing.md),
                  _CommentComposer(
                    controller: _comment,
                    submitting: _submitting,
                    onSend: _submitComment,
                    colors: colors,
                    attachment: _attachment,
                    onPickImage: () => unawaited(_pickImage(gif: false)),
                    onPickGif: () => unawaited(_pickImage(gif: true)),
                    onPasteGifUrl: () => unawaited(_pickGifUrl()),
                    onPickFile: () => unawaited(_pickFile()),
                    onRemoveAttachment: () =>
                        setState(() => _attachment = null),
                  ),
                ],
              );
            })(),
          ),
        ),
      ),
    );
  }
}

class _EmptyComments extends StatelessWidget {
  const _EmptyComments({required this.colors});
  final AppColors colors;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.xl),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.chat_outlined, size: 40, color: colors.borderSubtle),
              const SizedBox(height: AppSpacing.md),
              Text('No comments yet',
                  style: Theme.of(context).textTheme.bodyMedium),
              const SizedBox(height: AppSpacing.xs),
              Text('Start the conversation below.',
                  style: Theme.of(context).textTheme.bodySmall),
            ],
          ),
        ),
      );
}

class _UnavailableBanner extends StatelessWidget {
  const _UnavailableBanner();

  @override
  Widget build(BuildContext context) => const Padding(
        padding: EdgeInsets.all(AppSpacing.lg),
        child: Center(
          child: Text(
            'This post or comment is no longer available',
            textAlign: TextAlign.center,
            style: TextStyle(color: Color(0xFF5CAEFF)),
          ),
        ),
      );
}

class _CommentTile extends StatelessWidget {
  const _CommentTile({
    super.key,
    required this.comment,
    required this.colors,
    this.isOwn = false,
    this.highlighted = false,
    this.onEdit,
    this.onDelete,
  });

  final PostComment comment;
  final AppColors colors;
  final bool isOwn;

  /// Deep-link pulse: `#5CAEFF` border while the target fades in.
  final bool highlighted;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) => AnimatedContainer(
        duration: const Duration(milliseconds: 1500),
        margin: const EdgeInsets.only(bottom: AppSpacing.sm),
        padding: const EdgeInsets.all(AppSpacing.md),
        decoration: BoxDecoration(
          color: colors.bgSurface,
          borderRadius: BorderRadius.circular(AppSpacing.inputRadius),
          border: Border.all(
            color: highlighted ? const Color(0xFF5CAEFF) : colors.borderSubtle,
            width: highlighted ? 1.5 : 1,
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            GithubAvatar(
              username: comment.authorUsername,
              radius: 16,
              backgroundColor: colors.bgElevated,
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text('@${comment.authorUsername}',
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.titleSmall),
                      ),
                      Text(
                        '${DateTime.now().difference(comment.createdAt).inMinutes}m',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      if (onEdit != null)
                        IconButton(
                          tooltip: 'Edit comment',
                          icon: Icon(Icons.edit_outlined,
                              size: 16, color: colors.textSecondary),
                          onPressed: onEdit,
                        ),
                      if (onDelete != null)
                        IconButton(
                          tooltip: 'Delete comment',
                          icon: Icon(Icons.delete_outline,
                              size: 16, color: colors.dangerRed),
                          onPressed: onDelete,
                        ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  MentionText(
                    key: ValueKey('${comment.id}:${comment.content}'),
                    content: comment.content,
                    mentionColor: colors.accentBlue,
                    style: Theme.of(context).textTheme.bodyMedium,
                    onMentionTap: (username) => context
                        .go('/messages/chat/${Uri.encodeComponent(username)}'),
                  ),
                  if (comment.hasImageMedia) ...[
                    const SizedBox(height: AppSpacing.sm),
                    GestureDetector(
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => FullScreenMediaViewer(
                            media: <PostMediaItem>[
                              PostMediaItem(
                                url: comment.mediaUrl!,
                                type: comment.mediaType == 'gif'
                                    ? 'gif'
                                    : 'image',
                              ),
                            ],
                          ),
                        ),
                      ),
                      child: ClipRRect(
                        borderRadius:
                            BorderRadius.circular(AppSpacing.inputRadius),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxHeight: 220),
                          child: LocalMediaImage(
                            source: resolveServerMediaUrl(comment.mediaUrl!),
                            width: 800,
                            height: 220,
                            fit: BoxFit.contain,
                          ),
                        ),
                      ),
                    ),
                  ],
                  if (comment.hasFileMedia) ...[
                    const SizedBox(height: AppSpacing.sm),
                    InkWell(
                      onTap: () {
                        final uri = Uri.tryParse(
                            resolveServerMediaUrl(comment.mediaUrl!));
                        if (uri != null) {
                          unawaited(launchUrl(uri,
                              mode: LaunchMode.externalApplication));
                        }
                      },
                      borderRadius:
                          BorderRadius.circular(AppSpacing.inputRadius),
                      child: Container(
                        padding: const EdgeInsets.all(AppSpacing.sm),
                        decoration: BoxDecoration(
                          color: colors.bgElevated,
                          borderRadius:
                              BorderRadius.circular(AppSpacing.inputRadius),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.insert_drive_file_outlined,
                                size: 18, color: colors.accentBlue),
                            const SizedBox(width: AppSpacing.sm),
                            Flexible(
                              child: Text(
                                comment.mediaName ??
                                    comment.mediaUrl!.split('/').lastOrNull ??
                                    'Attachment',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: colors.accentBlue,
                                  decoration: TextDecoration.underline,
                                ),
                              ),
                            ),
                            const SizedBox(width: AppSpacing.xs),
                            Icon(Icons.open_in_new,
                                size: 14, color: colors.textSecondary),
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      );
}

class _CommentComposer extends StatelessWidget {
  const _CommentComposer({
    required this.controller,
    required this.submitting,
    required this.onSend,
    required this.colors,
    this.attachment,
    this.onPickImage,
    this.onPickGif,
    this.onPasteGifUrl,
    this.onPickFile,
    this.onRemoveAttachment,
  });

  final TextEditingController controller;
  final bool submitting;
  final VoidCallback onSend;
  final AppColors colors;
  final _CommentAttachment? attachment;
  final VoidCallback? onPickImage;
  final VoidCallback? onPickGif;
  final VoidCallback? onPasteGifUrl;
  final VoidCallback? onPickFile;
  final VoidCallback? onRemoveAttachment;

  @override
  Widget build(BuildContext context) => Container(
        decoration: BoxDecoration(
          color: colors.bgSurface,
          borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
          border: Border.all(color: colors.borderSubtle),
        ),
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (attachment != null) ...[
              _AttachmentPreview(
                attachment: attachment!,
                colors: colors,
                onRemove: onRemoveAttachment,
              ),
              const SizedBox(height: AppSpacing.sm),
            ],
            // Attachment actions on their own row so the text field keeps
            // its full width (squeezing it overflows SuggestionField).
            Row(
              children: [
                IconButton(
                  tooltip: 'Attach photo',
                  icon: const Icon(Icons.image_outlined, size: 20),
                  onPressed: submitting ? null : onPickImage,
                ),
                IconButton(
                  tooltip: 'Attach GIF',
                  icon: const Icon(Icons.gif_outlined, size: 20),
                  onPressed: submitting ? null : onPickGif,
                ),
                IconButton(
                  tooltip: 'Paste GIF URL',
                  icon: const Icon(Icons.link, size: 20),
                  onPressed: submitting ? null : onPasteGifUrl,
                ),
                IconButton(
                  tooltip: 'Attach file',
                  icon: const Icon(Icons.attach_file, size: 20),
                  onPressed: submitting ? null : onPickFile,
                ),
              ],
            ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: SuggestionField(
                    controller: controller,
                    minLines: 1,
                    maxLines: 4,
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) => onSend(),
                    decoration: const InputDecoration(
                      hintText: 'Add a comment... @mention',
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Builder(
                  builder: (context) {
                    final theme = Theme.of(context);
                    final fg = theme.brightness == Brightness.dark
                        ? Colors.black
                        : Colors.white;
                    final disabledFg = theme.brightness == Brightness.dark
                        ? Colors.black54
                        : Colors.white70;
                    return IconButton.filled(
                      tooltip: 'Post comment',
                      style: IconButton.styleFrom(
                        backgroundColor: theme.colorScheme.primary,
                        foregroundColor: fg,
                        disabledBackgroundColor:
                            theme.colorScheme.primary.withValues(alpha: 0.38),
                        disabledForegroundColor: disabledFg,
                      ),
                      icon: submitting
                          ? SizedBox.square(
                              dimension: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: fg,
                              ),
                            )
                          : const Icon(Icons.send, size: 18),
                      onPressed: submitting ? null : onSend,
                    );
                  },
                ),
              ],
            ),
          ],
        ),
      );
}

class _AttachmentPreview extends StatelessWidget {
  const _AttachmentPreview({
    required this.attachment,
    required this.colors,
    this.onRemove,
  });

  final _CommentAttachment attachment;
  final AppColors colors;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final isImage = attachment.previewSource.isNotEmpty;
    return Container(
      padding: const EdgeInsets.all(AppSpacing.sm),
      decoration: BoxDecoration(
        color: colors.bgElevated,
        borderRadius: BorderRadius.circular(AppSpacing.inputRadius),
      ),
      child: Row(
        children: [
          if (isImage)
            SizedBox(
              width: 44,
              height: 44,
              child: LocalMediaImage(
                source: attachment.previewSource,
                width: 44,
                height: 44,
                fit: BoxFit.cover,
              ),
            )
          else
            Icon(Icons.insert_drive_file_outlined,
                size: 28, color: colors.textSecondary),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              attachment.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: colors.textPrimary),
            ),
          ),
          IconButton(
            tooltip: 'Remove attachment',
            icon: const Icon(Icons.close, size: 16),
            onPressed: onRemove,
          ),
        ],
      ),
    );
  }
}

class _ErrorState extends StatelessWidget {
  const _ErrorState({required this.message});
  final String message;

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: Text(
            message,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium,
          ),
        ),
      );
}
