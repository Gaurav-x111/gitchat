// apps/client/lib/features/chat/widgets/chat_pane.dart
import 'package:dio/dio.dart' show Dio, DioException, Options;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/local_media.dart';
import '../../../core/utils/pq_fingerprint.dart';
import '../../../core/widgets/github_avatar.dart';
import '../../../core/widgets/local_media_image.dart';
import '../../../core/widgets/message_body.dart';
import '../../../core/widgets/suggestion_field.dart';
import '../../../data/database/app_database.dart';
import '../../../features/auth/models/user.dart';
import '../../di/message_providers.dart';
import '../../di/providers.dart';
import '../../di/pq_providers.dart';
import '../../profile/widgets/user_profile_sheet.dart';

/// Shared chat surface used by the standalone route and desktop master-detail
/// pane. Messages and delivery state come from the Drift-backed repository.
class ChatPane extends ConsumerStatefulWidget {
  const ChatPane({
    super.key,
    required this.username,
    this.embedded = false,
    this.initialCommand = '',
  });

  final String username;
  final bool embedded;
  final String initialCommand;

  @override
  ConsumerState<ChatPane> createState() => _ChatPaneState();
}

class _ChatPaneState extends ConsumerState<ChatPane> {
  final _controller = TextEditingController();
  LocalMedia? _pendingMedia;

