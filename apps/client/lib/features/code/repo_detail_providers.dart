// Repository-detail data: open PR count, releases (+assets), issues,
// pull requests, workflow runs, branches, commits, watch state.
// Primary path is the Worker's authenticated GitHub proxies
// (/github/repos/:o/:r/<subresource>); direct api.github.com with the
// stored token is the fallback (same pattern as elsewhere in the app).
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../di/providers.dart';

String _api(String owner, String name, String suffix) =>
    'https://api.github.com/repos/${Uri.encodeComponent(owner)}/${Uri.encodeComponent(name)}$suffix';

Options _opts(String? token) => Options(
      headers: {
        'User-Agent': 'GitChat',
        'Accept': 'application/vnd.github+json',
        if (token != null) 'Authorization': 'Bearer $token',
      },
    );

List<String> _ownerName(String fullName) {
  final slash = fullName.indexOf('/');
  if (slash <= 0 || slash == fullName.length - 1) return const [];
  return [fullName.substring(0, slash), fullName.substring(slash + 1)];
}

/// Worker first (returns decoded `data[key]`), direct GitHub second.
Future<dynamic> _getSubresource(
  Ref ref,
  String fullName,
  String workerSuffix,
  String? responseKey, {
  String? directSuffix,
}) async {
  final parts = _ownerName(fullName);
  try {
    final response = await ref.read(dioClientProvider).get<Map<String, dynamic>>(
          '/github/repos/${parts[0]}/${parts[1]}$workerSuffix',
        );
    final data = response.data;
    if (data != null) {
      final value = responseKey == null ? data : data[responseKey];
      if (value != null) return value;
    }
  } on Object catch (_) {
    // fall through to direct
  }
  final token = ref.read(githubAccessTokenProvider);
  final res = await Dio().get<dynamic>(
    _api(parts[0], parts[1], directSuffix ?? workerSuffix),
    options: _opts(token),
  );
  return res.data;
}

Map<String, dynamic> _map(dynamic v) =>
    v is Map ? v.cast<String, dynamic>() : const {};

String _str(dynamic v) => v == null ? '' : v.toString();
int _int(dynamic v) =>
    v is num ? v.toInt() : int.tryParse(v?.toString() ?? '') ?? 0;

String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
}

String relativeTime(DateTime? at) {
  if (at == null) return '';
  final diff = DateTime.now().difference(at);
  if (diff.inMinutes < 1) return 'just now';
  if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
  if (diff.inHours < 24) return '${diff.inHours}h ago';
  if (diff.inDays < 30) return '${diff.inDays}d ago';
  if (diff.inDays < 365) return '${(diff.inDays / 30).floor()}mo ago';
  return '${at.year}-${at.month.toString().padLeft(2, '0')}-${at.day.toString().padLeft(2, '0')}';
}

// ── Pull request count (overview row) ────────────────────────────────
final repoPullRequestCountProvider =
    FutureProvider.family<int, String>((ref, fullName) async {
  if (_ownerName(fullName).isEmpty) return 0;
  try {
    final data = await _getSubresource(
      ref,
      fullName,
      '/pulls?state=open',
      'pulls',
      directSuffix: '/pulls?state=open&per_page=100',
    );
    if (data is List) return data.length;
  } on Object catch (_) {
    // count stays 0
  }
  return 0;
});

// ── Releases ─────────────────────────────────────────────────────────
class ReleaseAsset {
  const ReleaseAsset({
    required this.name,
    this.size = 0,
    this.downloadCount = 0,
    this.contentType,
    this.downloadUrl = '',
  });

  final String name;
  final int size;
  final int downloadCount;
  final String? contentType;
  final String downloadUrl;

  bool get isApk => name.toLowerCase().endsWith('.apk');

  factory ReleaseAsset.fromJson(Map<String, dynamic> json) => ReleaseAsset(
        name: _str(json['name']),
        size: _int(json['size']),
        downloadCount: _int(json['download_count']),
        contentType: json['content_type'] as String?,
        downloadUrl:
            _str(json['browser_download_url'] ?? json['download_url']),
      );
}

class RepoRelease {
  const RepoRelease({
    required this.tag,
    required this.name,
    this.body = '',
    this.prerelease = false,
    this.publishedAt,
    this.htmlUrl = '',
    this.assets = const [],
  });

  final String tag;
  final String name;
  final String body;
  final bool prerelease;
  final DateTime? publishedAt;
  final String htmlUrl;
  final List<ReleaseAsset> assets;

  String get relativeDate => relativeTime(publishedAt);

