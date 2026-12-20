// apps/client/lib/features/chat/widgets/chat_pane.dart
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/deep_links/github_deep_links.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/chat_links.dart';
import '../../../core/utils/local_media.dart';
import '../../../core/utils/pq_fingerprint.dart';
import '../../../core/widgets/edit_text_dialog.dart';
import '../../../core/widgets/github_avatar.dart';
import '../../../core/widgets/local_media_image.dart';
import '../../../core/widgets/message_body.dart';
import '../../../core/widgets/suggestion_field.dart';
import '../../../data/database/app_database.dart';
import '../../../engines/transport/hybrid_transport_engine.dart'
    show headerStatusText;
import '../../../features/auth/models/user.dart';
import '../../call/widgets/call_confirm_sheet.dart';
import '../../di/feature_providers.dart';
import '../../di/message_providers.dart';
import '../../di/providers.dart';
import '../../group_chat/screens/group_camera_screen.dart';
import '../../group_chat/widgets/group_gif_picker.dart';
import '../../di/pq_providers.dart';
import '../../privacy/chat_privacy_sheet.dart';
import '../../profile/widgets/chat_status_sheet.dart';
import '../../profile/widgets/user_profile_sheet.dart';
import '../chat_prefs.dart';
import '../scheduled_message_service.dart' show ScheduledMessageService;
import '../swipe_to_reply.dart';
import 'chat_media_sheet.dart';
import 'link_preview_card.dart';
import 'multi_media_staging.dart';
import 'scheduled_messages_ui.dart';
import 'select_text_sheet.dart';
import 'typing_bubble.dart';
import 'voice_note_widgets.dart';

/// Shared chat surface used by the standalone route and desktop master-detail
/// pane. Messages and delivery state come from the Drift-backed repository.
class ChatPane extends ConsumerStatefulWidget {
  const ChatPane({
    super.key,
    required this.username,
    this.embedded = false,
  });

  final String username;
  final bool embedded;

  @override
  ConsumerState<ChatPane> createState() => _ChatPaneState();
}

