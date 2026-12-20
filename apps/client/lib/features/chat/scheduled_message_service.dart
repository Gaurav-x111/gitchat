// apps/client/lib/features/chat/scheduled_message_service.dart
import 'dart:async';

import '../../core/network/rate_limit_breaker.dart';
import '../../core/storage/local_db.dart';

/// Honest label: no fake server-side cron is implied.
const String kScheduledMessageNotice =
    'Sends when GitChat is open or reconnects';

typedef ScheduledSender = Future<bool> Function(ScheduledMessage message);

/// Foreground/resume dispatcher for locally stored scheduled messages.
/// Runs a lightweight timer while the app is alive and is also invoked on
/// app resume / connectivity restoration by the provider wiring.
class ScheduledMessageService {
  ScheduledMessageService({
    required this.db,
    required this.sender,
    RateLimitBreaker? breaker,
    DateTime Function()? clock,
    this.tickInterval = const Duration(seconds: 15),
  })  : breaker = breaker ?? sharedRateLimitBreaker,
        _clock = clock ?? DateTime.now;

  final LocalDb db;
  final ScheduledSender sender;
  final RateLimitBreaker breaker;
  final DateTime Function() _clock;
  final Duration tickInterval;

  Timer? _timer;
  bool _dispatching = false;
  int _counter = 0;

  void start() {
    _timer?.cancel();
    _timer = Timer.periodic(tickInterval, (_) => unawaited(dispatchDue()));
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  String _newId() =>
      'sched-${_clock().microsecondsSinceEpoch}-${_counter++}';

  ScheduledMessage schedule({
    required String conversationType,
    required String conversationId,
    required String body,
    required DateTime scheduledFor,
    List<String>? localMediaPaths,
  }) {
    final now = _clock().millisecondsSinceEpoch;
    final message = ScheduledMessage(
      id: _newId(),
      conversationType: conversationType,
      conversationId: conversationId,
      body: body,
      localMediaPathsJson: localMediaPaths == null || localMediaPaths.isEmpty
          ? null
          : LocalDb.encodeJson(localMediaPaths),
      scheduledForMs: scheduledFor.millisecondsSinceEpoch,
      status: 'pending',
      createdAtMs: now,
    );
    db.addScheduled(message);
    return message;
  }

  List<ScheduledMessage> pendingFor(
    String conversationType,
    String conversationId,
  ) =>
      db.listScheduled(
        conversationType: conversationType,
        conversationId: conversationId,
        status: 'pending',
      );

  int pendingCount(String conversationType, String conversationId) =>
      pendingFor(conversationType, conversationId).length;

  void reschedule(String id, DateTime when) {
    db.rescheduleScheduled(id, when.millisecondsSinceEpoch);
  }

  void cancel(String id) => db.deleteScheduled(id);

  Future<bool> sendNow(String id) async {
    final row = db.getScheduled(id);
    if (row == null) return false;
    final ok = await sender(row);
    if (ok) db.updateScheduledStatus(id, 'sent');
    return ok;
  }

  /// Dispatch all pending rows whose time has arrived. Returns count sent.
  Future<int> dispatchDue() async {
    if (_dispatching || breaker.isOpen) return 0;
    _dispatching = true;
    var sent = 0;
    try {
      final due = db.dueScheduled(nowMs: _clock().millisecondsSinceEpoch);
      for (final message in due) {
        if (breaker.isOpen) break;
        try {
          final ok = await sender(message);
          if (ok) {
            db.updateScheduledStatus(message.id, 'sent');
            sent++;
          }
        } on Object {
          // Stay pending; retried on the next tick/resume.
        }
      }
    } finally {
      _dispatching = false;
    }
    return sent;
  }
}
