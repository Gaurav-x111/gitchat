// User -> GitHub Bot command execution surface.
// Phase 4 implementation calls POST /bots/threads/:id/command (Worker runs
// the action as the real GitHub user) and upserts the returned status card
// into Drift so the outcome renders in-thread immediately, even offline.
// StubBotCommandController remains for tests/previews.
import 'package:dio/dio.dart' show DioException;
import 'package:drift/drift.dart' show InsertMode;

import '../../core/api/dio_client.dart';
import '../../data/database/app_database.dart';
import 'bot_models.dart';

class BotCommandResult {
  const BotCommandResult({
    required this.enabled,
    required this.ok,
    required this.message,
  });

  const BotCommandResult.disabled(this.message)
      : enabled = false,
        ok = false;

  const BotCommandResult.success(this.message)
      : enabled = true,
        ok = true;

  const BotCommandResult.error(this.message)
      : enabled = true,
        ok = false;

  /// False only for the Phase 3 stub (execution not yet wired).
  final bool enabled;

  /// True when GitHub accepted the command.
  final bool ok;
  final String message;
}

abstract class BotCommandController {
  Future<BotCommandResult> sendCommand({
    required String threadId,
    required String botLogin,
    required String command,
    int? targetNumber,
    int? runId,
    Map<String, dynamic> args = const <String, dynamic>{},
  });
}

/// Phase 3 stub: retained for tests and previews.
class StubBotCommandController implements BotCommandController {
  const StubBotCommandController();

  @override
  Future<BotCommandResult> sendCommand({
    required String threadId,
    required String botLogin,
    required String command,
    int? targetNumber,
    int? runId,
    Map<String, dynamic> args = const <String, dynamic>{},
  }) async =>
      const BotCommandResult.disabled(
        'Command execution will be enabled in Phase 4',
      );
}

/// Phase 4: dispatches to the Worker command endpoint.
class HttpBotCommandController implements BotCommandController {
  HttpBotCommandController({required DioClient client, required AppDatabase db})
      : _client = client,
        _db = db;

  final DioClient _client;
  final AppDatabase _db;

  Future<void> _upsertCard(Object? card) async {
    if (card is! Map) return;
    final message = BotMessageInfo.fromServerJson(
      card.map((k, v) => MapEntry('$k', v)),
    );
    if (message.id.isEmpty || message.threadId.isEmpty) return;
    await _db.into(_db.botMessages).insert(
          message.toCompanion(),
          mode: InsertMode.insertOrReplace,
        );
  }

  @override
  Future<BotCommandResult> sendCommand({
    required String threadId,
    required String botLogin,
    required String command,
    int? targetNumber,
    int? runId,
    Map<String, dynamic> args = const <String, dynamic>{},
  }) async {
    try {
      final response = await _client.post<Map<String, dynamic>>(
        '/bots/threads/$threadId/command',
        data: <String, dynamic>{
          'command': command,
          if (targetNumber != null) 'target_number': targetNumber,
          if (runId != null) 'run_id': runId,
          'args': args,
        },
      );
      final data = response.data ?? const <String, dynamic>{};
      await _upsertCard(data['card']);
      final ok = data['ok'] == true;
      final message = (data['message'] as String?) ??
          (ok ? 'Command sent' : 'Command failed');
      return ok
          ? BotCommandResult.success(message)
          : BotCommandResult.error(message);
    } on DioException catch (e) {
      final data = e.response?.data;
      if (data is Map) {
        await _upsertCard(data['card']);
        final message = data['message'] as String?;
        if (message != null && message.isNotEmpty) {
          return BotCommandResult.error(message);
        }
      }
      return BotCommandResult.error(describeApiError(e));
    } on Object catch (e) {
      return BotCommandResult.error(describeApiError(e));
    }
  }
}
