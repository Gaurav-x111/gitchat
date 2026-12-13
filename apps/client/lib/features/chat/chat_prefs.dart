// apps/client/lib/features/chat/chat_prefs.dart
// Per-chat WhatsApp-style preferences, persisted locally in
// SharedPreferences as JSON: pinned message, mute, disappearing-message
// timer, and chat theme (bubble accent + wallpaper). Pinned *chats* are a
// separate global set used to sort the Messages list.
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../di/providers.dart';

class ChatThemePreset {
  const ChatThemePreset({
    required this.id,
    required this.label,
    required this.accentColorValue,
    required this.wallpaper,
  });

  final String id;
  final String label;
  final int accentColorValue;

  /// 0 = none, 1 = dots, 2 = grid (wallpaper pattern over the chat canvas).
  final int wallpaper;

  Color get accent => Color(accentColorValue);
}

const List<ChatThemePreset> kChatThemes = <ChatThemePreset>[
  ChatThemePreset(
      id: 'github-blue',
      label: 'GitHub Blue',
      accentColorValue: 0xFF58A6FF,
      wallpaper: 0),
  ChatThemePreset(
      id: 'emerald',
      label: 'Emerald',
      accentColorValue: 0xFF3FB950,
      wallpaper: 1),
  ChatThemePreset(
      id: 'violet',
      label: 'Violet',
      accentColorValue: 0xFFBC8CFF,
      wallpaper: 1),
  ChatThemePreset(
      id: 'amber', label: 'Amber', accentColorValue: 0xFFD29922, wallpaper: 2),
  ChatThemePreset(
      id: 'rose', label: 'Rose', accentColorValue: 0xFFF778BA, wallpaper: 2),
  ChatThemePreset(
      id: 'classic-dark',
      label: 'Classic Dark',
      accentColorValue: 0xFF30363D,
      wallpaper: 0),
];

ChatThemePreset chatThemeById(String id) => kChatThemes.firstWhere(
      (t) => t.id == id,
      orElse: () => kChatThemes.first,
    );

class ChatPrefs {
  const ChatPrefs({
    this.pinnedMessageId,
    this.pinnedMessageText = '',
    this.muted = false,
    this.disappearingHours = 0,
    this.themeId = 'github-blue',
  });

  final String? pinnedMessageId;
  final String pinnedMessageText;
  final bool muted;

  /// 0 = off, else 24h / 7d / 90d expressed in hours.
  final int disappearingHours;

  final String themeId;

  ChatThemePreset get theme => chatThemeById(themeId);

  bool get hasPinnedMessage => pinnedMessageId != null;

  ChatPrefs copyWith({
    String? pinnedMessageId,
    String? pinnedMessageText,
    bool? muted,
    int? disappearingHours,
    String? themeId,
    bool clearPinnedMessage = false,
  }) =>
      ChatPrefs(
        pinnedMessageId:
            clearPinnedMessage ? null : (pinnedMessageId ?? this.pinnedMessageId),
        pinnedMessageText: clearPinnedMessage
            ? ''
            : (pinnedMessageText ?? this.pinnedMessageText),
        muted: muted ?? this.muted,
        disappearingHours: disappearingHours ?? this.disappearingHours,
        themeId: themeId ?? this.themeId,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'pinnedMessageId': pinnedMessageId,
        'pinnedMessageText': pinnedMessageText,
        'muted': muted,
        'disappearingHours': disappearingHours,
        'themeId': themeId,
      };

  factory ChatPrefs.fromJson(Map<String, dynamic> json) => ChatPrefs(
        pinnedMessageId: json['pinnedMessageId'] as String?,
        pinnedMessageText: json['pinnedMessageText'] as String? ?? '',
        muted: json['muted'] as bool? ?? false,
        disappearingHours: (json['disappearingHours'] as num?)?.toInt() ?? 0,
        themeId: json['themeId'] as String? ?? 'github-blue',
      );
}

String chatPrefsKey(String username) =>
    'chat_prefs_${username.trim().replaceFirst(RegExp(r'^@+'), '').toLowerCase()}';

class ChatPrefsNotifier extends StateNotifier<ChatPrefs> {
  ChatPrefsNotifier(this._prefs, this._username) : super(_load(_prefs, _username));

  final SharedPreferences _prefs;
  final String _username;

  static ChatPrefs _load(SharedPreferences prefs, String username) {
    try {
      final raw = prefs.getString(chatPrefsKey(username));
      if (raw == null || raw.isEmpty) return const ChatPrefs();
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return ChatPrefs.fromJson(decoded.cast<String, dynamic>());
      }
    } on Object catch (_) {
      // Corrupt value: fall back to defaults.
    }
    return const ChatPrefs();
  }

  Future<void> save(ChatPrefs next) async {
    state = next;
    await _prefs.setString(
        chatPrefsKey(_username), jsonEncode(next.toJson()));
  }

  Future<void> pinMessage(String id, String text) =>
      save(state.copyWith(pinnedMessageId: id, pinnedMessageText: text));

  Future<void> unpinMessage() => save(state.copyWith(clearPinnedMessage: true));

  Future<void> setMuted(bool value) => save(state.copyWith(muted: value));

  Future<void> setDisappearingHours(int hours) =>
      save(state.copyWith(disappearingHours: hours));

  Future<void> setTheme(String themeId) => save(state.copyWith(themeId: themeId));
}

final chatPrefsProvider =
    StateNotifierProvider.family<ChatPrefsNotifier, ChatPrefs, String>(
        (ref, username) {
  return ChatPrefsNotifier(ref.watch(sharedPreferencesProvider), username);
});

// ── Pinned conversations (Messages list) ─────────────────────────────

const String kPinnedChatsKey = 'pinned_chats_v1';

bool isPinnedChat(Set<String> pinned, String username) =>
    pinned.contains(username.trim().toLowerCase());

/// Stable partition: pinned chats first, original relative order kept.
List<T> sortPinnedFirst<T>(List<T> items, String Function(T) usernameOf,
    Set<String> pinned) {
  final pinnedItems = <T>[];
  final rest = <T>[];
  for (final item in items) {
    (isPinnedChat(pinned, usernameOf(item)) ? pinnedItems : rest).add(item);
  }
  return <T>[...pinnedItems, ...rest];
}

class PinnedChatsNotifier extends StateNotifier<Set<String>> {
  PinnedChatsNotifier(this._prefs) : super(_load(_prefs));

  final SharedPreferences _prefs;

  static Set<String> _load(SharedPreferences prefs) {
    final raw = prefs.getString(kPinnedChatsKey);
    if (raw == null || raw.isEmpty) return const <String>{};
    return raw
        .split(',')
        .map((e) => e.trim().toLowerCase())
        .where((e) => e.isNotEmpty)
        .toSet();
  }

  Future<void> toggle(String username) async {
    final clean = username.trim().toLowerCase();
    if (clean.isEmpty) return;
    final next = <String>{...state};
    if (!next.remove(clean)) next.add(clean);
    state = next;
    await _prefs.setString(kPinnedChatsKey, next.join(','));
  }

  Future<void> setPinned(String username, bool pinned) async {
    final clean = username.trim().toLowerCase();
    if (clean.isEmpty) return;
    final next = <String>{...state};
    if (pinned) {
      next.add(clean);
    } else {
      next.remove(clean);
    }
    state = next;
    await _prefs.setString(kPinnedChatsKey, next.join(','));
  }
}

final pinnedChatsProvider =
    StateNotifierProvider<PinnedChatsNotifier, Set<String>>(
        (ref) => PinnedChatsNotifier(ref.watch(sharedPreferencesProvider)));
