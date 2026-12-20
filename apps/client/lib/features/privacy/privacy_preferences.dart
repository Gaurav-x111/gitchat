// apps/client/lib/features/privacy/privacy_preferences.dart
import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

const String kReadReceiptsHonestNote =
    'Disabling read receipts only stops sending yours; other people may still send theirs.';
const String kTypingIndicatorsHonestNote =
    'Typing indicators are ephemeral WebSocket signals only — never stored in D1.';
const String kLocalHistoryDescription =
    'Stored on this device only. Other members still see edited/deleted status; does not change server-stored group chat behavior.';
const String kLocalHistoryEnabledPrefsKey =
    'privacy_local_history_enabled_v1';

class ChatPrivacyOverride {
  const ChatPrivacyOverride({this.sendReadReceipts, this.sendTypingIndicators});

  final bool? sendReadReceipts;
  final bool? sendTypingIndicators;

  bool get isEmpty => sendReadReceipts == null && sendTypingIndicators == null;

  Map<String, dynamic> toJson() => <String, dynamic>{
        if (sendReadReceipts != null) 'read': sendReadReceipts,
        if (sendTypingIndicators != null) 'typing': sendTypingIndicators,
      };

  factory ChatPrivacyOverride.fromJson(Map<String, dynamic> json) =>
      ChatPrivacyOverride(
        sendReadReceipts: json['read'] is bool ? json['read'] as bool : null,
        sendTypingIndicators:
            json['typing'] is bool ? json['typing'] as bool : null,
      );
}

/// Privacy toggles persisted locally (never sent to a server).
class PrivacyPreferences {
  const PrivacyPreferences({
    this.sendReadReceipts = true,
    this.sendTypingIndicators = true,
    this.hideNamesInChatList = false,
    this.hideAvatarsInChatList = false,
    this.localHistoryEnabled = false,
    this.overrides = const <String, ChatPrivacyOverride>{},
  });

  final bool sendReadReceipts;
  final bool sendTypingIndicators;
  final bool hideNamesInChatList;
  final bool hideAvatarsInChatList;
  final bool localHistoryEnabled;
  final Map<String, ChatPrivacyOverride> overrides;

  static String normalizeKey(String chatKey) => chatKey.trim().toLowerCase();

  bool effectiveReadReceipts(String chatKey) {
    final override = overrides[normalizeKey(chatKey)]?.sendReadReceipts;
    return override ?? sendReadReceipts;
  }

  bool effectiveTyping(String chatKey) {
    final override = overrides[normalizeKey(chatKey)]?.sendTypingIndicators;
    return override ?? sendTypingIndicators;
  }

  PrivacyPreferences copyWith({
    bool? sendReadReceipts,
    bool? sendTypingIndicators,
    bool? hideNamesInChatList,
    bool? hideAvatarsInChatList,
    bool? localHistoryEnabled,
    Map<String, ChatPrivacyOverride>? overrides,
  }) =>
      PrivacyPreferences(
        sendReadReceipts: sendReadReceipts ?? this.sendReadReceipts,
        sendTypingIndicators: sendTypingIndicators ?? this.sendTypingIndicators,
        hideNamesInChatList: hideNamesInChatList ?? this.hideNamesInChatList,
        hideAvatarsInChatList:
            hideAvatarsInChatList ?? this.hideAvatarsInChatList,
        localHistoryEnabled: localHistoryEnabled ?? this.localHistoryEnabled,
        overrides: overrides ?? this.overrides,
      );
}

class PrivacyPreferencesController extends StateNotifier<PrivacyPreferences> {
  PrivacyPreferencesController(this._prefs) : super(const PrivacyPreferences()) {
    _load();
  }

  final SharedPreferences? _prefs;

  static const String _readKey = 'privacy_send_read_receipts_v1';
  static const String _typingKey = 'privacy_send_typing_indicators_v1';
  static const String _hideNamesKey = 'privacy_hide_names_chat_list_v1';
  static const String _hideAvatarsKey = 'privacy_hide_avatars_chat_list_v1';
  static const String _historyKey = kLocalHistoryEnabledPrefsKey;
  static const String _overridesKey = 'privacy_overrides_v1';

