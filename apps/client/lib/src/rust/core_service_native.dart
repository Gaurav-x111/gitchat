// apps/client/lib/src/rust/core_service_native.dart
//! Native bridge to the flutter_rust_bridge v2 generated bindings.
//!
//! The Rust library is loaded lazily; if `cargo build --release` has not been
//! run, initialization fails gracefully and callers fall back to the HTTP
//! inbox transport. No `dart:ffi` import lives here - the generated bridge
//! (`frb_generated.dart` and its `.io.dart` part) owns that.

import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint;

import 'api/blobs.dart' as rust_blobs;
import 'api/backup.dart' as rust_backup;
import 'api/crypto.dart' as rust_crypto;
import 'api/messaging.dart' as rust_messaging;
import 'api/node.dart' as rust_node;
import 'core/protocol.dart' as rust_protocol;
import 'core/transport.dart' as rust_transport;
import 'core_service.dart';
import 'frb_generated.dart' as rust;

class _NativeCoreService implements CoreService {
  const _NativeCoreService();

  @override
  Future<IdentityInfo> initNode(String appDataDir) async {
    final info = await rust_node.initNode(appDataDir: appDataDir);
    return IdentityInfo(
      nodeId: info.nodeId,
      x25519PublicKeyB64: info.x25519PublicKeyB64,
      mlkem768PublicKeyB64: info.mlkem768PublicKeyB64,
      pqEnabled: info.pqEnabled,
    );
  }

  @override
  Future<void> shutdownNode() => rust_node.shutdownNode();

  @override
  Future<SendOutcome> sendDirectMessage(
    String targetNodeId,
    Map<String, dynamic> packet,
  ) async {
    final outcome = await rust_messaging.sendDirectMessage(
      targetNodeId: targetNodeId,
      packet: _toPacket(packet),
    );
    return outcome == rust_transport.SendOutcome.deliveredP2P
        ? SendOutcome.deliveredP2P
        : SendOutcome.peerOffline;
  }

  @override
  Future<bool> pingPeer(String targetNodeId) =>
      rust_messaging.pingPeer(targetNodeId: targetNodeId);

  @override
  Future<BlobShareResult> shareFileBlob(String filePath) async {
    final result = await rust_blobs.shareFileBlob(filePath: filePath);
    return BlobShareResult(
      ticket: result.ticket,
      sizeBytes: result.sizeBytes.toInt(),
      hash: result.hash,
    );
  }

  @override
  Future<void> downloadFileBlob(
    String ticket,
    String outputPath,
    void Function(DownloadProgress) onProgress,
  ) async {
    await for (final event in rust_blobs.downloadFileBlob(
      ticket: ticket,
      outputPath: outputPath,
    )) {
      onProgress(DownloadProgress(
        bytesDownloaded: event.bytesDownloaded.toInt(),
        totalBytes: event.totalBytes.toInt(),
        isComplete: event.isComplete,
      ));
    }
  }

  @override
  String encryptOfflinePayload(String recipientPublicB64, String plaintext) =>
      throw UnimplementedError('use encryptOfflinePayloadAsync on native');

  @override
  String decryptOfflinePayload(String appDataDir, String envelope) =>
      throw UnimplementedError('use decryptOfflinePayloadAsync on native');

  @override
  Future<String> encryptOfflinePayloadAsync(
    String recipientPublicB64,
    String? recipientMlkem768PubB64,
    String plaintext,
  ) =>
      rust_crypto.encryptOfflinePayload(
        recipientPubB64: recipientPublicB64,
        recipientMlkem768PubB64: recipientMlkem768PubB64,
        plaintext: plaintext,
      );

  @override
  Future<String> decryptOfflinePayloadAsync(String appDataDir, String envelope) =>
      rust_crypto.decryptOfflinePayload(
        appDataDir: appDataDir,
        envelopeB64: envelope,
      );

  @override
  BackupStats createEncryptedBackup(
    String sourceDir,
    String outputFile,
    String passphrase,
  ) =>
      throw UnimplementedError('use createEncryptedBackupAsync on native');

  @override
  int restoreEncryptedBackup(
    String backupFile,
    String targetDir,
    String passphrase,
  ) =>
      throw UnimplementedError('use restoreEncryptedBackupAsync on native');
}

extension NativeCoreAsync on CoreService {
  Future<BackupStats> createEncryptedBackupAsync(
    String sourceDir,
    String outputFile,
    String passphrase,
  ) async {
    final stats = await rust_backup.createEncryptedBackup(
      sourceDir: sourceDir,
      outputFile: outputFile,
      passphrase: passphrase,
    );
    return BackupStats(
      files: stats.files.toInt(),
      plaintextBytes: stats.plaintextBytes.toInt(),
      encryptedBytes: stats.encryptedBytes.toInt(),
    );
  }

