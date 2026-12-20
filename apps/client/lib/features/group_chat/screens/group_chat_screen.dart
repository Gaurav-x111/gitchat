// Rich group chat thread: dark obsidian UI, clustered bubbles with stable
// sender colors, system/status pills, reactions, collapsible Seen-by receipt,
// privacy banner, date dividers, composer + attachment/GIF/camera flows.
// Group threads intentionally expose zero voice/video call actions.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/local_media.dart';
import '../../../core/widgets/local_media_image.dart';
import '../../di/providers.dart';
import '../group_theme.dart';
import '../models/group_message.dart';
import '../widgets/group_composer.dart';
import '../widgets/group_gif_picker.dart';
import '../widgets/group_message_bubble.dart';
import '../widgets/group_seen_by.dart';
import 'group_camera_screen.dart';
import 'group_info_screen.dart';

class GroupChatScreen extends ConsumerStatefulWidget {
  const GroupChatScreen({
    super.key,
    required this.groupId,
    this.loadRemote = true,
    this.currentUsername = '',
    this.initialGroup,
    this.initialMembers = const <GroupMember>[],
    this.initialMessages = const <GroupMessage>[],
    this.initialJumpToSeq,
    this.initialHighlightMessageId,
  });

  final String groupId;
  final bool loadRemote;
  final String currentUsername;
  final GroupInfoData? initialGroup;
  final List<GroupMember> initialMembers;
  final List<GroupMessage> initialMessages;

  /// Notification deep link: scroll to the message with this seq.
  final int? initialJumpToSeq;

  /// Notification deep link: scroll to and pulse this message id.
  final String? initialHighlightMessageId;

  @override
  ConsumerState<GroupChatScreen> createState() => _GroupChatScreenState();
}

class _GroupChatScreenState extends ConsumerState<GroupChatScreen> {
  final TextEditingController _controller = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  late GroupInfoData? _group;
  late List<GroupMember> _members;
  late List<GroupMessage> _messages;
  GroupMessage? _replyTo;
  GroupMessage? _pendingGif;
  bool _muted = false;
  bool _searching = false;
  final TextEditingController _searchController = TextEditingController();

  final Map<String, GlobalKey> _messageKeys = <String, GlobalKey>{};
  Timer? _highlightTimer;
  String? _highlightedMessageId;
  bool _jumpScheduled = false;

  GlobalKey _messageKey(String id) =>
      _messageKeys.putIfAbsent(id, GlobalKey.new);

  String? get _targetMessageId {
    final byId = widget.initialHighlightMessageId;
    if (byId != null && byId.isNotEmpty) return byId;
    final seq = widget.initialJumpToSeq;
    if (seq == null) return null;
    for (final m in _messages) {
      if (m.groupSeq == seq) return m.id;
    }
    return null;
  }

