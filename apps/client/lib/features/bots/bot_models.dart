// Models for server-bridged GitHub Bot threads (Phase 2 Worker contract).
// These are NOT E2EE P2P chats: body_md is sanitized, untrusted GitHub
// Markdown delivered by the gitchat-server Worker, cached locally in Drift.
import 'dart:convert';

import 'package:drift/drift.dart' show Value;

import '../../data/database/app_database.dart';

int _asInt(Object? v) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  return int.tryParse('${v ?? ''}') ?? 0;
}

int? _asIntOrNull(Object? v) {
  if (v == null) return null;
  if (v is int) return v;
  if (v is num) return v.toInt();
  return int.tryParse('$v');
}

String _asString(Object? v) => v?.toString() ?? '';

Map<String, dynamic> _asMap(Object? v) {
  if (v is Map<String, dynamic>) return v;
  if (v is Map) return v.map((k, value) => MapEntry('$k', value));
  if (v is String && v.isNotEmpty) {
    try {
      final decoded = jsonDecode(v);
      if (decoded is Map) return decoded.map((k, value) => MapEntry('$k', value));
    } on Object catch (_) {}
  }
  return <String, dynamic>{};
}

List<dynamic> _asList(Object? v) {
  if (v is List) return v;
  if (v is String && v.isNotEmpty) {
    try {
      final decoded = jsonDecode(v);
      if (decoded is List) return decoded;
    } on Object catch (_) {}
  }
  return const <dynamic>[];
}

class BotActionInfo {
  const BotActionInfo({
    required this.id,
    required this.label,
    required this.command,
    this.destructive = false,
  });

  final String id;
  final String label;
  final String command;
  final bool destructive;

  factory BotActionInfo.fromJson(Map<String, dynamic> json) => BotActionInfo(
        id: _asString(json['id']),
        label: _asString(json['label']),
        command: _asString(json['command']),
        destructive: json['destructive'] == true,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'label': label,
        'command': command,
        'destructive': destructive,
      };
}

class BotThreadInfo {
  const BotThreadInfo({
    required this.id,
    required this.username,
    required this.repoId,
    required this.repoFullName,
    required this.botLogin,
    this.displayName,
    this.avatarUrl,
    this.supportedCommands = const <String>[],
    this.isMuted = false,
    this.unreadCount = 0,
    this.lastReadAt,
    this.lastMessageAt,
    this.createdAt = 0,
    this.latestKind,
    this.latestTitle,
  });

  final String id;
  final String username;
  final int repoId;
  final String repoFullName;
  final String botLogin;
  final String? displayName;
  final String? avatarUrl;
  final List<String> supportedCommands;
  final bool isMuted;
  final int unreadCount;
  final int? lastReadAt;
  final int? lastMessageAt;
  final int createdAt;
  final String? latestKind;
  final String? latestTitle;

  String get botDisplayName =>
      (displayName == null || displayName!.isEmpty) ? botLogin : displayName!;

  factory BotThreadInfo.fromServerJson(Map<String, dynamic> json, String username) {
    final latest = _asMap(json['latest_message']);
    return BotThreadInfo(
      id: _asString(json['id']),
      username: username,
      repoId: _asInt(json['repo_id']),
      repoFullName: _asString(json['repo_full_name']),
      botLogin: _asString(json['bot_login']),
      displayName: json['display_name'] as String?,
      avatarUrl: json['avatar_url'] as String?,
      supportedCommands:
          _asList(json['supported_commands']).map((e) => '$e').toList(),
      isMuted: json['is_muted'] == true || json['is_muted'] == 1,
      unreadCount: _asInt(json['unread_count']),
      lastMessageAt: _asIntOrNull(json['last_message_at']),
      createdAt: _asInt(json['created_at']),
      latestKind: latest['kind'] as String?,
      latestTitle: latest['title'] as String?,
    );
  }

  factory BotThreadInfo.fromDrift(DbBotThread row, DbBot? bot) => BotThreadInfo(
        id: row.id,
        username: row.username,
        repoId: row.repoId,
        repoFullName: row.repoFullName,
        botLogin: row.botLogin,
        displayName: bot?.displayName,
        avatarUrl: bot?.avatarUrl,
        supportedCommands:
            _asList(bot?.supportedCommandsJson).map((e) => '$e').toList(),
        isMuted: row.isMuted,
        unreadCount: row.unreadCount,
        lastReadAt: row.lastReadAt,
        lastMessageAt: row.lastMessageAt,
        createdAt: row.createdAt,
      );

  BotThreadsCompanion toCompanion() => BotThreadsCompanion.insert(
        id: id,
        username: username,
        repoId: repoId,
        repoFullName: repoFullName,
        botLogin: botLogin,
        isMuted: Value(isMuted),
        unreadCount: Value(unreadCount),
        lastReadAt: Value(lastReadAt),
        lastMessageAt: Value(lastMessageAt),
        createdAt: createdAt,
      );
}

class BotMessageInfo {
  const BotMessageInfo({
    required this.id,
    required this.threadId,
    required this.botLogin,
    required this.repoFullName,
    required this.kind,
    this.title,
    this.url,
    this.number,
    this.state,
    this.bodyMd,
    this.metaJson,
    this.actionsJson = '[]',
    this.githubEventId,
    required this.createdAt,
  });

  final String id;
  final String threadId;
  final String botLogin;
  final String repoFullName;
  final String kind;
  final String? title;
  final String? url;
  final int? number;
  final String? state;
  final String? bodyMd;
  final String? metaJson;
  final String actionsJson;
  final String? githubEventId;
  final int createdAt;

