// apps/client/lib/features/auth/models/user.dart
import '../../../core/utils/github_avatar_url.dart';

/// Authenticated GitChat user. Mirrors the Worker `users` row shape.
class User {
  const User({
    required this.githubId,
    required this.username,
    this.avatarUrl = '',
    this.irohNodeId = '',
    this.publicKey = '',
    this.mlkem768PublicKeyB64 = '',
    this.lastSeen,
    this.online = false,
  });

  final int githubId;
  final String username;
  final String avatarUrl;
  final String irohNodeId;
  final String publicKey;
  final String mlkem768PublicKeyB64;
  final int? lastSeen;

  /// Live presence from USER_HUB / `GET /users/:id` (best-effort).
  final bool online;

  bool get pqEnabled => mlkem768PublicKeyB64.isNotEmpty;

  factory User.fromJson(Map<String, dynamic> json) => User(
        githubId: (json['github_id'] ?? json['githubId']) as int? ?? 0,
        username: (json['username'] as String?) ?? '',
        avatarUrl: (json['avatar_url'] ?? json['avatarUrl']) as String? ?? '',
        irohNodeId: (json['iroh_node_id'] ?? json['irohNodeId']) as String? ?? '',
        publicKey: (json['public_key'] ?? json['publicKey']) as String? ?? '',
        mlkem768PublicKeyB64: (json['mlkem768_public_key_b64'] ??
                json['mlkem768PublicKeyB64']) as String? ??
            '',
        lastSeen: (json['last_seen'] as num?)?.toInt(),
        online: json['online'] == true,
      );

  Map<String, dynamic> toJson() => {
        'github_id': githubId,
        'username': username,
        'avatar_url': avatarUrl,
        'iroh_node_id': irohNodeId,
        'public_key': publicKey,
        'mlkem768_public_key_b64': mlkem768PublicKeyB64,
        'last_seen': lastSeen,
      };

  User copyWith({
    int? githubId,
    String? username,
    String? avatarUrl,
    String? irohNodeId,
    String? publicKey,
    String? mlkem768PublicKeyB64,
    int? lastSeen,
    bool? online,
  }) =>
      User(
        githubId: githubId ?? this.githubId,
        username: username ?? this.username,
        avatarUrl: avatarUrl ?? this.avatarUrl,
        irohNodeId: irohNodeId ?? this.irohNodeId,
        publicKey: publicKey ?? this.publicKey,
        mlkem768PublicKeyB64:
            mlkem768PublicKeyB64 ?? this.mlkem768PublicKeyB64,
        lastSeen: lastSeen ?? this.lastSeen,
        online: online ?? this.online,
      );

  String get avatar => avatarUrl.isNotEmpty
      ? avatarUrl
      : githubAvatarUrl(username);
}

/// Backwards-compatible name used by earlier scaffolding.
typedef GitchatUser = User;
