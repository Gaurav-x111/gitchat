// Coverage for Phases 1–5 services: rate-limit breaker, SQLite persistence &
// outbox, call presentation/PiP, typing/select text/media cleanup/scheduled
// messages, Smooth Mode, privacy/app lock, local telemetry and fail-closed
// updater verification.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:gitchat/core/network/rate_limit_breaker.dart';
import 'package:gitchat/core/storage/local_db.dart';
import 'package:gitchat/core/storage/media_cleanup_service.dart';
import 'package:gitchat/core/telemetry/local_perf_telemetry.dart';
import 'package:gitchat/core/theme/smooth_mode.dart';
import 'package:gitchat/core/widgets/chat_media_view.dart';
import 'package:gitchat/engines/transport/outbox_worker.dart';
import 'package:gitchat/features/call/incoming_call_presentation.dart';
import 'package:gitchat/features/call/widgets/call_confirm_sheet.dart';
import 'package:gitchat/features/call/widgets/draggable_pip_overlay.dart';
import 'package:gitchat/features/chat/scheduled_message_service.dart';
import 'package:gitchat/features/chat/widgets/select_text_sheet.dart';
import 'package:gitchat/features/chat/widgets/typing_bubble.dart';
import 'package:gitchat/features/privacy/privacy_preferences.dart';
import 'package:gitchat/features/security/app_lock_service.dart';
import 'package:gitchat/features/updates/update_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('RateLimitBreaker', () {
    test('HTTP 429/503 cooldowns parse Retry-After and clamp', () {
      var now = DateTime.utc(2026, 1, 1, 12);
      final b = RateLimitBreaker(clock: () => now);
      expect(b.isOpen, isFalse);
      expect(b.tripFromHttp(200), isFalse);
      expect(b.tripFromHttp(429, retryAfterHeader: '90'), isTrue);
      expect(b.isOpen, isTrue);
      expect(b.remaining, const Duration(seconds: 90));
      // Not shortened by a smaller cooldown.
      expect(b.tripFromHttp(503, retryAfterHeader: '10'), isTrue);
      expect(b.remaining, const Duration(seconds: 90));
      b.reset();
      expect(b.isOpen, isFalse);

      expect(b.tripFromHttp(503), isTrue);
      expect(b.remaining, const Duration(seconds: 60));
      b.reset();

      // Clamp to [10s, 300s].
      b.tripFromHttp(429, retryAfterHeader: '9999');
      expect(b.remaining, const Duration(seconds: 300));
      b.reset();
      b.tripFromHttp(429, retryAfterHeader: '1');
      expect(b.remaining, const Duration(seconds: 10));
      b.reset();

      // HTTP-date parsing.
      final header = now.add(const Duration(seconds: 120)).toIso8601String();
      expect(RateLimitBreaker.parseRetryAfter(header, now: now),
          const Duration(seconds: 120));
      b.tripFromHttp(429, retryAfterHeader: header);
      expect(b.remaining, const Duration(seconds: 120));
      now = now.add(const Duration(seconds: 121));
      expect(b.isOpen, isFalse);
    });

    test('WebSocket 429 uses 180s cooldown', () {
      var now = DateTime.utc(2026, 1, 1);
      final b = RateLimitBreaker(clock: () => now);
      b.tripFromWebSocket();
      expect(b.remaining, const Duration(seconds: 180));
      now = now.add(const Duration(seconds: 180));
      expect(b.isOpen, isFalse);
      b.dispose();
    });

    test('BoundedConcurrency never exceeds maxConcurrent', () async {
      final pool = BoundedConcurrency(maxConcurrent: 3);
      var active = 0;
      var peak = 0;
      await Future.wait([
        for (var i = 0; i < 12; i++)
          pool.run(() async {
            active++;
            if (active > peak) peak = active;
            await Future<void>.delayed(const Duration(milliseconds: 2));
            active--;
            return i;
          }),
      ]);
      expect(peak, lessThanOrEqualTo(3));
      expect(jitteredBackoff(0).inMilliseconds,
          inInclusiveRange(500, 750));
    });
  });

  group('LocalDb', () {
    test('schema, WAL/in-memory, miss cache TTL + memo + invalidation', () {
      final db = LocalDb.inMemory();
      expect(db.rawUserVersion(), LocalDb.schemaVersion);
      expect(db.getFlag('miss_cache_version'), LocalDb.currentMissCacheVersion);

      final now = DateTime(2026, 1, 1).millisecondsSinceEpoch;
      db.putMiss('avatar:a', 'avatar', 'none', nowMs: now);
      expect(db.getMiss('avatar:a', nowMs: now)?.status, 'none');
      expect(isMissMemoActive('avatar:a', nowMs: now), isTrue);
      expect(db.getMiss('avatar:a',
              nowMs: now + LocalDb.ttlNone.inMilliseconds + 1),
          isNull);
      expect(isMissMemoActive('avatar:a',
              nowMs: now + LocalDb.ttlNone.inMilliseconds + 1),
          isFalse);

      db.putMiss('preview:b', 'preview', 'hidden', nowMs: now);
      db.putMiss('preview:c', 'preview', 'error', nowMs: now);
      expect(db.getMiss('preview:b', nowMs: now)?.expiresAtMs,
          now + LocalDb.ttlHidden.inMilliseconds);
      expect(db.getMiss('preview:c', nowMs: now)?.expiresAtMs,
          now + LocalDb.ttlError.inMilliseconds);

      // Legacy prefs bridge preserves drafts/group cache.
      db.bridgeLegacyEntries({
        'chat_draft_alice': 'hello draft',
        'group_cache_g1': '{"messages":[]}',
      }, nowMs: now);
      expect(db.getDraft('alice')?.body, 'hello draft');
      expect(db.getFlag('legacy_group_cache_g1'), '{"messages":[]}');

      // Old miss cache version clears misses only.
      db.setFlag(LocalDb.missCacheVersionKey, 'v0');
      expect(db.getDraft('alice')?.body, 'hello draft');
      db.close();
    });

    test('outbox state machine, drafts, scheduled, media, edit history', () {
      final db = LocalDb.inMemory();
      final now = DateTime(2026, 1, 1).millisecondsSinceEpoch;
      OutboxMessage msg(String id, {int next = 0}) => OutboxMessage(
            clientTempId: id,
            conversationType: 'dm',
            conversationId: 'alice',
            payloadJson: LocalDb.encodeJson({'text': 'hi $id'}),
            nextRetryAtMs: now + next,
            createdAtMs: now,
            updatedAtMs: now,
          );
      expect(db.enqueueOutbox(msg('c1')), isTrue);
      expect(db.enqueueOutbox(msg('c1')), isFalse); // idempotent
      expect(db.allOutbox().length, 1);
      expect(db.dueOutbox(nowMs: now).single.clientTempId, 'c1');
      expect(db.claimOutbox('c1', nowMs: now), isTrue);
      expect(db.getOutbox('c1')?.status, 'sending');
      db.markOutboxRetryable('c1',
          attemptCount: 1, nextRetryAtMs: now + 5000, error: 'net');
      expect(db.getOutbox('c1')?.status, 'failed_retryable');
      expect(db.dueOutbox(nowMs: now), isEmpty);
      db.requeueOutbox('c1', nowMs: now);
      expect(db.dueOutbox(nowMs: now).length, 1);
      db.markOutboxPermanent('c1', attemptCount: 2, error: '400');
      expect(db.getOutbox('c1')?.status, 'failed_permanent');
      db.markOutboxSent('c1');
      expect(db.getOutbox('c1'), isNull);

      db.saveDraft('alice', 'draft', replyToJson: '{"id":"m1"}', nowMs: now);
      expect(db.getDraft('alice')?.body, 'draft');
      expect(db.allDrafts().length, 1);
      db.clearDraft('alice');
      expect(db.getDraft('alice'), isNull);

      db.addScheduled(ScheduledMessage(
        id: 's1',
        conversationType: 'group',
        conversationId: 'g1',
        body: 'later',
        scheduledForMs: now,
        createdAtMs: now,
      ));
      expect(db.dueScheduled(nowMs: now).single.id, 's1');
      db.rescheduleScheduled('s1', now + 10000);
      expect(db.dueScheduled(nowMs: now), isEmpty);
      db.updateScheduledStatus('s1', 'sent');
      expect(db.listScheduled(status: 'sent').length, 1);
      db.deleteScheduled('s1');
      expect(db.getScheduled('s1'), isNull);

      db.upsertMediaCache(LocalMediaCacheEntry(
        mediaId: 'm1',
        conversationKey: 'dm:alice',
        localPath: '/tmp/nonexistent',
        mimeType: 'image/jpeg',
        byteSize: 10,
        width: 100,
        height: 50,
        lastAccessedAtMs: now,
      ));
      expect(db.listMediaCache(conversationKey: 'dm:alice').single.width, 100);
      db.addEditHistory(
        conversationKey: 'group:g1',
        messageId: 'm2',
        previousBody: 'old text',
        eventType: 'edit',
        capturedAtMs: now,
      );
      expect(db.listEditHistory('group:g1', 'm2').single.previousBody, 'old text');
      db.deleteAllMediaCache();
      expect(db.listMediaCache(), isEmpty);
      db.close();
    });
  });

  group('OutboxWorker', () {
    test('classifies outcomes, retries and honors breaker', () async {
      final db = LocalDb.inMemory();
      final b = RateLimitBreaker();
      var now = DateTime(2026, 1, 1);
      const id = 'c1';
      db.enqueueOutbox(OutboxMessage(
        clientTempId: id,
        conversationType: 'group',
        conversationId: 'g1',
        payloadJson: '{}',
        nextRetryAtMs: now.millisecondsSinceEpoch,
        createdAtMs: now.millisecondsSinceEpoch,
        updatedAtMs: now.millisecondsSinceEpoch,
      ));

      OutboxSendOutcome outcome = const OutboxSendOutcome.retryable(error: 'net');
      final worker = OutboxWorker(
        db: db,
        breaker: b,
        clock: () => now,
        random: null,
        sender: (_) async => outcome,
      );
      expect(await worker.drain(), 0);
      final afterRetry = db.getOutbox(id)!;
      expect(afterRetry.status, 'failed_retryable');
      expect(afterRetry.attemptCount, 1);
      expect(afterRetry.nextRetryAtMs, greaterThan(now.millisecondsSinceEpoch));
      expect(worker.needsAttention(afterRetry), isFalse);

      // Retry now with success.
      now = now.add(const Duration(hours: 1));
      outcome = const OutboxSendOutcome.sent();
      expect(await worker.retryNow(id), isTrue);
      expect(db.getOutbox(id), isNull);

      // Permanent failure surfaces attention.
      db.enqueueOutbox(OutboxMessage(
        clientTempId: 'c2',
        conversationType: 'dm',
        conversationId: 'alice',
        payloadJson: '{}',
        nextRetryAtMs: now.millisecondsSinceEpoch,
        createdAtMs: now.millisecondsSinceEpoch,
        updatedAtMs: now.millisecondsSinceEpoch,
      ));
      outcome = const OutboxSendOutcome.permanent(statusCode: 400);
      await worker.drain();
      final permanent = db.getOutbox('c2')!;
      expect(permanent.status, 'failed_permanent');
      expect(worker.needsAttention(permanent), isTrue);
      worker.delete('c2');
      expect(db.getOutbox('c2'), isNull);

      // Breaker open: zero attempts.
      db.enqueueOutbox(OutboxMessage(
        clientTempId: 'c3',
        conversationType: 'dm',
        conversationId: 'alice',
        payloadJson: '{}',
        nextRetryAtMs: now.millisecondsSinceEpoch,
        createdAtMs: now.millisecondsSinceEpoch,
        updatedAtMs: now.millisecondsSinceEpoch,
      ));
      var calls = 0;
      final blocked = OutboxWorker(
        db: db,
        breaker: b,
        clock: () => now,
        sender: (_) async {
          calls++;
          return const OutboxSendOutcome.sent();
        },
      );
      b.tripFromHttp(429);
      expect(await blocked.drain(), 0);
      expect(calls, 0);
      expect(db.getOutbox('c3')?.status, 'queued');
      b.dispose();

      expect(OutboxPolicy.classifyStatus(400), OutboxOutcomeStatus.permanent);
      expect(OutboxPolicy.classifyStatus(408), OutboxOutcomeStatus.retryable);
      expect(OutboxPolicy.classifyStatus(429), OutboxOutcomeStatus.retryable);
      expect(OutboxPolicy.classifyStatus(500), OutboxOutcomeStatus.retryable);
      expect(OutboxPolicy.classifyStatus(null), OutboxOutcomeStatus.retryable);
      db.close();
    });
  });

  group('Call presentation + PiP', () {
    test('policy chooses banner only when resumed and unlocked', () {
      expect(
        IncomingCallPresentationPolicy.decide(
            isAppResumed: true, isDeviceLocked: false),
        IncomingCallPresentation.compactBanner,
      );
      expect(
        IncomingCallPresentationPolicy.decide(
            isAppResumed: true, isDeviceLocked: true),
        IncomingCallPresentation.fullScreen,
      );
      expect(
        IncomingCallPresentationPolicy.decide(
            isAppResumed: false, isDeviceLocked: false),
        IncomingCallPresentation.fullScreen,
      );
    });

    testWidgets('incoming banner accept/decline and call confirm sheet',
        (tester) async {
      var accepted = false;
      var declined = false;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: IncomingCallBanner(
            caller: 'alice',
            isVideo: true,
            onAccept: () => accepted = true,
            onDecline: () => declined = true,
          ),
        ),
      ));
      expect(find.byKey(const Key('incoming-call-banner')), findsOneWidget);
      await tester.tap(find.byKey(const Key('incoming-call-banner-accept')));
      await tester.tap(find.byKey(const Key('incoming-call-banner-decline')));
      expect(accepted, isTrue);
      expect(declined, isTrue);

      await tester.pumpWidget(MaterialApp(
        home: CallConfirmSheet(
          peerName: 'alice',
          isVideo: false,
          onCancel: () {},
          onConfirm: () {},
        ),
      ));
      expect(find.text('Start audio call with @alice?'), findsOneWidget);
      expect(find.byKey(const Key('call-confirm-sheet')), findsOneWidget);
    });

    testWidgets('CallHistoryCard renders missed and duration labels',
        (tester) async {
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              CallHistoryCard(
                  direction: 'outgoing',
                  isVideo: true,
                  duration: Duration(minutes: 1, seconds: 5),
                  peerName: 'alice'),
              CallHistoryCard(direction: 'missed', isVideo: false),
            ],
          ),
        ),
      ));
      expect(find.text('Outgoing video call'), findsOneWidget);
      expect(find.textContaining('1:05'), findsOneWidget);
      expect(find.text('Missed audio call'), findsOneWidget);
    });

    test('DraggablePipOverlay clamps and snaps to nearest corner', () {
      const bounds = Size(400, 800);
      const pip = Size(100, 150);
      final topLeft = DraggablePipOverlay.snapToNearestCorner(
        position: const Offset(0, 0),
        bounds: bounds,
        pipSize: pip,
        topInset: 40,
        bottomInset: 80,
        horizontalInset: 8,
      );
      expect(topLeft, const Offset(8, 48));
      final bottomRight = DraggablePipOverlay.snapToNearestCorner(
        position: const Offset(380, 790),
        bounds: bounds,
        pipSize: pip,
        topInset: 40,
        bottomInset: 80,
      );
      expect(bottomRight, const Offset(292, 562));
      final clamped = DraggablePipOverlay.clampPosition(
        position: const Offset(-50, 2000),
        bounds: bounds,
        pipSize: pip,
        topInset: 40,
        bottomInset: 80,
      );
      expect(clamped, const Offset(8, 562));
    });

    testWidgets('DraggablePipOverlay keeps child and stays in bounds',
        (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 400,
            height: 800,
            child: DraggablePipOverlay(
              topInset: 40,
              bottomInset: 80,
              child: Container(key: const Key('pip-child'), color: Colors.red),
            ),
          ),
        ),
      ));
      expect(find.byKey(const Key('draggable-pip')), findsOneWidget);
      expect(find.byKey(const Key('pip-child')), findsOneWidget);
      final pos = tester.getTopLeft(find.byKey(const Key('draggable-pip')));
      expect(pos.dx, greaterThanOrEqualTo(8));
      expect(pos.dy, greaterThanOrEqualTo(48));
      await tester.drag(
          find.byKey(const Key('pip-child')), const Offset(-500, 900));
      await tester.pumpAndSettle(const Duration(milliseconds: 400));
      final after = tester.getTopLeft(find.byKey(const Key('draggable-pip')));
      expect(after.dx, inInclusiveRange(8, 292));
      expect(after.dy, inInclusiveRange(48, 562));
    });
  });

  group('Chat UX helpers', () {
    test('typing tracker expires stale participants', () {
      var now = DateTime(2026, 1, 1, 12);
      final tracker = TypingIndicatorTracker(clock: () => now);
      tracker.markTyping(id: 'alice', name: 'alice');
      expect(tracker.isTyping, isTrue);
      expect(tracker.active.single.name, 'alice');
      now = now.add(const Duration(seconds: 5));
      expect(tracker.active, isEmpty);
      tracker.markTyping(id: 'bob', name: 'bob');
      tracker.clear('bob');
      expect(tracker.isTyping, isFalse);
      tracker.dispose();
    });

    testWidgets('TypingBubble animates three dots', (tester) async {
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
          body: TypingBubble(
            senderName: 'alice',
            showAvatar: true,
          ),
        ),
      ));
      expect(find.byKey(const Key('typing-bubble')), findsOneWidget);
      expect(find.text('alice'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 200));
    });

    testWidgets('SelectTextSheet supports selection and safe links',
        (tester) async {
      expect(isSafeExternalUrl('https://example.com/a'), isTrue);
      expect(isSafeExternalUrl('http://example.com'), isTrue);
      expect(isSafeExternalUrl('javascript:alert(1)'), isFalse);
      expect(isSafeExternalUrl('file:///etc/passwd'), isFalse);
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
          body: SelectTextSheet(text: 'Copy this code https://example.com'),
        ),
      ));
      expect(find.byKey(const Key('select-text-sheet')), findsOneWidget);
      expect(find.byKey(const Key('select-text-body')), findsOneWidget);
      expect(find.byKey(const Key('select-text-copy')), findsOneWidget);
      final selectable = tester.widget<SelectableText>(
          find.byKey(const Key('select-text-body')));
      expect(selectable.textSpan, isNotNull);
    });
  });

  group('Media cleanup + scheduled messages', () {
    test('media cleanup accounts bytes and deletes only cached files', () {
      final dir = Directory.systemTemp.createTempSync('gitchat-media-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final img = File('${dir.path}/a.jpg')..writeAsBytesSync([1, 2, 3, 4]);
      final gif = File('${dir.path}/b.gif')
        ..writeAsBytesSync(List<int>.filled(10, 7));
      final voice = File('${dir.path}/c.m4a')
        ..writeAsBytesSync(List<int>.filled(5, 3));
      final db = LocalDb.inMemory();
      final now = DateTime(2026, 1, 1).millisecondsSinceEpoch;
      db.upsertMediaCache(LocalMediaCacheEntry(
        mediaId: 'a',
        conversationKey: 'dm:alice',
        localPath: img.path,
        mimeType: 'image/jpeg',
        byteSize: 4,
        lastAccessedAtMs: now,
      ));
      db.upsertMediaCache(LocalMediaCacheEntry(
        mediaId: 'b',
        conversationKey: 'dm:alice',
        localPath: gif.path,
        mimeType: 'image/gif',
        byteSize: 10,
        lastAccessedAtMs: now,
      ));
      db.upsertMediaCache(LocalMediaCacheEntry(
        mediaId: 'c',
        conversationKey: 'group:g1',
        localPath: voice.path,
        mimeType: 'audio/mp4',
        byteSize: 5,
        lastAccessedAtMs: now,
      ));
      db.upsertMediaCache(LocalMediaCacheEntry(
        mediaId: 'missing',
        conversationKey: 'group:g1',
        localPath: '${dir.path}/nope.bin',
        mimeType: 'application/pdf',
        byteSize: 99,
        lastAccessedAtMs: now,
      ));
      final service = MediaCleanupService(db);
      final usage = service.scan();
      expect(usage.bytesFor(MediaCategory.images), 4);
      expect(usage.bytesFor(MediaCategory.gifs), 10);
      expect(usage.bytesFor(MediaCategory.voiceNotes), 5);
      expect(usage.bytesFor(MediaCategory.files), 0);
      expect(usage.entryCount, 4);
      expect(usage.missingFileCount, 1);
      expect(usage.byConversation['dm:alice'], 14);
      expect(usage.totalBytes, 19);
      expect(formatMediaBytes(4), '4 B');
      expect(mediaCategoryForMime('audio/mpeg'), MediaCategory.voiceNotes);

      final dmDelete = service.delete(conversationKey: 'dm:alice');
      expect(dmDelete.freedBytes, 14);
      expect(dmDelete.removedFiles, 2);
      expect(dmDelete.removedRows, 2);
      expect(img.existsSync(), isFalse);
      expect(gif.existsSync(), isFalse);
      expect(voice.existsSync(), isTrue);
      final rest = service.deleteAll();
      expect(rest.freedBytes, 5);
      expect(voice.existsSync(), isFalse);
      expect(db.listMediaCache(), isEmpty);
      db.close();
    });

    test('scheduled service dispatches due, reschedules and cancels',
        () async {
      final db = LocalDb.inMemory();
      var now = DateTime(2026, 1, 1, 9);
      final sent = <String>[];
      final service = ScheduledMessageService(
        db: db,
        clock: () => now,
        sender: (m) async {
          sent.add(m.id);
          return true;
        },
      );
      final due = service.schedule(
        conversationType: 'dm',
        conversationId: 'alice',
        body: 'now',
        scheduledFor: now,
      );
      final later = service.schedule(
        conversationType: 'group',
        conversationId: 'g1',
        body: 'later',
        scheduledFor: now.add(const Duration(hours: 1)),
      );
      expect(service.pendingCount('dm', 'alice'), 1);
      expect(kScheduledMessageNotice, contains('open or reconnects'));
      expect(await service.dispatchDue(), 1);
      expect(sent, [due.id]);
      expect(db.getScheduled(due.id)?.status, 'sent');
      expect(db.getScheduled(later.id)?.status, 'pending');

      service.reschedule(later.id, now);
      now = now.add(const Duration(hours: 2));
      expect(await service.dispatchDue(), 1);
      expect(db.getScheduled(later.id)?.status, 'sent');

      final toCancel = service.schedule(
        conversationType: 'dm',
        conversationId: 'alice',
        body: 'cancel me',
        scheduledFor: now,
      );
      service.cancel(toCancel.id);
      expect(db.getScheduled(toCancel.id), isNull);
      service.stop();
      db.close();
    });
  });

  group('Smooth Mode + net new chat helpers', () {
    testWidgets('AdaptiveBlur switches between solid and blur surfaces',
        (tester) async {
      expect(SmoothMode.parse('on'), SmoothMode.on);
      expect(SmoothMode.parse('off'), SmoothMode.off);
      expect(SmoothMode.parse('junk'), SmoothMode.auto);
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
          body: AdaptiveBlur(
            smooth: true,
            child: Text('content'),
          ),
        ),
      ));
      expect(find.byKey(const Key('smooth-solid-surface')), findsOneWidget);
      expect(find.byKey(const Key('smooth-blur-surface')), findsNothing);
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
          body: GitChatSurface(
            smooth: false,
            child: Text('content'),
          ),
        ),
      ));
      expect(find.byKey(const Key('smooth-blur-surface')), findsOneWidget);
    });

    test('chat media aspect clamping and HD badge threshold', () {
      expect(ChatMediaLayout.aspectRatio(width: 100, height: 1000), 0.5);
      expect(ChatMediaLayout.aspectRatio(width: 5000, height: 100), 2.2);
      expect(ChatMediaLayout.aspectRatio(), 4 / 3);
      expect(ChatMediaLayout.isHd(width: 1200, height: 800), isTrue);
      expect(ChatMediaLayout.isHd(width: 800, height: 600), isFalse);
      expect(ChatMediaLayout.isHd(originalUncompressed: true), isTrue);
      expect(ChatMediaLayout.heroTag('m1'), 'chat-media-m1-0');
    });
  });

  group('Privacy, app lock, telemetry, updater', () {
    test('privacy toggles persist and per-chat overrides apply', () async {
      SharedPreferences.setMockInitialValues({});
      return SharedPreferences.getInstance().then((p) {
        final c = PrivacyPreferencesController(p);
        expect(c.state.sendReadReceipts, isTrue);
        expect(c.state.localHistoryEnabled, isFalse);
        c.setSendReadReceipts(false);
        c.setSendTypingIndicators(false);
        c.setHideNamesInChatList(true);
        c.setHideAvatarsInChatList(true);
        c.setLocalHistoryEnabled(true);
        c.setChatReadReceiptsOverride('Alice', true);
        c.setChatTypingOverride('alice', false);
        expect(c.state.effectiveReadReceipts('alice'), isTrue);
        expect(c.state.effectiveReadReceipts('bob'), isFalse);
        expect(c.state.effectiveTyping('alice'), isFalse);
        expect(kReadReceiptsHonestNote, contains('only stops sending yours'));
        expect(kLocalHistoryDescription, contains('Stored on this device only'));

        final restored = PrivacyPreferencesController(p);
        expect(restored.state.hideNamesInChatList, isTrue);
        expect(restored.state.effectiveReadReceipts('alice'), isTrue);
        expect(restored.state.localHistoryEnabled, isTrue);

        restored.setChatReadReceiptsOverride('alice', null);
        expect(restored.state.effectiveReadReceipts('alice'), isFalse);
      });
    });

    test('app lock cold-launch, timeout, per-chat and call bypass', () async {
      SharedPreferences.setMockInitialValues({'app_lock_enabled_v1': true});
      final prefs = await SharedPreferences.getInstance();
      var now = DateTime(2026, 1, 1, 12);
      var unlockResult = const AuthResult.ok();
      final lock = AppLockService(
        prefs: prefs,
        clock: () => now,
        authenticator: (_) async => unlockResult,
      );
      expect(lock.isLocked, isTrue);
      expect(lock.shouldShowLockWall, isTrue);
      expect(lock.lockBlocksRoute('/messages'), isTrue);
      expect(lock.lockBlocksRoute('/call/room1'), isFalse);
      lock.setCallRouteActive(true);
      expect(lock.shouldShowLockWall, isFalse);
      lock.setCallRouteActive(false);

      unlockResult = const AuthResult.cancelled();
      expect((await lock.unlock()).ok, isFalse);
      expect(lock.isLocked, isTrue);
      unlockResult = const AuthResult.ok();
      expect((await lock.unlock()).ok, isTrue);
      expect(lock.isLocked, isFalse);

      lock.setTimeout(AutoLockTimeout.oneMinute);
      lock.markBackgrounded();
      expect(lock.isLocked, isFalse);
      now = now.add(const Duration(seconds: 30));
      lock.markResumed();
      expect(lock.isLocked, isFalse);
      lock.markBackgrounded();
      now = now.add(const Duration(minutes: 2));
      lock.markResumed();
      expect(lock.isLocked, isTrue);

      lock.lockChat('Alice');
      expect(lock.isSpecificChatLocked('alice'), isTrue);
      expect(lock.isChatLocked('other'), isTrue); // global lock on
      unlockResult = const AuthResult.ok();
      expect((await lock.unlockChatWithAuth('alice')).ok, isTrue);
      expect(lock.isSpecificChatLocked('alice'), isFalse);
    });

    test('telemetry threshold, route latency and redaction', () {
      var now = DateTime(2026, 1, 1);
      final tele = LocalPerfTelemetry(clock: () => now);
      tele.recordFrameTimingsMs([10, 12, 20, 30, 40]);
      expect(tele.totalFrames, 5);
      expect(tele.slowFrames, 3);
      expect(tele.worstFrameMs, 40);
      expect(tele.suggestsSmoothMode, isFalse);
      tele.recordFrameTimingsMs(List<double>.filled(25, 30));
      expect(tele.suggestsSmoothMode, isTrue);

      tele.markRoutePush('dm:alice');
      now = now.add(const Duration(milliseconds: 120));
      expect(tele.markThreadFirstFrame('dm:alice'), 120);
      final summary = tele.summary(
        natType: 'symmetric',
        iceProvider: 'stun',
        hasTurn: false,
        candidatePair: 'srflx',
        trackStates: 'localAudio=true',
      );
      expect(summary, contains('Perf (local only, no upload)'));
      expect(summary, contains('natType=symmetric'));
      expect(summary, contains('thread_open dm:alice 120ms'));

      final redacted = redactDebugText(
        'Authorization: Bearer supersecrettoken\n'
        'v=0\r\no=- 1 2 IN IP4 10.0.0.1\r\na=ice-ufrag:abcd\r\n'
        '-----BEGIN PRIVATE KEY-----\nSECRET\n-----END PRIVATE KEY-----\n'
        '/data/user/0/com.example.gitchat/files/x token=abc123',
      );
      expect(redacted, isNot(contains('supersecrettoken')));
      expect(redacted, isNot(contains('ice-ufrag')));
      expect(redacted, isNot(contains('SECRET')));
      expect(redacted, isNot(contains('/data/user')));
      expect(redacted, isNot(contains('abc123')));
    });

    test('semver comparison and checksum parsing fail closed', () {
      expect(compareSemver('1.2.0', '1.2.0'), 0);
      expect(compareSemver('v1.10.0', '1.9.9'), 1);
      expect(compareSemver('1.2.0', '1.2.1'), -1);
      expect(compareSemver('1.2.0-beta.1', '1.2.0'), -1);
      expect(compareSemver('1.2.0-beta.2', '1.2.0-beta.10'), -1);
      expect(compareSemver('1.2.0+build5', '1.2.0'), 0);

      const hash = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
      expect(
        parseChecksumForFile('$hash  gitchat.apk\n', 'gitchat.apk'),
        hash,
      );
      expect(parseChecksumForFile('', 'gitchat.apk'), isNull);
      expect(parseChecksumForFile('not-a-line', 'gitchat.apk'), isNull);
      expect(parseChecksumForFile('$hash  other.apk\n', 'gitchat.apk'), isNull);
      expect(
        parseChecksumForFile(
            '$hash  gitchat.apk\n${'b' * 64}  gitchat.apk\n', 'gitchat.apk'),
        isNull,
      );
      expect(constantTimeEquals(hash, hash), isTrue);
      expect(constantTimeEquals(hash, 'b' * 64), isFalse);
    });

    test('updater download verifies SHA-256 and fails closed on mismatch',
        () async {
      final dir = Directory.systemTemp.createTempSync('gitchat-updater-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final apkBytes = utf8.encode('fake-apk-payload');
      final expected = sha256.convert(apkBytes).toString();
      UpdateRelease release(String name) => UpdateRelease(
            version: '1.2.0',
            tagName: 'v1.2.0',
            notes: 'notes',
            htmlUrl: 'https://example.com/release',
            apkUrl: 'https://example.com/$name',
            apkName: name,
            checksumUrl: 'https://example.com/SHA256SUMS.txt',
          );
      final service = UpdateService(breaker: RateLimitBreaker());
      var checksumText = '$expected  gitchat.apk\n';
      service.textFetcher = (_) async => checksumText;
      service.streamOpener = (_) async => Stream<List<int>>.value(apkBytes);

      final ok = await service.downloadAndVerify(
        release('gitchat.apk'),
        destinationDir: dir.path,
      );
      expect(ok.sha256Hex, expected);
      expect(await ok.file.exists(), isTrue);

      // Mismatch: file deleted + throws.
      checksumText = '${'0' * 64}  gitchat.apk\n';
      await expectLater(
        service.downloadAndVerify(
          release('gitchat.apk'),
          destinationDir: dir.path,
        ),
        throwsA(isA<UpdateException>()),
      );
      expect(await File('${dir.path}/gitchat.apk').exists(), isFalse);

      // Missing checksum for APK: fails before download.
      checksumText = '$expected  other.apk\n';
      await expectLater(
        service.downloadAndVerify(
          release('gitchat.apk'),
          destinationDir: dir.path,
        ),
        throwsA(isA<UpdateException>()),
      );

      // Rate-limited: check refuses without network.
      final breaker = RateLimitBreaker();
      breaker.tripFromHttp(429);
      final blocked = UpdateService(breaker: breaker);
      await expectLater(
        blocked.checkForUpdate(),
        throwsA(isA<UpdateException>()),
      );
      breaker.dispose();
    });

    testWidgets('ApkInstaller MethodChannel canInstall/install calls bridge',
        (tester) async {
      const channel = MethodChannel('gitchat/apk_installer');
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (call.method == 'canInstall') return true;
        if (call.method == 'installApk') return 'pending_user_action';
        return true;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });
      final installer = ApkInstaller();
      expect(await installer.canInstall(), isTrue);
      expect(
        await installer.installApk(
            path: '/tmp/update.apk', packageName: 'com.example.gitchat'),
        'pending_user_action',
      );
      expect(calls.map((c) => c.method), ['canInstall', 'installApk']);
    });
  });
}
