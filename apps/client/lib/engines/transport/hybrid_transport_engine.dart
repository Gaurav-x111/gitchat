// apps/client/lib/engines/transport/hybrid_transport_engine.dart
import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint;

import '../../core/api/dio_client.dart';
import '../../features/auth/models/user.dart';
import '../../src/rust/core_service.dart';
import 'chat_repository.dart';
import 'dart_classical_crypto.dart';
import 'transport_engine.dart';

/// Memoized, idempotent native-bridge bootstrap shared process-wide.
Future<bool>? _rustBridgeInitFuture;

Future<bool> ensureRustBridgeInitialized() =>
    _rustBridgeInitFuture ??= _initializeRustBridge();

Future<bool> _initializeRustBridge() async {
  try {
    return await initCoreService();
  } on Object catch (_) {
    return false;
  }
}

/// User-facing connectivity subtitle. Never echoes raw bridge/exception text.
String headerStatusText({required bool online, String? error}) =>
    online ? 'Online' : 'Offline · encrypted inbox';

/// Hybrid transport: live iroh P2P first, offline hybrid-PQ Worker inbox
/// fallback. Every failure is surfaced through a receipt/status event instead
/// of being silently swallowed.
class HybridTransportEngine implements TransportEngine {
  HybridTransportEngine({
    required this.client,
    required this.core,
    required this.appDataDir,
    required this.fetchPeer,
    DateTime Function()? clock,
    Duration bridgeWarnBackoff = const Duration(minutes: 5),
    Future<bool> Function()? bridgeInitializer,
    bool Function()? coreReadyChecker,
  })  : _clock = clock ?? DateTime.now,
        _bridgeWarnBackoff = bridgeWarnBackoff,
        _bridgeInitializer = bridgeInitializer,
        _coreReadyChecker = coreReadyChecker;

  final DioClient client;
  final CoreService core;
  final Future<String> Function() appDataDir;
  final Future<User?> Function(String username) fetchPeer;
  final DateTime Function() _clock;
  final Duration _bridgeWarnBackoff;
  final Future<bool> Function()? _bridgeInitializer;
  final bool Function()? _coreReadyChecker;

  DateTime? _lastBridgeWarningAt;
  int _bridgeUnavailableWarningCount = 0;
  int get bridgeUnavailableWarningCount => _bridgeUnavailableWarningCount;

  Future<bool> _isBridgeAvailable() async {
    if (_coreReadyChecker != null) {
      try {
        if (!_coreReadyChecker()) return false;
      } on Object catch (_) {
        return false;
      }
    }
    if (_bridgeInitializer != null) {
      try {
        return await _bridgeInitializer();
      } on Object catch (_) {
        return false;
      }
    }
    return true;
  }

  void _warnBridgeUnavailable() {
    final now = _clock();
    final last = _lastBridgeWarningAt;
    if (last != null && now.difference(last) < _bridgeWarnBackoff) return;
    _lastBridgeWarningAt = now;
    _bridgeUnavailableWarningCount++;
    debugPrint(
      '[gitchat:warn] gitchat_rust_core unavailable; using classical AEAD fallback',
    );
  }

  Future<String> _encryptEnvelope({
    required User? peer,
    required String recipientPublicB64,
    required String plaintext,
  }) async {
    if (await _isBridgeAvailable()) {
      try {
        return await core.encryptOfflinePayloadAsync(
          recipientPublicB64,
          peer?.mlkem768PublicKeyB64,
          plaintext,
        );
      } on Object catch (_) {
        // Fall through to the pure-Dart classical envelope if the native
        // bridge is not actually callable yet.
      }
    }
    _warnBridgeUnavailable();
    return encryptClassicalEnvelope(
      recipientPublicB64: recipientPublicB64,
      plaintext: plaintext,
    );
  }

  final StreamController<TransportStatus> _status =
      StreamController<TransportStatus>.broadcast();