  factory RepoRelease.fromJson(Map<String, dynamic> json) => RepoRelease(
        tag: _str(json['tag_name'] ?? json['tag']),
        name: _str(json['name']),
        body: _str(json['body']),
        prerelease: json['prerelease'] == true,
        publishedAt: DateTime.tryParse(_str(json['published_at'])),
        htmlUrl: _str(json['html_url']),
        assets: (json['assets'] as List? ?? const [])
            .whereType<Map>()
            .map((a) => ReleaseAsset.fromJson(a.cast<String, dynamic>()))
            .toList(),
      );
}

final repoReleasesProvider =
    FutureProvider.family<List<RepoRelease>, String>((ref, fullName) async {
  if (_ownerName(fullName).isEmpty) return const [];
  try {
    final data = await _getSubresource(
      ref,
      fullName,
      '/releases',
      'releases',
      directSuffix: '/releases?per_page=20',
    );
    if (data is List) {
      return data
          .whereType<Map>()
          .map((e) => RepoRelease.fromJson(e.cast<String, dynamic>()))
          .toList();
    }
  } on Object catch (_) {
    // fall through
  }
  return const [];
});

class LatestRelease {
  const LatestRelease({
    required this.tag,
    required this.title,
    this.publishedAt,
    this.htmlUrl = '',
  });

  final String tag;
  final String title;
  final DateTime? publishedAt;
  final String htmlUrl;

  String get relativeDate => relativeTime(publishedAt);
}

final repoLatestReleaseProvider =
    FutureProvider.family<LatestRelease?, String>((ref, fullName) async {
  final releases = await ref.watch(repoReleasesProvider(fullName).future);
  if (releases.isEmpty) return null;
  final latest = releases.firstWhere(
    (r) => !r.prerelease,
    orElse: () => releases.first,
  );
  return LatestRelease(
    tag: latest.tag,
    title: latest.name.isNotEmpty ? latest.name : latest.tag,
    publishedAt: latest.publishedAt,
    htmlUrl: latest.htmlUrl,
  );
});

// ── Issues / Pull requests ───────────────────────────────────────────
class RepoIssueLabel {
  const RepoIssueLabel({required this.name, this.color = ''});
  final String name;
  final String color;
}

class RepoIssue {
  const RepoIssue({
    required this.number,
    required this.title,
    this.body = '',
    this.state = 'open',
    this.comments = 0,
    this.labels = const [],
    this.authorLogin = '',
    this.authorAvatarUrl,
    this.createdAt,
    this.htmlUrl = '',
  });

  final int number;
  final String title;
  final String body;
  final String state;
  final int comments;
  final List<RepoIssueLabel> labels;
  final String authorLogin;
  final String? authorAvatarUrl;
  final DateTime? createdAt;
  final String htmlUrl;

  factory RepoIssue.fromJson(Map<String, dynamic> json) {
    final user = _map(json['user']);
    return RepoIssue(
      number: _int(json['number']),
      title: _str(json['title']),
      body: _str(json['body']),
      state: _str(json['state']),
      comments: _int(json['comments']),
      labels: (json['labels'] as List? ?? const []).map((l) {
        if (l is Map) {
          return RepoIssueLabel(
              name: _str(l['name']), color: _str(l['color']));
        }
        return RepoIssueLabel(name: _str(l));
      }).toList(),
      authorLogin: _str(user['login']),
      authorAvatarUrl: user['avatar_url'] as String?,
      createdAt: DateTime.tryParse(_str(json['created_at'])),
      htmlUrl: _str(json['html_url']),
    );
  }
}

class RepoPull {
  const RepoPull({
    required this.number,
    required this.title,
    this.body = '',
    this.state = 'open',
    this.draft = false,
    this.mergedAt,
    this.headRef = '',
    this.baseRef = '',
    this.authorLogin = '',
    this.authorAvatarUrl,
    this.createdAt,
    this.htmlUrl = '',
  });

  final int number;
  final String title;
  final String body;
  final String state;
  final bool draft;
  final DateTime? mergedAt;
  final String headRef;
  final String baseRef;
  final String authorLogin;
  final String? authorAvatarUrl;
  final DateTime? createdAt;
  final String htmlUrl;

  bool get isMerged => mergedAt != null || state == 'closed' && mergedAt != null;
  String get statusLabel =>
      mergedAt != null ? 'Merged' : draft ? 'Draft' : 'Open';

