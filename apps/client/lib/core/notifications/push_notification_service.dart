// apps/client/lib/core/notifications/push_notification_service.dart
/// Background push notifications + lock-screen incoming calls.
///
/// Flow: FCM data-only messages (HIGH priority) arrive via
/// [firebaseMessagingBackgroundHandler] when the app is backgrounded or
/// killed, and via `onMessage` in the foreground. `message.new` becomes a
/// heads-up local notification with inline Reply / Mark-as-Read actions;
/// `call.invite` becomes a full-screen CallKit sheet (Accept / Decline,
/// works on the lock screen); `call.ended` dismisses it.
///
/// Everything Firebase-related is guarded: without google-services.json
/// `Firebase.initializeApp()` throws and the app simply runs without push
/// (local notifications obtained from the realtime socket still work).
///
/// Quick Reply posts to `POST /messages` from a background isolate. That
/// path cannot run the Rust E2EE core, so the reply is sent as
/// `nonce: 'plain-reply'` plaintext (server-visible) and the recipient
/// renders it as-is; normal in-app sends remain fully encrypted.
library;

import 'dart:async';
import 'dart:convert';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_callkit_incoming/flutter_callkit_incoming.dart';
import 'package:flutter_callkit_incoming/entities/entities.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/dio_client.dart';
import '../config/app_config.dart';
import '../security/secure_session_store.dart';

const String kMessagesChannelId = 'gitchat_messages';
const String kMessagesChannelName = 'Messages';
const String kReplyActionId = 'reply';
const String kMarkReadActionId = 'mark_read';
const String kFcmTokenPrefsKey = 'fcm_token';

enum PushDataKind { messageNew, callInvite, callEnded, unknown }

/// Normalize any push/socket payload to the all-strings FCM data shape.
Map<String, String> stringifyPushMap(Map<dynamic, dynamic> raw) {
  final out = <String, String>{};
  for (final entry in raw.entries) {
    out['${entry.key}'] =
        entry.value == null ? '' : entry.value.toString();
  }
  return out;
}

PushDataKind classifyPushData(Map<String, dynamic> raw) {
  final type = raw['type']?.toString() ?? '';
  return switch (type) {
    'message.new' => PushDataKind.messageNew,
    'call.invite' => PushDataKind.callInvite,
    'call.ended' => PushDataKind.callEnded,
    _ => PushDataKind.unknown,
  };
}

bool _truthy(Object? value) =>
    value == true || value.toString() == 'true';

/// Stable notification id for a message (so Mark-as-Read can cancel it).
int pushNotificationId(String messageId, String senderLogin) {
  final seed = messageId.isNotEmpty ? messageId : senderLogin;
  return (seed.hashCode & 0x7fffffff) | 1;
}

String encodeNotificationPayload({
  required String senderLogin,
  String senderId = '',
  String messageId = '',
}) =>
    jsonEncode(<String, String>{
      'senderLogin': senderLogin,
      'senderId': senderId,
      'messageId': messageId,
    });

({String senderLogin, String senderId, String messageId})?
    decodeNotificationPayload(String? payload) {
  if (payload == null || payload.isEmpty) return null;
  try {
    final decoded = jsonDecode(payload);
    if (decoded is! Map) return null;
    return (
      senderLogin: decoded['senderLogin']?.toString() ?? '',
      senderId: decoded['senderId']?.toString() ?? '',
      messageId: decoded['messageId']?.toString() ?? '',
    );
  } catch (_) {
    return null;
  }
}

/// CallKit sheet params for a `call.invite` data payload (pure: unit
/// tested without platform channels).
CallKitParams buildCallKitParams(Map<String, dynamic> data) {
  final isVideo = _truthy(data['isVideo'] ?? data['video']);
  final callerLogin = (data['callerLogin'] ?? data['from'] ?? '').toString();
  return CallKitParams(
    id: (data['callId'] ?? data['call_id'] ?? '').toString(),
    nameCaller: '@$callerLogin',
    avatar: data['callerAvatar']?.toString(),
    handle: isVideo ? 'GitChat Video Call' : 'GitChat Voice Call',
    type: isVideo ? 1 : 0,
    duration: 45000,
    extra: stringifyPushMap(data),
    android: const AndroidParams(
      isShowFullLockedScreen: true,
      isFullScreen: true,
      isImportant: true,
      textAccept: 'Accept',
      textDecline: 'Decline',
    ),
  );
}

