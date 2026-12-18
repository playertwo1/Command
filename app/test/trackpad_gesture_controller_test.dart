import 'dart:ui' show Size;
import 'package:command/src/remote_input/trackpad_gesture_controller.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('TrackpadGestureController', () {
    late List<Map<String, double>> moves;
    late List<Map<String, int>> scrolls;
    late List<Map<String, String>> clicks;
    late List<Map<String, dynamic>> directTaps;
    late bool inputBlocked;
    late double aspectRatio;
    late TrackpadGestureController controller;

    setUp(() {
      moves = [];
      scrolls = [];
      clicks = [];
      directTaps = [];
      inputBlocked = false;
      aspectRatio = 1.0;

      controller = TrackpadGestureController(
        onMouseMove: (dx, dy) => moves.add({'dx': dx, 'dy': dy}),
        onMouseScroll: (dx, dy) => scrolls.add({'dx': dx, 'dy': dy}),
        onMouseClick: (button, {action = 'click'}) async {
          clicks.add({'button': button, 'action': action});
        },
        onDirectTap: (button, {required normalizedX, required normalizedY}) async {
          directTaps.add({
            'button': button,
            'normalizedX': normalizedX,
            'normalizedY': normalizedY,
          });
        },
        isInputBlocked: () => inputBlocked,
        getAspectRatio: () => aspectRatio,
      );
    });

    tearDown(() {
      controller.dispose();
    });

    test('two-finger tap within 300ms triggers right click and suppresses next single tap', () {
      controller.handlePointerDown(const PointerDownEvent(
        pointer: 1,
        position: Offset(100, 100),
        timeStamp: Duration(milliseconds: 100),
      ));
      controller.handlePointerDown(const PointerDownEvent(
        pointer: 2,
        position: Offset(140, 100),
        timeStamp: Duration(milliseconds: 120),
      ));
      expect(controller.pointerCount, 2);

      controller.handlePointerUp(const PointerUpEvent(
        pointer: 1,
        position: Offset(100, 100),
        timeStamp: Duration(milliseconds: 220),
      ));
      expect(controller.pointerCount, 1);
      expect(clicks, isEmpty);

      controller.handlePointerUp(const PointerUpEvent(
        pointer: 2,
        position: Offset(140, 100),
        timeStamp: Duration(milliseconds: 250),
      ));
      expect(controller.pointerCount, 0);
      expect(clicks, [
        {'button': 'right', 'action': 'click'},
      ]);

      // Follow-up single tap from GestureDetector must be suppressed once.
      controller.handleTrackpadTap();
      expect(clicks, hasLength(1));

      // Next independent single tap triggers left click.
      controller.handleTrackpadTap();
      expect(clicks, [
        {'button': 'right', 'action': 'click'},
        {'button': 'left', 'action': 'click'},
      ]);
    });

    test('two-finger tap exceeding 300ms timeout does not trigger right click', () {
      controller.handlePointerDown(const PointerDownEvent(
        pointer: 1,
        position: Offset(100, 100),
        timeStamp: Duration(milliseconds: 100),
      ));
      controller.handlePointerDown(const PointerDownEvent(
        pointer: 2,
        position: Offset(140, 100),
        timeStamp: Duration(milliseconds: 110),
      ));
      controller.handlePointerUp(const PointerUpEvent(
        pointer: 1,
        position: Offset(100, 100),
        timeStamp: Duration(milliseconds: 405),
      ));
      controller.handlePointerUp(const PointerUpEvent(
        pointer: 2,
        position: Offset(140, 100),
        timeStamp: Duration(milliseconds: 410),
      ));

      expect(clicks, isEmpty);
      expect(controller.pointerCount, 0);
    });

    test('pointer movement beyond kTouchSlop cancels two-finger tap candidate', () {
      controller.handlePointerDown(const PointerDownEvent(
        pointer: 1,
        position: Offset(100, 100),
        timeStamp: Duration(milliseconds: 100),
      ));
      controller.handlePointerDown(const PointerDownEvent(
        pointer: 2,
        position: Offset(140, 100),
        timeStamp: Duration(milliseconds: 110),
      ));
      controller.handlePointerMove(const PointerMoveEvent(
        pointer: 1,
        position: Offset(100, 100 + kTouchSlop + 5),
        timeStamp: Duration(milliseconds: 140),
      ));
      controller.handlePointerUp(const PointerUpEvent(
        pointer: 1,
        position: Offset(100, 100 + kTouchSlop + 5),
        timeStamp: Duration(milliseconds: 180),
      ));
      controller.handlePointerUp(const PointerUpEvent(
        pointer: 2,
        position: Offset(140, 100),
        timeStamp: Duration(milliseconds: 190),
      ));

      expect(clicks, isEmpty);
    });

    test('three-finger touch cancels two-finger tap candidate', () {
      controller.handlePointerDown(const PointerDownEvent(
        pointer: 1,
        position: Offset(100, 100),
        timeStamp: Duration(milliseconds: 100),
      ));
      controller.handlePointerDown(const PointerDownEvent(
        pointer: 2,
        position: Offset(140, 100),
        timeStamp: Duration(milliseconds: 110),
      ));
      controller.handlePointerDown(const PointerDownEvent(
        pointer: 3,
        position: Offset(180, 100),
        timeStamp: Duration(milliseconds: 120),
      ));
      expect(controller.pointerCount, 3);

      controller.handlePointerUp(const PointerUpEvent(
        pointer: 1,
        position: Offset(100, 100),
        timeStamp: Duration(milliseconds: 160),
      ));
      controller.handlePointerUp(const PointerUpEvent(
        pointer: 2,
        position: Offset(140, 100),
        timeStamp: Duration(milliseconds: 170),
      ));
      controller.handlePointerUp(const PointerUpEvent(
        pointer: 3,
        position: Offset(180, 100),
        timeStamp: Duration(milliseconds: 180),
      ));

      expect(clicks, isEmpty);
      expect(controller.pointerCount, 0);
    });

    test('pointer cancel aborts two-finger tap and resets count', () {
      controller.handlePointerDown(const PointerDownEvent(
        pointer: 1,
        position: Offset(100, 100),
        timeStamp: Duration(milliseconds: 100),
      ));
      controller.handlePointerDown(const PointerDownEvent(
        pointer: 2,
        position: Offset(140, 100),
        timeStamp: Duration(milliseconds: 110),
      ));
      controller.handlePointerCancel(const PointerCancelEvent(
        pointer: 1,
        timeStamp: Duration(milliseconds: 140),
      ));
      controller.handlePointerUp(const PointerUpEvent(
        pointer: 2,
        position: Offset(140, 100),
        timeStamp: Duration(milliseconds: 150),
      ));

      expect(clicks, isEmpty);
      expect(controller.pointerCount, 0);
    });

    test('handlePanUpdate routes single-finger to move and two-finger to scroll', () {
      controller.handlePointerDown(const PointerDownEvent(
        pointer: 1,
        position: Offset(50, 50),
        timeStamp: Duration(milliseconds: 10),
      ));
      controller.handlePanUpdate(const Offset(12.5, -4.2));
      expect(moves, [
        {'dx': 12.5, 'dy': -4.2},
      ]);
      expect(scrolls, isEmpty);

      controller.handlePointerDown(const PointerDownEvent(
        pointer: 2,
        position: Offset(80, 50),
        timeStamp: Duration(milliseconds: 20),
      ));
      controller.handlePanUpdate(const Offset(3.4, -7.8));
      expect(scrolls, [
        {'dx': 3, 'dy': -8},
      ]);
    });

    test('direct-touch mode maps coordinates, ignores pillarbox bars, and clears ripple', () async {
      final rippleController = TrackpadGestureController(
        onMouseMove: (dx, dy) => moves.add({'dx': dx, 'dy': dy}),
        onMouseScroll: (dx, dy) => scrolls.add({'dx': dx, 'dy': dy}),
        onMouseClick: (button, {action = 'click'}) async {
          clicks.add({'button': button, 'action': action});
        },
        onDirectTap: (button, {required normalizedX, required normalizedY}) async {
          directTaps.add({
            'button': button,
            'normalizedX': normalizedX,
            'normalizedY': normalizedY,
          });
        },
        isInputBlocked: () => inputBlocked,
        getAspectRatio: () => aspectRatio,
        tapRippleDuration: const Duration(milliseconds: 30),
      );
      addTearDown(rippleController.dispose);

      rippleController.toggleDirectTouchMode();
      expect(rippleController.directTouchMode, isTrue);

      // Landscape 400x200 container with 1:1 image -> rendered image is [100..300] x [0..200].
      aspectRatio = 1.0;
      const container = Size(400, 200);

      // Tap inside left pillarbox bar -> ignored.
      await rippleController.handleDirectTapAt(const Offset(20, 100), container);
      expect(directTaps, isEmpty);
      expect(rippleController.tapRipplePosition, isNull);

      // Tap at exact center -> normalized (0.5, 0.5) and ripple set.
      await rippleController.handleDirectTapAt(const Offset(200, 100), container, button: 'right');
      expect(directTaps, hasLength(1));
      expect(directTaps.last['button'], 'right');
      expect(directTaps.last['normalizedX'], closeTo(0.5, 0.001));
      expect(directTaps.last['normalizedY'], closeTo(0.5, 0.001));
      expect(rippleController.tapRipplePosition, const Offset(200, 100));

      // Ripple clears after tapRippleDuration.
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(rippleController.tapRipplePosition, isNull);
    });

    test('direct-touch mode ignores taps when input is blocked and disables two-finger right click', () async {
      controller.setDirectTouchMode(true);
      inputBlocked = true;

      await controller.handleDirectTapAt(const Offset(100, 100), const Size(200, 200));
      expect(directTaps, isEmpty);
      expect(controller.tapRipplePosition, isNull);

      controller.handlePointerDown(const PointerDownEvent(
        pointer: 1,
        position: Offset(100, 100),
        timeStamp: Duration(milliseconds: 10),
      ));
      controller.handlePointerDown(const PointerDownEvent(
        pointer: 2,
        position: Offset(120, 100),
        timeStamp: Duration(milliseconds: 20),
      ));
      controller.handlePointerUp(const PointerUpEvent(
        pointer: 1,
        position: Offset(100, 100),
        timeStamp: Duration(milliseconds: 50),
      ));
      controller.handlePointerUp(const PointerUpEvent(
        pointer: 2,
        position: Offset(120, 100),
        timeStamp: Duration(milliseconds: 60),
      ));
      expect(clicks, isEmpty);
    });
  });
}