  factory RepoPull.fromJson(Map<String, dynamic> json) {
    final user = _map(json['user']);
    return RepoPull(
      number: _int(json['number']),
      title: _str(json['title']),
      body: _str(json['body']),
      state: _str(json['state']),
      draft: json['draft'] == true,
      mergedAt: DateTime.tryParse(_str(json['merged_at'])),
      headRef: _str(_map(json['head'])['ref']),
      baseRef: _str(_map(json['base'])['ref']),
      authorLogin: _str(user['login']),
      authorAvatarUrl: user['avatar_url'] as String?,
      createdAt: DateTime.tryParse(_str(json['created_at'])),
      htmlUrl: _str(json['html_url']),
    );
  }
}

/// Key format: '<owner>/<repo>|open|closed'.
final repoIssuesProvider =
    FutureProvider.family<List<RepoIssue>, String>((ref, key) async {
  final parts = key.split('|');
  if (parts.length != 2 || _ownerName(parts[0]).isEmpty) return const [];
  try {
    final data = await _getSubresource(
      ref,
      parts[0],
      '/issues?state=${parts[1]}',
      'issues',
    );
    if (data is List) {
      return data
          .whereType<Map>()
          .map((e) => RepoIssue.fromJson(e.cast<String, dynamic>()))
          .where((i) => i.number > 0)
          .toList();
    }
  } on Object catch (_) {
    // fall through
  }
  return const [];
});

final repoPullRequestsProvider =
    FutureProvider.family<List<RepoPull>, String>((ref, key) async {
  final parts = key.split('|');
  if (parts.length != 2 || _ownerName(parts[0]).isEmpty) return const [];
  try {
    final data = await _getSubresource(
      ref,
      parts[0],
      '/pulls?state=${parts[1]}',
      'pulls',
    );
    if (data is List) {
      return data
          .whereType<Map>()
          .map((e) => RepoPull.fromJson(e.cast<String, dynamic>()))
          .where((p) => p.number > 0)
          .toList();
    }
  } on Object catch (_) {
    // fall through
  }
  return const [];
});

class IssueCommentItem {
  const IssueCommentItem({
    required this.login,
    this.avatarUrl,
    this.body = '',
    this.createdAt,
  });

  final String login;
  final String? avatarUrl;
  final String body;
  final DateTime? createdAt;

  factory IssueCommentItem.fromJson(Map<String, dynamic> json) {
    final user = _map(json['user']);
    return IssueCommentItem(
      login: _str(user['login']),
      avatarUrl: user['avatar_url'] as String?,
      body: _str(json['body']),
      createdAt: DateTime.tryParse(_str(json['created_at'])),
    );
  }
}

/// Key format: '<owner>/<repo>|<issueNumber>'.
final repoIssueCommentsProvider =
    FutureProvider.family<List<IssueCommentItem>, String>((ref, key) async {
  final parts = key.split('|');
  if (parts.length != 2 || _ownerName(parts[0]).isEmpty) return const [];
  try {
    final data = await _getSubresource(
      ref,
      parts[0],
      '/issues/${parts[1]}/comments',
      'comments',
    );
    if (data is List) {
      return data
          .whereType<Map>()
          .map((e) => IssueCommentItem.fromJson(e.cast<String, dynamic>()))
          .toList();
    }
  } on Object catch (_) {
    // fall through
  }
  return const [];
});

// ── Workflow runs (Actions) ──────────────────────────────────────────
class WorkflowRun {
  const WorkflowRun({
    required this.name,
    this.status,
    this.conclusion,
    this.headBranch = '',
    this.displayTitle = '',
    this.createdAt,
    this.htmlUrl = '',
  });

  final String name;
  final String? status;
  final String? conclusion;
  final String headBranch;
  final String displayTitle;
  final DateTime? createdAt;
  final String htmlUrl;

  bool get failed =>
      conclusion == 'failure' ||
      conclusion == 'timed_out' ||
      conclusion == 'cancelled' ||
      status == 'failure';
  bool get succeeded => conclusion == 'success';
  bool get inProgress => !succeeded && !failed;

  factory WorkflowRun.fromJson(Map<String, dynamic> json) => WorkflowRun(
        name: _str(json['name']),
        status: json['status'] as String?,
        conclusion: json['conclusion'] as String?,
        headBranch: _str(json['head_branch']),
        displayTitle: _str(json['display_title']),
        createdAt: DateTime.tryParse(_str(json['created_at'])),
        htmlUrl: _str(json['html_url']),
      );
}

