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

/// Global key read when a peer has no per-chat preferences yet.
const String kGlobalChatThemeKey = 'global_chat_theme_v1';

const List<ChatThemePreset> kChatThemes = <ChatThemePreset>[
  ChatThemePreset(
      id: 'github-blue',
      label: 'Midnight Default',
      accentColorValue: 0xFF58A6FF,
      wallpaper: 0),
  ChatThemePreset(
      id: 'github-dimmed',
      label: 'GitHub Dimmed',
      accentColorValue: 0xFF79C0FF,
      wallpaper: 0),
  ChatThemePreset(
      id: 'amoled',
      label: 'AMOLED Pure Black',
      accentColorValue: 0xFF8B949E,
      wallpaper: 0),
  ChatThemePreset(
      id: 'forest',
      label: 'Forest Terminal',
      accentColorValue: 0xFF3FB950,
      wallpaper: 1),
  ChatThemePreset(
      id: 'ocean',
      label: 'Ocean Slate',
      accentColorValue: 0xFF39C5CF,
      wallpaper: 1),
  ChatThemePreset(
      id: 'plum',
      label: 'Sunset Plum',
      accentColorValue: 0xFFBC8CFF,
      wallpaper: 2),
  ChatThemePreset(
      id: 'cyber-grid',
      label: 'Cyber Grid',
      accentColorValue: 0xFF39FF88,
      wallpaper: 2),
  ChatThemePreset(
      id: 'soft-light',
      label: 'Soft Light',
      accentColorValue: 0xFF0969DA,
      wallpaper: 0),
];

ChatThemePreset chatThemeById(String id) {
  if (id == 'emerald') {
    return kChatThemes.firstWhere((t) => t.id == 'forest');
  }
  if (id == 'violet') {
    return kChatThemes.firstWhere((t) => t.id == 'plum');
  }
  return kChatThemes.firstWhere(
    (t) => t.id == id,
    orElse: () => kChatThemes.first,
  );
}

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
      if (raw == null || raw.isEmpty) {
        final global = prefs.getString(kGlobalChatThemeKey);
        if (global != null && global.isNotEmpty) {
          return ChatPrefs(themeId: global);
        }
        return const ChatPrefs();
      }
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return ChatPrefs.fromJson(decoded.cast<String, dynamic>());
      }
    } on Object catch (_) {
      // Corrupt value: fall back to defaults.
    }
    final global = prefs.getString(kGlobalChatThemeKey);
    return global != null && global.isNotEmpty
        ? ChatPrefs(themeId: global)
        : const ChatPrefs();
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

  Future<void> setTheme(String themeId) async {
    await save(state.copyWith(themeId: themeId));
    await _prefs.setString(kGlobalChatThemeKey, themeId);
  }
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
