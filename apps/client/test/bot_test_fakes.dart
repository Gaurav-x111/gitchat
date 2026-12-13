// Shared fakes for Phase 3 bot tests: canned Dio adapter + fake bot socket.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:gitchat/core/api/dio_client.dart';
import 'package:gitchat/features/bots/bot_providers.dart';

typedef BotApiHandler = Map<String, dynamic> Function(RequestOptions options);

class FakeBotAdapter implements HttpClientAdapter {
  FakeBotAdapter(this.handler);

  final BotApiHandler handler;
  final List<String> requests = <String>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add('${options.method} ${options.path}');
    final body = handler(options);
    return ResponseBody.fromString(
      jsonEncode(body),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

DioClient fakeDioClient(BotApiHandler handler) {
  final dio = Dio()..httpClientAdapter = FakeBotAdapter(handler);
  return DioClient(
    baseUrl: 'https://test.local',
    dio: dio,
    token: 'test-jwt',
    username: 'alice',
  );
}

class FakeBotSocket implements BotSocket {
  final StreamController<String> controller = StreamController<String>();

  @override
  Stream<String> get stream => controller.stream;

  @override
  void add(String data) => controller.add(data);

  @override
  Future<void> close() async {
    if (!controller.isClosed) await controller.close();
  }

  void emit(String frame) => controller.add(frame);
}

Map<String, dynamic> botThreadJson({
  String id = 'thread-1',
  int unread = 0,
}) =>
    <String, dynamic>{
      'id': id,
      'repo_id': 123,
      'repo_full_name': 'alice/repo',
      'bot_login': 'dependabot[bot]',
      'display_name': 'Dependabot',
      'avatar_url': null,
      'supported_commands': <String>['rebase', 'merge'],
      'is_muted': false,
      'unread_count': unread,
      'last_message_at': 1700000001000,
      'created_at': 1700000000000,
      'latest_message': <String, dynamic>{
        'kind': 'pr_opened',
        'title': 'Bump lodash to 4.17.21',
        'url': 'https://github.com/alice/repo/pull/7',
        'number': 7,
        'state': 'open',
        'created_at': 1700000001000,
      },
    };

Map<String, dynamic> botMessageJson({String id = 'msg-1', int createdAt = 1700000001000}) =>
    <String, dynamic>{
      'id': id,
      'thread_id': 'thread-1',
      'repo_id': 123,
      'bot_login': 'dependabot[bot]',
      'repo_full_name': 'alice/repo',
      'kind': 'pr_opened',
      'title': 'Bump lodash to 4.17.21',
      'url': 'https://github.com/alice/repo/pull/7',
      'number': 7,
      'state': 'open',
      'body_md': 'Bumps [lodash](https://github.com/lodash/lodash) to 4.17.21.',
      'meta_json': '{"additions": 2, "deletions": 2, "changed_files": 1}',
      'actions': <Map<String, dynamic>>[
        {'id': 'rebase', 'label': 'Rebase', 'command': 'rebase', 'destructive': false},
        {'id': 'merge', 'label': 'Merge', 'command': 'merge', 'destructive': true},
      ],
      'github_event_id': 'delivery-1',
      'created_at': createdAt,
    };
