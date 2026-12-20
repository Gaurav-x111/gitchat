// Pure-Dart classical envelope crypto: the Rust core's v1 format
// (X25519 ephemeral DH -> shared secret used directly as the
// ChaCha20-Poly1305 key; JSON {v, alg, epk, nonce, ct} base64 fields).
//
// This is the fallback used ONLY when the Rust bridge is unavailable
// (e.g. libgitchat_rust_core.so could not be staged into the APK). It is
// deliberately byte-compatible with rust/src/core/e2e_crypto.rs: envelopes
// produced here decrypt with the Rust v1 path, and v1 envelopes decrypt
// here with the local identity secret from `identity.key`. Hybrid v2
// (ML-KEM-768) envelopes still require the Rust core.
//
// Strictly authenticated (ChaCha20-Poly1305 AEAD): malformed or tampered
// ciphertext, wrong nonce length, unknown algorithm or wrong key all throw
// explicitly. There is no plaintext fallback path.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

const String kClassicalEnvelopeAlg = 'X25519-ChaCha20-Poly1305';

/// Encrypt [plaintext] to [recipientPublicB64] (32-byte X25519, base64),
/// returning the v1 JSON envelope string.
Future<String> encryptClassicalEnvelope({
  required String recipientPublicB64,
  required String plaintext,
}) async {
  final List<int> recipientBytes;
  try {
    recipientBytes = base64Decode(recipientPublicB64.trim());
  } on FormatException {
    throw const FormatException('recipient X25519 public key is not valid base64');
  }
  if (recipientBytes.length != 32) {
    throw ArgumentError('recipient X25519 public key must be 32 bytes');
  }
  final x25519 = X25519();
  final ephemeral = await x25519.newKeyPair();
  final ephemeralPublicKey = await ephemeral.extractPublicKey();
  final ephemeralPublic = ephemeralPublicKey.bytes;
  final shared = await x25519.sharedSecretKey(
    keyPair: ephemeral,
    remotePublicKey:
        SimplePublicKey(recipientBytes, type: KeyPairType.x25519),
  );
  final sharedBytes = await shared.extractBytes();
  if (sharedBytes.length != 32) {
    throw StateError('X25519 shared secret must be 32 bytes');
  }
  final nonce = _randomNonce(12);
  final box = await Chacha20.poly1305Aead().encrypt(
    utf8.encode(plaintext),
    secretKey: SecretKeyData(sharedBytes),
    nonce: nonce,
  );
  // Rust's ChaCha20Poly1305 ciphertext layout: ciphertext || tag(16).
  final ct = Uint8List.fromList([...box.cipherText, ...box.mac.bytes]);
  return jsonEncode({
    'v': 1,
    'alg': kClassicalEnvelopeAlg,
    'epk': base64Encode(ephemeralPublic),
    'nonce': base64Encode(nonce),
    'ct': base64Encode(ct),
  });
}

/// Decrypt a v1 classical [envelopeJson] with the local X25519 secret seed
/// (32 bytes). Throws on v2/hybrid envelopes (those need the Rust core).
Future<String> decryptClassicalEnvelope({
  required List<int> localSecretSeed,
  required String envelopeJson,
}) async {
  if (localSecretSeed.length != 32) {
    throw ArgumentError('local X25519 secret must be 32 bytes');
  }
  final Object? decoded;
  try {
    decoded = jsonDecode(envelopeJson);
  } on FormatException {
    throw const FormatException('classical envelope is not valid JSON');
  }
  if (decoded is! Map) {
    throw const FormatException('classical envelope must be a JSON object');
  }
  final envelope = Map<String, dynamic>.from(decoded);
  final version = (envelope['v'] as num?)?.toInt() ?? 1;
  if (version >= 2) {
    throw StateError('hybrid v2 envelopes require the Rust core');
  }
  if (version != 1) {
    throw FormatException('unsupported classical envelope version: $version');
  }
  final alg = envelope['alg']?.toString() ?? '';
  if (alg.isNotEmpty && alg != kClassicalEnvelopeAlg) {
    throw FormatException('unexpected envelope algorithm: $alg');
  }
  final epkRaw = envelope['epk'];
  final nonceRaw = envelope['nonce'];
  final ctRaw = envelope['ct'];
  if (epkRaw is! String || nonceRaw is! String || ctRaw is! String) {
    throw const FormatException('classical envelope missing fields');
  }
  final List<int> epk;
  final List<int> nonce;
  final List<int> ctWithMac;
  try {
    epk = base64Decode(epkRaw);
    nonce = base64Decode(nonceRaw);
    ctWithMac = base64Decode(ctRaw);
  } on FormatException {
    throw const FormatException('classical envelope has invalid base64');
  }
  if (epk.length != 32 || nonce.length != 12 || ctWithMac.length < 16) {
    throw const FormatException('invalid classical envelope');
  }
  final x25519 = X25519();
  final localPair = await x25519.newKeyPairFromSeed(localSecretSeed);
  final shared = await x25519.sharedSecretKey(
    keyPair: localPair,
    remotePublicKey: SimplePublicKey(epk, type: KeyPairType.x25519),
  );
  final sharedBytes = await shared.extractBytes();
  final cipherText = ctWithMac.sublist(0, ctWithMac.length - 16);
  final mac = ctWithMac.sublist(ctWithMac.length - 16);
  final box = SecretBox(cipherText, nonce: nonce, mac: Mac(mac));
  // Throws SecretBoxAuthenticationError on tamper or wrong key.
  final plain = await Chacha20.poly1305Aead().decrypt(
    box,
    secretKey: SecretKeyData(sharedBytes),
  );
  try {
    return utf8.decode(plain);
  } on FormatException {
    throw const FormatException('decrypted classical envelope is not UTF-8');
  }
}

/// Cryptographically secure random bytes (random 12-byte GCM/ChaCha nonce).
Uint8List _randomNonce(int length) {
  final out = Uint8List(length);
  final random = Random.secure();
  for (var i = 0; i < length; i++) {
    out[i] = random.nextInt(256);
  }
  return out;
}

/// Hex decode helper for the identity file's hex-encoded secrets.
Uint8List decodeHexBytes(String hex) {
  final clean = hex.trim();
  if (clean.length.isOdd) {
    throw const FormatException('odd-length hex string');
  }
  final out = Uint8List(clean.length ~/ 2);
  for (var i = 0; i < out.length; i++) {
    out[i] = int.parse(clean.substring(i * 2, i * 2 + 2), radix: 16);
  }
  return out;
}

/// Load the local X25519 secret seed from `<appDataDir>/identity.key`
/// (the same file the Rust core persists, as JSON with hex secrets), so a
/// v1 envelope can be decrypted in pure Dart when the bridge is down.
/// Returns null when the identity file is missing/unreadable.
Future<List<int>?> loadLocalIdentitySecretSeed(String appDataDir) async {
  try {
    final file = File('$appDataDir/identity.key');
    if (!await file.exists()) return null;
    final decoded = jsonDecode(await file.readAsString());
    if (decoded is! Map) return null;
    final hex = decoded['x25519_secret_hex']?.toString() ?? '';
    if (hex.isEmpty) return null;
    final bytes = decodeHexBytes(hex);
    return bytes.length == 32 ? bytes : null;
  } on Object {
    return null;
  }
}