/// Pure routing decision for one data payload — the testable core shared
/// by the foreground service and the background isolate handler.
class PushRouter {
  const PushRouter({
    required this.onMessageNew,
    required this.onCallInvite,
    required this.onCallEnded,
  });

  final Future<void> Function(Map<String, String> data) onMessageNew;
  final Future<void> Function(Map<String, String> data) onCallInvite;
  final Future<void> Function(Map<String, String> data) onCallEnded;

  Future<PushDataKind> route(Map<dynamic, dynamic> raw) async {
    final data = stringifyPushMap(raw);
    final kind = classifyPushData(data);
    switch (kind) {
      case PushDataKind.messageNew:
        await onMessageNew(data);
      case PushDataKind.callInvite:
        await onCallInvite(data);
      case PushDataKind.callEnded:
        await onCallEnded(data);
      case PushDataKind.unknown:
        break;
    }
    return kind;
  }
}

/// Show a heads-up message notification on [plugin] (shared by the
/// foreground service and the background isolate).
Future<void> showHeadsUpMessageNotification(
  FlutterLocalNotificationsPlugin plugin,
  Map<String, String> data,
) async {
  final senderLogin = data['senderLogin'] ?? '';
  final preview = data['preview'] ?? '';
  final messageId = data['messageId'] ?? '';
  // Privacy: hide sender+text on the lock screen when enabled.
  var hidePreview = false;
  try {
    hidePreview =
        (await SharedPreferences.getInstance()).getBool('hide_message_preview') ??
            false;
  } catch (_) {}
  await plugin.show(
    id: pushNotificationId(messageId, senderLogin),
    title: hidePreview ? 'GitChat' : '@$senderLogin',
    body: hidePreview
        ? 'New encrypted message'
        : (preview.isEmpty ? 'New message' : preview),
    notificationDetails: NotificationDetails(
      android: AndroidNotificationDetails(
        kMessagesChannelId,
        kMessagesChannelName,
        channelDescription: 'Direct messages',
        importance: Importance.max,
        priority: Priority.high,
        playSound: true,
        enableVibration: true,
        // Monochrome white-on-transparent small icon: a full-color icon
        // renders as a solid grey circle ('O') in the status bar.
        icon: '@drawable/ic_stat_gitchat',
        styleInformation: (preview.isEmpty || hidePreview)
            ? null
            : BigTextStyleInformation(preview),
        actions: [
          AndroidNotificationAction(
            kReplyActionId,
            'Reply',
            inputs: [
              AndroidNotificationActionInput(label: 'Reply to @$senderLogin'),
            ],
          ),
          const AndroidNotificationAction(kMarkReadActionId, 'Mark as Read'),
        ],
      ),
    ),
    payload: encodeNotificationPayload(
      senderLogin: senderLogin,
      senderId: data['senderId'] ?? '',
      messageId: messageId,
    ),
  );
}

