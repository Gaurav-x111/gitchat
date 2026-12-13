// GitHub-style Explore Activity feed + star state.
// Data comes from the Worker's GET /github/activity (caller's stored
// GitHub token): follower received_events formatted server-side, plus
// enriched repo cards and a Recommended list. Cache-first: the latest
// snapshot persists in SharedPreferences and renders instantly while a
// silent refresh runs.
import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/api/dio_client.dart';
import '../../di/providers.dart';

class ActivityEventItem {
  const ActivityEventItem({
    required this.id,
    required this.type,
    required this.text,
    required this.actorLogin,
    this.actorAvatarUrl,
    this.repo,
    this.createdAt,
  });

  final String id;
  final String type;
  final String text;
  final String actorLogin;
  final String? actorAvatarUrl;
  final GithubRepo? repo;
  final DateTime? createdAt;

  String get timeLabel {
    final at = createdAt;
    if (at == null) return '';
    final diff = DateTime.now().difference(at);
    if (diff.inMinutes < 1) return 'now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m';
    if (diff.inHours < 24) return '${diff.inHours}h';
    if (diff.inDays < 30) return '${diff.inDays}d';
    return '${at.year}-${at.month.toString().padLeft(2, '0')}-${at.day.toString().padLeft(2, '0')}';
  }

  factory ActivityEventItem.fromJson(Map<String, dynamic> json) {
    final actor = json['actor'] is Map
        ? (json['actor'] as Map).cast<String, dynamic>()
        : const <String, dynamic>{};
    final actorLogin = '${actor['login'] ?? ''}';
    final repoName = json['repo'] is Map
        ? '${(json['repo'] as Map)['full_name'] ?? (json['repo'] as Map)['name'] ?? ''}'
        : '';
    final created = DateTime.tryParse('${json['created_at'] ?? ''}');
    return ActivityEventItem(
      id: '${json['id'] ?? ''}',
      type: '${json['type'] ?? ''}',
      text: '${json['text'] ?? ''}'.isNotEmpty
          ? '${json['text']}'
          : _fallbackText('${json['type'] ?? ''}', actorLogin, repoName),
      actorLogin: actorLogin,
      actorAvatarUrl: actor['avatar_url'] as String?,
      repo: json['repo'] is Map
          ? GithubRepo.fromJson(
              (json['repo'] as Map).cast<String, dynamic>())
          : null,
      createdAt: created,
    );
  }

  static String _fallbackText(String type, String actor, String repo) {
    final who = actor.isEmpty ? '' : '$actor ';
    switch (type) {
      case 'WatchEvent':
        return '${who}starred a repository';
      case 'CreateEvent':
        return '${who}created a repository';
      case 'ForkEvent':
        return '${who}forked a repository';
      default:
        return '$who${repo.isEmpty ? 'was active on GitHub' : 'interacted with $repo'}';
    }
  }
}

class GithubActivityData {
  const GithubActivityData({
    this.events = const [],
    this.recommended = const [],
  });

  final List<ActivityEventItem> events;
  final List<GithubRepo> recommended;

  factory GithubActivityData.fromJson(Map<String, dynamic> json) {
    final eventsRaw = json['events'];
    final recRaw = json['recommended'] ?? json['trending'];
    return GithubActivityData(
      events: eventsRaw is List
          ? eventsRaw
              .whereType<Map>()
              .map((e) => ActivityEventItem.fromJson(
                  e.cast<String, dynamic>()))
              .toList()
          : const [],
      recommended: recRaw is List
          ? recRaw
              .whereType<Map>()
              .map((e) =>
                  GithubRepo.fromJson(e.cast<String, dynamic>()))
              .toList()
          : const [],
    );
  }
}

const _activitySnapshotKey = 'github_activity_snapshot_v1';

GithubActivityData? _readActivitySnapshot(SharedPreferences prefs) {
  final raw = prefs.getString(_activitySnapshotKey);
  if (raw == null || raw.isEmpty) return null;
  try {
    final decoded = jsonDecode(raw);
    if (decoded is Map) {
      return GithubActivityData.fromJson(decoded.cast<String, dynamic>());
    }
  } on Object catch (_) {
    // Corrupt snapshot: fall through to network-only.
  }
  return null;
}

class GithubActivityNotifier
    extends StateNotifier<AsyncValue<GithubActivityData>> {
  GithubActivityNotifier(this._client, this._prefs)
      : super(_readActivitySnapshot(_prefs) != null
            ? AsyncData(_readActivitySnapshot(_prefs)!)
            : const AsyncLoading()) {
    unawaited(refresh());
  }

  final DioClient _client;
  final SharedPreferences _prefs;

  Future<void> refresh() async {
    try {
      final response =
          await _client.get<Map<String, dynamic>>('/github/activity');
      final data = response.data ?? const <String, dynamic>{};
      state = AsyncData(GithubActivityData.fromJson(data));
      await _prefs.setString(_activitySnapshotKey, jsonEncode(data));
    } on Object catch (e, stack) {
      // Keep showing the cached snapshot on refresh failure.
      if (!state.hasValue) state = AsyncError(e, stack);
    }
  }
}

final githubActivityProvider =
    StateNotifierProvider<GithubActivityNotifier, AsyncValue<GithubActivityData>>(
  (ref) => GithubActivityNotifier(
    ref.watch(dioClientProvider),
    ref.watch(sharedPreferencesProvider),
  ),
);

/// Whether the signed-in user stars [fullName] (`owner/repo`).
/// Worker: GET /github/repos/:owner/:repo/starred -> {starred}.
/// Any failure (no token stored) reads as unstarred.
final repoStarredProvider = FutureProvider.family<bool, String>((ref, fullName) async {
  final parts = fullName.split('/');
  if (parts.length != 2) return false;
  final client = ref.read(dioClientProvider);
  try {
    final response = await client.get<Map<String, dynamic>>(
      '/github/repos/${parts[0]}/${parts[1]}/starred',
    );
    return response.data?['starred'] == true;
  } on Object catch (_) {
    return false;
  }
});

/// Star/unstar via the Worker (caller's stored GitHub token).
/// Returns the resulting starred state.
Future<bool> toggleRepoStar(
  WidgetRef ref,
  String fullName, {
  required bool currentlyStarred,
}) async {
  final parts = fullName.split('/');
  if (parts.length != 2) return currentlyStarred;
  final client = ref.read(dioClientProvider);
  final path = '/github/repos/${parts[0]}/${parts[1]}/star';
  bool result;
  if (currentlyStarred) {
    await client.delete<dynamic>(path);
    result = false;
  } else {
    final response = await client.post<Map<String, dynamic>>(path);
    final starred = response.data?['starred'];
    result = starred is bool ? starred : true;
  }
  ref.invalidate(repoStarredProvider(fullName));
  // Refresh the detail header so the star/fork counts reflect the toggle.
  ref.invalidate(githubRepoDetailProvider(fullName));
  return result;
}