class _ChatPaneState extends ConsumerState<ChatPane> {
  final _controller = TextEditingController();
  final _scrollController = ScrollController();
  final _searchController = TextEditingController();
  final Map<String, GlobalKey> _messageKeys = <String, GlobalKey>{};
  final TypingIndicatorTracker _typingTracker = TypingIndicatorTracker();
  LocalMedia? _pendingMedia;
  final List<LocalMedia> _pendingMediaList = <LocalMedia>[];
  DbMessage? _replyTo;
  bool _showSearch = false;
  String _searchQuery = '';
  bool _pruneScheduled = false;
  Timer? _deltaTimer;
  StreamSubscription<Map<String, dynamic>>? _socketSub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_flushAndPoll());
      // Fallback delta poll while this chat is open (mobile carrier
      // WebSocket drops): deduped by server id in the repository.
      _deltaTimer = Timer.periodic(
        const Duration(milliseconds: 2500),
        (_) => unawaited(_pollDelta()),
      );
      try {
        _socketSub = ref.read(realtimeSocketProvider).events.listen((event) {
          final type = (event['type'] ?? '').toString();
          if (type == 'message.new' || type == 'message.status') {
            unawaited(_pollDelta());
          }
          if (type.contains('typing')) {
            final sender = (event['from'] ??
                    event['sender'] ??
                    event['username'] ??
                    widget.username)
                .toString();
            if (sender.toLowerCase() == widget.username.trim().toLowerCase()) {
              _typingTracker.markTyping(id: sender, name: sender);
            }
          }
        });
      } on Object catch (_) {
        // Socket unavailable (tests/native-less): delta poll still runs.
      }
    });
  }

  Future<void> _flushAndPoll() async {
    final repo = ref.read(chatRepositoryProvider).valueOrNull;
    if (repo == null) return;
    try {
      // Refresh the peer's encryption key bundle on chat open so a peer
      // who finished signing in (or rotated keys) is never stuck behind a
      // stale cached record that made sends queue as 'sent · awaiting'.
      evictPeerCache(widget.username);
      ref.invalidate(peerProvider(widget.username));
      unawaited(ref
          .read(peerProvider(widget.username).future)
          .then((_) {}, onError: (Object _) {}));
      try {
        await ref.read(dioClientProvider).get<dynamic>(
              '/keys/${Uri.encodeComponent(widget.username)}',
            );
      } on Object catch (_) {
        // peerProvider's /users fetch above is the fallback source.
      }
      await repo.flushOutgoing(force: true);
      await repo.pollConversationDelta(widget.username);
    } on Object catch (_) {
      // Next periodic tick retries.
    }
  }

  Future<void> _pollDelta() async {
    final repo = ref.read(chatRepositoryProvider).valueOrNull;
    if (repo == null) return;
    try {
      await repo.pollConversationDelta(widget.username);
    } on Object catch (_) {
      // Transient network failure: next tick retries.
    }
  }

  @override
  void dispose() {
    _typingTracker.dispose();
    _deltaTimer?.cancel();
    _socketSub?.cancel();
    _controller.dispose();
    _scrollController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  GlobalKey _keyFor(String id) =>
      _messageKeys.putIfAbsent(id, () => GlobalKey());

  List<LocalMedia> get _stagedMedia => _pendingMediaList.isNotEmpty
      ? List<LocalMedia>.unmodifiable(_pendingMediaList)
      : (_pendingMedia == null
          ? const <LocalMedia>[]
          : <LocalMedia>[_pendingMedia!]);

  String _outgoingContent(String text, List<LocalMedia> medias) {
    if (medias.isEmpty) return text;
    final uris = medias.map((m) => m.dataUri).join('\n');
    return text.isEmpty ? uris : '$text\n$uris';
  }

  void _clearComposerMedia() {
    _pendingMedia = null;
    _pendingMediaList.clear();
  }

  Future<void> _send() async {
    final text = _controller.text.trim();
    final medias = _stagedMedia;
    if (text.isEmpty && medias.isEmpty) return;
    final content = _outgoingContent(text, medias);
    final reply = _replyTo;
    // Clear the composer immediately so the field never keeps stale text
    // while the send/flush is in flight (even if the transport fails).
    _controller.clear();
    if (mounted) {
      setState(() {
        _clearComposerMedia();
        _replyTo = null;
      });
    }
    final repo = ref.read(chatRepositoryProvider).valueOrNull;
    if (repo == null) {
      _error('Sign in before sending messages');
      return;
    }
    try {
      await repo.send(
        recipientUsername: widget.username,
        content: content,
        replyToClientId: reply == null ? null : _visibleId(reply),
        replyToSender: reply == null
            ? null
            : reply.role == 'sender'
                ? (ref.read(authNotifierProvider).user?.username ?? 'You')
                : widget.username,
        replyToSnippet: reply == null ? null : _snippetOf(reply.content),
      );
    } on Object catch (e) {
      _error('Could not queue message: $e');
    }
  }

  /// Long-press Send: schedule the current composer content via the
  /// foreground [ScheduledMessageService] (sends when the app is open
  /// or reconnects — see [kScheduledMessageNotice]).
  Future<void> _scheduleCurrent() async {
    final text = _controller.text.trim();
    final medias = _stagedMedia;
    if (text.isEmpty && medias.isEmpty) {
      _error('Write a message first, then long-press Send to schedule it.');
      return;
    }
    final when = await showScheduleMessagePicker(context);
    if (when == null || !mounted) return;
    final service = ref.read(scheduledMessageServiceProvider).valueOrNull;
    if (service == null) {
      _error('Scheduling is not available yet.');
      return;
    }
    service.schedule(
      conversationType: 'dm',
      conversationId: widget.username,
      body: _outgoingContent(text, medias),
      scheduledFor: when,
      localMediaPaths:
          medias.isEmpty ? null : medias.map((m) => m.dataUri).toList(),
    );
    _controller.clear();
    setState(() {
      _clearComposerMedia();
      _replyTo = null;
    });
    _error('Scheduled for later');
  }

  Future<void> _showScheduledSheet(ScheduledMessageService service) {
    return showScheduledMessagesSheet(
      context,
      service,
      conversationType: 'dm',
      conversationId: widget.username,
      onChanged: () {
        if (mounted) setState(() {});
      },
    );
  }

  /// Id the peer knows this message by (own client id, or the sender
  /// client id embedded in an incoming row's wire marker).
  static String _visibleId(DbMessage m) => m.role == 'sender'
      ? m.clientMessageId
      : (m.senderClientId ?? m.clientMessageId);

  static String _snippetOf(String content) {
    final mediaAt = content.indexOf('\ndata:image');
    final text = mediaAt >= 0 ? content.substring(0, mediaAt) : content;
    final oneLine = text.replaceAll('\n', ' ').trim();
    return oneLine.length > 120 ? oneLine.substring(0, 120) : oneLine;
  }

  Future<void> _showEditDialog(DbMessage message) async {
    final mediaAt = message.content.indexOf('\ndata:image');
    final mediaSuffix = mediaAt >= 0 ? message.content.substring(mediaAt) : '';
    final head =
        mediaAt >= 0 ? message.content.substring(0, mediaAt) : message.content;
    final edited = await showEditTextDialog(
      context,
      title: 'Edit message',
      initial: head,
      hint: 'Message',
    );
    if (edited == null || edited.isEmpty || !mounted) return;
    final repo = ref.read(chatRepositoryProvider).valueOrNull;
    if (repo == null) {
      _error('Sign in before editing messages');
      return;
    }
    await repo.editMessage(message.clientMessageId, '$edited$mediaSuffix');
  }

  Future<void> _pickMedia() async {
    try {
      final media = await pickLocalImage();
      if (media == null || !mounted) return;
      if (_pendingMediaList.length >= kMaxMultiMediaItems) {
        _error('You can attach up to $kMaxMultiMediaItems items.');
        return;
      }
      setState(() {
        _pendingMediaList.add(media);
        _pendingMedia = media;
      });
    } on Object catch (e) {
      _error(e.toString());
    }
  }

  void _openCamera() {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => const GroupCameraScreen(),
    ));
  }

  Future<void> _openAttachmentSheet() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('Camera'),
              onTap: () => Navigator.of(sheetContext).pop('camera'),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Gallery'),
              onTap: () => Navigator.of(sheetContext).pop('gallery'),
            ),
            ListTile(
              leading: const Icon(Icons.gif_box_outlined),
              title: const Text('GIF'),
              onTap: () => Navigator.of(sheetContext).pop('gif'),
            ),
            ListTile(
              leading: const Icon(Icons.attach_file_outlined),
              title: const Text('File'),
              onTap: () => Navigator.of(sheetContext).pop('file'),
            ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    switch (choice) {
      case 'camera':
        _openCamera();
      case 'gallery':
        await _pickMedia();
      case 'gif':
        await _pickGifFromServer();
      case 'file':
        _error('File attachment is not available yet.');
    }
  }

  Future<void> _pickGifFromServer() async {
    try {
      final response = await ref.read(dioClientProvider).get<dynamic>(
        '/gifs/search',
        queryParameters: const {'q': ''},
      );
      final data = response.data;
      final enabled = data is Map && data['enabled'] == true;
      if (!enabled) {
        _error('GIF provider is not configured on this server.');
        return;
      }
      if (!mounted) return;
      final picked = await showGroupGifPickerSheet(
        context,
        gifSearchEnabled: true,
        gifSearcher: (query) async {
          final res = await ref.read(dioClientProvider).get<dynamic>(
            '/gifs/search',
            queryParameters: {'q': query},
          );
          final map = res.data;
          if (map is Map && map['items'] is List) {
            return (map['items'] as List)
                .whereType<Map>()
                .map((e) => (e['url'] ?? '').toString())
                .where((e) => e.isNotEmpty)
                .toList();
          }
          return const <String>[];
        },
      );
      if (picked?.url != null && picked!.url!.isNotEmpty && mounted) {
        setState(() {
          _clearComposerMedia();
          _controller.text = _controller.text.isEmpty
              ? picked.url!
              : '${_controller.text.trim()} ${picked.url!}';
        });
      }
    } on Object catch (_) {
      _error('GIF provider is not configured on this server.');
    }
  }

  void _error(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    final user = ref.watch(authNotifierProvider).user;
    final connectivity = ref.watch(connectivityProvider).valueOrNull ??
        const ConnectivityState();
    final peer = ref.watch(peerProvider(widget.username)).value;
    final allMessages =
        ref.watch(conversationMessagesProvider(widget.username)).valueOrNull ??
            <DbMessage>[];
    final prefs = ref.watch(chatPrefsProvider(widget.username));
    final peerStatus =
        ref.watch(peerChatStatusProvider(widget.username)).valueOrNull;

    // Disappearing messages: prune expired rows once per chat open.
    if (!_pruneScheduled) {
      _pruneScheduled = true;
      if (prefs.disappearingHours > 0) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          final repo = ref.read(chatRepositoryProvider).valueOrNull;
          if (repo == null) return;
          final cutoff = DateTime.now()
              .subtract(Duration(hours: prefs.disappearingHours))
              .microsecondsSinceEpoch;
          unawaited(repo.expireMessages(widget.username, cutoff));
        });
      }
    }

    final messages = _searchQuery.isEmpty
        ? allMessages
        : allMessages
            .where((m) => m.content.toLowerCase().contains(_searchQuery))
            .toList();

    final content = Column(
      children: [
        _header(context, colors, _peerIsOnline(peer), connectivity.error, peer,
            prefs, peerStatus),
        Divider(height: 1, color: colors.borderSubtle),
        if (prefs.hasPinnedMessage) _pinnedBanner(context, colors, prefs),
        if (_showSearch) _searchBar(context, colors),
        Expanded(
          child: Stack(
            children: [
              if (prefs.theme.wallpaper > 0)
                Positioned.fill(
                  child: _WallpaperPainterWidget(
                    pattern: prefs.theme.wallpaper,
                    color: prefs.theme.accent.withValues(alpha: 0.10),
                  ),
                ),
              messages.isEmpty
                  ? _emptyConversation(context, colors)
                  : ListView.builder(
                      controller: _scrollController,
                      padding: const EdgeInsets.all(AppSpacing.lg),
                      itemCount: messages.length,
                      itemBuilder: (context, index) => _bubble(
                        context,
                        colors,
                        messages[index],
                        prefs,
                        tight: index > 0 &&
                            messages[index - 1].role == messages[index].role,
                      ),
                    ),
            ],
          ),
        ),
        ListenableBuilder(
          listenable: _typingTracker,
          builder: (context, _) {
            final typing = _typingTracker.active.where(
              (p) =>
                  p.id.trim().toLowerCase() ==
                  widget.username.trim().toLowerCase(),
            );
            if (typing.isEmpty) return const SizedBox.shrink();
            return Padding(
              padding: const EdgeInsets.only(left: AppSpacing.md),
              child: TypingBubble(
                senderName: typing.first.name,
                showAvatar: true,
              ),
            );
          },
        ),
        _composer(context, colors, user?.username ?? ''),
      ],
    );

    if (widget.embedded) return content;
    return Scaffold(
      backgroundColor: colors.bgCanvas,
      body: SafeArea(child: content),
    );
  }

  static final RegExp _mediaUriPattern =
      RegExp(r'data:image/[A-Za-z0-9.+-]+;base64,[A-Za-z0-9+/=]+');

  bool _isCaptionlessMedia(String content) {
    if (!_mediaUriPattern.hasMatch(content)) return false;
    return content.replaceAll(_mediaUriPattern, '').trim().isEmpty;
  }

  static final RegExp _voiceMarkerPattern = RegExp(r'voice-note:(\d+)');
  static final RegExp _audioPathPattern =
      RegExp(r'\S+\.(m4a|aac|opus|mp3|wav|ogg)\b', caseSensitive: false);

  /// Voice-note attachments arrive as `data:audio/...` payloads, an
  /// audio file path, or a `voice-note:<seconds>` marker. Returns the
  /// marker duration when present (0 when the sender sent none).
  Duration? _voiceDurationOf(String content) {
    final marker = _voiceMarkerPattern.firstMatch(content);
    if (marker != null) {
      return Duration(seconds: int.tryParse(marker.group(1) ?? '') ?? 0);
    }
    if (content.trim().startsWith('data:audio/') ||
        _audioPathPattern.hasMatch(content)) {
      return Duration.zero;
    }
    return null;
  }

  String? _replyThumbnail(DbMessage message) {
    final target = message.replyToClientId;
    if (target == null || target.isEmpty) return null;
    final all =
        ref.read(conversationMessagesProvider(widget.username)).valueOrNull ??
            const <DbMessage>[];
    for (final m in all) {
      if (m.clientMessageId == target || _visibleId(m) == target) {
        final media = _mediaUriPattern.firstMatch(m.content);
        if (media != null) return media.group(0);
        final urls = findChatUrls(m.content);
        if (urls.isNotEmpty) return urls.first.url;
      }
    }
    return null;
  }

  static String? _firstNonGitHubUrl(String content) {
    for (final match in findChatUrls(content)) {
      if (parseGitHubUrl(match.url) == null) return match.url;
    }
    return null;
  }

  static DateTime _messageDateTime(int raw) {
    if (raw > 100000000000000) {
      return DateTime.fromMicrosecondsSinceEpoch(raw);
    }
    if (raw > 100000000000) return DateTime.fromMillisecondsSinceEpoch(raw);
    return DateTime.fromMicrosecondsSinceEpoch(raw);
  }

  static String _formatMessageTime(int raw) {
    final dt = _messageDateTime(raw).toLocal();
    final hour12 = dt.hour % 12 == 0 ? 12 : dt.hour % 12;
    final minute = dt.minute.toString().padLeft(2, '0');
    final suffix = dt.hour < 12 ? 'am' : 'pm';
    return '$hour12:$minute $suffix';
  }

  Widget _bubble(
    BuildContext context,
    AppColors c,
    DbMessage message,
    ChatPrefs prefs, {
    bool tight = false,
  }) {
    final mine = message.role == 'sender';
    final status = mine ? message.deliveryStatus : '';
    final color = status == 'failed'
        ? c.dangerRed
        : status == 'queued'
            ? Colors.amber
            : status == 'sending'
                ? c.textSecondary
                : c.statusOnline;
    final isPinned = prefs.pinnedMessageId == message.clientMessageId;
    final mediaOnly = _isCaptionlessMedia(message.content);
    final timeText = _formatMessageTime(message.createdAt);
    final mediaMatch = _mediaUriPattern.firstMatch(message.content);
    final replyThumb = _replyThumbnail(message);
    final previewUrl = _firstNonGitHubUrl(message.content);
    final hasPreview = previewUrl != null &&
        ref.watch(linkPreviewProvider(previewUrl)).valueOrNull != null;

    Widget metaRow() => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (mine) ...[
              if (status == 'sent' || status == 'delivered')
                Text(
                  status == 'delivered' ? '✓✓' : '✓',
                  style: TextStyle(fontSize: 11, color: color),
                )
              else
                Icon(
                  status == 'failed'
                      ? Icons.error_outline
                      : status == 'queued'
                          ? Icons.schedule
                          : Icons.check,
                  size: 12,
                  color: color,
                ),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  status == 'failed'
                      ? 'Failed · tap to retry'
                      : status == 'queued'
                          ? 'Queued until @${message.peerUsername ?? widget.username} signs in'
                          : status == 'sending'
                              ? 'Sending…'
                              : status == 'sent'
                                  ? 'Sent · awaiting delivery'
                                  : 'Delivered',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 10, color: color),
                ),
              ),
              if (message.editedAt != null) ...[
                const SizedBox(width: 4),
                Text('edited',
                    style: TextStyle(fontSize: 10, color: c.textSecondary)),
              ],
              const SizedBox(width: 6),
            ],
            Text(
              timeText,
              style: TextStyle(fontSize: 10, color: c.textSecondary),
            ),
          ],
        );

    return SwipeToReply(
      onReply: () => setState(() => _replyTo = message),
      child: Align(
        key: _keyFor(message.clientMessageId),
        alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: GestureDetector(
            onLongPress: () => _showMessageActions(message, prefs),
            onTap: status == 'failed'
                ? () async {
                    final repo = ref.read(chatRepositoryProvider).valueOrNull;
                    await repo?.retry(message.clientMessageId);
                  }
                : null,
            child: Container(
              // Consecutive same-sender lines stack tight (3dp); a turn
              // change breathes (12dp). Captionless media uses a tight 3dp
              // frame with the timestamp overlaid on the image.
              margin: EdgeInsets.only(bottom: tight ? 3 : 12),
              padding: mediaOnly
                  ? const EdgeInsets.all(3)
                  : const EdgeInsets.all(AppSpacing.md),
              decoration: BoxDecoration(
                color: mine
                    ? Color.lerp(c.bgElevated, prefs.theme.accent, 0.22)
                    : c.bgSurface,
                borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
                border: Border.all(
                  color: isPinned
                      ? prefs.theme.accent
                      : colorsForStatus(c, status),
                  width: isPinned ? 2 : 1,
                ),
              ),
              child: mediaOnly
                  ? Stack(
                      children: [
                        ClipRRect(
                          borderRadius:
                              BorderRadius.circular(AppSpacing.inputRadius),
                          child: LocalMediaImage(
                            source: mediaMatch?.group(0) ?? message.content,
                            width: 220,
                            height: 180,
                            fit: BoxFit.contain,
                          ),
                        ),
                        Positioned(
                          right: 6,
                          bottom: 6,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 5, vertical: 2),
                            decoration: BoxDecoration(
                              color: Colors.black54,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              timeText,
                              style: const TextStyle(
                                  color: Colors.white, fontSize: 10),
                            ),
                          ),
                        ),
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (message.replyToSnippet != null &&
                            message.replyToSnippet!.isNotEmpty) ...[
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: AppSpacing.sm,
                              vertical: AppSpacing.xs,
                            ),
                            decoration: BoxDecoration(
                              color: c.bgElevated,
                              borderRadius:
                                  BorderRadius.circular(AppSpacing.xs),
                              border: Border(
                                left: BorderSide(
                                  color: prefs.theme.accent,
                                  width: 3,
                                ),
                              ),
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (replyThumb != null)
                                  Padding(
                                    padding: const EdgeInsets.only(right: 6),
                                    child: ClipRRect(
                                      borderRadius: BorderRadius.circular(4),
                                      child: LocalMediaImage(
                                        source: replyThumb,
                                        width: 40,
                                        height: 40,
                                      ),
                                    ),
                                  ),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        message.replyToSender ?? '',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                          color: prefs.theme.accent,
                                        ),
                                      ),
                                      Text(
                                        message.replyToSnippet!,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: c.textSecondary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: AppSpacing.xs),
                        ],
                        if (_voiceDurationOf(message.content) != null)
                          VoiceNoteTile(
                            duration: _voiceDurationOf(message.content)!,
                            waveform: const <double>[],
                          )
                        else
                          MessageBody(
                              content: message.content, color: c.textPrimary),
                        if (hasPreview) ...[
                          const SizedBox(height: AppSpacing.sm),
                          LinkPreviewCard(url: previewUrl),
                        ],
                        if (message.editedAt != null && !mine) ...[
                          const SizedBox(height: 2),
                          Text('edited',
                              style: TextStyle(
                                  fontSize: 10, color: c.textSecondary)),
                        ],
                        const SizedBox(height: 4),
                        metaRow(),
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }

  /// Live USER_HUB presence wins; fall back to the REST peer record.
  bool _peerIsOnline(User? peer) {
    final presence =
        ref.watch(presenceProvider).valueOrNull?[widget.username.toLowerCase()];
    if (presence != null) return presence.online;
    return peer?.online ?? false;
  }

  Color colorsForStatus(AppColors c, String status) =>
      status == 'failed' ? c.dangerRed.withValues(alpha: 0.5) : c.borderSubtle;

  Widget _header(
    BuildContext context,
    AppColors c,
    bool online,
    String? error,
    User? peer,
    ChatPrefs prefs,
    ChatStatus? peerStatus,
  ) =>
      Padding(
        padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.lg, vertical: AppSpacing.md),
        child: Row(
          children: [
            GestureDetector(
              onTap: () => showUserProfile(context, ref, widget.username),
              child: GithubAvatar(
                username: widget.username,
                url: peer?.avatarUrl,
                radius: 20,
                backgroundColor: c.bgElevated,
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '@${widget.username}',
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 2),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color: online ? c.statusOnline : c.statusOffline,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          headerStatusText(online: online, error: error),
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                    ],
                  ),
                  if (peerStatus != null &&
                      peerStatus.badgeText.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            color: peerStatus.dotColor,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            peerStatus.badgeText,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 4),
                  _pqPill(context, peer),
                  // Voice and video call buttons
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton.filledTonal(
                        onPressed: () => unawaited(_startCall(peer, false)),
                        icon: const Icon(Icons.call_outlined, size: 16),
                        tooltip: 'Voice call',
                      ),
                      IconButton.filledTonal(
                        onPressed: () => unawaited(_startCall(peer, true)),
                        icon: const Icon(Icons.videocam_outlined, size: 16),
                        tooltip: 'Video call',
                      ),
                    ],
                  ),
                ],
              ),
            ),
            PopupMenuButton<String>(
              tooltip: 'Chat options',
              icon: const Icon(Icons.more_vert),
              onSelected: (value) => _onOverflowAction(value, prefs),
              itemBuilder: (context) {
                final pinned = ref
                    .watch(pinnedChatsProvider)
                    .contains(widget.username.trim().toLowerCase());
                return <PopupMenuEntry<String>>[
                  const PopupMenuItem(
                      value: 'contact', child: Text('View contact')),
                  const PopupMenuItem(value: 'search', child: Text('Search')),
                  const PopupMenuItem(
                      value: 'media', child: Text('Media, links & docs')),
                  PopupMenuItem(
                    value: 'pin',
                    child: Text(pinned ? 'Unpin chat 📍' : 'Pin chat 📍'),
                  ),
                  PopupMenuItem(
                    value: 'mute',
                    child: Text(prefs.muted
                        ? 'Unmute notifications'
                        : 'Mute notifications'),
                  ),
                  const PopupMenuItem(
                      value: 'disappearing',
                      child: Text('Disappearing messages')),
                  const PopupMenuItem(
                      value: 'theme', child: Text('Chat theme')),
                  const PopupMenuItem(
                      value: 'privacy', child: Text('Chat privacy')),
                  const PopupMenuItem(
                      value: 'block', child: Text('Block user')),
                  const PopupMenuItem(
                      value: 'report', child: Text('Report user')),
                ];
              },
            ),
          ],
        ),
      );

  Future<void> _onOverflowAction(String value, ChatPrefs prefs) async {
    switch (value) {
      case 'contact':
        showUserProfile(context, ref, widget.username);
      case 'search':
        setState(() {
          _showSearch = true;
          _searchQuery = _searchController.text.trim().toLowerCase();
        });
      case 'media':
        final messages = ref
                .read(conversationMessagesProvider(widget.username))
                .valueOrNull ??
            const <DbMessage>[];
        await showChatMediaSheet(context, messages);
      case 'pin':
        await ref.read(pinnedChatsProvider.notifier).toggle(widget.username);
      case 'mute':
        await ref
            .read(chatPrefsProvider(widget.username).notifier)
            .setMuted(!prefs.muted);
      case 'disappearing':
        await _showDisappearingSheet(prefs);
      case 'theme':
        await _showThemeSheet(prefs);
      case 'privacy':
        await showChatPrivacyOverridesSheet(
          context,
          ref,
          chatKey: widget.username,
          title: widget.username,
        );
      case 'block':
        await blockUserByName(context, ref, widget.username);
        if (mounted && context.canPop()) context.pop();
      case 'report':
        await reportUserByName(context, ref, widget.username);
    }
  }

  Future<void> _showDisappearingSheet(ChatPrefs prefs) async {
    const options = <(int, String)>[
      (0, 'Off'),
      (24, '24 hours'),
      (24 * 7, '7 days'),
      (24 * 90, '90 days'),
    ];
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text('Disappearing messages',
                  style: Theme.of(sheetContext).textTheme.titleMedium),
            ),
            for (final (hours, label) in options)
              ListTile(
                title: Text(label),
                trailing: prefs.disappearingHours == hours
                    ? const Icon(Icons.check)
                    : null,
                onTap: () async {
                  Navigator.of(sheetContext).pop();
                  await ref
                      .read(chatPrefsProvider(widget.username).notifier)
                      .setDisappearingHours(hours);
                  if (!mounted) return;
                  if (hours > 0) {
                    final repo = ref.read(chatRepositoryProvider).valueOrNull;
                    final cutoff = DateTime.now()
                        .subtract(Duration(hours: hours))
                        .microsecondsSinceEpoch;
                    await repo?.expireMessages(widget.username, cutoff);
                  }
                },
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _showThemeSheet(ChatPrefs prefs) async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Chat theme',
                  style: Theme.of(sheetContext).textTheme.titleMedium),
              const SizedBox(height: AppSpacing.md),
              Wrap(
                spacing: AppSpacing.md,
                runSpacing: AppSpacing.md,
                children: [
                  for (final theme in kChatThemes)
                    InkWell(
                      borderRadius: BorderRadius.circular(999),
                      onTap: () async {
                        Navigator.of(sheetContext).pop();
                        await ref
                            .read(chatPrefsProvider(widget.username).notifier)
                            .setTheme(theme.id);
                      },
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CircleAvatar(
                            radius: 22,
                            backgroundColor: theme.accent,
                            child: prefs.themeId == theme.id
                                ? const Icon(Icons.check, color: Colors.white)
                                : null,
                          ),
                          const SizedBox(height: 4),
                          Text(theme.label,
                              style:
                                  Theme.of(sheetContext).textTheme.bodySmall),
                        ],
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _pinnedBanner(BuildContext context, AppColors c, ChatPrefs prefs) {
    return Material(
      color: c.bgElevated,
      child: ListTile(
        dense: true,
        leading: Icon(Icons.push_pin_outlined, color: prefs.theme.accent),
        title: Text(
          prefs.pinnedMessageText,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: const Text('Pinned message'),
        trailing: IconButton(
          tooltip: 'Unpin message',
          icon: const Icon(Icons.close, size: 18),
          onPressed: () => unawaited(ref
              .read(chatPrefsProvider(widget.username).notifier)
              .unpinMessage()),
        ),
        onTap: () => _scrollToMessage(prefs.pinnedMessageId ?? ''),
      ),
    );
  }

  Widget _searchBar(BuildContext context, AppColors c) {
    return Padding(
      padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md, vertical: AppSpacing.sm),
      child: TextField(
        controller: _searchController,
        autofocus: true,
        decoration: InputDecoration(
          hintText: 'Search in this chat',
          prefixIcon: const Icon(Icons.search, size: 18),
          suffixIcon: IconButton(
            tooltip: 'Close search',
            icon: const Icon(Icons.close, size: 18),
            onPressed: () => setState(() {
              _showSearch = false;
              _searchController.clear();
              _searchQuery = '';
            }),
          ),
          isDense: true,
        ),
        onChanged: (value) =>
            setState(() => _searchQuery = value.trim().toLowerCase()),
      ),
    );
  }

  void _scrollToMessage(String clientMessageId) {
    final ctx = _messageKeys[clientMessageId]?.currentContext;
    if (ctx == null) return;
    Scrollable.ensureVisible(
      ctx,
      duration: const Duration(milliseconds: 350),
    );
  }

  void _showMessageActions(DbMessage message, ChatPrefs prefs) {
    final isPinned = prefs.pinnedMessageId == message.clientMessageId;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.reply),
              title: const Text('Reply'),
              onTap: () {
                Navigator.of(sheetContext).pop();
                setState(() => _replyTo = message);
              },
            ),
            ListTile(
              leading: const Icon(Icons.select_all),
              title: const Text('Select text'),
              onTap: () {
                Navigator.of(sheetContext).pop();
                final mediaAt = message.content.indexOf('\ndata:image');
                final text = mediaAt >= 0
                    ? message.content.substring(0, mediaAt)
                    : message.content;
                unawaited(showSelectTextSheet(context, text));
              },
            ),
            if (message.role == 'sender')
              ListTile(
                leading: const Icon(Icons.edit_outlined),
                title: const Text('Edit message'),
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  unawaited(_showEditDialog(message));
                },
              ),
            ListTile(
              leading: const Icon(Icons.push_pin_outlined),
              title: Text(isPinned ? 'Unpin message 📍' : 'Pin message 📍'),
              onTap: () async {
                Navigator.of(sheetContext).pop();
                final notifier =
                    ref.read(chatPrefsProvider(widget.username).notifier);
                if (isPinned) {
                  await notifier.unpinMessage();
                } else {
                  final snippet = message.content.length > 120
                      ? message.content.substring(0, 120)
                      : message.content;
                  await notifier.pinMessage(message.clientMessageId, snippet);
                }
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _pqPill(BuildContext context, User? peer) {
    final pq = peer?.pqEnabled ?? false;
    final color = Color(pq ? 0xFF3FB950 : 0xFF58A6FF);
    return InkWell(
      onTap: () => _showSecuritySheet(context, peer),
      borderRadius: BorderRadius.circular(AppSpacing.sm),
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.sm,
          vertical: AppSpacing.xs,
        ),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(AppSpacing.sm),
          border: Border.all(color: color.withValues(alpha: 0.45)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              pq ? Icons.verified_outlined : Icons.lock_outline,
              size: 12,
              color: color,
            ),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                pq ? 'PQ Encrypted (ML-KEM-768)' : 'Classical E2E',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                  color: color,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _callRoomId(User? peer) {
    // Deterministic room ID based on peer identity
    final base = peer?.irohNodeId ?? widget.username;
    return base.replaceAll('.', '_').replaceAll(':', '_');
  }

  String _callMode(bool isVideo) => isVideo ? 'video' : 'voice';

  Future<void> _startCall(User? peer, bool isVideo) async {
    final confirmed = await showCallConfirmSheet(
      context,
      peerName: widget.username,
      isVideo: isVideo,
    );
    if (!confirmed || !mounted) return;
    await GoRouter.of(context).push(_callRoute(peer, isVideo));
  }

  String _callRoute(User? peer, bool isVideo) {
    final peerParam = Uri.encodeQueryComponent(widget.username);
    final avatar = Uri.encodeQueryComponent(peer?.avatarUrl ?? '');
    return '/call/${_callRoomId(peer)}?mode=${_callMode(isVideo)}'
        '&peer=$peerParam&avatar=$avatar';
  }

  void _showSecuritySheet(BuildContext context, User? peer) {
    final pq = peer?.pqEnabled ?? false;
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Encryption details'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              pq ? 'Hybrid X25519 + ML-KEM-768' : 'Classical X25519',
              style: Theme.of(dialogContext).textTheme.bodySmall,
            ),
            const SizedBox(height: AppSpacing.md),
            _FingerprintRow(
              label: 'iroh Node ID',
              value: truncateKey(peer?.irohNodeId ?? '', head: 12, tail: 8),
            ),
            _FingerprintRow(
              label: 'X25519 fingerprint',
              value: pqFingerprint(peer?.publicKey ?? ''),
            ),
            _FingerprintRow(
              label: 'ML-KEM-768 fingerprint',
              value: pqFingerprint(peer?.mlkem768PublicKeyB64 ?? ''),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Widget _emptyConversation(BuildContext context, AppColors c) => Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.chat_bubble_outline, size: 56, color: c.borderSubtle),
              const SizedBox(height: AppSpacing.lg),
              Text(
                'No messages yet with @${widget.username}',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(
                'Messages travel directly over iroh when both peers are online, '
                'otherwise they are PQ-encrypted into the inbox.',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: AppSpacing.md),
              Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.sm, vertical: 4),
                decoration: BoxDecoration(
                  color: c.bgElevated,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: c.borderSubtle),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.lock_outline, size: 12, color: c.statusOnline),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(
                        'End-to-end encrypted · always private',
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );

  Widget _composer(BuildContext context, AppColors c, String me) => Container(
        decoration: BoxDecoration(
          color: c.bgSurface,
          border: Border(top: BorderSide(color: c.borderSubtle)),
        ),
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Builder(builder: (context) {
              final scheduled =
                  ref.watch(scheduledMessageServiceProvider).valueOrNull;
              final count = scheduled?.pendingCount('dm', widget.username) ?? 0;
              if (scheduled == null || count <= 0) {
                return const SizedBox.shrink();
              }
              return Align(
                alignment: Alignment.centerLeft,
                child: ScheduledCountPill(
                  count: count,
                  onTap: () => unawaited(_showScheduledSheet(scheduled)),
                ),
              );
            }),
            if (_replyTo != null)
              Container(
                margin: const EdgeInsets.only(bottom: AppSpacing.sm),
                padding: const EdgeInsets.all(AppSpacing.sm),
                decoration: BoxDecoration(
                  color: c.bgElevated,
                  borderRadius: BorderRadius.circular(AppSpacing.inputRadius),
                  border: Border(
                    left: BorderSide(color: c.accentBlue, width: 3),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(Icons.reply, size: 16, color: c.accentBlue),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'Replying to ${_replyTo!.role == 'sender' ? (ref.read(authNotifierProvider).user?.username ?? 'You') : widget.username}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: c.textPrimary,
                            ),
                          ),
                          Text(
                            _snippetOf(_replyTo!.content),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style:
                                TextStyle(fontSize: 11, color: c.textSecondary),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Cancel reply',
                      icon: const Icon(Icons.close, size: 16),
                      onPressed: () => setState(() => _replyTo = null),
                    ),
                  ],
                ),
              ),
            if (_pendingMediaList.isNotEmpty)
              MultiMediaStagingStrip(
                items: List<LocalMedia>.of(_pendingMediaList),
                onRemove: (index) => setState(() {
                  _pendingMediaList.removeAt(index);
                  _pendingMedia =
                      _pendingMediaList.isEmpty ? null : _pendingMediaList.last;
                }),
                onReorder: (oldIndex, newIndex) => setState(() {
                  final reordered =
                      reorderList(_pendingMediaList, oldIndex, newIndex);
                  _pendingMediaList
                    ..clear()
                    ..addAll(reordered);
                }),
              ),
            if (_pendingMedia != null && _pendingMediaList.isEmpty)
              Container(
                margin: const EdgeInsets.only(bottom: AppSpacing.sm),
                padding: const EdgeInsets.all(AppSpacing.sm),
                decoration: BoxDecoration(
                  color: c.bgElevated,
                  borderRadius: BorderRadius.circular(AppSpacing.inputRadius),
                ),
                child: Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(AppSpacing.xs),
                      child: LocalMediaImage(
                        source: _pendingMedia!.dataUri,
                        width: 44,
                        height: 44,
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _pendingMedia!.name,
                            overflow: TextOverflow.ellipsis,
                            style:
                                TextStyle(fontSize: 12, color: c.textPrimary),
                          ),
                          Text(
                            _pendingMedia!.sizeLabel,
                            style:
                                TextStyle(fontSize: 10, color: c.textSecondary),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Remove attachment',
                      icon: const Icon(Icons.close, size: 16),
                      onPressed: () => setState(() => _pendingMedia = null),
                    ),
                  ],
                ),
              ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                IconButton.filledTonal(
                  tooltip: 'Attach image, GIF, or file',
                  icon: const Icon(Icons.attach_file, size: 18),
                  onPressed: _openAttachmentSheet,
                ),
                const SizedBox(width: AppSpacing.xs),
                IconButton.filledTonal(
                  tooltip: 'Camera',
                  icon: const Icon(Icons.camera_alt_outlined, size: 18),
                  onPressed: _openCamera,
                ),
                const SizedBox(width: AppSpacing.xs),
                Expanded(
                  child: SuggestionField(
                    controller: _controller,
                    maxLines: 4,
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) => _send(),
                    decoration: InputDecoration(
                      hintText: 'Message @${widget.username}',
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                IconButton.filled(
                  tooltip: me.isEmpty ? 'Sign in to send' : 'Send (as $me)',
                  icon: const Icon(Icons.send, size: 18),
                  onPressed: _send,
                  onLongPress: () => unawaited(_scheduleCurrent()),
                ),
              ],
            ),
          ],
        ),
      );
}

