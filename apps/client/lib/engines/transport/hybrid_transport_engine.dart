// apps/client/lib/engines/transport/hybrid_transport_engine.dart
import 'dart:async';

import '../../core/api/dio_client.dart';
import '../../features/auth/models/user.dart';
import '../../src/rust/core_service.dart';
import 'transport_engine.dart';

/// Hybrid transport: live iroh P2P first, offline hybrid-PQ Worker inbox
/// fallback. Every failure is surfaced through a receipt/status event instead
/// of being silently swallowed.
class HybridTransportEngine implements TransportEngine {
  HybridTransportEngine({
    required this.client,
    required this.core,
    required this.appDataDir,
    required this.fetchPeer,
  });

  final DioClient client;
  final CoreService core;
  final Future<String> Function() appDataDir;
  final Future<User?> Function(String username) fetchPeer;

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
      final message = 'Queued until @$recipientUsername signs in';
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
      final envelope = await core.encryptOfflinePayloadAsync(
        xKey,
        peer?.mlkem768PublicKeyB64,
        content,
      );
      final response = await client.post<Map<String, dynamic>>(
        '/inbox',
        data: {
          'recipient_username': recipientUsername,
          'sender_username': senderUsername,
          'ciphertext': envelope,
          'nonce': 'hybrid-v2',
          'client_message_id': id,
          if (groupId != null) 'group_id': groupId,
        },
      );
      final serverId = response.data?['message_id'] as String?;
      if (serverId == null || serverId.isEmpty) {
        return _fail(id, 'Server did not acknowledge the message.');
      }
      _status.add(TransportStatus(isOnline: false, peerId: nodeId.isEmpty ? null : nodeId));
      return SendReceipt(
        clientMessageId: id,
        delivered: true,
        viaP2P: false,
        serverMessageId: serverId,
      );
    } on Object catch (e) {
      return _fail(id, 'Inbox delivery failed: $e');
    }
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

  @override
  Future<List<OfflineMessage>> fetchOfflineMessages(
    String recipientUsername,
  ) async {
    final response = await client.get<Map<String, dynamic>>(
      '/inbox',
      queryParameters: {'username': recipientUsername},
    );
    final raw = (response.data?['messages'] as List?) ?? const <Object>[];
    final result = <OfflineMessage>[];
    for (final entry in raw) {
      final item = (entry as Map).cast<String, dynamic>();
      final id = '${item['id'] ?? ''}';
      if (id.isEmpty) continue;
      final groupId = item['group_id'];
      result.add(OfflineMessage(
        id: id,
        senderUsername: '${item['sender_username'] ?? ''}',
        groupId: groupId is String && groupId.isNotEmpty ? groupId : null,
        encryptedPayload: '${item['ciphertext'] ?? ''}',
        nonce: '${item['nonce'] ?? ''}',
        createdAt: (item['created_at'] as num?)?.toInt() ?? 0,
      ));
    }
    return result;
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

  /// Decrypt a fetched envelope using the local account's PQ identity.
  Future<String> decryptMessage(String envelope) async =>
      core.decryptOfflinePayloadAsync(await appDataDir(), envelope);
}
