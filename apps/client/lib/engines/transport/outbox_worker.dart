// apps/client/lib/engines/transport/outbox_worker.dart
import 'dart:async';
import 'dart:math' as math;

import '../../core/network/rate_limit_breaker.dart';
import '../../core/storage/local_db.dart';

/// Result of one outbox send attempt.
class OutboxSendOutcome {
  const OutboxSendOutcome._({
    required this.status,
    this.statusCode,
    this.error,
    this.serverId,
  });

  const OutboxSendOutcome.sent({String? serverId, int? statusCode})
      : this._(
          status: OutboxOutcomeStatus.sent,
          statusCode: statusCode,
          serverId: serverId,
        );

  const OutboxSendOutcome.retryable({int? statusCode, String? error})
      : this._(
          status: OutboxOutcomeStatus.retryable,
          statusCode: statusCode,
          error: error,
        );

  const OutboxSendOutcome.permanent({int? statusCode, String? error})
      : this._(
          status: OutboxOutcomeStatus.permanent,
          statusCode: statusCode,
          error: error,
        );

  final OutboxOutcomeStatus status;
  final int? statusCode;
  final String? error;
  final String? serverId;
}

enum OutboxOutcomeStatus { sent, retryable, permanent }

typedef OutboxSender = Future<OutboxSendOutcome> Function(OutboxMessage message);

/// Pure retry classification shared by the outbox worker and repository.
class OutboxPolicy {
  static const int maxAutoAttempts = 5;

  /// HTTP 4xx (except 408 Request Timeout and 429 Too Many Requests) is a
  /// permanent failure; network errors, 408, 429 and 5xx are retryable.
  static OutboxOutcomeStatus classifyStatus(int? statusCode) {
    if (statusCode == null) return OutboxOutcomeStatus.retryable;
    if (statusCode == 408 || statusCode == 429) {
      return OutboxOutcomeStatus.retryable;
    }
    if (statusCode >= 400 && statusCode < 500) {
      return OutboxOutcomeStatus.permanent;
    }
    return OutboxOutcomeStatus.retryable;
  }

  static bool isPermanentStatus(int? statusCode) =>
      classifyStatus(statusCode) == OutboxOutcomeStatus.permanent;

  static Duration backoffForAttempt(
    int attempt, {
    math.Random? random,
    Duration base = const Duration(seconds: 2),
    Duration max = const Duration(minutes: 5),
  }) {
    final safe = attempt < 0 ? 0 : attempt;
    final shift = safe > 8 ? 8 : safe;
    final rawMs = base.inMilliseconds * (1 << shift);
    final capped = rawMs > max.inMilliseconds ? max.inMilliseconds : rawMs;
    final rng = random ?? math.Random();
    final jitterBound = (capped ~/ 2).clamp(1, 1 << 30);
    return Duration(milliseconds: capped + rng.nextInt(jitterBound));
  }
}

/// Drains `outbox_messages` with idempotent `client_temp_id` retries.
/// Respects [RateLimitBreaker]: when open, zero network attempts occur.
class OutboxWorker {
  OutboxWorker({
    required this.db,
    required this.sender,
    RateLimitBreaker? breaker,
    DateTime Function()? clock,
    this.maxAutoAttempts = OutboxPolicy.maxAutoAttempts,
    math.Random? random,
  })  : breaker = breaker ?? sharedRateLimitBreaker,
        _clock = clock ?? DateTime.now,
        _random = random;

  final LocalDb db;
  final OutboxSender sender;
  final RateLimitBreaker breaker;
  final DateTime Function() _clock;
  final int maxAutoAttempts;
  final math.Random? _random;

  bool _draining = false;

  /// Worker tick: drain due outbox rows. Returns count successfully sent.
  Future<int> drain() async {
    if (_draining) return 0;
    if (breaker.isOpen) return 0;
    _draining = true;
    var sent = 0;
    try {
      final nowMs = _clock().millisecondsSinceEpoch;
      final due = db.dueOutbox(
        nowMs: nowMs,
        maxAttempts: maxAutoAttempts,
      );
      for (final message in due) {
        if (breaker.isOpen) break;
        if (!db.claimOutbox(message.clientTempId,
            nowMs: _clock().millisecondsSinceEpoch)) {
          continue;
        }
        final attempt = message.attemptCount + 1;
        try {
          final outcome = await sender(message);
          switch (outcome.status) {
            case OutboxOutcomeStatus.sent:
              db.markOutboxSent(message.clientTempId);
              sent++;
            case OutboxOutcomeStatus.permanent:
              db.markOutboxPermanent(
                message.clientTempId,
                attemptCount: attempt,
                error: outcome.error,
                nowMs: _clock().millisecondsSinceEpoch,
              );
            case OutboxOutcomeStatus.retryable:
              final status = outcome.statusCode;
              if (status == 429 || status == 503) {
                breaker.tripFromHttp(status);
              }
              final backoff = OutboxPolicy.backoffForAttempt(
                attempt,
                random: _random,
              );
              final now = _clock();
              db.markOutboxRetryable(
                message.clientTempId,
                attemptCount: attempt,
                nextRetryAtMs: now.add(backoff).millisecondsSinceEpoch,
                error: outcome.error,
                nowMs: now.millisecondsSinceEpoch,
              );
          }
        } on Object catch (e) {
          // Network/client exception: retryable with backoff.
          final backoff = OutboxPolicy.backoffForAttempt(
            attempt,
            random: _random,
          );
          final now = _clock();
          db.markOutboxRetryable(
            message.clientTempId,
            attemptCount: attempt,
            nextRetryAtMs: now.add(backoff).millisecondsSinceEpoch,
            error: _safeError(e),
            nowMs: now.millisecondsSinceEpoch,
          );
        }
      }
    } finally {
      _draining = false;
    }
    return sent;
  }

  /// Manual retry for a failed row ("Retry" on the not-sent sheet).
  Future<bool> retryNow(String clientTempId) async {
    final row = db.getOutbox(clientTempId);
    if (row == null) return false;
    db.requeueOutbox(clientTempId, nowMs: _clock().millisecondsSinceEpoch);
    await drain();
    return db.getOutbox(clientTempId) == null;
  }

  /// Delete a failed row ("Delete" on the not-sent sheet).
  void delete(String clientTempId) => db.deleteOutbox(clientTempId);

  /// True when the UI should surface the tappable "Not sent" sheet.
  bool needsAttention(OutboxMessage message) {
    if (message.status == 'failed_permanent') return true;
    return message.status == 'failed_retryable' &&
        message.attemptCount >= maxAutoAttempts;
  }

  static String _safeError(Object e) {
    final text = e.toString();
    return text.length > 200 ? text.substring(0, 200) : text;
  }
}
