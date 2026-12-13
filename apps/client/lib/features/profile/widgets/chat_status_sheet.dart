// apps/client/lib/features/profile/widgets/chat_status_sheet.dart
// Dedicated *Chat Status* (presence inside GitChat) — completely separate
// from the GitHub-style profile status in profile_status_sheet.dart.
// Persisted locally under `chat_status_<username>` and synced to the
// Worker via POST /auth/chat-status; peers are read via
// GET /auth/chat-status/:username.
import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/theme/app_spacing.dart';
import '../../di/providers.dart';

class ChatStatusPreset {
  const ChatStatusPreset({
    required this.id,
    required this.label,
    required this.emoji,
    required this.dotColorValue,
  });

  final String id;
  final String label;
  final String emoji;
  final int dotColorValue;
}

const List<ChatStatusPreset> kChatStatusPresets = <ChatStatusPreset>[
  ChatStatusPreset(
      id: 'available', label: 'Available', emoji: '🟢', dotColorValue: 0xFF3FB950),
  ChatStatusPreset(
      id: 'coding', label: 'Coding', emoji: '💻', dotColorValue: 0xFFBC8CFF),
  ChatStatusPreset(
      id: 'busy', label: 'Busy', emoji: '🔴', dotColorValue: 0xFFF85149),
  ChatStatusPreset(
      id: 'meeting',
      label: 'In a meeting',
      emoji: '📅',
      dotColorValue: 0xFFD29922),
  ChatStatusPreset(
      id: 'college',
      label: 'At college / class',
      emoji: '🎓',
      dotColorValue: 0xFF58A6FF),
  ChatStatusPreset(
      id: 'battery-low',
      label: 'Battery low',
      emoji: '🪫',
      dotColorValue: 0xFFD29922),
  ChatStatusPreset(
      id: 'custom', label: 'Custom chat status', emoji: '✏️', dotColorValue: 0xFF8B949E),
];

ChatStatusPreset chatStatusPresetById(String id) => kChatStatusPresets.firstWhere(
      (p) => p.id == id,
      orElse: () => kChatStatusPresets.first,
    );

class ChatStatus {
  const ChatStatus({
    this.presetId = 'available',
    this.emoji = '',
    this.text = '',
  });

  final String presetId;
  final String emoji;
  final String text;

  ChatStatusPreset get preset => chatStatusPresetById(presetId);

  /// Dot shown next to avatars/names.
  Color get dotColor => Color(preset.dotColorValue);

  String get effectiveEmoji => emoji.isNotEmpty ? emoji : preset.emoji;

  bool get isDefault => presetId == 'available' && text.trim().isEmpty;

  /// One-line badge text ('' when nothing worth showing).
  String get badgeText {
    final label = text.trim().isNotEmpty ? text.trim() : preset.label;
    if (presetId == 'available' && text.trim().isEmpty) return '';
    return '$effectiveEmoji $label';
  }

  ChatStatus copyWith({String? presetId, String? emoji, String? text}) =>
      ChatStatus(
        presetId: presetId ?? this.presetId,
        emoji: emoji ?? this.emoji,
        text: text ?? this.text,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'preset': presetId,
        'emoji': effectiveEmoji,
        'text': text,
      };

  factory ChatStatus.fromJson(Map<String, dynamic> json) => ChatStatus(
        presetId: (json['preset'] ?? json['presetId'] ?? 'available').toString(),
        emoji: (json['emoji'] ?? '').toString(),
        text: (json['text'] ?? '').toString(),
      );
}

String chatStatusKey(String username) =>
    'chat_status_${username.trim().replaceFirst(RegExp(r'^@+'), '').toLowerCase()}';

ChatStatus? readChatStatusCache(SharedPreferences prefs, String username) {
  try {
    final raw = prefs.getString(chatStatusKey(username));
    if (raw == null || raw.isEmpty) return null;
    final decoded = jsonDecode(raw);
    if (decoded is Map) return ChatStatus.fromJson(decoded.cast<String, dynamic>());
  } on Object catch (_) {
    // Corrupt cache: treat as unset.
  }
  return null;
}

typedef ChatStatusSync = Future<void> Function(ChatStatus? status);

class ChatStatusNotifier extends StateNotifier<ChatStatus> {
  ChatStatusNotifier(this._prefs, this._username, {ChatStatusSync? sync})
      : _sync = sync,
        super(readChatStatusCache(_prefs, _username) ?? const ChatStatus());

  final SharedPreferences _prefs;
  final String _username;
  final ChatStatusSync? _sync;

  Future<void> save(ChatStatus status) async {
    state = status;
    await _prefs.setString(
        chatStatusKey(_username), jsonEncode(status.toJson()));
    final sync = _sync;
    if (sync != null) {
      unawaited(sync(status).catchError((Object _) {}));
    }
  }

  Future<void> setPreset(String presetId) => save(state.copyWith(presetId: presetId));

  Future<void> clear() async {
    state = const ChatStatus();
    await _prefs.remove(chatStatusKey(_username));
    final sync = _sync;
    if (sync != null) {
      unawaited(sync(null).catchError((Object _) {}));
    }
  }
}