  @override
  Stream<TransportStatus> get statusStream => _status.stream;

  void dispose() => _status.close();

  @override
  Future<SendReceipt> sendMessage({
    required String recipientUsername,
    required String senderUsername,
    required String content,
    String? groupId,
    String? clientMessageId,
  }) async {
    final id = clientMessageId ??
        'c-${DateTime.now().microsecondsSinceEpoch}-$senderUsername';

    User? peer;
    try {
      peer = await fetchPeer(recipientUsername);
    } on Object catch (e) {
      return _fail(id, 'Peer lookup failed: $e');
    }

    final nodeId = peer?.irohNodeId ?? '';
    if (nodeId.isNotEmpty) {
      try {
        final outcome = await core.sendDirectMessage(nodeId, {
          'kind': groupId == null ? 'direct_message' : 'group_message',
          'id': id,
          'group_id': groupId,
          'sender_username': senderUsername,
          'recipient_username': recipientUsername,
          'text': content,
          'timestamp_ms': DateTime.now().millisecondsSinceEpoch,
        });
        if (outcome == SendOutcome.deliveredP2P) {
          _status.add(TransportStatus(isOnline: true, peerId: nodeId));
          return SendReceipt(
            clientMessageId: id,
            delivered: true,
            viaP2P: true,
          );
        }
      } on Object catch (e) {
        _status.add(TransportStatus(isOnline: false, error: e.toString()));
      }
    }

    final xKey = peer?.publicKey ?? '';
    if (xKey.isEmpty) {
      // Recipient has no registered E2EE key yet (signed in but their node
      // has not registered keys, or not signed in at all). Keep the row
      // queued locally; the outbox auto-flush retries shortly (see
      // ChatRepository) instead of trapping the message for an hour.
      final message = peer == null
          ? 'Queued until @$recipientUsername signs in'
          : 'Waiting for @$recipientUsername to finish signing in…';
      _status.add(TransportStatus(isOnline: false, error: message));
      return SendReceipt(
        clientMessageId: id,
        delivered: false,
        viaP2P: false,
        error: message,
        statusOverride: 'queued',
      );
    }

    try {
      final envelope = await _encryptEnvelope(
        peer: peer,
        recipientPublicB64: xKey,
        plaintext: content,
      );
      // Canonical DM endpoint: an existing recipient is stored 'sent'
      // and pushed over USER_HUB immediately (recipient_online).
      final response = await client.post<Map<String, dynamic>>(
        '/messages',
        data: {
          'recipient_username': recipientUsername,
          'sender_username': senderUsername,
          'ciphertext': envelope,
          'nonce': 'hybrid-v2',
          // One-line plaintext snippet for the FCM preview only (the
          // server never stores it as the message body).
          'preview': _previewOf(content),
          'client_message_id': id,
          if (groupId != null) 'group_id': groupId,
        },
      );
      final serverMessage = response.data?['message'] as Map?;
      final serverId = (serverMessage?['id'] ?? response.data?['message_id'] ?? response.data?['id']) as String?;
      if (serverId == null || serverId.isEmpty) {
        return _fail(id, 'Server did not acknowledge the message.');
      }
      final serverStatus = serverMessage?['status'] as String?;
      _status.add(TransportStatus(isOnline: false, peerId: nodeId.isEmpty ? null : nodeId));
      return SendReceipt(
        clientMessageId: id,
        delivered: true,
        viaP2P: false,
        serverMessageId: serverId,
        statusOverride: serverStatus,
      );
    } on Object catch (e) {
      return _fail(id, 'Inbox delivery failed: $e');
    }
  }

  /// One-line preview (wire marker and media payload stripped, 80 chars).
  static String _previewOf(String content) {
    var text = content;
    if (text.startsWith('\u0001')) {
      final end = text.indexOf('\u0001', 1);
      if (end >= 0) text = text.substring(end + 1);
    }
    final mediaAt = text.indexOf('\ndata:image');
    if (mediaAt >= 0) text = text.substring(0, mediaAt);
    final oneLine = text.replaceAll('\n', ' ').trim();
    return oneLine.length <= 80 ? oneLine : oneLine.substring(0, 80);
  }