  Map<String, dynamic> get meta => _asMap(metaJson);
  List<BotActionInfo> get actions => _asList(actionsJson)
      .whereType<Map>()
      .map((m) => BotActionInfo.fromJson(m.map((k, v) => MapEntry('$k', v))))
      .toList();

  factory BotMessageInfo.fromServerJson(Map<String, dynamic> json) {
    final metaRaw = json['meta_json'] ?? json['meta'];
    final actionsRaw = json['actions'];
    return BotMessageInfo(
      id: _asString(json['id']),
      threadId: _asString(json['thread_id']),
      botLogin: _asString(json['bot_login']),
      repoFullName: _asString(json['repo_full_name']),
      kind: _asString(json['kind']),
      title: json['title'] as String?,
      url: json['url'] as String?,
      number: _asIntOrNull(json['number']),
      state: json['state'] as String?,
      bodyMd: json['body_md'] as String?,
      metaJson: metaRaw is String
          ? metaRaw
          : (metaRaw == null ? null : jsonEncode(metaRaw)),
      actionsJson: actionsRaw is String
          ? actionsRaw
          : jsonEncode(actionsRaw ?? const <dynamic>[]),
      githubEventId: json['github_event_id'] as String?,
      createdAt: _asInt(json['created_at']),
    );
  }

  factory BotMessageInfo.fromDrift(DbBotMessage row) => BotMessageInfo(
        id: row.id,
        threadId: row.threadId,
        botLogin: row.botLogin,
        repoFullName: row.repoFullName,
        kind: row.kind,
        title: row.title,
        url: row.url,
        number: row.number,
        state: row.state,
        bodyMd: row.bodyMd,
        metaJson: row.metaJson,
        actionsJson: row.actionsJson,
        githubEventId: row.githubEventId,
        createdAt: row.createdAt,
      );

  BotMessagesCompanion toCompanion() => BotMessagesCompanion.insert(
        id: id,
        threadId: threadId,
        botLogin: botLogin,
        repoFullName: repoFullName,
        kind: kind,
        title: Value(title),
        url: Value(url),
        number: Value(number),
        state: Value(state),
        bodyMd: Value(bodyMd),
        metaJson: Value(metaJson),
        actionsJson: Value(actionsJson),
        githubEventId: Value(githubEventId),
        createdAt: createdAt,
      );
}

class BotRepoLink {
  const BotRepoLink({
    required this.id,
    required this.repoId,
    required this.repoFullName,
    this.installationId,
    this.addedAt = 0,
  });

  final String id;
  final int repoId;
  final String repoFullName;
  final int? installationId;
  final int addedAt;

  factory BotRepoLink.fromJson(Map<String, dynamic> json) => BotRepoLink(
        id: _asString(json['id']),
        repoId: _asInt(json['repo_id']),
        repoFullName: _asString(json['repo_full_name']),
        installationId: _asIntOrNull(json['installation_id']),
        addedAt: _asInt(json['added_at']),
      );
}

/// A repository the user can link (from GET /bots/repos `linkable`, falling
/// back to GET /github/repos on the Worker).
class LinkableRepo {
  const LinkableRepo({
    required this.repoId,
    required this.repoFullName,
    this.installationId,
    this.owner = '',
    this.linked = false,
    this.appInstalled = false,
  });

  final int repoId;
  final String repoFullName;

  /// D1 GitHub App installation id when resolved (0/absent = repo-only link).
  final int? installationId;

  /// Owning login (from `owner` when present, else the full-name prefix).
  final String owner;

  /// Already linked to this user's bot routing.
  final bool linked;

  /// The GitHub App is installed for this repo's owner (webhooks will flow).
  final bool appInstalled;

  String get effectiveOwner {
    if (owner.isNotEmpty) return owner;
    final slash = repoFullName.indexOf('/');
    return slash > 0 ? repoFullName.substring(0, slash) : repoFullName;
  }

  bool isOwnedBy(String username) =>
      effectiveOwner.toLowerCase() ==
      username.trim().replaceFirst(RegExp(r'^@+'), '').toLowerCase();

  factory LinkableRepo.fromJson(Map<String, dynamic> json) {
    final inst = json['installation_id'];
    final fullName = _asString(json['repo_full_name'] ?? json['full_name']);
    final ownerField = json['owner'];
    final owner = ownerField is String
        ? ownerField
        : ownerField is Map
            ? _asString(ownerField['login'])
            : (fullName.contains('/')
                ? fullName.split('/').first
                : _asString(json['owner_login']));
    return LinkableRepo(
      repoId: _asInt(json['repo_id'] ?? json['id']),
      repoFullName: fullName,
      installationId: inst == null ? null : _asInt(inst),
      owner: owner,
      linked: json['linked'] == true,
      appInstalled: json['app_installed'] == true,
    );
  }
}

/// Splits linkable repos into the signed-in user's own repos (first) and
/// organization/collaborator repos, preserving input order within groups.
({List<LinkableRepo> yours, List<LinkableRepo> orgs}) groupLinkableRepos(
  List<LinkableRepo> repos,
  String username,
) {
  final yours = <LinkableRepo>[];
  final orgs = <LinkableRepo>[];
  for (final repo in repos) {
    (repo.isOwnedBy(username) ? yours : orgs).add(repo);
  }
  return (yours: yours, orgs: orgs);
}

BotsCompanion botCompanionFrom({
  required String login,
  String? displayName,
  String? avatarUrl,
  List<String> supportedCommands = const <String>[],
  required int createdAt,
}) =>
    BotsCompanion.insert(
      login: login,
      displayName: displayName ?? login,
      avatarUrl: Value(avatarUrl),
      supportedCommandsJson: Value(jsonEncode(supportedCommands)),
      createdAt: createdAt,
    );
