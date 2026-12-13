/// Abstract interface for the transport engine.
/// Hybrid P2P (iroh) + post-quantum encrypted offline inbox.
library;

abstract class TransportEngine {
  /// Send a message to a peer by username, preferring P2P and falling back to
  /// the encrypted Worker inbox. The receipt carries the server message id so
  /// local state can be correlated with delivery.
  Future<SendReceipt> sendMessage({
    required String recipientUsername,
    required String senderUsername,
    required String content,
    String? groupId,
    String? clientMessageId,
  });

  /// Fetch pending messages for a recipient username.
  Future<List<OfflineMessage>> fetchOfflineMessages(String recipientUsername);

  /// Incremental conversation delta: messages with [peer] newer than the
  /// message id [afterId] (empty = from the start). Defaults to the plain
  /// inbox fetch for engines without a conversation endpoint.
  Future<List<OfflineMessage>> fetchConversationMessages(
    String peer, {
    String? afterId,
  }) =>
      fetchOfflineMessages(peer);

  /// Acknowledge messages by deleting them from the inbox. Returns the number
  /// of rows actually removed by the server.
  Future<int> acknowledgeMessages(List<String> messageIds);

  /// Get current peer connection status.
  Stream<TransportStatus> get statusStream;
}

class TransportStatus {
  const TransportStatus({this.isOnline = false, this.peerId, this.error});
  final bool isOnline;
  final String? peerId;
  final String? error;
}

class SendReceipt {
  const SendReceipt({
    required this.clientMessageId,
    required this.delivered,
    required this.viaP2P,
    this.serverMessageId,
    this.error,
    this.statusOverride,
  });

  final String clientMessageId;
  final bool delivered;
  final bool viaP2P;
  final String? serverMessageId;
  final String? error;
  final String? statusOverride;

  String get status =>
      statusOverride ?? (delivered ? (viaP2P ? 'delivered' : 'sent') : 'failed');
}

class OfflineMessage {
  const OfflineMessage({
    required this.id,
    required this.senderUsername,
    required this.groupId,
    required this.encryptedPayload,
    required this.nonce,
    required this.createdAt,
    this.clientMessageId,
    this.status,
  });

  /// Server-issued 32-character hex id (never coerced to an integer).
  final String id;
  final String senderUsername;
  final String? groupId;
  final String encryptedPayload;
  final String nonce;
  final int createdAt;

  /// Sender's client-generated id (echoed by the server), when present.
  final String? clientMessageId;

  /// Server delivery state at fetch time (`sent`/`delivered`/`queued`).
  final String? status;
}
