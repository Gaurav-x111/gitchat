// Peer-scoped encryption status: every lookup is keyed strictly by the
// canonical (lowercased) peer login of the *active* chat route, so one
// peer's username/key state can never leak into another peer's banner.
library;

/// Canonical peer key: trimmed, leading `@`s stripped, lowercased.
String canonicalPeerLogin(String login) =>
    login.trim().replaceFirst(RegExp(r'^@+'), '').toLowerCase();

/// Encryption state for one specific peer.
class PeerEncryptionStatus {
  const PeerEncryptionStatus({
    required this.login,
    required this.pqEnabled,
    required this.hasE2eKey,
    required this.fetchedAtMs,
  });

  /// Canonical (lowercased) peer login this status belongs to.
  final String login;
  final bool pqEnabled;
  final bool hasE2eKey;
  final int fetchedAtMs;

  String get badgeLabel => pqEnabled
      ? 'PQ Encrypted (ML-KEM-768)'
      : hasE2eKey
          ? 'Classical E2E'
          : 'Classical E2E';

  /// Banner shown under a locally queued outgoing bubble for [peerLogin].
  /// Always formats the *given* peer — callers must pass the active chat's
  /// canonical login, never a cached/global handle.
  static String queuedBannerFor(String peerLogin) =>
      peerLogin.isEmpty
          ? 'Queued until this user signs in'
          : 'Queued until @$peerLogin signs in';
}

/// Format the queued banner for the active chat peer (pure helper).
String queuedBannerForPeer(String peerLogin) =>
    PeerEncryptionStatus.queuedBannerFor(canonicalPeerLogin(peerLogin));
