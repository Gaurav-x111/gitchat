// apps/client/lib/src/rust/core_service_impl.dart
import 'dart:convert';

import 'core_service.dart';

class _ServiceImpl implements CoreService {
  const _ServiceImpl();

  @override
  Future<IdentityInfo> initNode(String appDataDir) async =>
      const IdentityInfo(nodeId: '', x25519PublicKeyB64: '');

  @override
  Future<void> shutdownNode() async {}

  @override
  Future<SendOutcome> sendDirectMessage(
          String targetNodeId, Map<String, dynamic> packet) async =>
      SendOutcome.peerOffline;

  @override
  Future<bool> pingPeer(String targetNodeId) async => false;

  @override
  Future<BlobShareResult> shareFileBlob(String filePath) async =>
      const BlobShareResult(ticket: '', sizeBytes: 0, hash: '');

  @override
  Future<void> downloadFileBlob(String ticket, String outputPath,
      void Function(DownloadProgress) onProgress) async {}

  @override
  String encryptOfflinePayload(String recipientPublicB64, String plaintext) =>
      plaintext;

  @override
  String decryptOfflinePayload(String appDataDir, String envelope) => envelope;

  @override
  Future<String> encryptOfflinePayloadAsync(
    String recipientPublicB64,
    String? recipientMlkem768PubB64,
    String plaintext,
  ) async {
    final pq = recipientMlkem768PubB64 != null &&
        recipientMlkem768PubB64.isNotEmpty;
    return jsonEncode({
      'v': pq ? 2 : 1,
      'alg': pq ? 'X25519-MLKEM768-ChaCha20Poly1305' : 'X25519-ChaCha20Poly1305',
      'epk': base64Encode(utf8.encode(recipientPublicB64)),
      if (pq) 'pq_ct': base64Encode(utf8.encode(recipientMlkem768PubB64)),
      'nonce': '',
      'ct': base64Encode(utf8.encode(plaintext)),
    });
  }

  @override
  Future<String> decryptOfflinePayloadAsync(
    String appDataDir,
    String envelope,
  ) async {
    final decoded = jsonDecode(envelope) as Map<String, dynamic>;
    final ct = decoded['ct'] as String? ?? '';
    try {
      return utf8.decode(base64Decode(ct));
    } on Object {
      return envelope;
    }
  }

  @override
  BackupStats createEncryptedBackup(
          String sourceDir, String outputFile, String passphrase) =>
      const BackupStats(files: 0, plaintextBytes: 0, encryptedBytes: 0);

  @override
  int restoreEncryptedBackup(
          String backupFile, String targetDir, String passphrase) =>
      0;
}

class CoreServiceImplBundle implements CoreServiceBundle {
  const CoreServiceImplBundle(this.service, this.isNative);
  @override
  final CoreService service;
  @override
  final bool isNative;

  @override
  bool get isReady => false;

  @override
  Future<bool> initialize() async => false;
}

const coreServiceImpl = CoreServiceImplBundle(_ServiceImpl(), false);