/// Post a quick reply from a background isolate (no UI, no Rust core):
/// reads the persisted session from SharedPreferences and POSTs a
/// `plain-reply` message. Best-effort; failures are swallowed.
///
/// The default [DioClient] wires the DoH HTTP adapter (1.1.1.1 / 8.8.8.8
/// fallback for *.workers.dev) whenever no explicit Dio is injected, so
/// background replies bypass carrier-DNS blocks; the stored auth token
/// rides along as the Bearer credential the Worker expects.
Future<bool> postBackgroundQuickReply({
  required String text,
  required String senderLogin,
  DioClient Function()? clientFactory,
  String? authToken,
  String? usernameOverride,
}) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    String? secureToken;
    if (authToken == null) {
      try {
        final store = SecureSessionStore();
        await store.load();
        secureToken = store.cached('access_token');
      } catch (_) {
        secureToken = null;
      }
    }
    final token = (authToken ?? secureToken ?? prefs.getString('access_token'))?.trim();
    final username =
        (usernameOverride ?? prefs.getString('username'))?.trim() ?? '';
    if (token == null || token.isEmpty || senderLogin.isEmpty) return false;
    // Fixed production base URL (legacy overrides are ignored/cleared
    // by dioClientProvider at startup).
    const baseUrl = AppConfig.apiBaseUrl;
    final client = clientFactory?.call() ??
        DioClient(baseUrl: baseUrl, token: token, username: username);
    try {
      await client.post<dynamic>('/messages', data: {
        'recipient_username': senderLogin,
        'sender_username': username,
        'ciphertext': text,
        'nonce': 'plain-reply',
        'preview': text,
        'client_message_id':
            'quick-reply-${DateTime.now().microsecondsSinceEpoch}',
      });
      return true;
    } finally {
      client.dispose();
    }
  } catch (_) {
    return false;
  }
}

/// Shared inline-action handling for foreground and background isolates:
/// Reply posts the typed text, then cancels/updates the notification so
/// Android's inline-reply spinner stops as soon as the request completes
/// (success or failure). Mark-as-Read just cancels. Returns true when a
/// reply was posted. Pure given the injected [postReply]/[cancel] seams.
Future<bool> processNotificationResponse(
  NotificationResponse response, {
  required Future<bool> Function(String text, String senderLogin) postReply,
  required Future<void> Function(int id) cancelNotification,
}) async {
  final payload = decodeNotificationPayload(response.payload);
  final cancelId = response.id ??
      (payload == null
          ? 0
          : pushNotificationId(payload.messageId, payload.senderLogin));
  try {
    if (response.actionId == kMarkReadActionId) {
      await cancelNotification(cancelId);
      return false;
    }
    if (response.actionId == kReplyActionId) {
      final text = response.input?.trim();
      if (text == null || text.isEmpty || payload == null) return false;
      return await postReply(text, payload.senderLogin);
    }
    return false;
  } catch (_) {
    return false;
  } finally {
    // Stop the inline-reply spinner regardless of outcome.
    if (response.actionId == kReplyActionId || response.actionId == kMarkReadActionId) {
      try {
        await cancelNotification(cancelId);
      } catch (_) {}
    }
  }
}

/// Background notification-action handler (must be top-level): inline
/// Reply posts without opening the app; Mark-as-Read just dismisses.
@pragma('vm:entry-point')
Future<void> backgroundNotificationResponseHandler(
    NotificationResponse response) async {
  try {
    final plugin = FlutterLocalNotificationsPlugin();
    try {
      await plugin.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('@drawable/ic_stat_gitchat'),
        ),
        onDidReceiveBackgroundNotificationResponse:
            backgroundNotificationResponseHandler,
      );
    } catch (_) {
      // Cancel/post below still go through the method channel.
    }
    await processNotificationResponse(
      response,
      postReply: (text, senderLogin) => postBackgroundQuickReply(
        text: text,
        senderLogin: senderLogin,
      ),
      cancelNotification: (id) => plugin.cancel(id: id),
    );
  } catch (_) {
    // Background isolate: never crash the notification action.
  }
}

/// FCM background entry point (top-level, registered before runApp).
/// Initializes plugin surfaces in the background isolate and routes the
/// data payload: heads-up notification, lock-screen call sheet, or
/// dismiss a ringing call.
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  try {
    await Firebase.initializeApp();
  } catch (_) {
    // Still route locally below (CallKit / notifications need no Firebase).
  }
  final router = PushRouter(
    onMessageNew: (data) async {
      final plugin = FlutterLocalNotificationsPlugin();
      await plugin.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('@drawable/ic_stat_gitchat'),
        ),
        onDidReceiveBackgroundNotificationResponse:
            backgroundNotificationResponseHandler,
      );
      await showHeadsUpMessageNotification(plugin, data);
    },
    onCallInvite: (data) async {
      await FlutterCallkitIncoming.showCallkitIncoming(
        buildCallKitParams(data),
      );
    },
    onCallEnded: (data) async {
      final id = data['callId'] ?? '';
      if (id.isNotEmpty) await FlutterCallkitIncoming.endCall(id);
    },
  );
  try {
    await router.route(message.data);
  } catch (_) {
    // Background isolate must never surface an unhandled error.
  }
}

