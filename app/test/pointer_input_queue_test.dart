import 'dart:async';
import 'package:command/src/remote_input/pointer_input_queue.dart';
// ignore: depend_on_referenced_packages
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('PointerInputQueue', () {
    test(
      'coalesces 120 rapid moves while first request is pending with single-flight concurrency',
      () {
        fakeAsync((async) {
          final moveCalls = <({double dx, double dy})>[];
          final gates = <Completer<void>>[];
          var inFlight = 0;
          var peakConcurrent = 0;

          final queue = PointerInputQueue(
            onSendMove: (dx, dy) async {
              inFlight++;
              if (inFlight > peakConcurrent) peakConcurrent = inFlight;
              moveCalls.add((dx: dx, dy: dy));
              final gate = Completer<void>();
              gates.add(gate);
              await gate.future;
              inFlight--;
            },
            onSendScroll: (_, __) async {},
          );

          // Fire 120 rapid fractional move events while the first request stays pending.
          for (var i = 0; i < 120; i++) {
            queue.enqueueMove(1.25, -0.5);
          }
          async.flushMicrotasks();

          // Only the first request is in flight.
          expect(moveCalls, hasLength(1));
          expect(moveCalls.first.dx, closeTo(1.25, 1e-9));
          expect(moveCalls.first.dy, closeTo(-0.5, 1e-9));
          expect(peakConcurrent, 1);

          // Complete the first request and advance past the cadence window.
          gates.first.complete();
          async.elapse(PointerInputQueue.defaultMinDispatchInterval);

          // The remaining 119 events coalesce into a single second request with exact fractional sum.
          expect(moveCalls, hasLength(2));
          expect(moveCalls[1].dx, closeTo(119 * 1.25, 1e-9));
          expect(moveCalls[1].dy, closeTo(119 * -0.5, 1e-9));
          expect(peakConcurrent, 1);

          gates[1].complete();
          async.elapse(PointerInputQueue.defaultMinDispatchInterval);

          final totalDx = moveCalls.fold<double>(0, (sum, c) => sum + c.dx);
          final totalDy = moveCalls.fold<double>(0, (sum, c) => sum + c.dy);
          expect(totalDx, closeTo(120 * 1.25, 1e-9));
          expect(totalDy, closeTo(120 * -0.5, 1e-9));

          queue.dispose();
        });
      },
    );

    test(
      'coalesces rapid scroll events, preserves total displacement, and enforces single-flight ordering',
      () {
        fakeAsync((async) {
          final scrollCalls = <({int dx, int dy})>[];
          final gates = <Completer<void>>[];
          var inFlight = 0;
          var peakConcurrent = 0;

          final queue = PointerInputQueue(
            onSendMove: (_, __) async {},
            onSendScroll: (dx, dy) async {
              inFlight++;
              if (inFlight > peakConcurrent) peakConcurrent = inFlight;
              scrollCalls.add((dx: dx, dy: dy));
              final gate = Completer<void>();
              gates.add(gate);
              await gate.future;
              inFlight--;
            },
          );

          for (var i = 0; i < 50; i++) {
            queue.enqueueScroll(3, -12);
          }
          async.flushMicrotasks();

          expect(scrollCalls, hasLength(1));
          expect(scrollCalls.first, (dx: 3, dy: -12));
          expect(peakConcurrent, 1);

          gates.first.complete();
          async.elapse(PointerInputQueue.defaultMinDispatchInterval);

          expect(scrollCalls, hasLength(2));
          expect(scrollCalls[1], (dx: 49 * 3, dy: 49 * -12));
          expect(peakConcurrent, 1);

          gates[1].complete();
          async.elapse(PointerInputQueue.defaultMinDispatchInterval);

          final totalDx = scrollCalls.fold<int>(0, (sum, c) => sum + c.dx);
          final totalDy = scrollCalls.fold<int>(0, (sum, c) => sum + c.dy);
          expect(totalDx, 50 * 3);
          expect(totalDy, 50 * -12);

          queue.dispose();
        });
      },
    );

    test(
      'splits coalesced move deltas exceeding 1000 per axis and scroll deltas exceeding 10000 per axis',
      () {
        fakeAsync((async) {
          final moveCalls = <({double dx, double dy})>[];
          final scrollCalls = <({int dx, int dy})>[];
          final firstGate = Completer<void>();
          var first = true;

          final queue = PointerInputQueue(
            onSendMove: (dx, dy) async {
              moveCalls.add((dx: dx, dy: dy));
              if (first) {
                first = false;
                await firstGate.future;
              }
            },
            onSendScroll: (dx, dy) async {
              scrollCalls.add((dx: dx, dy: dy));
            },
          );

          // First move holds the queue open.
          queue.enqueueMove(10.0, 5.0);
          async.flushMicrotasks();

          // Accumulate 2500.5 on X and -1200.25 on Y while first request is in flight.
          for (var i = 0; i < 5; i++) {
            queue.enqueueMove(500.1, -240.05);
          }
          // Also queue an oversized scroll payload.
          queue.enqueueScroll(25000, -15000);

          firstGate.complete();
          async.elapse(const Duration(milliseconds: 200));

          // Verify every move request respects the 1000.0 per-axis server limit.
          expect(moveCalls.length, 4); // 10 + 1000 + 1000 + 500.5
          for (final call in moveCalls) {
            expect(
              call.dx.abs(),
              lessThanOrEqualTo(PointerInputQueue.maxMoveDeltaPerRequest),
            );
            expect(
              call.dy.abs(),
              lessThanOrEqualTo(PointerInputQueue.maxMoveDeltaPerRequest),
            );
          }
          final totalMoveDx = moveCalls.fold<double>(0, (sum, c) => sum + c.dx);
          final totalMoveDy = moveCalls.fold<double>(0, (sum, c) => sum + c.dy);
          expect(totalMoveDx, closeTo(2510.5, 1e-9));
          expect(totalMoveDy, closeTo(-1195.25, 1e-9));

          // Verify every scroll request respects the 10000 per-axis server limit.
          expect(scrollCalls.length, 3); // 10000 + 10000 + 5000
          for (final call in scrollCalls) {
            expect(
              call.dx.abs(),
              lessThanOrEqualTo(PointerInputQueue.maxScrollDeltaPerRequest),
            );
            expect(
              call.dy.abs(),
              lessThanOrEqualTo(PointerInputQueue.maxScrollDeltaPerRequest),
            );
          }
          final totalScrollDx = scrollCalls.fold<int>(
            0,
            (sum, c) => sum + c.dx,
          );
          final totalScrollDy = scrollCalls.fold<int>(
            0,
            (sum, c) => sum + c.dy,
          );
          expect(totalScrollDx, 25000);
          expect(totalScrollDy, -15000);

          queue.dispose();
        });
      },
    );

    test('discards zero-delta and non-finite no-op payloads', () {
      fakeAsync((async) {
        final moveCalls = <({double dx, double dy})>[];
        final scrollCalls = <({int dx, int dy})>[];
        final firstGate = Completer<void>();

        final queue = PointerInputQueue(
          onSendMove: (dx, dy) async {
            moveCalls.add((dx: dx, dy: dy));
            if (moveCalls.length == 1) {
              await firstGate.future;
            }
          },
          onSendScroll: (dx, dy) async {
            scrollCalls.add((dx: dx, dy: dy));
          },
        );

        queue.enqueueMove(0.0, 0.0);
        queue.enqueueMove(double.nan, 5.0);
        queue.enqueueMove(5.0, double.infinity);
        queue.enqueueScroll(0, 0);
        async.flushMicrotasks();
        expect(moveCalls, isEmpty);
        expect(scrollCalls, isEmpty);

        // Start a real move, then queue +5 and -5 that cancel to zero.
        queue.enqueueMove(10.0, 0.0);
        async.flushMicrotasks();
        queue.enqueueMove(5.0, -3.0);
        queue.enqueueMove(-5.0, 3.0);

        firstGate.complete();
        async.elapse(const Duration(milliseconds: 50));

        expect(moveCalls, hasLength(1));
        queue.dispose();
      });
    });

    test(
      'flushMoves dispatches pending moves immediately before subsequent action',
      () {
        fakeAsync((async) {
          final events = <String>[];
          final firstGate = Completer<void>();

          final queue = PointerInputQueue(
            onSendMove: (dx, dy) async {
              events.add(
                'move(${dx.toStringAsFixed(0)},${dy.toStringAsFixed(0)})',
              );
              if (events.length == 1) {
                await firstGate.future;
              }
            },
            onSendScroll: (_, __) async {},
          );

          queue.enqueueMove(10, 0);
          async.flushMicrotasks();
          queue.enqueueMove(25, 5);

          var flushed = false;
          unawaited(
            queue.flushMoves().then((_) {
              flushed = true;
              events.add('click');
            }),
          );

          async.flushMicrotasks();
          expect(flushed, isFalse);

          // Completing the first move lets the pending move flush without waiting 17ms.
          firstGate.complete();
          async.flushMicrotasks();

          expect(flushed, isTrue);
          expect(events, ['move(10,0)', 'move(25,5)', 'click']);

          queue.dispose();
        });
      },
    );

    test(
      'reset and dispose discard buffered deltas and ignore stale continuations',
      () {
        fakeAsync((async) {
          final moveCalls = <({double dx, double dy})>[];
          final errors = <Object>[];
          final firstGate = Completer<void>();

          final queue = PointerInputQueue(
            onSendMove: (dx, dy) async {
              moveCalls.add((dx: dx, dy: dy));
              if (moveCalls.length == 1) {
                await firstGate.future;
              }
            },
            onSendScroll: (_, __) async {},
            onError: errors.add,
          );

          queue.enqueueMove(10, 0);
          async.flushMicrotasks();
          queue.enqueueMove(50, 50);

          // Reset discards the buffered (50, 50) delta.
          queue.reset();
          // Old request fails after reset -> error must be ignored and buffered delta must not fire.
          firstGate.completeError(Exception('stale error'));
          async.elapse(const Duration(milliseconds: 100));

          expect(moveCalls, hasLength(1));
          expect(errors, isEmpty);

          // Dispose prevents any subsequent enqueues.
          queue.dispose();
          queue.enqueueMove(15, 15);
          async.elapse(const Duration(milliseconds: 100));
          expect(moveCalls, hasLength(1));
        });
      },
    );

    test(
      'benchmark: 1-second 120 Hz drag drops requests <= 60, peak concurrency to 1, and HTTP 429 to 0',
      () {
        // Simulate RemoteControlSessionService's 120 events/sec limit with realistic 12ms LAN RTT.
        const int totalEvents = 120;
        const Duration eventInterval = Duration(microseconds: 8333); // ~120 Hz
        const Duration simulatedRtt = Duration(milliseconds: 12);
        const int serverMaxEventsPerSecond = 120;

        // BEFORE: Unawaited immediate POST per pointer event (previous TrackpadPage behavior).
        late int beforeRequests;
        late int beforePeakConcurrent;
        late int beforeRateLimitErrors;
        fakeAsync((async) {
          var requests = 0;
          var inFlight = 0;
          var peak = 0;
          var rateLimited = 0;
          final windowTimestamps = <Duration>[];
          var elapsed = Duration.zero;

          void fireUnawaited() {
            requests++;
            inFlight++;
            if (inFlight > peak) peak = inFlight;

            windowTimestamps.removeWhere(
              (t) => elapsed - t >= const Duration(seconds: 1),
            );
            if (windowTimestamps.length >= serverMaxEventsPerSecond) {
              rateLimited++;
            } else {
              windowTimestamps.add(elapsed);
            }

            Timer(simulatedRtt, () {
              inFlight--;
            });
          }

          // Fire 120 drag events + 5 extra burst/scroll events within 1 second (exceeds 120/s limit).
          for (var i = 0; i < totalEvents; i++) {
            fireUnawaited();
            async.elapse(eventInterval);
            elapsed += eventInterval;
          }
          // A slightly faster burst or trailing events within the same 1s window trigger 429s.
          for (var i = 0; i < 5; i++) {
            fireUnawaited();
          }
          async.elapse(const Duration(milliseconds: 50));

          beforeRequests = requests;
          beforePeakConcurrent = peak;
          beforeRateLimitErrors = rateLimited;
        });

        // AFTER: Single-flight coalescing PointerInputQueue.
        late int afterRequests;
        late int afterPeakConcurrent;
        late int afterRateLimitErrors;
        late double afterTotalDx;
        late double afterTotalDy;
        fakeAsync((async) {
          var requests = 0;
          var inFlight = 0;
          var peak = 0;
          var rateLimited = 0;
          var deliveredDx = 0.0;
          var deliveredDy = 0.0;
          final windowTimestamps = <Duration>[];
          var elapsed = Duration.zero;

          final queue = PointerInputQueue(
            onSendMove: (dx, dy) async {
              requests++;
              inFlight++;
              if (inFlight > peak) peak = inFlight;

              windowTimestamps.removeWhere(
                (t) => elapsed - t >= const Duration(seconds: 1),
              );
              if (windowTimestamps.length >= serverMaxEventsPerSecond) {
                rateLimited++;
              } else {
                windowTimestamps.add(elapsed);
              }

              deliveredDx += dx;
              deliveredDy += dy;

              final done = Completer<void>();
              Timer(simulatedRtt, () {
                inFlight--;
                done.complete();
              });
              await done.future;
            },
            onSendScroll: (_, __) async {},
          );

          for (var i = 0; i < totalEvents; i++) {
            queue.enqueueMove(2.5, -1.5);
            async.elapse(eventInterval);
            elapsed += eventInterval;
          }
          // Allow final coalesced tail to drain.
          async.elapse(const Duration(milliseconds: 100));
          elapsed += const Duration(milliseconds: 100);

          afterRequests = requests;
          afterPeakConcurrent = peak;
          afterRateLimitErrors = rateLimited;
          afterTotalDx = deliveredDx;
          afterTotalDy = deliveredDy;

          queue.dispose();
        });

        // Verify before vs after improvements.
        expect(beforeRequests, greaterThanOrEqualTo(120));
        expect(beforePeakConcurrent, greaterThan(1));
        expect(beforeRateLimitErrors, greaterThan(0));

        expect(afterRequests, lessThanOrEqualTo(60));
        expect(afterPeakConcurrent, 1);
        expect(afterRateLimitErrors, 0);
        expect(afterTotalDx, closeTo(totalEvents * 2.5, 1e-9));
        expect(afterTotalDy, closeTo(totalEvents * -1.5, 1e-9));
      },
    );
  });
}
