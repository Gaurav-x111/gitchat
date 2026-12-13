// Bot thread screen: bridged GitHub activity cards + quick actions.
// Deliberately has NO voice/video call and NO Copy Invite actions — bot
// threads are server-bridged GitHub activity, not E2EE P2P chats.
// Destructive actions go through BotCommandConfirmSheet; everything else
// dispatches immediately via BotCommandController (Phase 4 HTTP impl).
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_theme.dart';
import '../bot_models.dart';
import '../bot_providers.dart';
import '../widgets/bot_command_confirm_sheet.dart';
import '../widgets/bot_message_card.dart';

const List<String> kBotCommandSuggestions = <String>[
  '@dependabot rebase',
  '@dependabot recreate',
  '@dependabot ignore this dependency',
  '@dependabot ignore this major version',
  '@dependabot ignore this minor version',
  '@dependabot show ignore conditions',
  '@copilot ',
  '/rerun',
  '/approve',
  '/request-changes',
  '/merge',
  '/squash-merge',
  '/close',
  '/reopen',
  '/comment ',
];

class BotComposerCommand {
  const BotComposerCommand(this.command, {this.args = const <String, dynamic>{}});

  final String command;
  final Map<String, dynamic> args;
}

/// Pure composer parsing, exported for tests.
BotComposerCommand? parseBotComposerText(String raw) {
  final text = raw.trim();
  if (text.isEmpty) return null;
  final lower = text.toLowerCase();

  if (lower.startsWith('@copilot')) {
    final instruction = text.substring('@copilot'.length).trim();
    return BotComposerCommand('ask_copilot', args: {'instruction': instruction});
  }
  if (lower.startsWith('@dependabot')) {
    final rest = lower.substring('@dependabot'.length).trim();
    if (rest == 'rebase') return const BotComposerCommand('rebase');
    if (rest == 'recreate') return const BotComposerCommand('recreate');
    if (rest.startsWith('ignore this major')) {
      return const BotComposerCommand('ignore_major');
    }
    if (rest.startsWith('ignore this minor')) {
      return const BotComposerCommand('ignore_minor');
    }
    if (rest.startsWith('ignore this dependency')) {
      return const BotComposerCommand('ignore_dependency');
    }
    if (rest.startsWith('show ignore')) {
      return const BotComposerCommand('show_ignore');
    }
    if (rest == 'merge') return const BotComposerCommand('merge');
    if (rest.contains('squash')) return const BotComposerCommand('squash_merge');
    if (rest == 'close' || rest == 'reopen') return BotComposerCommand(rest);
    return BotComposerCommand('comment', args: {'body': text});
  }
  if (lower.startsWith('@renovate')) {
    final rest = lower.substring('@renovate'.length).trim();
    if (rest == 'rebase') return const BotComposerCommand('rebase');
    return BotComposerCommand('comment', args: {'body': text});
  }
  if (lower.startsWith('@')) {
    return BotComposerCommand('comment', args: {'body': text});
  }
  if (lower.startsWith('/')) {
    final parts = text.split(RegExp(r'\s+'));
    final cmd = parts.first.toLowerCase();
    final rest = text.substring(parts.first.length).trim();
    return switch (cmd) {
      '/rerun' => const BotComposerCommand('rerun_failed_jobs'),
      '/approve' => const BotComposerCommand('approve'),
      '/request-changes' => BotComposerCommand('request_changes',
          args: {'body': rest}),
      '/merge' => const BotComposerCommand('merge'),
      '/squash-merge' || '/squash' => const BotComposerCommand('squash_merge'),
      '/close' => const BotComposerCommand('close'),
      '/reopen' => const BotComposerCommand('reopen'),
      '/rebase' => const BotComposerCommand('rebase'),
      '/assign-copilot' => const BotComposerCommand('assign_copilot'),
      '/comment' => BotComposerCommand('comment', args: {'body': rest}),
      _ => null,
    };
  }
  return BotComposerCommand('comment', args: {'body': text});
}

class BotThreadScreen extends ConsumerStatefulWidget {
  const BotThreadScreen({super.key, required this.threadId});

  final String threadId;

  @override
  ConsumerState<BotThreadScreen> createState() => _BotThreadScreenState();
}

