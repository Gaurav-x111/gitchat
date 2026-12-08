import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gitchat/core/api/dio_client.dart';
import 'package:gitchat/features/di/providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'backup_provider.dart';

String formatChatHistoryJson(List<Map<String, dynamic>> messages) {
  final payload = <String, dynamic>{
    'version': 1,
    'exportedAt': DateTime.now().toUtc().toIso8601String(),
    'messages': messages,
  };
  return const JsonEncoder.withIndent('  ').convert(payload);
}

String formatChatHistoryMarkdown(List<Map<String, dynamic>> messages) {
  final buffer = StringBuffer()
    ..writeln('# GitChat history')
    ..writeln()
    ..writeln('Exported ${DateTime.now().toUtc().toIso8601String()}')
    ..writeln();
  for (final message in messages) {
    final role = (message['role'] ?? 'unknown').toString();
    final content = (message['content'] ?? '').toString().replaceAll('\r\n', '\n');
    final rawTime = message['createdAt'] ?? message['created_at'];
    final when = rawTime is num
        ? DateTime.fromMillisecondsSinceEpoch(rawTime.toInt())
            .toUtc()
            .toIso8601String()
        : rawTime?.toString() ?? '';
    buffer
      ..writeln('## $role · $when')
      ..writeln()
      ..writeln(content)
      ..writeln();
  }
  return buffer.toString();
}

class GitHubBackupProvider implements BackupProvider {
  GitHubBackupProvider({
    required DioClient dioClient,
    required SharedPreferences prefs,
    String? username,
    Future<List<Map<String, dynamic>>> Function(String? chatId)? loadMessages,
    Future<void> Function(List<int> ids)? onSynced,
  })  : _prefs = prefs,
        _username = username,
        _loadMessages = loadMessages,
        _onSynced = onSynced {
    _client = _buildClient();
  }

  static const String providerId = 'github';
  static const String tokenKey = 'github_backup_token';
  static const String _apiBaseUrl = 'https://api.github.com';

  final SharedPreferences _prefs;
  final String? _username;
  final Future<List<Map<String, dynamic>>> Function(String? chatId)?
      _loadMessages;
  final Future<void> Function(List<int> ids)? _onSynced;

  late DioClient _client;
  String? _login;
  String _statusMessage =
      'Add a GitHub personal access token to sync chat history';
  BackupResult? _lastResult;
  List<Map<String, dynamic>> _restored = const [];

  @override
  String get displayName => 'GitHub repository';

  @override
  String get icon => 'cloud';

  String? get token => _prefs.getString(tokenKey);
  String get statusMessage => _statusMessage;
  String? get login => _login;
  BackupResult? get lastResult => _lastResult;
  List<Map<String, dynamic>> get restoredMessages => List.unmodifiable(_restored);
  bool get isConfigured {
    final value = token;
    return value != null && value.trim().isNotEmpty;
  }

  DioClient _buildClient() => DioClient(
        baseUrl: _apiBaseUrl,
        token: token,
        username: _username ?? 'devuser',
      );

  @override
  Future<bool> isReady() async {
    final ready = isConfigured;
    _statusMessage = ready
        ? 'GitHub token saved · ready to sync'
        : 'Add a GitHub personal access token to sync chat history';
    return ready;
  }

  Future<BackupResult> saveToken(String value) async {
    try {
      final trimmed = value.trim();
      if (trimmed.isEmpty) {
        return _fail('Enter a GitHub personal access token.');
      }
      await _prefs.setString(tokenKey, trimmed);
      _client = _buildClient();
      final validation = await validateToken();
      if (!validation.success) return validation;
      return _ok('GitHub token saved for @${_login ?? _username ?? 'user'}.');
    } on Object catch (error) {
      return _failure(error);
    }
  }

  Future<BackupResult> clearToken() async {
    try {
      await _prefs.remove(tokenKey);
      _client = _buildClient();
      _login = null;
      return _ok('GitHub token removed.');
    } on Object catch (error) {
      return _failure(error);
    }
  }