/// Subtle wallpaper pattern (dots = 1, grid = 2) tinted with the theme accent.
class _WallpaperPainterWidget extends StatelessWidget {
  const _WallpaperPainterWidget({required this.pattern, required this.color});

  final int pattern;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(painter: _WallpaperPainter(pattern, color));
  }
}

class _WallpaperPainter extends CustomPainter {
  const _WallpaperPainter(this.pattern, this.color);

  final int pattern;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    const step = 28.0;
    if (pattern == 1) {
      for (var y = step / 2; y < size.height; y += step) {
        for (var x = step / 2; x < size.width; x += step) {
          canvas.drawCircle(Offset(x, y), 1.6, paint);
        }
      }
    } else if (pattern == 2) {
      final line = Paint()
        ..color = color
        ..strokeWidth = 1;
      for (var y = 0.0; y <= size.height; y += step) {
        canvas.drawLine(Offset(0, y), Offset(size.width, y), line);
      }
      for (var x = 0.0; x <= size.width; x += step) {
        canvas.drawLine(Offset(x, 0), Offset(x, size.height), line);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _WallpaperPainter old) =>
      old.pattern != pattern || old.color != color;
}

class _FingerprintRow extends StatelessWidget {
  const _FingerprintRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: AppSpacing.sm),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: Theme.of(context).textTheme.labelSmall),
            const SizedBox(height: 2),
            SelectableText(
              value,
              style:
                  const TextStyle(fontFamily: 'JetBrains Mono', fontSize: 12),
            ),
          ],
        ),
      );
}