  SendReceipt _fail(String id, String error) {
    _status.add(TransportStatus(isOnline: false, error: error));
    return SendReceipt(
      clientMessageId: id,
      delivered: false,
      viaP2P: false,
      error: error,
    );
  }

  /// Parse a server message list (`messages` or legacy `records`).
  static List<OfflineMessage> parseOfflineMessages(List<dynamic> raw) {
    final result = <OfflineMessage>[];
    for (final entry in raw) {
      if (entry is! Map) continue;
      final item = entry.cast<String, dynamic>();
      final id = '${item['id'] ?? ''}';
      if (id.isEmpty) continue;
      final groupId = item['group_id'];
      result.add(OfflineMessage(
        id: id,
        senderUsername: '${item['sender_username'] ?? ''}',
        groupId: groupId is String && groupId.isNotEmpty ? groupId : null,
        encryptedPayload: '${item['ciphertext'] ?? item['text'] ?? ''}',
        nonce: '${item['nonce'] ?? ''}',
        createdAt: ChatRepository.parseServerCreatedAt(item['created_at']),
        clientMessageId: item['client_message_id'] as String?,
        status: item['status'] as String?,
      ));
    }
    return result;
  }

  @override
  Future<List<OfflineMessage>> fetchOfflineMessages(
    String recipientUsername,
  ) async {
    final response = await client.get<Map<String, dynamic>>(
      '/inbox',
      queryParameters: {'username': recipientUsername},
    );
    final raw = (response.data?['messages'] ?? response.data?['records'] ?? const <Object>[]) as List;
    return parseOfflineMessages(raw);
  }

  @override
  Future<List<OfflineMessage>> fetchConversationMessages(
    String peer, {
    String? afterId,
  }) async {
    final response = await client.get<Map<String, dynamic>>(
      '/messages/${Uri.encodeComponent(peer)}',
      queryParameters: {
        if (afterId != null && afterId.isNotEmpty) 'after': afterId,
      },
    );
    final raw = (response.data?['messages'] ?? const <Object>[]) as List;
    return parseOfflineMessages(raw);
  }

  @override
  Future<int> acknowledgeMessages(List<String> messageIds) async {
    if (messageIds.isEmpty) return 0;
    final response = await client.delete<Map<String, dynamic>>(
      '/inbox/ack',
      data: {'ids': messageIds},
    );
    return (response.data?['removed'] as num?)?.toInt() ?? 0;
  }

  /// Decrypt a fetched envelope using the local account's PQ identity,
  /// falling back to the local `identity.key` + classical v1 AEAD when the
  /// Rust bridge is unavailable.
  Future<String> decryptMessage(String envelope) async {
    final dir = await appDataDir();
    if (await _isBridgeAvailable()) {
      try {
        return await core.decryptOfflinePayloadAsync(dir, envelope);
      } on Object catch (rustError, rustStack) {
        debugPrint('[HybridTransportEngine] Rust decrypt failed: $rustError');
        final seed = await loadLocalIdentitySecretSeed(dir);
        if (seed == null) rethrow;
        try {
          return await decryptClassicalEnvelope(
            localSecretSeed: seed,
            envelopeJson: envelope,
          );
        } on Object {
          Error.throwWithStackTrace(rustError, rustStack);
        }
      }
    }
    _warnBridgeUnavailable();
    final seed = await loadLocalIdentitySecretSeed(dir);
    if (seed == null) {
      throw StateError('gitchat_rust_core unavailable and no local identity');
    }
    return decryptClassicalEnvelope(
      localSecretSeed: seed,
      envelopeJson: envelope,
    );
  }
}
