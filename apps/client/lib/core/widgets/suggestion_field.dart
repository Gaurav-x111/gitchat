// apps/client/lib/core/widgets/suggestion_field.dart
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../features/di/providers.dart';
import '../theme/app_spacing.dart';
import '../theme/app_theme.dart';

typedef _Token = ({String trigger, String query, int start});

class _Suggestion {
  const _Suggestion({
    required this.label,
    this.subtitle = '',
    required this.insert,
  });

  final String label;
  final String subtitle;
  final String insert;
}

const List<_Suggestion> _commands = <_Suggestion>[
  _Suggestion(label: '/help', subtitle: 'List available bot commands', insert: '/help '),
  _Suggestion(label: '/repos', subtitle: 'Your repositories', insert: '/repos '),
  _Suggestion(label: '/workflows', subtitle: 'GitHub Actions workflows', insert: '/workflows '),
  _Suggestion(label: '/prs', subtitle: 'Open pull requests', insert: '/prs '),
  _Suggestion(label: '/issues', subtitle: 'Open issues', insert: '/issues '),
  _Suggestion(label: '/comment', subtitle: 'Comment on an issue', insert: '/comment '),
];

/// Text field with inline @mention and /command suggestions. Following
/// developers are filtered instantly; live GitHub users arrive after a short
/// debounce so typing never blocks the UI.
class SuggestionField extends ConsumerStatefulWidget {
  const SuggestionField({
    super.key,
    required this.controller,
    this.decoration,
    this.maxLines = 1,
    this.minLines = 1,
    this.autofocus = false,
    this.textInputAction,
    this.onSubmitted,
    this.allowCommands = false,
  });

  final TextEditingController controller;
  final InputDecoration? decoration;
  final int maxLines;
  final int minLines;
  final bool autofocus;
  final TextInputAction? textInputAction;
  final ValueChanged<String>? onSubmitted;
  final bool allowCommands;

  @override
  ConsumerState<SuggestionField> createState() => _SuggestionFieldState();
}

class _SuggestionFieldState extends ConsumerState<SuggestionField> {
  Timer? _debounce;
  String _debouncedQuery = '';
  int _highlight = 0;
  bool _show = false;
  List<_Suggestion> _current = const <_Suggestion>[];

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onControllerChanged);
    _show = _activeToken() != null;
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    _debounce?.cancel();
    super.dispose();
  }

  void _onControllerChanged() {
    final token = _activeToken();
    final query = token?.query ?? '';
    _debounce?.cancel();
    if (!mounted) return;
    setState(() {
      _show = token != null;
      _highlight = 0;
    });
    if (token != null && token.trigger == '@' && query.length >= 2) {
      _debounce = Timer(const Duration(milliseconds: 250), () {
        if (mounted) setState(() => _debouncedQuery = query);
      });
    } else if (_debouncedQuery.isNotEmpty) {
      _debouncedQuery = '';
    }
  }

  _Token? _activeToken() {
    final cursor = widget.controller.selection.baseOffset;
    if (cursor < 0) return null;
    final before = widget.controller.text.substring(0, cursor);
    final match = RegExp(r'(?:^|\s)([@/])([A-Za-z0-9_-]*)$').firstMatch(before);
    if (match == null) return null;
    final trigger = match.group(1)!;
    if (trigger == '/' && !widget.allowCommands) return null;
    final query = match.group(2)!;
    return (
      trigger: trigger,
      query: query,
      start: cursor - query.length - 1,
    );
  }

  List<_Suggestion> _suggestions(_Token token) {
    final query = token.query.toLowerCase();
    if (token.trigger == '/') {
      return _commands
          .where((item) => item.label.toLowerCase().contains(query))
          .toList();
    }

    final following = ref.watch(githubFollowingProvider).valueOrNull ??
        const <FollowingUser>[];
    final remote = token.trigger == '@' && _debouncedQuery.length >= 2
        ? ref.watch(githubUserSearchProvider(_debouncedQuery)).valueOrNull ??
            const <FollowingUser>[]
        : const <FollowingUser>[];

    final seen = <String>{};
    final items = <_Suggestion>[];
    for (final user in <FollowingUser>[...following, ...remote]) {
      if (user.username.isEmpty ||
          !user.username.toLowerCase().contains(query) ||
          !seen.add(user.username.toLowerCase())) {
        continue;
      }
      items.add(_Suggestion(
        label: '@${user.username}',
        subtitle: user.displayName ?? '',
        insert: '@${user.username} ',
      ));
    }
    return items.take(8).toList();
  }

  void _insert(_Suggestion suggestion, _Token token) {
    final cursor = widget.controller.selection.baseOffset;
    final text = widget.controller.text;
    final next =
        '${text.substring(0, token.start)}${suggestion.insert}${text.substring(cursor)}';
    final position = token.start + suggestion.insert.length;
    widget.controller.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: position),
    );
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent || _current.isEmpty) {
      return KeyEventResult.ignored;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
      setState(() => _highlight = (_highlight + 1) % _current.length);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
      setState(() =>
          _highlight = (_highlight - 1 + _current.length) % _current.length);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      setState(() => _show = false);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.enter) {
      final token = _activeToken();
      if (token != null && _show) {
        _insert(_current[_highlight.clamp(0, _current.length - 1)], token);
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    final token = _activeToken();
    final suggestions = token == null ? <_Suggestion>[] : _suggestions(token);
    _current = suggestions;
    final visible = _show && suggestions.isNotEmpty;
    final index =
        suggestions.isEmpty ? 0 : _highlight.clamp(0, suggestions.length - 1);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (visible)
          Container(
            margin: const EdgeInsets.only(bottom: AppSpacing.xs),
            decoration: BoxDecoration(
              color: colors.bgElevated,
              borderRadius: BorderRadius.circular(AppSpacing.inputRadius),
              border: Border.all(color: colors.borderSubtle),
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 240),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < suggestions.length; i++)
                      InkWell(
                        onTap: () {
                          final active = _activeToken();
                          if (active != null) _insert(suggestions[i], active);
                        },
                        child: Container(
                          color: i == index
                              ? colors.accentBlue.withValues(alpha: 0.14)
                              : null,
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.md,
                            vertical: AppSpacing.sm,
                          ),
                          child: Row(
                            children: [
                              Icon(
                                token?.trigger == '/'
                                    ? Icons.terminal
                                    : Icons.alternate_email,
                                size: 14,
                                color: colors.accentBlue,
                              ),
                              const SizedBox(width: AppSpacing.sm),
                              Text(
                                suggestions[i].label,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: colors.textPrimary,
                                ),
                              ),
                              const SizedBox(width: AppSpacing.sm),
                              Expanded(
                                child: Text(
                                  suggestions[i].subtitle,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: colors.textSecondary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        Focus(
          onKeyEvent: _onKey,
          child: TextField(
            controller: widget.controller,
            maxLines: widget.maxLines,
            minLines: widget.minLines,
            autofocus: widget.autofocus,
            textInputAction: widget.textInputAction,
            onSubmitted: widget.onSubmitted,
            decoration: widget.decoration ??
                const InputDecoration(hintText: 'Message or type @ to mention'),
          ),
        ),
      ],
    );
  }
}