  Future<BackupResult> validateToken() async {
    try {
      if (!isConfigured) {
        return _fail('Add a GitHub personal access token first.');
      }
      final response = await _client.get<Map<String, dynamic>>('/user');
      _login = response.data?['login'] as String? ?? _username;
      return _ok('GitHub token is valid for @$_login.');
    } on Object catch (error) {
      return _failure(error);
    }
  }

  Future<BackupResult> updateHistory({String? chatId}) async {
    try {
      if (!isConfigured) {
        return _fail('Add a GitHub personal access token in Settings first.');
      }
      final validation = await validateToken();
      if (!validation.success) return validation;

      final owner = _login ?? _username ?? 'devuser';
      final repo = 'gitchat-history-$owner';
      final branch = await _ensureRepository(owner, repo);
      await _ensureInitialCommit(owner, repo, branch);

      final loaded = _loadMessages == null ? null : await _loadMessages(chatId);
      final messages = loaded ?? const <Map<String, dynamic>>[];
      final chat = _safeChatId(chatId);
      final base = 'chats/$chat';

      await _putFile(
        owner,
        repo,
        '$base/history.md',
        formatChatHistoryMarkdown(messages),
        branch,
        'Update GitChat history ($chat)',
      );
      await _putFile(
        owner,
        repo,
        '$base/history.json',
        formatChatHistoryJson(messages),
        branch,
        'Update GitChat history JSON ($chat)',
      );

      final ids = <int>[];
      for (final message in messages) {
        final id = message['id'];
        if (id is num) {
          ids.add(id.toInt());
        } else if (id is String) {
          final parsed = int.tryParse(id);
          if (parsed != null) ids.add(parsed);
        }
      }
      if (ids.isNotEmpty && _onSynced != null) {
        await _onSynced(ids);
      }
      return _ok(
        'Synced ${messages.length} messages to $owner/$repo ($branch).',
        backupPath: 'https://github.com/$owner/$repo',
      );
    } on Object catch (error) {
      return _failure(error);
    }
  }

  Future<BackupResult> restoreHistory({String? chatId}) async {
    try {
      if (!isConfigured) {
        return _fail('Add a GitHub personal access token in Settings first.');
      }
      final validation = await validateToken();
      if (!validation.success) return validation;

      final owner = _login ?? _username ?? 'devuser';
      final repo = 'gitchat-history-$owner';
      final branch = await _ensureRepository(owner, repo);
      final path = 'chats/${_safeChatId(chatId)}/history.json';
      final response = await _client.get<Map<String, dynamic>>(
        '/repos/$owner/$repo/contents/$path',
        queryParameters: <String, dynamic>{'ref': branch},
      );
      final encoded = response.data?['content'] as String?;
      if (encoded == null) {
        return _fail('No history.json found in $owner/$repo.');
      }
      final decoded = utf8.decode(base64.decode(encoded.replaceAll('\n', '')));
      final parsed = jsonDecode(decoded);
      if (parsed is! List) {
        return _fail('history.json in $owner/$repo has an invalid format.');
      }
      _restored = parsed
          .whereType<Map>()
          .map((entry) => entry.cast<String, dynamic>())
          .toList();
      return _ok(
        'Downloaded ${_restored.length} messages from $owner/$repo.',
        backupPath: 'https://github.com/$owner/$repo',
      );
    } on Object catch (error) {
      return _failure(error);
    }
  }

  @override
  Future<bool> backup({String? chatId}) async =>
      (await updateHistory(chatId: chatId)).success;

  @override
  Future<bool> restore() async => (await restoreHistory()).success;

  String _safeChatId(String? chatId) {
    final value = (chatId ?? 'all').trim();
    final safe = value.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    return safe.isEmpty ? 'all' : safe;
  }

