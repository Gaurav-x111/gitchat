// GitHub-style profile status: emoji + short message, Busy toggle,
// clear-after and visibility preferences, persisted per user in
// SharedPreferences (local-only; no server field yet).
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/theme/app_spacing.dart';
import '../../di/providers.dart';

const List<String> kStatusEmojis = <String>[
  '🚀', '💻', '☕', '🐛', '🎧', '🌙', '🔥', '✅', '👀', '🎯',
];

const List<String> kStatusClearOptions = <String>[
  "Don't clear",
  '1 hour',
  '4 hours',
  'Today',
  '1 week',
];

const List<String> kStatusVisibilityOptions = <String>[
  'Public',
  'Followers',
  'Only you',
];

class ProfileStatus {
  const ProfileStatus({
    this.emoji = '🚀',
    this.message = '',
    this.busy = false,
    this.clearAfter = "Don't clear",
    this.visibility = 'Public',
  });

  final String emoji;
  final String message;
  final bool busy;
  final String clearAfter;
  final String visibility;

  bool get isEmpty => message.trim().isEmpty && !busy;

  String get displayText => message.trim().isEmpty
      ? (busy ? 'Busy' : '')
      : (busy ? '$message · Busy' : message);

  Map<String, dynamic> toJson() => <String, dynamic>{
        'emoji': emoji,
        'message': message,
        'busy': busy,
        'clearAfter': clearAfter,
        'visibility': visibility,
      };

  factory ProfileStatus.fromJson(Map<String, dynamic> json) => ProfileStatus(
        emoji: json['emoji'] as String? ?? '🚀',
        message: json['message'] as String? ?? '',
        busy: json['busy'] as bool? ?? false,
        clearAfter: json['clearAfter'] as String? ?? "Don't clear",
        visibility: json['visibility'] as String? ?? 'Public',
      );

  ProfileStatus copyWith({
    String? emoji,
    String? message,
    bool? busy,
    String? clearAfter,
    String? visibility,
  }) =>
      ProfileStatus(
        emoji: emoji ?? this.emoji,
        message: message ?? this.message,
        busy: busy ?? this.busy,
        clearAfter: clearAfter ?? this.clearAfter,
        visibility: visibility ?? this.visibility,
      );
}

String profileStatusKey(String username) => 'profile_status_$username';

class ProfileStatusNotifier extends StateNotifier<ProfileStatus> {
  ProfileStatusNotifier(this._prefs, this._username)
      : super(_load(_prefs, _username));

  final SharedPreferences _prefs;
  final String _username;

  static ProfileStatus _load(SharedPreferences prefs, String username) {
    final raw = prefs.getString(profileStatusKey(username));
    if (raw == null || raw.isEmpty) return const ProfileStatus();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return ProfileStatus.fromJson(decoded.cast<String, dynamic>());
      }
    } on Object catch (_) {
      // Corrupt value: fall back to empty status.
    }
    return const ProfileStatus();
  }

  Future<void> save(ProfileStatus status) async {
    state = status;
    await _prefs.setString(
        profileStatusKey(_username), jsonEncode(status.toJson()));
  }

  Future<void> clear() async {
    state = const ProfileStatus();
    await _prefs.remove(profileStatusKey(_username));
  }
}

final profileStatusProvider =
    StateNotifierProvider.family<ProfileStatusNotifier, ProfileStatus, String>(
        (ref, username) {
  return ProfileStatusNotifier(ref.watch(sharedPreferencesProvider), username);
});

Future<void> showEditStatusSheet(
  BuildContext context,
  WidgetRef ref,
  String username,
) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => EditStatusSheet(username: username),
  );
}

class EditStatusSheet extends ConsumerStatefulWidget {
  const EditStatusSheet({super.key, required this.username});

  final String username;

  @override
  ConsumerState<EditStatusSheet> createState() => _EditStatusSheetState();
}

class _EditStatusSheetState extends ConsumerState<EditStatusSheet> {
  late final TextEditingController _message;
  late ProfileStatus _draft;

  @override
  void initState() {
    super.initState();
    _draft = ref.read(profileStatusProvider(widget.username));
    _message = TextEditingController(text: _draft.message);
  }

  @override
  void dispose() {
    _message.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    await ref
        .read(profileStatusProvider(widget.username).notifier)
        .save(_draft.copyWith(message: _message.text));
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _clear() async {
    await ref
        .read(profileStatusProvider(widget.username).notifier)
        .clear();
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          AppSpacing.lg,
          AppSpacing.sm,
          AppSpacing.lg,
          AppSpacing.lg + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Edit Status',
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: AppSpacing.md),
            Wrap(
              spacing: AppSpacing.sm,
              children: [
                for (final emoji in kStatusEmojis)
                  ChoiceChip(
                    label: Text(emoji),
                    selected: _draft.emoji == emoji,
                    onSelected: (_) =>
                        setState(() => _draft = _draft.copyWith(emoji: emoji)),
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: _message,
              maxLength: 80,
              onChanged: (v) => _draft = _draft.copyWith(message: v),
              decoration: const InputDecoration(
                hintText: "What's happening?",
                prefixIcon: Icon(Icons.edit_outlined),
              ),
            ),
            SwitchListTile(
              title: const Text('Busy'),
              subtitle: const Text('Shows a do-not-disturb indicator'),
              value: _draft.busy,
              onChanged: (v) =>
                  setState(() => _draft = _draft.copyWith(busy: v)),
            ),
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<String>(
                    initialValue: kStatusClearOptions.contains(_draft.clearAfter)
                        ? _draft.clearAfter
                        : "Don't clear",
                    decoration: const InputDecoration(
                        labelText: 'Clear status after'),
                    items: [
                      for (final option in kStatusClearOptions)
                        DropdownMenuItem(value: option, child: Text(option)),
                    ],
                    onChanged: (v) => setState(
                        () => _draft = _draft.copyWith(clearAfter: v ?? "Don't clear")),
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: DropdownButtonFormField<String>(
                    initialValue: kStatusVisibilityOptions.contains(_draft.visibility)
                        ? _draft.visibility
                        : 'Public',
                    decoration: const InputDecoration(labelText: 'Visibility'),
                    items: [
                      for (final option in kStatusVisibilityOptions)
                        DropdownMenuItem(value: option, child: Text(option)),
                    ],
                    onChanged: (v) => setState(
                        () => _draft = _draft.copyWith(visibility: v ?? 'Public')),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            // Quick shortcuts (GitHub profile pills).
            Wrap(
              spacing: AppSpacing.sm,
              children: [
                _shortcut(context, 'Issues', '/notifications'),
                _shortcut(context, 'Pull Requests', '/notifications'),
                _shortcut(context, 'Top Repositories', '/code'),
                _shortcut(context, 'Starred', '/code'),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            Row(
              children: [
                TextButton(
                  onPressed: _clear,
                  child: const Text('CLEAR STATUS'),
                ),
                const Spacer(),
                FilledButton(onPressed: _save, child: const Text('Save')),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _shortcut(BuildContext context, String label, String path) {
    return ActionChip(
      label: Text(label),
      onPressed: () {
        Navigator.of(context).pop();
        context.go(path);
      },
    );
  }
}