  @override
  void initState() {
    super.initState();
    if (widget.initialCommand.isNotEmpty) {
      _controller.text = widget.initialCommand;
      _controller.selection =
          TextSelection.collapsed(offset: _controller.text.length);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  bool _isGitHubBot() => widget.username.toLowerCase() == 'github';

  Future<void> _send() async {
    final text = _controller.text.trim();
    final media = _pendingMedia;
    if (text.isEmpty && media == null) return;
    final content = media == null ? text : '$text\n${media.dataUri}';
    final isGitHubBot = _isGitHubBot();

    if (isGitHubBot) {
      // Execute command immediately — never queue.
      final command = text.trim().toLowerCase();
      // Fire-and-forget: attempt server first, then client-side fallback.
      _executeGitHubBotCommand(command);
      // Still clear the composer so the UI updates.
      _controller.clear();
      _pendingMedia = null;
      if (mounted) setState(() {});
      return;
    }

    final repo = ref.read(chatRepositoryProvider).valueOrNull;
    if (repo == null) {
      _error('Sign in before sending messages');
      return;
    }
    try {
      await repo.send(recipientUsername: widget.username, content: content);
    } on Object catch (e) {
      _error('Could not queue message: $e');
    }
  }

  void _executeGitHubBotCommand(String command) async {
    final dio = ref.read(githubApiDioProvider);
    final username = ref.read(authNotifierProvider).user?.username ?? '';
    try {
      await dio.post<Map<String, dynamic>>('/bot/command', data: {'command': command});
    } on DioException catch (_) {
      // Client-side fallback: execute the command directly against GitHub API.
      await _executeGitHubBotCommandClientSide(command, dio, username);
    }
  }

  Future<void> _executeGitHubBotCommandClientSide(
      String command, Dio dio, String username) async {
    try {
      if (command == '/repos') {
        final response = await dio.get<dynamic>(
          'https://api.github.com/user/repos?per_page=10',
          options: Options(headers: {'User-Agent': 'GitChat'}),
        );
        final List<dynamic> repos = response.data ?? [];
        // TODO: render interactive bot cards with Browse Code + Check Workflows buttons
        // For now, show a snack with repo names
        if (!mounted) return;
        final names = repos
            .where((r) => r['name'] is String)
            .map((r) => (r['name'] as String))
            .toList()
            .take(5)
            .join(', ');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Your repos: $names')),
        );
      } else if (command.startsWith('/workflows')) {
        final parts = command.split(' ');
        final repo = parts.length > 1 ? parts[1] : '${username}/gitchat';
        final response = await dio.get<dynamic>(
          'https://api.github.com/repos/${repo}/actions/runs?per_page=5',
          options: Options(headers: {'User-Agent': 'GitChat'}),
        );
        final runs = (response.data?['workflow_runs'] as List?) ?? [];
        if (!mounted) return;
        final runStrings = runs
            .map((r) => '${r['status']}: ${r['head_branch']} — ${r['head_commit']['message']}')
            .take(3)
            .join('\n');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Recent workflow runs for $repo:\n$runStrings')),
        );
      } else if (command.startsWith('/prs')) {
        final parts = command.split(' ');
        final repo = parts.length > 1 ? parts[1] : '${username}/gitchat';
        final response = await dio.get<dynamic>(
          'https://api.github.com/repos/${repo}/pulls?state=open&per_page=5',
          options: Options(headers: {'User-Agent': 'GitChat'}),
        );
        final prs = response.data is List ? List.from(response.data) : [];
        if (!mounted) return;
        final prNames = prs
            .where((p) => p['title'] is String)
            .map((p) => p['title'] as String)
            .take(3)
            .join(', ');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Open PRs for $repo: $prNames')),
        );
      } else if (command.startsWith('/issues')) {
        final parts = command.split(' ');
        final repo = parts.length > 1 ? parts[1] : '${username}/gitchat';
        final response = await dio.get<dynamic>(
          'https://api.github.com/repos/${repo}/issues?state=open&per_page=5',
          options: Options(headers: {'User-Agent': 'GitChat'}),
        );
        final issues = response.data is List ? List.from(response.data) : [];
        if (!mounted) return;
        final issueNames = issues
            .where((i) => i['title'] is String)
            .map((i) => i['title'] as String)
            .take(3)
            .join(', ');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Open issues for $repo: $issueNames')),
        );
      } else if (command == '/help') {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text(
            'Supported @github bot commands:\n'
            '/repos - List your repositories\n'
            '/workflows [owner/repo] - List recent workflow runs\n'
            '/prs [owner/repo] - List open pull requests\n'
            '/issues [owner/repo] - List open issues\n'
            '/help - Show this help guide',
          )),
        );
      }
    } catch (_) {
      // Silently fall back — no UI breakage.
    }
  }

  Future<void> _pickMedia() async {
    try {
      final media = await pickLocalImage();
      if (media == null || !mounted) return;
      setState(() => _pendingMedia = media);
    } on Object catch (e) {
      _error(e.toString());
    }
  }

  void _error(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    final user = ref.watch(authNotifierProvider).user;
    final connectivity = ref.watch(connectivityProvider).valueOrNull ??
        const ConnectivityState();
    final online = connectivity.isOnline;
    final peer = ref.watch(peerProvider(widget.username)).value;
    final messages =
        ref.watch(conversationMessagesProvider(widget.username)).valueOrNull ??
            <DbMessage>[];

    final content = Column(
      children: [
        _header(context, colors, online, connectivity.error, peer),
        Divider(height: 1, color: colors.borderSubtle),
        Expanded(
          child: messages.isEmpty
              ? _emptyConversation(context, colors)
              : ListView.builder(
                  padding: const EdgeInsets.all(AppSpacing.lg),
                  itemCount: messages.length,
                  itemBuilder: (context, index) =>
                      _bubble(context, colors, messages[index]),
                ),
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

  Widget _bubble(BuildContext context, AppColors c, DbMessage message) {
    final mine = message.role == 'sender';
    final status = mine ? message.deliveryStatus : '';
    final color = status == 'failed'
        ? c.dangerRed
        : status == 'queued'
            ? Colors.amber
            : status == 'sending'
                ? c.textSecondary
                : c.statusOnline;
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: GestureDetector(
          onTap: status == 'failed'
              ? () async {
                  final repo = ref.read(chatRepositoryProvider).valueOrNull;
                  await repo?.retry(message.clientMessageId);
                }
              : null,
          child: Container(
            margin: const EdgeInsets.only(bottom: AppSpacing.sm),
            padding: const EdgeInsets.all(AppSpacing.md),
            decoration: BoxDecoration(
              color: mine ? c.bgElevated : c.bgSurface,
              borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
              border: Border.all(color: colorsForStatus(c, status)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                MessageBody(content: message.content, color: c.textPrimary),
                if (mine) ...[
                  const SizedBox(height: 4),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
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
                          style: TextStyle(fontSize: 10, color: color),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Color colorsForStatus(AppColors c, String status) =>
      status == 'failed' ? c.dangerRed.withValues(alpha: 0.5) : c.borderSubtle;

  Widget _header(
    BuildContext context,
    AppColors c,
    bool online,
    String? error,
    User? peer,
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
                          online
                              ? 'P2P Direct'
                              : error ?? 'Offline · encrypted inbox',
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  _pqPill(context, peer),
                  // Voice and video call buttons
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton.filledTonal(
                        onPressed: () =>
                            GoRouter.of(context).push('/call/${_callRoomId(peer)}?mode=${_callMode(false)}'),
                        icon: const Icon(Icons.call_outlined, size: 16),
                        tooltip: 'Voice call',
                      ),
                      IconButton.filledTonal(
                        onPressed: () =>
                            GoRouter.of(context).push('/call/${_callRoomId(peer)}?mode=${_callMode(true)}'),
                        icon: const Icon(Icons.videocam_outlined, size: 16),
                        tooltip: 'Video call',
                      ),
                    ],
                  ),
                  if (peer == null || (peer.publicKey.isEmpty && !peer.pqEnabled)) ...[
                    const SizedBox(height: 4),
                    OutlinedButton.icon(
                      onPressed: () async {
                        await Clipboard.setData(
                          ClipboardData(
                            text: 'https://gitchat-server.080bei018.workers.dev/invite/${widget.username}',
                          ),
                        );
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Invite link copied')),
                        );
                      },
                      icon: const Icon(Icons.copy, size: 13),
                      label: const Text('Copy Invite'),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      );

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
            Text(
              pq ? 'PQ Encrypted (ML-KEM-768)' : 'Classical E2E',
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w600,
                color: color,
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
        child: Padding(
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
            if (_pendingMedia != null)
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
                            style: TextStyle(fontSize: 12, color: c.textPrimary),
                          ),
                          Text(
                            _pendingMedia!.sizeLabel,
                            style: TextStyle(fontSize: 10, color: c.textSecondary),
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
            _githubBotCommandChips(c),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                IconButton.filledTonal(
                  tooltip: 'Attach local image or GIF',
                  icon: const Icon(Icons.attach_file, size: 18),
                  onPressed: _pickMedia,
                ),
                const SizedBox(width: AppSpacing.xs),
                Expanded(
                  child: SuggestionField(
                    controller: _controller,
                    allowCommands: true,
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
                ),
              ],
            ),
          ],
        ),
      );

  Widget _githubBotCommandChips(AppColors c) {
    final isGitHubBot = _isGitHubBot();
    if (!isGitHubBot) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(height: AppSpacing.xs),
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.xs,
          children: [
            _BotChip(
              label: '/repos',
              onTap: () => _controller.text = '/repos ',
            ),
            _BotChip(
              label: '/workflows',
              onTap: () => _controller.text = '/workflows ',
            ),
            _BotChip(
              label: '/prs',
              onTap: () => _controller.text = '/prs ',
            ),
            _BotChip(
              label: '/issues',
              onTap: () => _controller.text = '/issues ',
            ),
            _BotChip(
              label: '/help',
              onTap: () => _controller.text = '/help ',
            ),
          ],
        ),
      ],
    );
  }
}

class _BotChip extends StatelessWidget {
  const _BotChip({required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => FilterChip(
    label: Text(
      label,
      style: const TextStyle(fontSize: 11, color: Colors.white),
    ),
    selected: true,
    onSelected: (_) => onTap(),
    backgroundColor: Colors.green,
    checkmarkColor: Colors.white,
    labelPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
  );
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
              style: const TextStyle(fontFamily: 'JetBrains Mono', fontSize: 12),
            ),
          ],
        ),
      );
}
