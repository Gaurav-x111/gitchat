// Bounded FIFO deduplication for push/socket message ids, persisted in
// SharedPreferences so foreground + background isolates share one set and
// duplicate FCM/WS deliveries never post multiple banners for one message.
library;

import 'package:shared_preferences/shared_preferences.dart';

const String kProcessedMessageIdsKey = 'processed_message_ids_v1';
const int kProcessedMessageIdsCap = 500;

/// FIFO set of the last [cap] processed message ids.
class NotificationDedup {
  NotificationDedup(this._ids);
  final List<String> _ids;

  static const int cap = kProcessedMessageIdsCap;

  static NotificationDedup fromPrefs(SharedPreferences prefs) {
    final raw = prefs.getStringList(kProcessedMessageIdsKey) ?? const <String>[];
    return NotificationDedup(raw.length > cap ? raw.sublist(raw.length - cap) : List.of(raw));
  }

  bool contains(String messageId) => messageId.isNotEmpty && _ids.contains(messageId);

  /// Records [messageId]; returns false when it was already processed
  /// (duplicate delivery — caller must suppress the banner).
  bool markProcessed(String messageId) {
    if (messageId.isEmpty) return true;
    if (_ids.contains(messageId)) return false;
    _ids.add(messageId);
    while (_ids.length > cap) {
      _ids.removeAt(0);
    }
    return true;
  }

  List<String> get ids => List.unmodifiable(_ids);

  Future<void> persist(SharedPreferences prefs) async {
    await prefs.setStringList(kProcessedMessageIdsKey, _ids);
  }

  /// Convenience: load → check-and-record → persist in one call.
  Future<bool> claim(SharedPreferences prefs, String messageId) async {
    final dedup = NotificationDedup.fromPrefs(prefs);
    final fresh = dedup.markProcessed(messageId);
    await dedup.persist(prefs);
    return fresh;
  }
}

/// Deterministic per-peer notification id (grouping): consecutive messages
/// from one peer update a single grouped notification.
int peerNotificationId(String peerLogin) =>
    (canonicalNotificationLogin(peerLogin).hashCode & 0x7fffffff) | 1;

String canonicalNotificationLogin(String login) =>
    login.trim().replaceFirst(RegExp(r'^@+'), '').toLowerCase();