  Future<String> _ensureRepository(String owner, String repo) async {
    try {
      final response = await _client.get<Map<String, dynamic>>(
        '/repos/$owner/$repo',
      );
      return response.data?['default_branch'] as String? ?? 'main';
    } on DioException catch (error) {
      if (error.response?.statusCode != 404) rethrow;
    }
    final created = await _client.post<Map<String, dynamic>>('/user/repos', data: {
      'name': repo,
      'private': true,
      'description': 'Private GitChat history backup',
    });
    return created.data?['default_branch'] as String? ?? 'main';
  }

  Future<void> _ensureInitialCommit(
    String owner,
    String repo,
    String branch,
  ) async {
    try {
      await _client
          .get<Map<String, dynamic>>('/repos/$owner/$repo/git/ref/heads/$branch');
      return;
    } on DioException catch (error) {
      if (error.response?.statusCode != 404) rethrow;
    }

    final blob = await _client.post<Map<String, dynamic>>(
      '/repos/$owner/$repo/git/blobs',
      data: {
        'content': base64.encode(utf8.encode('# GitChat history\n')),
        'encoding': 'base64',
      },
    );
    final blobSha = blob.data?['sha'] as String?;
    final tree = await _client.post<Map<String, dynamic>>(
      '/repos/$owner/$repo/git/trees',
      data: {
        'tree': [
          {
            'path': 'README.md',
            'mode': '100644',
            'type': 'blob',
            'sha': blobSha,
          },
        ],
      },
    );
    final treeSha = tree.data?['sha'] as String?;
    final commit = await _client.post<Map<String, dynamic>>(
      '/repos/$owner/$repo/git/commits',
      data: {
        'message': 'Initial commit',
        'tree': treeSha,
      },
    );
    final commitSha = commit.data?['sha'] as String?;
    if (blobSha == null || treeSha == null || commitSha == null) {
      throw StateError('GitHub did not return the SHAs needed for an initial commit.');
    }
    await _client.post<Map<String, dynamic>>(
      '/repos/$owner/$repo/git/refs',
      data: {
        'ref': 'refs/heads/$branch',
        'sha': commitSha,
      },
    );
  }

  Future<String?> _existingSha(
    String owner,
    String repo,
    String path,
    String branch,
  ) async {
    try {
      final response = await _client.get<Map<String, dynamic>>(
        '/repos/$owner/$repo/contents/$path',
        queryParameters: <String, dynamic>{'ref': branch},
      );
      return response.data?['sha'] as String?;
    } on DioException catch (error) {
      if (error.response?.statusCode == 404) return null;
      rethrow;
    }
  }

  Future<void> _putFile(
    String owner,
    String repo,
    String path,
    String content,
    String branch,
    String message,
  ) async {
    final sha = await _existingSha(owner, repo, path, branch);
    await _client.put<Map<String, dynamic>>(
      '/repos/$owner/$repo/contents/$path',
      data: <String, dynamic>{
        'message': message,
        'content': base64.encode(utf8.encode(content)),
        'branch': branch,
        if (sha != null) 'sha': sha,
      },
    );
  }

  BackupResult _ok(String message, {String? backupPath}) {
    final result = BackupResult(
      success: true,
      message: message,
      backupPath: backupPath,
      backupAt: DateTime.now(),
    );
    _lastResult = result;
    _statusMessage = message;
    return result;
  }

  BackupResult _fail(String message) {
    final result = BackupResult(success: false, message: message);
    _lastResult = result;
    _statusMessage = message;
    return result;
  }

  BackupResult _failure(Object error) {
    final status = error is DioException ? error.response?.statusCode : null;
    final message = switch (status) {
      401 => 'GitHub rejected the token (401). Check the personal access token.',
      403 => 'GitHub access denied (403). Check the token permissions.',
      404 => 'GitHub repository or file was not found (404).',
      409 => 'GitHub could not update the file (409). Retry in a moment.',
      _ => describeApiError(error),
    };
    return _fail(message);
  }
}

final githubBackupProvider = Provider<GitHubBackupProvider>((ref) {
  return GitHubBackupProvider(
    dioClient: ref.watch(dioClientProvider),
    prefs: ref.watch(sharedPreferencesProvider),
    username: ref.watch(authNotifierProvider).user?.username,
  );
});