  Future<int> restoreEncryptedBackupAsync(
    String backupFile,
    String targetDir,
    String passphrase,
  ) async {
    final count = await rust_backup.restoreEncryptedBackup(
      backupFile: backupFile,
      targetDir: targetDir,
      passphrase: passphrase,
    );
    return count.toInt();
  }
}

rust_protocol.MessagePacket _toPacket(Map<String, dynamic> json) {
  final kind = json['kind'] as String?;
  int ts(num? value) => (value ?? 0).toInt();
  switch (kind) {
    case 'direct_message':
      return rust_protocol.MessagePacket.directMessage(
        id: json['id'] as String? ?? '',
        senderUsername: json['sender_username'] as String? ?? '',
        text: json['text'] as String? ?? '',
        codeLang: json['code_lang'] as String?,
        timestampMs: ts(json['timestamp_ms'] as num?),
      );
    case 'group_message':
      return rust_protocol.MessagePacket.groupMessage(
        id: json['id'] as String? ?? '',
        groupId: json['group_id'] as String? ?? '',
        senderUsername: json['sender_username'] as String? ?? '',
        text: json['text'] as String? ?? '',
        codeLang: json['code_lang'] as String?,
        timestampMs: ts(json['timestamp_ms'] as num?),
      );
    case 'blob_offer':
      return rust_protocol.MessagePacket.blobOffer(
        id: json['id'] as String? ?? '',
        senderUsername: json['sender_username'] as String? ?? '',
        groupId: json['group_id'] as String?,
        filename: json['filename'] as String? ?? '',
        mimeType: json['mime_type'] as String? ?? '',
        sizeBytes: BigInt.from((json['size_bytes'] as num?)?.toInt() ?? 0),
        blobTicket: json['blob_ticket'] as String? ?? '',
        timestampMs: ts(json['timestamp_ms'] as num?),
      );
    case 'delivery_ack':
      return rust_protocol.MessagePacket.deliveryAck(
        messageId: json['message_id'] as String? ?? '',
      );
    case 'typing_indicator':
      return rust_protocol.MessagePacket.typingIndicator(
        senderUsername: json['sender_username'] as String? ?? '',
        isTyping: json['is_typing'] as bool? ?? false,
      );
    default:
      throw ArgumentError('Unknown MessagePacket kind: $kind');
  }
}

Map<String, dynamic> packetToJson(rust_protocol.MessagePacket packet) =>
    packet.when(
      directMessage: (id, senderUsername, text, codeLang, timestampMs) => {
        'kind': 'direct_message',
        'id': id,
        'sender_username': senderUsername,
        'text': text,
        if (codeLang != null) 'code_lang': codeLang,
        'timestamp_ms': timestampMs.toInt(),
      },
      groupMessage:
          (id, groupId, senderUsername, text, codeLang, timestampMs) => {
        'kind': 'group_message',
        'id': id,
        'group_id': groupId,
        'sender_username': senderUsername,
        'text': text,
        if (codeLang != null) 'code_lang': codeLang,
        'timestamp_ms': timestampMs.toInt(),
      },
      blobOffer: (id, senderUsername, groupId, filename, mimeType, sizeBytes,
              blobTicket, timestampMs) =>
          {
        'kind': 'blob_offer',
        'id': id,
        'sender_username': senderUsername,
        if (groupId != null) 'group_id': groupId,
        'filename': filename,
        'mime_type': mimeType,
        'size_bytes': sizeBytes.toInt(),
        'blob_ticket': blobTicket,
        'timestamp_ms': timestampMs.toInt(),
      },
      deliveryAck: (messageId) => {
        'kind': 'delivery_ack',
        'message_id': messageId,
      },
      typingIndicator: (senderUsername, isTyping) => {
        'kind': 'typing_indicator',
        'sender_username': senderUsername,
        'is_typing': isTyping,
      },
    );

Stream<Map<String, dynamic>> subscribePackets() async* {
  await for (final event in rust_messaging.subscribeMessageEvents()) {
    yield {
      'from_node_id': event.fromNodeId,
      'packet': packetToJson(event.packet),
    };
  }
}

class _NativeBundle implements CoreServiceBundle {
  _NativeBundle() : service = const _NativeCoreService();

  @override
  final CoreService service;
  bool _ready = false;
  Future<bool>? _initializing;
  String? _initError;

  String? get initializationError => _initError;

  @override
  bool get isNative => true;

  @override
  bool get isReady => _ready;

  @override
  Future<bool> initialize() {
    final pending = _initializing;
    if (pending != null) return pending;
    final future = () async {
      try {
        await rust.RustLib.init();
        _ready = true;
      } on Object catch (e) {
        _ready = false;
        _initError = e.toString();
        debugPrint('[core_service] RustLib.init failed: $e');
      }
      return _ready;
    }();
    _initializing = future;
    return future;
  }
}

final coreServiceImpl = _NativeBundle();