final repoWorkflowRunsProvider =
    FutureProvider.family<List<WorkflowRun>, String>((ref, fullName) async {
  if (_ownerName(fullName).isEmpty) return const [];
  try {
    final data = await _getSubresource(
      ref,
      fullName,
      '/actions/runs',
      'workflow_runs',
      directSuffix: '/actions/runs?per_page=20',
    );
    List<dynamic>? runs;
    if (data is List) {
      runs = data;
    } else if (data is Map && data['workflow_runs'] is List) {
      runs = data['workflow_runs'] as List;
    }
    if (runs != null) {
      return runs
          .whereType<Map>()
          .map((e) => WorkflowRun.fromJson(e.cast<String, dynamic>()))
          .toList();
    }
  } on Object catch (_) {
    // fall through
  }
  return const [];
});

// ── Branches / commits ───────────────────────────────────────────────
final repoBranchesProvider =
    FutureProvider.family<List<String>, String>((ref, fullName) async {
  if (_ownerName(fullName).isEmpty) return const [];
  try {
    final data = await _getSubresource(
      ref,
      fullName,
      '/branches',
      'branches',
      directSuffix: '/branches?per_page=50',
    );
    if (data is List) {
      return data
          .whereType<Map>()
          .map((e) => _str(e['name']))
          .where((n) => n.isNotEmpty)
          .toList();
    }
  } on Object catch (_) {
    // fall through
  }
  return const [];
});

class RepoCommit {
  const RepoCommit({
    required this.sha,
    required this.message,
    this.authorName = '',
    this.authorLogin = '',
    this.date,
  });

  final String sha;
  final String message;
  final String authorName;
  final String authorLogin;
  final DateTime? date;

  String get shortSha => sha.length >= 7 ? sha.substring(0, 7) : sha;
  String get firstLine {
    final line = message.split('\n').first.trim();
    return line.isEmpty ? 'Commit' : line;
  }
}

/// Key format: '<owner>/<repo>@<branch>'.
final repoCommitsProvider =
    FutureProvider.family<List<RepoCommit>, String>((ref, key) async {
  final at = key.lastIndexOf('@');
  final fullName = at > 0 ? key.substring(0, at) : key;
  final branch = at > 0 ? key.substring(at + 1) : 'main';
  if (_ownerName(fullName).isEmpty) return const [];
  try {
    final data = await _getSubresource(
      ref,
      fullName,
      '/commits?sha=${Uri.encodeQueryComponent(branch)}',
      'commits',
      directSuffix:
          '/commits?sha=${Uri.encodeQueryComponent(branch)}&per_page=30',
    );
    if (data is List) {
      return data.whereType<Map>().map((e) {
        final json = e.cast<String, dynamic>();
        final commit = _map(json['commit']);
        final author = _map(commit['author']);
        final ghUser = _map(json['author']);
        return RepoCommit(
          sha: _str(json['sha']),
          message: _str(commit['message']),
          authorName: _str(author['name']),
          authorLogin: _str(ghUser['login']),
          date: DateTime.tryParse(_str(author['date'])),
        );
      }).toList();
    }
  } on Object catch (_) {
    // fall through
  }
  return const [];
});

// ── Watch (subscription) ─────────────────────────────────────────────
final repoWatchingProvider =
    FutureProvider.family<bool, String>((ref, fullName) async {
  final parts = _ownerName(fullName);
  if (parts.isEmpty) return false;
  try {
    final res = await Dio().get<dynamic>(
      _api(parts[0], parts[1], '/subscription'),
      options: _opts(ref.read(githubAccessTokenProvider)),
    );
    final data = res.data;
    return data is Map && data['subscribed'] == true;
  } on Object catch (_) {
    return false;
  }
});

Future<bool> toggleRepoWatch(
  WidgetRef ref,
  String fullName, {
  required bool currentlyWatching,
}) async {
  final parts = _ownerName(fullName);
  if (parts.isEmpty) return currentlyWatching;
  final path = _api(parts[0], parts[1], '/subscription');
  final opts = _opts(ref.read(githubAccessTokenProvider));
  if (currentlyWatching) {
    await Dio().delete<dynamic>(path, options: opts);
  } else {
    await Dio().put<dynamic>(path, data: {'subscribed': true}, options: opts);
  }
  ref.invalidate(repoWatchingProvider(fullName));
  return !currentlyWatching;
}

/// Creates a fork via the GitHub API. Returns the fork's full name when
/// GitHub responds with the new repo, otherwise null (202 still creating).
Future<String?> forkRepo(WidgetRef ref, String fullName) async {
  final parts = _ownerName(fullName);
  if (parts.isEmpty) return null;
  final res = await Dio().post<dynamic>(
    _api(parts[0], parts[1], '/forks'),
    options: _opts(ref.read(githubAccessTokenProvider)),
  );
  final data = res.data;
  if (data is Map && data['full_name'] is String) {
    return data['full_name'] as String;
  }
  return null;
}