final chatStatusProvider =
    StateNotifierProvider.family<ChatStatusNotifier, ChatStatus, String>(
        (ref, username) {
  final prefs = ref.watch(sharedPreferencesProvider);
  final clean = username.trim().replaceFirst(RegExp(r'^@+'), '');
  return ChatStatusNotifier(prefs, clean, sync: (status) async {
    // Only sync our own status; viewing a peer's picker is local-only.
    final me = ref.read(authNotifierProvider).user?.username ?? '';
    if (me.isEmpty || me.toLowerCase() != clean.toLowerCase()) return;
    await ref.read(dioClientProvider).post<dynamic>(
      '/auth/chat-status',
      data: <String, dynamic>{
        'chat_status': status == null || status.isDefault
            ? null
            : <String, dynamic>{
                'preset': status.presetId,
                'emoji': status.effectiveEmoji,
                'text': status.text,
              },
      },
    );
  });
});

/// A peer's live Chat Status from the Worker (cached locally on success,
/// stale cache on failure). Null = unset/unknown.
final peerChatStatusProvider =
    FutureProvider.family<ChatStatus?, String>((ref, username) async {
  final clean = username.trim().replaceFirst(RegExp(r'^@+'), '');
  if (clean.isEmpty) return null;
  final prefs = ref.watch(sharedPreferencesProvider);
  try {
    final response = await ref.watch(dioClientProvider).get<dynamic>(
          '/auth/chat-status/${Uri.encodeComponent(clean)}',
        );
    final data = response.data;
    final raw = data is Map ? data['chat_status'] : null;
    if (raw == null) return readChatStatusCache(prefs, clean);
    if (raw is Map) {
      final status = ChatStatus.fromJson(raw.cast<String, dynamic>());
      unawaited(prefs.setString(
          chatStatusKey(clean), jsonEncode(status.toJson())));
      return status;
    }
  } on Object catch (_) {
    // Offline/API down: fall back to the last cached status.
  }
  return readChatStatusCache(prefs, clean);
});

Future<void> showChatStatusSheet(
  BuildContext context,
  WidgetRef ref,
  String username,
) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => ChatStatusSheet(username: username),
  );
}

class ChatStatusSheet extends ConsumerStatefulWidget {
  const ChatStatusSheet({super.key, required this.username});

  final String username;

  @override
  ConsumerState<ChatStatusSheet> createState() => _ChatStatusSheetState();
}

class _ChatStatusSheetState extends ConsumerState<ChatStatusSheet> {
  late final TextEditingController _text;
  late final TextEditingController _emoji;
  late ChatStatus _draft;

  @override
  void initState() {
    super.initState();
    _draft = ref.read(chatStatusProvider(widget.username));
    _text = TextEditingController(text: _draft.text);
    _emoji = TextEditingController(text: _draft.emoji);
  }

  @override
  void dispose() {
    _text.dispose();
    _emoji.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final next = _draft.copyWith(text: _text.text, emoji: _emoji.text.trim());
    await ref.read(chatStatusProvider(widget.username).notifier).save(next);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    // isScrollControlled (set by showChatStatusSheet) + viewInsets
    // padding + SingleChildScrollView: with the soft keyboard open the
    // content scrolls instead of overflowing (the old fixed Column threw
    // a RenderFlex overflow by a few px).
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.sm,
            AppSpacing.lg,
            AppSpacing.lg,
          ),
          child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Chat status',
                style: Theme.of(context).textTheme.titleMedium),
            Text(
              'Shown only inside GitChat — your GitHub profile status is unchanged.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: AppSpacing.md),
            for (final preset in kChatStatusPresets)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: CircleAvatar(
                  radius: 6,
                  backgroundColor: Color(preset.dotColorValue),
                ),
                title: Text(preset.emoji == '✏️'
                    ? '${preset.label} (emoji + text below)'
                    : preset.label),
                trailing: _draft.presetId == preset.id
                    ? const Icon(Icons.check, size: 18)
                    : null,
                onTap: () =>
                    setState(() => _draft = _draft.copyWith(presetId: preset.id)),
              ),
            const SizedBox(height: AppSpacing.md),
            Row(
              children: [
                SizedBox(
                  width: 72,
                  child: TextField(
                    controller: _emoji,
                    maxLength: 4,
                    decoration: const InputDecoration(
                      labelText: 'Emoji',
                      counterText: '',
                    ),
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: TextField(
                    controller: _text,
                    maxLength: 40,
                    decoration: const InputDecoration(
                      labelText: 'Custom chat status',
                      hintText: 'e.g. Shipping the release',
                      counterText: '',
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            Row(
              children: [
                TextButton(
                  onPressed: () async {
                    await ref
                        .read(chatStatusProvider(widget.username).notifier)
                        .clear();
                    if (!context.mounted) return;
                    Navigator.of(context).pop();
                  },
                  child: const Text('CLEAR STATUS'),
                ),
                const Spacer(),
                FilledButton(onPressed: _save, child: const Text('Save')),
              ],
            ),
            ],
          ),
        ),
      ),
    );
  }
}