  void _load() {
    final prefs = _prefs;
    if (prefs == null) return;
    Map<String, ChatPrivacyOverride> overrides =
        const <String, ChatPrivacyOverride>{};
    final rawOverrides = prefs.getString(_overridesKey);
    if (rawOverrides != null && rawOverrides.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawOverrides);
        if (decoded is Map) {
          final parsed = <String, ChatPrivacyOverride>{};
          decoded.forEach((key, value) {
            if (value is Map) {
              final ov =
                  ChatPrivacyOverride.fromJson(Map<String, dynamic>.from(value));
              if (!ov.isEmpty) {
                parsed[PrivacyPreferences.normalizeKey('$key')] = ov;
              }
            }
          });
          overrides = parsed;
        }
      } catch (_) {
        overrides = const <String, ChatPrivacyOverride>{};
      }
    }
    state = PrivacyPreferences(
      sendReadReceipts: prefs.getBool(_readKey) ?? true,
      sendTypingIndicators: prefs.getBool(_typingKey) ?? true,
      hideNamesInChatList: prefs.getBool(_hideNamesKey) ?? false,
      hideAvatarsInChatList: prefs.getBool(_hideAvatarsKey) ?? false,
      localHistoryEnabled: prefs.getBool(_historyKey) ?? false,
      overrides: overrides,
    );
  }

  void _persist(PrivacyPreferences next) {
    state = next;
    final prefs = _prefs;
    if (prefs == null) return;
    unawaited(prefs.setBool(_readKey, next.sendReadReceipts));
    unawaited(prefs.setBool(_typingKey, next.sendTypingIndicators));
    unawaited(prefs.setBool(_hideNamesKey, next.hideNamesInChatList));
    unawaited(prefs.setBool(_hideAvatarsKey, next.hideAvatarsInChatList));
    unawaited(prefs.setBool(_historyKey, next.localHistoryEnabled));
    final encoded = <String, dynamic>{};
    next.overrides.forEach((key, ov) {
      if (!ov.isEmpty) encoded[key] = ov.toJson();
    });
    unawaited(prefs.setString(_overridesKey, jsonEncode(encoded)));
  }

  void setSendReadReceipts(bool value) =>
      _persist(state.copyWith(sendReadReceipts: value));

  void setSendTypingIndicators(bool value) =>
      _persist(state.copyWith(sendTypingIndicators: value));

  void setHideNamesInChatList(bool value) =>
      _persist(state.copyWith(hideNamesInChatList: value));

  void setHideAvatarsInChatList(bool value) =>
      _persist(state.copyWith(hideAvatarsInChatList: value));

  void setLocalHistoryEnabled(bool value) =>
      _persist(state.copyWith(localHistoryEnabled: value));

  void _setOverride(
    String chatKey, {
    bool? readReceipts,
    bool? typing,
    bool clearRead = false,
    bool clearTyping = false,
  }) {
    final key = PrivacyPreferences.normalizeKey(chatKey);
    final existing = state.overrides[key] ?? const ChatPrivacyOverride();
    final next = ChatPrivacyOverride(
      sendReadReceipts:
          clearRead ? null : (readReceipts ?? existing.sendReadReceipts),
      sendTypingIndicators:
          clearTyping ? null : (typing ?? existing.sendTypingIndicators),
    );
    final map = Map<String, ChatPrivacyOverride>.of(state.overrides);
    if (next.isEmpty) {
      map.remove(key);
    } else {
      map[key] = next;
    }
    _persist(state.copyWith(overrides: map));
  }

  void setChatReadReceiptsOverride(String chatKey, bool? value) {
    if (value == null) {
      _setOverride(chatKey, clearRead: true);
    } else {
      _setOverride(chatKey, readReceipts: value);
    }
  }

  void setChatTypingOverride(String chatKey, bool? value) {
    if (value == null) {
      _setOverride(chatKey, clearTyping: true);
    } else {
      _setOverride(chatKey, typing: value);
    }
  }
}