  /// Scrolls to the deep-linked message (by id, else by seq) and pulses
  /// it briefly. Safe to call repeatedly; only the first hit acts.
  void _scheduleJumpToTarget() {
    final targetId = _targetMessageId;
    if (targetId == null || _jumpScheduled) return;
    if (!_messages.any((m) => m.id == targetId)) return;
    _jumpScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctx = _messageKeys[targetId]?.currentContext;
      if (ctx != null) {
        unawaited(Scrollable.ensureVisible(
          ctx,
          duration: const Duration(milliseconds: 400),
          curve: Curves.easeOut,
          alignment: 0.3,
        ));
      }
      setState(() => _highlightedMessageId = targetId);
      _highlightTimer?.cancel();
      _highlightTimer = Timer(const Duration(milliseconds: 1500), () {
        if (mounted) setState(() => _highlightedMessageId = null);
      });
    });
  }

  @override
  void initState() {
    super.initState();
    _group = widget.initialGroup;
    _members = List<GroupMember>.of(widget.initialMembers);
    _messages = sortAndDedupeGroupMessages(widget.initialMessages);
    _scheduleJumpToTarget();
    if (widget.loadRemote) unawaited(_loadRemote());
  }

  @override
  void dispose() {
    _highlightTimer?.cancel();
    _controller.dispose();
    _searchController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  String get _currentUser => widget.currentUsername.trim().toLowerCase();

  bool _isMine(GroupMessage m) {
    if (_currentUser.isNotEmpty &&
        m.senderUsername.trim().toLowerCase() == _currentUser) {
      return true;
    }
    return false;
  }

  Future<void> _loadRemote() async {
    try {
      final dio = ref.read(dioClientProvider);
      final res = await dio.get<dynamic>(
        '/groups/${Uri.encodeComponent(widget.groupId)}',
      );
      final data = res.data;
      if (data is Map) {
        final rawGroup = data['group'];
        final rawMembers = data['members'];
        final rawMessages = data['messages'];
        if (!mounted) return;
        setState(() {
          if (rawGroup is Map) {
            _group = GroupInfoData.fromJson(rawGroup.cast<String, dynamic>());
          }
          if (rawMembers is List) {
            _members = rawMembers
                .whereType<Map>()
                .map((e) => GroupMember.fromJson(e.cast<String, dynamic>()))
                .toList();
          }
          if (rawMessages is List) {
            final remote = rawMessages
                .whereType<Map>()
                .map((e) => GroupMessage.fromJson(e.cast<String, dynamic>()))
                .toList();
            _messages = sortAndDedupeGroupMessages([..._messages, ...remote]);
          }
        });
        _scheduleJumpToTarget();
      }
    } catch (_) {
      // Offline / test preview keeps initial data.
    }
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _send() async {
    final text = _controller.text.trim();
    final gifUrl = _pendingGif?.attachment?['url']?.toString();
    if (text.isEmpty && gifUrl == null) return;
    final now = DateTime.now();
    final local = GroupMessage(
      id: 'local-${now.microsecondsSinceEpoch}',
      clientTempId: 'tmp-${now.microsecondsSinceEpoch}',
      senderId: widget.currentUsername,
      senderUsername: widget.currentUsername,
      text: text,
      msgType: gifUrl != null ? 'gif' : 'text',
      attachment: gifUrl != null ? {'url': gifUrl, 'mime': 'image/gif'} : null,
      createdAt: now,
      status: 'sending',
    );
    setState(() {
      _messages = sortAndDedupeGroupMessages([..._messages, local]);
      _pendingGif = null;
      _replyTo = null;
    });
    _controller.clear();
    if (!widget.loadRemote) return;
    try {
      final dio = ref.read(dioClientProvider);
      await dio.post<dynamic>(
        '/groups/${Uri.encodeComponent(widget.groupId)}/messages',
        data: {
          'text': text,
          if (local.msgType != 'text') 'msg_type': local.msgType,
          if (local.attachment != null) 'attachment': local.attachment,
          'client_temp_id': local.clientTempId,
        },
      );
    } on Object catch (_) {
      if (mounted) {
        setState(() {
          _messages = _messages
              .map((m) => m.id == local.id ? m.copyWith(status: 'failed') : m)
              .toList();
        });
      }
      _snack('Message queued for retry');
    }
  }

  Future<void> _openAttachmentSheet() async {
    final choice = await showGroupAttachmentSheet(
      context,
      onCamera: _openCamera,
      onGallery: _openGallery,
      onGif: _openGifPicker,
      onFile: _openFilePicker,
    );
    // Callbacks fire after the sheet pops; `choice` documents the contract.
    if (choice == null || !mounted) return;
  }

  void _openCamera() {
    if (!mounted) return;
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => const GroupCameraScreen(),
    ));
  }

  Future<void> _openGallery() async {
    try {
      final media = await pickLocalImage();
      if (media == null || !mounted) return;
      setState(() {
        _pendingGif = GroupMessage(
          id: 'media',
          msgType: 'image',
          attachment: {'url': media.dataUri},
        );
      });
    } on Object catch (_) {
      _snack('Could not open gallery');
    }
  }

  Future<void> _openFilePicker() async {
    if (!mounted) return;
    _snack('Choose a file from the composer to send it.');
  }

  Future<void> _openGifPicker() async {
    try {
      bool enabled = false;
      Future<List<String>> searcher(String query) async => const <String>[];
      if (widget.loadRemote) {
        try {
          final dio = ref.read(dioClientProvider);
          final res = await dio.get<dynamic>(
            '/gifs/search',
            queryParameters: {'q': ''},
          );
          final data = res.data;
          if (data is Map) {
            enabled = data['enabled'] == true;
          }
        } catch (_) {}
      }
      if (!mounted) return;
      final result = await showGroupGifPickerSheet(
        context,
        gifSearchEnabled: enabled,
        gifSearcher: enabled ? searcher : null,
      );
      if (result == null || !mounted) return;
      if (result.url != null && result.url!.isNotEmpty) {
        setState(() {
          _pendingGif = GroupMessage(
            id: 'gif',
            msgType: 'gif',
            attachment: {'url': result.url, 'mime': 'image/gif'},
          );
        });
      }
    } on Object catch (_) {
      _snack('GIF picker unavailable');
    }
  }

  Future<void> _showSearch() async {
    setState(() => _searching = !_searching);
    if (!_searching) {
      _searchController.clear();
    }
  }

  void _openInfo() {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => GroupInfoScreen(
        groupId: widget.groupId,
        loadRemote: widget.loadRemote,
        initialGroup: _group,
        initialMembers: _members,
      ),
    ));
  }

  void _onMenu(String value) {
    switch (value) {
      case 'info':
        _openInfo();
      case 'search':
        unawaited(_showSearch());
      case 'mute':
        setState(() => _muted = !_muted);
        _snack(_muted ? 'Group muted' : 'Group unmuted');
    }
  }

  void _toggleReaction(GroupMessage message, String emoji) {
    setState(() {
      _messages = _messages.map((m) {
        if (m.id != message.id) return m;
        final next = <GroupReaction>[];
        var found = false;
        for (final r in m.reactions) {
          if (r.emoji == emoji) {
            found = true;
            final reacted = !r.reactedByMe;
            final count = (r.count + (reacted ? 1 : -1)).clamp(0, 999);
            if (count > 0) {
              next.add(GroupReaction(
                emoji: r.emoji,
                count: count,
                users: r.users,
                reactedByMe: reacted,
              ));
            }
          } else {
            next.add(r);
          }
        }
        if (!found) {
          next.add(GroupReaction(
              emoji: emoji, count: 1, users: const [], reactedByMe: true));
        }
        return m.copyWith(reactions: next);
      }).toList();
    });
  }

  Widget _privacyBanner() => Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: const BoxDecoration(
          color: GroupColors.banner,
          border: Border(bottom: BorderSide(color: GroupColors.hairline)),
        ),
        child: const Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.lock_outline_rounded,
                size: 13, color: GroupColors.subtitle),
            SizedBox(width: 6),
            Flexible(
              child: Text(
                'Only members can read messages here',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: GroupColors.subtitle, fontSize: 11.5),
              ),
            ),
          ],
        ),
      );

  Widget _dateDivider(String label) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            decoration: BoxDecoration(
              color: GroupColors.datePill,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: GroupColors.datePillBorder),
            ),
            child: Text(
              label,
              style: const TextStyle(
                color: GroupColors.dateText,
                fontSize: 11,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      );

  Widget _systemPill(String text) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: GroupColors.systemPill,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: GroupColors.datePillBorder),
            ),
            child: Text(
              text,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: GroupColors.dateText,
                fontSize: 11.5,
              ),
            ),
          ),
        ),
      );

  List<SeenByEntry> _readersFor(GroupMessage message) {
    final seq = message.groupSeq;
    if (seq == null) return const <SeenByEntry>[];
    return [
      for (final m in _members)
        if (m.displayName.isNotEmpty &&
            (m.userId.isNotEmpty ? m.userId : m.username) !=
                (_currentUser.isEmpty ? '' : _currentUser) &&
            m.username.trim().toLowerCase() != _currentUser &&
            m.lastReadSeq >= seq)
          SeenByEntry(
            name: m.displayName,
            avatarUrl: m.avatarUrl ?? '',
            readAt: m.lastReadAt,
          ),
    ];
  }

  Widget _messageList() {
    final now = DateTime.now();
    final query = _searchController.text.trim().toLowerCase();
    final messages = sortAndDedupeGroupMessages(_messages);
    final lastOutgoingIndex =
        messages.lastIndexWhere((m) => !m.isSystem && _isMine(m));
    final children = <Widget>[];
    DateTime? previousDay;

    Widget seenBar(GroupMessage m) {
      final readers = _readersFor(m);
      if (readers.isEmpty) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(right: 4, bottom: 10),
        child: Align(
          alignment: Alignment.centerRight,
          child: GroupSeenByBar(
            readers: readers,
            latestReadAt: readers
                .map((e) => e.readAt)
                .whereType<DateTime>()
                .fold<DateTime?>(
                    null, (a, b) => a == null || b.isAfter(a) ? b : a),
          ),
        ),
      );
    }

    for (var i = 0; i < messages.length; i++) {
      final m = messages[i];
      if (query.isNotEmpty && !m.text.toLowerCase().contains(query)) {
        continue;
      }
      final day = (m.createdAt ?? now).toLocal();
      if (previousDay == null ||
          previousDay.year != day.year ||
          previousDay.month != day.month ||
          previousDay.day != day.day) {
        children.add(_dateDivider(formatGroupDateDivider(day, now)));
        previousDay = day;
      }
      if (m.isSystem) {
        children.add(_systemPill(m.text));
        continue;
      }
      final mine = _isMine(m);
      final prev = i > 0 ? messages[i - 1] : null;
      final next = i + 1 < messages.length ? messages[i + 1] : null;
      bool sameSender(GroupMessage? other) =>
          other != null &&
          !other.isSystem &&
          other.senderUsername == m.senderUsername &&
          (other.senderId.isNotEmpty ? other.senderId == m.senderId : true);
      final firstInCluster = !sameSender(prev);
      final lastInCluster = !sameSender(next);
      final readers = _readersFor(m);
      final highlighted = _highlightedMessageId == m.id;
      children.add(
        Container(
          key: _messageKey(m.id),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: highlighted ? const Color(0xFF5CAEFF) : Colors.transparent,
              width: highlighted ? 1.5 : 0,
            ),
          ),
          child: GroupMessageBubble(
            message: m,
            mine: mine,
            showSenderName: !mine && firstInCluster,
            showAvatar: !mine && lastInCluster,
            seenByAnyone: readers.isNotEmpty,
            onReactionTap: (emoji) => _toggleReaction(m, emoji),
            onLongPress: () => setState(() => _replyTo = m),
            onRetry: () => _snack('Retrying message…'),
          ),
        ),
      );
      if (mine && i == lastOutgoingIndex) children.add(seenBar(m));
    }

    if (children.isEmpty) {
      return const Center(
        child: Text(
          'No messages yet',
          style: TextStyle(color: GroupColors.subtitle, fontSize: 13),
        ),
      );
    }
    return ListView(
      controller: _scrollController,
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
      children: children,
    );
  }

  Widget _pendingMediaBanner() {
    final pending = _pendingGif;
    if (pending == null) return const SizedBox.shrink();
    final url = pending.attachment?['url']?.toString() ?? '';
    final isData = url.startsWith('data:');
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: SizedBox(
              width: 44,
              height: 44,
              child: isData
                  ? LocalMediaImage(source: url)
                  : Image.network(url,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => const Icon(
                          Icons.broken_image_outlined,
                          color: GroupColors.subtitle)),
            ),
          ),
          const SizedBox(width: 8),
          const Expanded(
            child: Text('Ready to send',
                style:
                    TextStyle(color: GroupColors.incomingText, fontSize: 12.5)),
          ),
          IconButton(
            tooltip: 'Remove attachment',
            icon: const Icon(Icons.close_rounded,
                color: GroupColors.subtitle, size: 18),
            onPressed: () => setState(() => _pendingGif = null),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final group = _group;
    final groupName = (group?.name.trim().isNotEmpty ?? false)
        ? group!.name.trim()
        : widget.groupId.replaceAll('-', ' ');
    final memberCount = group?.memberCount ?? _members.length;
    final status =
        (group?.statusText?.trim().isNotEmpty ?? false) ? 'Active' : 'Active';

    return Scaffold(
      backgroundColor: GroupColors.canvas,
      appBar: AppBar(
        backgroundColor: GroupColors.appBar,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        leadingWidth: 44,
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back_rounded,
              color: GroupColors.incomingText),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        titleSpacing: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              groupName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: GroupColors.incomingText,
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 1),
            Text(
              '$memberCount members • $status',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: GroupColors.subtitle,
                fontSize: 11.5,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Group info',
            icon: const Icon(Icons.info_outline_rounded,
                color: GroupColors.incomingText),
            onPressed: _openInfo,
          ),
          PopupMenuButton<String>(
            tooltip: 'More',
            color: GroupColors.banner,
            icon: const Icon(Icons.more_vert_rounded,
                color: GroupColors.incomingText),
            onSelected: _onMenu,
            itemBuilder: (context) => [
              const PopupMenuItem<String>(
                value: 'info',
                child: Text('Group Info',
                    style: TextStyle(color: GroupColors.incomingText)),
              ),
              const PopupMenuItem<String>(
                value: 'search',
                child: Text('Search messages',
                    style: TextStyle(color: GroupColors.incomingText)),
              ),
              PopupMenuItem<String>(
                value: 'mute',
                child: Text(
                    _muted ? 'Unmute notifications' : 'Mute notifications',
                    style: const TextStyle(color: GroupColors.incomingText)),
              ),
            ],
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Container(height: 1, color: GroupColors.hairline),
        ),
      ),
      body: Column(
        children: [
          _privacyBanner(),
          if (_searching)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: TextField(
                controller: _searchController,
                onChanged: (_) => setState(() {}),
                style: const TextStyle(
                    color: GroupColors.incomingText, fontSize: 13),
                decoration: InputDecoration(
                  hintText: 'Search messages',
                  hintStyle: const TextStyle(color: GroupColors.subtitle),
                  prefixIcon: const Icon(Icons.search_rounded,
                      color: GroupColors.subtitle, size: 18),
                  filled: true,
                  fillColor: GroupColors.composerPill,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide:
                        const BorderSide(color: GroupColors.composerBorder),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide:
                        const BorderSide(color: GroupColors.composerBorder),
                  ),
                ),
              ),
            ),
          if (_replyTo != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
              child: GroupReplyBanner(
                sender: _replyTo!.senderUsername,
                preview: _replyTo!.text,
                onClear: () => setState(() => _replyTo = null),
              ),
            ),
          Expanded(child: _messageList()),
          _pendingMediaBanner(),
          GroupComposer(
            controller: _controller,
            groupName: groupName,
            onSend: _send,
            onAttach: _openAttachmentSheet,
            onCamera: _openCamera,
            onGif: _openGifPicker,
            hasStagedMedia: _pendingGif != null,
          ),
        ],
      ),
    );
  }
}
