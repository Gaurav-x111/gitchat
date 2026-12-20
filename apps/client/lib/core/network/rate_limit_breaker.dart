// apps/client/lib/core/network/rate_limit_breaker.dart
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

/// Global HTTP/WS 429 / 503 circuit breaker protecting the free-tier
/// Cloudflare Worker + D1 backend from retry storms.
///
/// HTTP 429/503 responses parse `Retry-After` (seconds or HTTP-date) and
/// clamp it to [minCooldown, maxCooldown] (default 60s, clamped 10..300s).
/// WebSocket / stream 429s set a 180s cooldown. While open, background
/// avatar, link-preview, media and history loops must pause and explicit
/// sends stay in the SQLite outbox.
class RateLimitBreaker extends ValueNotifier<DateTime?> {
  RateLimitBreaker({
    DateTime Function()? clock,
    this.defaultCooldown = const Duration(seconds: 60),
    this.streamCooldown = const Duration(seconds: 180),
    this.minCooldown = const Duration(seconds: 10),
    this.maxCooldown = const Duration(seconds: 300),
  })  : _clock = clock ?? DateTime.now,
        super(null);

  final DateTime Function() _clock;
  final Duration defaultCooldown;
  final Duration streamCooldown;
  final Duration minCooldown;
  final Duration maxCooldown;

  DateTime? _until;
  Timer? _expiryTimer;

  /// Trip until [until] (clamped). Exposed for tests.
  DateTime? get rateLimitUntil => isOpen ? _until : null;

  @override
  DateTime? get value => isOpen ? _until : null;

  bool get isOpen {
    final until = _until;
    if (until == null) return false;
    if (!_clock().isBefore(until)) {
      _until = null;
      return false;
    }
    return true;
  }

  Duration get remaining {
    final until = _until;
    if (until == null) return Duration.zero;
    final left = until.difference(_clock());
    return left.isNegative ? Duration.zero : left;
  }

  /// Parse `Retry-After` as integer/float seconds or an HTTP-date.
  /// Returns null when absent or unparseable.
  static Duration? parseRetryAfter(String? header, {DateTime? now}) {
    if (header == null) return null;
    final raw = header.trim();
    if (raw.isEmpty) return null;
    final seconds = num.tryParse(raw);
    if (seconds != null) {
      if (seconds.isNaN || seconds.isInfinite) return null;
      return Duration(milliseconds: (seconds * 1000).round());
    }
    try {
      final date = DateTime.parse(raw).toUtc();
      final reference = (now ?? DateTime.now()).toUtc();
      final delta = date.difference(reference);
      return delta.isNegative ? Duration.zero : delta;
    } catch (_) {
      return null;
    }
  }

  Duration _clamp(Duration d) {
    if (d < minCooldown) return minCooldown;
    if (d > maxCooldown) return maxCooldown;
    return d;
  }

  /// Trip from an HTTP response status. Returns true when it opened.
  bool tripFromHttp(int? statusCode, {String? retryAfterHeader}) {
    if (statusCode != 429 && statusCode != 503) return false;
    final parsed = parseRetryAfter(retryAfterHeader, now: _clock());
    final cooldown = _clamp(parsed ?? defaultCooldown);
    _trip(cooldown);
    return true;
  }

  /// WebSocket / streaming 429: 180s cooldown (still bounded by maxCooldown
  /// which defaults to 300s).
  void tripFromWebSocket() => _trip(_clamp(streamCooldown));

  /// Explicitly set a cooldown duration.
  void tripFor(Duration duration) => _trip(_clamp(duration));

  void _trip(Duration cooldown) {
    final until = _clock().add(cooldown);
    if (_until != null && _until!.isAfter(until) && isOpen) {
      // Never shorten an active longer breaker.
      return;
    }
    _until = until;
    _expiryTimer?.cancel();
    _expiryTimer = Timer(cooldown, () {
      _until = null;
      _expiryTimer = null;
      notifyListeners();
    });
    notifyListeners();
  }

  /// Manually reset (tests / successful probe).
  void reset() {
    _expiryTimer?.cancel();
    _expiryTimer = null;
    final had = _until != null;
    _until = null;
    if (had) notifyListeners();
  }

  @override
  void dispose() {
    _expiryTimer?.cancel();
    super.dispose();
  }
}

/// Process-wide default breaker shared by the Dio client and background
/// loops. Tests construct their own [RateLimitBreaker] with a fake clock.
final RateLimitBreaker sharedRateLimitBreaker = RateLimitBreaker();

/// Bounded concurrency executor (default 3 concurrent tasks) so metadata,
/// avatar and preview bursts cannot flood the free tier.
class BoundedConcurrency {
  BoundedConcurrency({int maxConcurrent = 3})
      : maxConcurrent = maxConcurrent < 1 ? 1 : maxConcurrent;

  final int maxConcurrent;
  int _active = 0;
  final List<Completer<void>> _waiters = <Completer<void>>[];

  Future<T> run<T>(Future<T> Function() task) async {
    if (_active >= maxConcurrent) {
      final waiter = Completer<void>();
      _waiters.add(waiter);
      await waiter.future;
    }
    _active++;
    try {
      return await task();
    } finally {
      _active--;
      if (_waiters.isNotEmpty) {
        _waiters.removeAt(0).complete();
      }
    }
  }
}

/// Exponential backoff with jitter: base * 2^attempt, capped, then a
/// random 0..50% positive jitter added so retries spread out.
Duration jitteredBackoff(
  int attempt, {
  Duration base = const Duration(milliseconds: 500),
  Duration max = const Duration(seconds: 60),
  math.Random? random,
}) {
  final safeAttempt = attempt < 0 ? 0 : attempt;
  final shift = safeAttempt > 8 ? 8 : safeAttempt;
  final ms = base.inMilliseconds * (1 << shift);
  final capped = ms > max.inMilliseconds ? max.inMilliseconds : ms;
  final rng = random ?? math.Random();
  final jitter = rng.nextInt((capped ~/ 2).clamp(1, 1 << 30));
  return Duration(milliseconds: capped + jitter);
}
