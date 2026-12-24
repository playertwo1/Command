import 'dart:async';

import 'package:command/src/remote_input/keyboard_input_queue.dart';
// ignore: depend_on_referenced_packages
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('KeyboardInputQueue', () {
    test(
      'preserves strict FIFO ordering across interleaved text and discrete keys',
      () {
        fakeAsync((async) {
          final events = <String>[];
          final gates = <Completer<void>>[];
          var inFlight = 0;
          var peakConcurrent = 0;

          Future<void> record(String event) async {
            inFlight++;
            if (inFlight > peakConcurrent) peakConcurrent = inFlight;
            events.add(event);
            final gate = Completer<void>();
            gates.add(gate);
            await gate.future;
            inFlight--;
          }

          final queue = KeyboardInputQueue(
            onSendText: (text) => record('text:$text'),
            onSendKey: (key) => record('key:$key'),
          );

          queue.enqueueText('a');
          async.flushMicrotasks();

          // While 'a' is in flight, enqueue adjacent text, Backspace, more text, and Enter.
          queue.enqueueText('b');
          queue.enqueueText('c');
          queue.enqueueKey('Backspace');
          queue.enqueueText('d');
          queue.enqueueText('é');
          queue.enqueueKey('Enter');
          async.flushMicrotasks();

          expect(events, ['text:a']);
          expect(peakConcurrent, 1);

          // Drain step-by-step and confirm strict FIFO and single-flight concurrency.
          gates.removeAt(0).complete();
          async.flushMicrotasks();
          expect(events, ['text:a', 'text:bc']);
          expect(peakConcurrent, 1);

          gates.removeAt(0).complete();
          async.flushMicrotasks();
          expect(events, ['text:a', 'text:bc', 'key:Backspace']);
          expect(peakConcurrent, 1);

          gates.removeAt(0).complete();
          async.flushMicrotasks();
          expect(events, ['text:a', 'text:bc', 'key:Backspace', 'text:dé']);
          expect(peakConcurrent, 1);

          gates.removeAt(0).complete();
          async.flushMicrotasks();
          expect(events, [
            'text:a',
            'text:bc',
            'key:Backspace',
            'text:dé',
            'key:Enter',
          ]);
          expect(peakConcurrent, 1);

          gates.removeAt(0).complete();
          async.flushMicrotasks();
          expect(queue.hasPending, isFalse);
          expect(queue.isDraining, isFalse);

          queue.dispose();
        });
      },
    );

    test(
      'coalesces rapid printable text deltas while first request is in flight',
      () {
        fakeAsync((async) {
          final textCalls = <String>[];
          final firstGate = Completer<void>();
          var inFlight = 0;
          var peakConcurrent = 0;

          final queue = KeyboardInputQueue(
            onSendText: (text) async {
              inFlight++;
              if (inFlight > peakConcurrent) peakConcurrent = inFlight;
              textCalls.add(text);
              if (textCalls.length == 1) {
                await firstGate.future;
              }
              inFlight--;
            },
            onSendKey: (_) async {},
          );

          queue.enqueueText('H');
          async.flushMicrotasks();

          for (final ch in 'ello, ação!'.split('')) {
            queue.enqueueText(ch);
          }
          async.flushMicrotasks();

          expect(textCalls, ['H']);
          expect(peakConcurrent, 1);

          firstGate.complete();
          async.flushMicrotasks();

          expect(textCalls, ['H', 'ello, ação!']);
          expect(peakConcurrent, 1);

          queue.dispose();
        });
      },
    );

    test(
      'splits oversized text payloads at 500 chars while keeping subsequent keys in FIFO order',
      () {
        fakeAsync((async) {
          final events = <String>[];
          final textChunks = <String>[];
          final firstGate = Completer<void>();
          var isFirst = true;

          final queue = KeyboardInputQueue(
            onSendText: (text) async {
              events.add('text(${text.length})');
              textChunks.add(text);
              if (isFirst) {
                isFirst = false;
                await firstGate.future;
              }
            },
            onSendKey: (key) async {
              events.add('key:$key');
            },
          );

          queue.enqueueText('X');
          async.flushMicrotasks();

          final payload = List.generate(
            1205,
            (i) => String.fromCharCode(65 + (i % 26)),
          ).join();
          queue.enqueueText(payload);
          queue.enqueueKey('Enter');

          firstGate.complete();
          async.flushMicrotasks();

          expect(events, [
            'text(1)',
            'text(500)',
            'text(500)',
            'text(205)',
            'key:Enter',
          ]);
          for (final chunk in textChunks) {
            expect(
              chunk.length,
              lessThanOrEqualTo(KeyboardInputQueue.maxTextLengthPerRequest),
            );
          }
          expect(textChunks.sublist(1).join(), payload);

          queue.dispose();
        });
      },
    );

    test(
      'does not split UTF-16 surrogate pairs across the 500-code-unit boundary',
      () {
        fakeAsync((async) {
          final textChunks = <String>[];
          final queue = KeyboardInputQueue(
            onSendText: (text) async {
              textChunks.add(text);
            },
            onSendKey: (_) async {},
          );

          // 499 ASCII chars + 1 emoji (2 UTF-16 code units = 501 total)
          final payload = '${'a' * 499}😀';
          queue.enqueueText(payload);
          async.flushMicrotasks();

          expect(textChunks, hasLength(2));
          expect(textChunks[0], 'a' * 499);
          expect(textChunks[1], '😀');
          expect(textChunks.join(), payload);

          queue.dispose();
        });
      },
    );

    test('ignores empty text and empty or control-character keys', () {
      fakeAsync((async) {
        final textCalls = <String>[];
        final keyCalls = <String>[];

        final queue = KeyboardInputQueue(
          onSendText: (text) async => textCalls.add(text),
          onSendKey: (key) async => keyCalls.add(key),
        );

        queue.enqueueText('');
        queue.enqueueKey('');
        queue.enqueueKey('   ');
        queue.enqueueKey('\n');
        queue.enqueueKey('\r');
        queue.enqueueKey('\x00');
        queue.enqueueKey('Ctrl+\x07');
        async.flushMicrotasks();

        expect(textCalls, isEmpty);
        expect(keyCalls, isEmpty);

        queue.dispose();
      });
    });

    test(
      'reset and dispose discard pending operations and ignore stale errors',
      () {
        fakeAsync((async) {
          final textCalls = <String>[];
          final keyCalls = <String>[];
          final errors = <Object>[];
          final firstGate = Completer<void>();

          final queue = KeyboardInputQueue(
            onSendText: (text) async {
              textCalls.add(text);
              if (textCalls.length == 1) {
                await firstGate.future;
              }
            },
            onSendKey: (key) async => keyCalls.add(key),
            onError: errors.add,
          );

          queue.enqueueText('first');
          async.flushMicrotasks();
          queue.enqueueText('buffered');
          queue.enqueueKey('Enter');

          expect(queue.hasPending, isTrue);

          queue.reset();
          expect(queue.hasPending, isFalse);
          expect(queue.isDraining, isFalse);

          // Stale in-flight error must be ignored and buffered operations must never fire.
          firstGate.completeError(Exception('stale session error'));
          async.flushMicrotasks();

          expect(textCalls, ['first']);
          expect(keyCalls, isEmpty);
          expect(errors, isEmpty);

          // New operations after reset work normally.
          queue.enqueueKey('Backspace');
          async.flushMicrotasks();
          expect(keyCalls, ['Backspace']);

          // Dispose prevents further dispatches.
          queue.dispose();
          queue.enqueueText('after-dispose');
          queue.enqueueKey('Enter');
          async.flushMicrotasks();
          expect(textCalls, ['first']);
          expect(keyCalls, ['Backspace']);
        });
      },
    );

    test('respects optional minDispatchInterval cadence', () {
      fakeAsync((async) {
        final keyCalls = <String>[];
        final queue = KeyboardInputQueue(
          onSendText: (_) async {},
          onSendKey: (key) async => keyCalls.add(key),
          minDispatchInterval: const Duration(milliseconds: 20),
        );

        queue.enqueueKey('Backspace');
        queue.enqueueKey('Enter');
        async.flushMicrotasks();

        expect(keyCalls, ['Backspace']);

        async.elapse(const Duration(milliseconds: 19));
        expect(keyCalls, ['Backspace']);

        async.elapse(const Duration(milliseconds: 1));
        expect(keyCalls, ['Backspace', 'Enter']);

        queue.dispose();
      });
    });

    test('isAllowlistedSingleKeyChar matches KeyAllowlist safe characters', () {
      expect(KeyboardInputQueue.isAllowlistedSingleKeyChar('f'), isTrue);
      expect(KeyboardInputQueue.isAllowlistedSingleKeyChar('Z'), isTrue);
      expect(KeyboardInputQueue.isAllowlistedSingleKeyChar('5'), isTrue);
      expect(KeyboardInputQueue.isAllowlistedSingleKeyChar('-'), isTrue);
      expect(KeyboardInputQueue.isAllowlistedSingleKeyChar('/'), isTrue);
      expect(KeyboardInputQueue.isAllowlistedSingleKeyChar('.'), isTrue);

      // Blocked by KeyAllowlist or non-ASCII
      expect(KeyboardInputQueue.isAllowlistedSingleKeyChar('`'), isFalse);
      expect(KeyboardInputQueue.isAllowlistedSingleKeyChar(';'), isFalse);
      expect(KeyboardInputQueue.isAllowlistedSingleKeyChar('&'), isFalse);
      expect(KeyboardInputQueue.isAllowlistedSingleKeyChar('|'), isFalse);
      expect(KeyboardInputQueue.isAllowlistedSingleKeyChar('\$'), isFalse);
      expect(KeyboardInputQueue.isAllowlistedSingleKeyChar('é'), isFalse);
      expect(KeyboardInputQueue.isAllowlistedSingleKeyChar('ab'), isFalse);
      expect(KeyboardInputQueue.isAllowlistedSingleKeyChar(''), isFalse);
    });
  });
}