class _BotThreadScreenState extends ConsumerState<BotThreadScreen> {
  final _controller = TextEditingController();
  final _focusNode = FocusNode();
  final Set<String> _inFlight = <String>{};
  bool _showSuggestions = false;
  bool _sendingComposer = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onTextChanged);
  }

  @override
  void dispose() {
    _controller.removeListener(_onTextChanged);
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _onTextChanged() {
    final show = _visibleSuggestions().isNotEmpty;
    if (show != _showSuggestions && mounted) {
      setState(() => _showSuggestions = show);
    }
  }

  List<String> _visibleSuggestions() {
    final text = _controller.text;
    final lastSpace = text.lastIndexOf(' ');
    final token = (lastSpace >= 0 ? text.substring(lastSpace + 1) : text)
        .toLowerCase();
    if (!token.startsWith('/') && !token.startsWith('@')) {
      return const <String>[];
    }
    return kBotCommandSuggestions
        .where((s) => s.toLowerCase().startsWith(token))
        .toList();
  }

  void _insertSuggestion(String suggestion) {
    final text = _controller.text;
    final lastSpace = text.lastIndexOf(' ');
    final next = lastSpace >= 0
        ? '${text.substring(0, lastSpace + 1)}$suggestion'
        : suggestion;
    _controller.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: next.length),
    );
  }

  BotThreadInfo? _thread() {
    final threads = ref.read(botThreadsProvider).valueOrNull;
    if (threads == null) return null;
    for (final t in threads) {
      if (t.id == widget.threadId) return t;
    }
    return null;
  }

  List<BotMessageInfo> _messages() =>
      ref.read(botMessagesProvider(widget.threadId)).valueOrNull ??
      const <BotMessageInfo>[];

  int? _runIdFrom(BotMessageInfo? m) {
    final v = m?.meta['run_id'];
    return v is num ? v.toInt() : null;
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  bool _isAskCopilot(BotActionInfo action) =>
      action.command == 'ask_copilot' ||
      action.id == 'ask_copilot' ||
      action.id == 'follow_up_comment';

  Future<void> _dispatch(
    BotThreadInfo thread, {
    required String commandId,
    required String busyKey,
    int? targetNumber,
    int? runId,
    Map<String, dynamic> args = const <String, dynamic>{},
  }) async {
    if (!_inFlight.add(busyKey)) return; // double-submission guard
    if (mounted) setState(() {});
    try {
      final controller = ref.read(botCommandControllerProvider);
      final result = await controller.sendCommand(
        threadId: thread.id,
        botLogin: thread.botLogin,
        command: commandId,
        targetNumber: targetNumber,
        runId: runId,
        args: args,
      );
      _snack(result.message);
    } finally {
      _inFlight.remove(busyKey);
      if (mounted) setState(() {});
    }
  }

  Future<void> _onActionTap(
    AppColors colors,
    BotThreadInfo thread,
    BotMessageInfo message,
    BotActionInfo action,
  ) async {
    if (_isAskCopilot(action)) {
      _controller.text = '@copilot ';
      _controller.selection =
          TextSelection.collapsed(offset: _controller.text.length);
      _focusNode.requestFocus();
      return;
    }
    await _dispatchWithPossibleBody(
      thread,
      commandId: action.command,
      busyKey: action.id,
      targetNumber: message.number,
      runId: _runIdFrom(message),
      colors: colors,
      baseArgs: const <String, dynamic>{},
    );
  }

  Future<void> _dispatchWithPossibleBody(
    BotThreadInfo thread, {
    required String commandId,
    required String busyKey,
    int? targetNumber,
    int? runId,
    required AppColors colors,
    Map<String, dynamic> baseArgs = const <String, dynamic>{},
  }) async {
    final args = Map<String, dynamic>.from(baseArgs);
    if (kDestructiveBotCommands.contains(commandId)) {
      final result = await showBotCommandConfirmSheet(
        context,
        colors: colors,
        command: commandId,
        repoFullName: thread.repoFullName,
        targetNumber: targetNumber,
      );
      if (result == null || !mounted) return;
      if (result.body != null) args['body'] = result.body;
    }
    await _dispatch(
      thread,
      commandId: commandId,
      busyKey: busyKey,
      targetNumber: targetNumber,
      runId: runId,
      args: args,
    );
  }

  Future<int?> _pickTarget(List<BotMessageInfo> messages, AppColors colors) async {
    final byNumber = <int, BotMessageInfo>{};
    for (final m in messages.reversed) {
      final n = m.number;
      if (n != null) byNumber[n] = m;
    }
    if (byNumber.length <= 1) {
      return byNumber.keys.isEmpty ? null : byNumber.keys.first;
    }
    return showModalBottomSheet<int>(
      context: context,
      backgroundColor: colors.bgSurface,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Text(
                'Choose pull request / issue',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: colors.textPrimary,
                ),
              ),
            ),
            for (final entry in byNumber.entries.toList().reversed)
              Semantics(
                button: true,
                label: 'Target ${entry.key}',
                child: InkWell(
                  onTap: () => Navigator.of(sheetContext).pop(entry.key),
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 56),
                    padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.lg, vertical: AppSpacing.md),
                    child: Text(
                      '#${entry.key} — ${entry.value.title ?? entry.value.repoFullName}',
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: colors.textPrimary),
                    ),
                  ),
                ),
              ),
            const SizedBox(height: AppSpacing.sm),
          ],
        ),
      ),
    );
  }

  Future<void> _sendFromComposer(AppColors colors) async {
    final thread = _thread();
    final text = _controller.text.trim();
    if (thread == null || text.isEmpty || _sendingComposer) return;
    final parsed = parseBotComposerText(text);
    if (parsed == null) {
      _snack('Unknown command. Try /approve, /merge or @dependabot rebase.');
      return;
    }
    if (parsed.command == 'ask_copilot' &&
        ((parsed.args['instruction'] as String?)?.trim().isEmpty ?? true)) {
      _snack('Type an instruction for Copilot after @copilot.');
      return;
    }
    final messages = _messages();
    final latest = messages.isEmpty ? null : messages.last;
    int? targetNumber;
    int? runId;
    final needsRun = parsed.command == 'rerun_failed_jobs';
    if (needsRun) {
      runId = _runIdFrom(latest);
      if (runId == null) {
        _snack('No workflow run in this thread to re-run.');
        return;
      }
    } else {
      targetNumber = await _pickTarget(messages, colors);
      if (!mounted) return;
      if (targetNumber == null) {
        _snack('No pull request or issue in this thread yet.');
        return;
      }
    }

    final args = Map<String, dynamic>.from(parsed.args);
    if (kDestructiveBotCommands.contains(parsed.command)) {
      final result = await showBotCommandConfirmSheet(
        context,
        colors: colors,
        command: parsed.command,
        repoFullName: thread.repoFullName,
        targetNumber: targetNumber,
      );
      if (result == null || !mounted) return;
      if (result.body != null) args['body'] = result.body;
      if (parsed.command == 'request_changes' &&
          ((args['body'] as String?)?.trim().isEmpty ?? true)) {
        _snack('Feedback is required to request changes.');
        return;
      }
    }

    setState(() => _sendingComposer = true);
    try {
      await _dispatch(
        thread,
        commandId: parsed.command,
        busyKey: 'composer:${parsed.command}',
        targetNumber: targetNumber,
        runId: runId,
        args: args,
      );
      _controller.clear();
    } finally {
      if (mounted) setState(() => _sendingComposer = false);
    }
  }

  Future<void> _toggleMute(BotThreadInfo thread) async {
    await ref
        .read(botPreferencesProvider.notifier)
        .toggleBotMute(thread.botLogin);
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    ref.watch(botSocketProvider);
    final threads = ref.watch(botThreadsProvider).valueOrNull;
    BotThreadInfo? thread;
    if (threads != null) {
      for (final t in threads) {
        if (t.id == widget.threadId) thread = t;
      }
    }
    final messages =
        ref.watch(botMessagesProvider(widget.threadId)).valueOrNull ??
            const <BotMessageInfo>[];
    final prefs = ref.watch(botPreferencesProvider);

    return Scaffold(
      backgroundColor: colors.bgCanvas,
      appBar: AppBar(
        backgroundColor: colors.bgSurface,
        foregroundColor: colors.textPrimary,
        elevation: 0,
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.pop(),
        ),
        titleSpacing: 0,
        title: thread == null
            ? const Text('Bot thread')
            : Row(
                children: [
                  BotAvatar(
                    botLogin: thread.botLogin,
                    avatarUrl: thread.avatarUrl,
                    radius: 18,
                    colors: colors,
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                thread.botDisplayName,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                  color: colors.textPrimary,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            BotVerifiedBadge(colors: colors, compact: true),
                          ],
                        ),
                        Text(
                          thread.repoFullName,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: 12, color: colors.textSecondary),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
        actions: [
          if (thread != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              margin: const EdgeInsets.only(right: AppSpacing.xs),
              decoration: BoxDecoration(
                color: colors.bgElevated,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: colors.borderSubtle),
              ),
              child: Text(
                'Bridged GitHub Activity',
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                  color: colors.textSecondary,
                ),
              ),
            ),
          if (thread != null)
            IconButton(
              tooltip: prefs.isThreadMuted(thread)
                  ? 'Unmute notifications'
                  : 'Mute notifications',
              icon: Icon(
                prefs.isThreadMuted(thread)
                    ? Icons.notifications_off_outlined
                    : Icons.notifications_outlined,
              ),
              onPressed: () => unawaited(_toggleMute(thread!)),
            ),
          if (thread != null)
            IconButton(
              tooltip: 'Open repository on GitHub',
              icon: const Icon(Icons.open_in_new),
              onPressed: () => launchGitHubUrl(
                  'https://github.com/${thread!.repoFullName}'),
            ),
        ],
      ),
      body: Column(
        children: [
          Divider(height: 1, color: colors.borderSubtle),
          Expanded(
            child: messages.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(AppSpacing.xl),
                      child: Text(
                        thread == null
                            ? 'Loading bot activity…'
                            : 'No activity yet for ${thread.repoFullName}. '
                                'New bot events will appear here.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: colors.textSecondary),
                      ),
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.all(AppSpacing.md),
                    itemCount: messages.length,
                    itemBuilder: (context, index) {
                      final m = messages[index];
                      return Padding(
                        padding: EdgeInsets.only(
                          bottom: index == messages.length - 1
                              ? 0
                              : AppSpacing.md,
                        ),
                        child: BotMessageCard(
                          message: m,
                          colors: colors,
                          busyActionIds: _inFlight,
                          onAction: thread == null
                              ? null
                              : (action) => unawaited(
                                    _onActionTap(colors, thread!, m, action),
                                  ),
                        ),
                      );
                    },
                  ),
          ),
          if (_showSuggestions) _suggestionPanel(colors),
          _composer(thread, colors),
        ],
      ),
    );
  }

  Widget _suggestionPanel(AppColors colors) {
    final suggestions = _visibleSuggestions();
    if (suggestions.isEmpty) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.fromLTRB(
          AppSpacing.md, 0, AppSpacing.md, AppSpacing.sm),
      decoration: BoxDecoration(
        color: colors.bgElevated,
        borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
        border: Border.all(color: colors.borderSubtle),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final s in suggestions)
            Semantics(
              button: true,
              label: 'Insert command $s',
              child: InkWell(
                onTap: () => _insertSuggestion(s),
                child: Container(
                  constraints: const BoxConstraints(minHeight: 48),
                  padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.md, vertical: AppSpacing.sm),
                  alignment: Alignment.centerLeft,
                  child: Text(
                    s.trim(),
                    style: TextStyle(
                      fontSize: 13,
                      fontFamily: 'JetBrains Mono',
                      color: colors.textPrimary,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _composer(BotThreadInfo? thread, AppColors colors) {
    final busy = _sendingComposer;
    return Container(
      color: colors.bgSurface,
      padding: EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.sm,
        AppSpacing.md,
        AppSpacing.sm + MediaQuery.paddingOf(context).bottom,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: TextField(
              controller: _controller,
              focusNode: _focusNode,
              minLines: 1,
              maxLines: 4,
              enabled: !busy,
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => unawaited(_sendFromComposer(colors)),
              decoration: InputDecoration(
                hintText: thread == null
                    ? 'Message bot…'
                    : 'Message @${thread.botLogin} or /command',
                isDense: true,
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          Semantics(
            button: true,
            enabled: !busy,
            label: 'Send bot command',
            child: IconButton.filled(
              tooltip: 'Send bot command',
              icon: busy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.send, size: 18),
              onPressed: busy ? null : () => unawaited(_sendFromComposer(colors)),
            ),
          ),
        ],
      ),
    );
  }
}