/// Foreground push orchestration: permissions, token sync, foreground
/// routing, and CallKit accept/decline events.
class PushNotificationService {
  PushNotificationService({
    FlutterLocalNotificationsPlugin? plugin,
    this.onMessageReceived,
  }) : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  final Future<void> Function()? onMessageReceived;

  final FlutterLocalNotificationsPlugin _plugin;
  final StreamController<String> _openChat =
      StreamController<String>.broadcast();
  final StreamController<CallKitParams> _callAccepts =
      StreamController<CallKitParams>.broadcast();

  /// Emits a sender login when a notification tap should open its chat.
  Stream<String> get openChatRequests => _openChat.stream;

  /// Emits CallKit params when the user accepts from lock screen/UI.
  Stream<CallKitParams> get callAccepts => _callAccepts.stream;

  DioClient? _client;
  bool _initialized = false;
  bool _firebaseReady = false;
  String? _lastToken;
  final List<StreamSubscription<dynamic>> _subs = [];

  bool get firebaseReady => _firebaseReady;
  String? get lastToken => _lastToken;

  /// Bind the API client used for token registration / call rejection.
  /// Re-registers the cached FCM token when newly available.
  void bindClient(DioClient client) {
    _client = client;
    final token = _lastToken;
    if (token != null) unawaited(registerToken(token));
  }

  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;
    try {
      await Firebase.initializeApp();
      _firebaseReady = true;
    } catch (_) {
      _firebaseReady = false;
    }
    await _initLocalNotifications();
    await _requestPermissions();
    if (!_firebaseReady) return;
    try {
      FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
      final messaging = FirebaseMessaging.instance;
      _subs.add(FirebaseMessaging.onMessage.listen((message) {
        unawaited(routeData(message.data));
      }));
      _subs.add(FirebaseMessaging.onMessageOpenedApp.listen((message) {
        final data = stringifyPushMap(message.data);
        if (classifyPushData(data) == PushDataKind.messageNew) {
          final login = data['senderLogin'] ?? '';
          if (login.isNotEmpty && !_openChat.isClosed) _openChat.add(login);
        }
      }));
      // ignore: deprecated_member_use
      _subs.add(messaging.onTokenRefresh.listen(registerToken));
      // ignore: deprecated_member_use
      final token = await messaging.getToken();
      if (token != null) await registerToken(token);
    } catch (_) {
      // Firebase present but Play Services unavailable: push stays off.
    }
    try {
      _subs.add(FlutterCallkitIncoming.onEvent.listen(handleCallKitEvent));
    } catch (_) {}
  }

  Future<void> _initLocalNotifications() async {
    try {
      await _plugin.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('@drawable/ic_stat_gitchat'),
        ),
        onDidReceiveNotificationResponse: _onForegroundNotificationTap,
        onDidReceiveBackgroundNotificationResponse:
            backgroundNotificationResponseHandler,
      );
      final android = _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      await android?.createNotificationChannel(
        const AndroidNotificationChannel(
          kMessagesChannelId,
          kMessagesChannelName,
          description: 'Direct messages',
          importance: Importance.max,
          playSound: true,
          enableVibration: true,
        ),
      );
    } catch (_) {
      // Local notifications unavailable (desktop/web tests): routing to
      // CallKit/in-app streams still works.
    }
  }

  void _onForegroundNotificationTap(NotificationResponse response) {
    // Inline Reply in the foreground goes through the same path as the
    // background isolate: post, then cancel so the spinner stops. A plain
    // tap (no action) opens the sender's chat instead.
    if (response.actionId == kReplyActionId ||
        response.actionId == kMarkReadActionId) {
      unawaited(processNotificationResponse(
        response,
        postReply: (text, senderLogin) async {
          final client = _client;
          if (client != null) {
            try {
              await client.post<dynamic>('/messages', data: {
                'recipient_username': senderLogin,
                'ciphertext': text,
                'nonce': 'plain-reply',
                'preview': text,
              });
              return true;
            } catch (_) {
              return false;
            }
          }
          return postBackgroundQuickReply(text: text, senderLogin: senderLogin);
        },
        cancelNotification: (id) => _plugin.cancel(id: id),
      ));
      return;
    }
    final payload = decodeNotificationPayload(response.payload);
    if (payload != null &&
        payload.senderLogin.isNotEmpty &&
        !_openChat.isClosed) {
      _openChat.add(payload.senderLogin);
    }
  }

  Future<void> _requestPermissions() async {
    try {
      await Permission.notification.request();
    } catch (_) {}
    try {
      await FlutterCallkitIncoming.requestFullIntentPermission();
    } catch (_) {}
    if (_firebaseReady) {
      try {
        await FirebaseMessaging.instance.requestPermission(
          alert: true,
          badge: true,
          sound: true,
        );
      } catch (_) {}
    }
  }

  /// Route one FCM data payload (foreground path).
  Future<PushDataKind> routeData(Map<dynamic, dynamic> raw) {
    final router = PushRouter(
      onMessageNew: (data) async {
        await showHeadsUpMessageNotification(_plugin, data);
        final cb = onMessageReceived;
        if (cb != null) {
          unawaited(cb().catchError((Object _) {}));
        }
      },
      onCallInvite: (data) async {
        await FlutterCallkitIncoming.showCallkitIncoming(
          buildCallKitParams(data),
        );
      },
      onCallEnded: (data) async {
        final id = data['callId'] ?? '';
        if (id.isNotEmpty) await FlutterCallkitIncoming.endCall(id);
      },
    );
    return router.route(raw).catchError((Object _) => PushDataKind.unknown);
  }

  /// CallKit lock-screen events: accept surfaces on [callAccepts];
  /// decline/timeout sends `call.reject` in the background.
  void handleCallKitEvent(CallEvent? event) {
    if (event is CallEventActionCallAccept) {
      if (!_callAccepts.isClosed) _callAccepts.add(event.callKitParams);
    } else if (event is CallEventActionCallDecline) {
      unawaited(_signalReject(event.callKitParams.extra));
    } else if (event is CallEventActionCallTimeout) {
      unawaited(_signalReject(null));
    }
  }

  Future<void> _signalReject(Map<String, dynamic>? extra) async {
    final client = _client;
    if (client == null) return;
    try {
      await client.post<dynamic>('/calls/signal', data: {
        'type': 'call.reject',
        'to': extra?['callerLogin'] ?? '',
        'call_id': extra?['callId'] ?? '',
        'room_id': extra?['roomId'] ?? '',
      });
    } catch (_) {
      // Peer ring times out on its own if the reject cannot be sent.
    }
  }

  Future<void> registerToken(String token) async {
    _lastToken = token;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(kFcmTokenPrefsKey, token);
    } catch (_) {}
    final client = _client;
    if (client == null) return;
    try {
      await client.post<dynamic>('/devices/token', data: {
        'token': token,
        'platform': 'android',
      });
    } catch (_) {
      // Re-registered on next bind/sign-in.
    }
  }

  /// Delete the registered token server-side (call on sign-out, before
  /// credentials are cleared).
  Future<void> unregisterToken() async {
    final token = _lastToken;
    final client = _client;
    if (token == null || client == null) return;
    try {
      await client.delete<dynamic>(
        '/devices/token',
        data: {'token': token},
      );
    } catch (_) {}
    _lastToken = null;
  }

  Future<void> dispose() async {
    for (final sub in _subs) {
      await sub.cancel();
    }
    _subs.clear();
    await _openChat.close();
    await _callAccepts.close();
  }
}
