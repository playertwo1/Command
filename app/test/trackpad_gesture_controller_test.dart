import 'dart:ui' show Size;
import 'package:command/src/desktop_stream/live_screen_viewport_controller.dart';
import 'package:command/src/remote_input/trackpad_gesture_controller.dart';
import 'package:command/src/remote_input/trackpad_settings.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
        onDirectTap:
            (button, {required normalizedX, required normalizedY}) async {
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

    test(
      'two-finger tap within 300ms triggers right click and suppresses next single tap',
      () {
        controller.handlePointerDown(
          const PointerDownEvent(
            pointer: 1,
            position: Offset(100, 100),
            timeStamp: Duration(milliseconds: 100),
          ),
        );
        controller.handlePointerDown(
          const PointerDownEvent(
            pointer: 2,
            position: Offset(140, 100),
            timeStamp: Duration(milliseconds: 120),
          ),
        );
        expect(controller.pointerCount, 2);

        controller.handlePointerUp(
          const PointerUpEvent(
            pointer: 1,
            position: Offset(100, 100),
            timeStamp: Duration(milliseconds: 220),
          ),
        );
        expect(controller.pointerCount, 1);
        expect(clicks, isEmpty);

        controller.handlePointerUp(
          const PointerUpEvent(
            pointer: 2,
            position: Offset(140, 100),
            timeStamp: Duration(milliseconds: 250),
          ),
        );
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
      },
    );

    test(
      'two-finger tap exceeding 300ms timeout does not trigger right click',
      () {
        controller.handlePointerDown(
          const PointerDownEvent(
            pointer: 1,
            position: Offset(100, 100),
            timeStamp: Duration(milliseconds: 100),
          ),
        );
        controller.handlePointerDown(
          const PointerDownEvent(
            pointer: 2,
            position: Offset(140, 100),
            timeStamp: Duration(milliseconds: 110),
          ),
        );
        controller.handlePointerUp(
          const PointerUpEvent(
            pointer: 1,
            position: Offset(100, 100),
            timeStamp: Duration(milliseconds: 405),
          ),
        );
        controller.handlePointerUp(
          const PointerUpEvent(
            pointer: 2,
            position: Offset(140, 100),
            timeStamp: Duration(milliseconds: 410),
          ),
        );

        expect(clicks, isEmpty);
        expect(controller.pointerCount, 0);
      },
    );

    test(
      'pointer movement beyond kTouchSlop cancels two-finger tap candidate',
      () {
        controller.handlePointerDown(
          const PointerDownEvent(
            pointer: 1,
            position: Offset(100, 100),
            timeStamp: Duration(milliseconds: 100),
          ),
        );
        controller.handlePointerDown(
          const PointerDownEvent(
            pointer: 2,
            position: Offset(140, 100),
            timeStamp: Duration(milliseconds: 110),
          ),
        );
        controller.handlePointerMove(
          const PointerMoveEvent(
            pointer: 1,
            position: Offset(100, 100 + kTouchSlop + 5),
            timeStamp: Duration(milliseconds: 140),
          ),
        );
        controller.handlePointerUp(
          const PointerUpEvent(
            pointer: 1,
            position: Offset(100, 100 + kTouchSlop + 5),
            timeStamp: Duration(milliseconds: 180),
          ),
        );
        controller.handlePointerUp(
          const PointerUpEvent(
            pointer: 2,
            position: Offset(140, 100),
            timeStamp: Duration(milliseconds: 190),
          ),
        );

        expect(clicks, isEmpty);
      },
    );

    test(
      'three-finger tap within 300ms triggers middle click and suppresses next single tap',
      () {
        controller.handlePointerDown(
          const PointerDownEvent(
            pointer: 1,
            position: Offset(100, 100),
            timeStamp: Duration(milliseconds: 100),
          ),
        );
        controller.handlePointerDown(
          const PointerDownEvent(
            pointer: 2,
            position: Offset(140, 100),
            timeStamp: Duration(milliseconds: 110),
          ),
        );
        controller.handlePointerDown(
          const PointerDownEvent(
            pointer: 3,
            position: Offset(180, 100),
            timeStamp: Duration(milliseconds: 120),
          ),
        );
        expect(controller.pointerCount, 3);

        controller.handlePointerUp(
          const PointerUpEvent(
            pointer: 1,
            position: Offset(100, 100),
            timeStamp: Duration(milliseconds: 160),
          ),
        );
        controller.handlePointerUp(
          const PointerUpEvent(
            pointer: 2,
            position: Offset(140, 100),
            timeStamp: Duration(milliseconds: 170),
          ),
        );
        expect(clicks, isEmpty);
        controller.handlePointerUp(
          const PointerUpEvent(
            pointer: 3,
            position: Offset(180, 100),
            timeStamp: Duration(milliseconds: 180),
          ),
        );

        expect(clicks, [
          {'button': 'middle', 'action': 'click'},
        ]);
        expect(controller.pointerCount, 0);

        // Follow-up single tap from GestureDetector must be suppressed once.
        controller.handleTrackpadTap();
        expect(clicks, hasLength(1));

        // Next independent single tap triggers left click.
        controller.handleTrackpadTap();
        expect(clicks, [
          {'button': 'middle', 'action': 'click'},
          {'button': 'left', 'action': 'click'},
        ]);
      },
    );

    test('four-finger touch cancels multi-finger tap candidate', () {
      for (var i = 1; i <= 4; i++) {
        controller.handlePointerDown(
          PointerDownEvent(
            pointer: i,
            position: Offset(60.0 * i, 100),
            timeStamp: Duration(milliseconds: 100 + i * 10),
          ),
        );
      }
      expect(controller.pointerCount, 4);

      for (var i = 1; i <= 4; i++) {
        controller.handlePointerUp(
          PointerUpEvent(
            pointer: i,
            position: Offset(60.0 * i, 100),
            timeStamp: Duration(milliseconds: 160 + i * 10),
          ),
        );
      }

      expect(clicks, isEmpty);
      expect(controller.pointerCount, 0);
    });

    test(
      'three-finger tap exceeding timeout or touch slop does not trigger middle click',
      () {
        // Exceeding timeout
        for (var i = 1; i <= 3; i++) {
          controller.handlePointerDown(
            PointerDownEvent(
              pointer: i,
              position: Offset(60.0 * i, 100),
              timeStamp: Duration(milliseconds: 100 + i * 10),
            ),
          );
        }
        for (var i = 1; i <= 3; i++) {
          controller.handlePointerUp(
            PointerUpEvent(
              pointer: i,
              position: Offset(60.0 * i, 100),
              timeStamp: Duration(milliseconds: 420 + i * 10),
            ),
          );
        }
        expect(clicks, isEmpty);

        // Moving beyond slop
        for (var i = 1; i <= 3; i++) {
          controller.handlePointerDown(
            PointerDownEvent(
              pointer: i,
              position: Offset(60.0 * i, 100),
              timeStamp: Duration(milliseconds: 500 + i * 10),
            ),
          );
        }
        controller.handlePointerMove(
          const PointerMoveEvent(
            pointer: 2,
            position: Offset(120, 100 + kTouchSlop + 5),
            timeStamp: Duration(milliseconds: 540),
          ),
        );
        for (var i = 1; i <= 3; i++) {
          controller.handlePointerUp(
            PointerUpEvent(
              pointer: i,
              position: Offset(60.0 * i, 100),
              timeStamp: Duration(milliseconds: 560 + i * 10),
            ),
          );
        }
        expect(clicks, isEmpty);
      },
    );

    test(
      'drag-lock sends left down on lock and left up on trackpad tap or mode switch',
      () async {
        expect(controller.isDragLocked, isFalse);

        await controller.toggleDragLock();
        expect(controller.isDragLocked, isTrue);
        expect(clicks, [
          {'button': 'left', 'action': 'down'},
        ]);

        // Tapping trackpad releases drag-lock instead of sending a normal left click.
        controller.handleTrackpadTap();
        expect(controller.isDragLocked, isFalse);
        expect(clicks, [
          {'button': 'left', 'action': 'down'},
          {'button': 'left', 'action': 'up'},
        ]);

        // Lock again, then switch to direct-touch mode -> releases drag-lock.
        await controller.setDragLock(true);
        expect(controller.isDragLocked, isTrue);
        controller.setDirectTouchMode(true);
        expect(controller.directTouchMode, isTrue);
        expect(controller.isDragLocked, isFalse);
        expect(clicks.last, {'button': 'left', 'action': 'up'});

        // Cannot engage drag-lock while in direct-touch mode or when input is blocked.
        await controller.toggleDragLock();
        expect(controller.isDragLocked, isFalse);
        controller.setDirectTouchMode(false);
        inputBlocked = true;
        await controller.toggleDragLock();
        expect(controller.isDragLocked, isFalse);
      },
    );

    test('pointer cancel aborts two-finger tap and resets count', () {
      controller.handlePointerDown(
        const PointerDownEvent(
          pointer: 1,
          position: Offset(100, 100),
          timeStamp: Duration(milliseconds: 100),
        ),
      );
      controller.handlePointerDown(
        const PointerDownEvent(
          pointer: 2,
          position: Offset(140, 100),
          timeStamp: Duration(milliseconds: 110),
        ),
      );
      controller.handlePointerCancel(
        const PointerCancelEvent(
          pointer: 1,
          timeStamp: Duration(milliseconds: 140),
        ),
      );
      controller.handlePointerUp(
        const PointerUpEvent(
          pointer: 2,
          position: Offset(140, 100),
          timeStamp: Duration(milliseconds: 150),
        ),
      );

      expect(clicks, isEmpty);
      expect(controller.pointerCount, 0);
    });

    test(
      'handlePanUpdate routes single-finger to move and two-finger to scroll',
      () {
        controller.handlePointerDown(
          const PointerDownEvent(
            pointer: 1,
            position: Offset(50, 50),
            timeStamp: Duration(milliseconds: 10),
          ),
        );
        controller.handlePanUpdate(const Offset(12.5, -4.2));
        expect(moves, [
          {'dx': 12.5, 'dy': -4.2},
        ]);
        expect(scrolls, isEmpty);

        controller.handlePointerDown(
          const PointerDownEvent(
            pointer: 2,
            position: Offset(80, 50),
            timeStamp: Duration(milliseconds: 20),
          ),
        );
        controller.handlePanUpdate(const Offset(3.4, -7.8));
        expect(scrolls, [
          {'dx': 3, 'dy': -8},
        ]);
      },
    );

    test(
      'direct-touch mode maps coordinates, ignores pillarbox bars, and clears ripple',
      () async {
        final rippleController = TrackpadGestureController(
          onMouseMove: (dx, dy) => moves.add({'dx': dx, 'dy': dy}),
          onMouseScroll: (dx, dy) => scrolls.add({'dx': dx, 'dy': dy}),
          onMouseClick: (button, {action = 'click'}) async {
            clicks.add({'button': button, 'action': action});
          },
          onDirectTap:
              (button, {required normalizedX, required normalizedY}) async {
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
        await rippleController.handleDirectTapAt(
          const Offset(20, 100),
          container,
        );
        expect(directTaps, isEmpty);
        expect(rippleController.tapRipplePosition, isNull);

        // Tap at exact center -> normalized (0.5, 0.5) and ripple set.
        await rippleController.handleDirectTapAt(
          const Offset(200, 100),
          container,
          button: 'right',
        );
        expect(directTaps, hasLength(1));
        expect(directTaps.last['button'], 'right');
        expect(directTaps.last['normalizedX'], closeTo(0.5, 0.001));
        expect(directTaps.last['normalizedY'], closeTo(0.5, 0.001));
        expect(rippleController.tapRipplePosition, const Offset(200, 100));

        // Ripple clears after tapRippleDuration.
        await Future<void>.delayed(const Duration(milliseconds: 60));
        expect(rippleController.tapRipplePosition, isNull);
      },
    );

    test(
      'direct-touch mode ignores taps when input is blocked and disables two-finger right click',
      () async {
        controller.setDirectTouchMode(true);
        inputBlocked = true;

        await controller.handleDirectTapAt(
          const Offset(100, 100),
          const Size(200, 200),
        );
        expect(directTaps, isEmpty);
        expect(controller.tapRipplePosition, isNull);

        controller.handlePointerDown(
          const PointerDownEvent(
            pointer: 1,
            position: Offset(100, 100),
            timeStamp: Duration(milliseconds: 10),
          ),
        );
        controller.handlePointerDown(
          const PointerDownEvent(
            pointer: 2,
            position: Offset(120, 100),
            timeStamp: Duration(milliseconds: 20),
          ),
        );
        controller.handlePointerUp(
          const PointerUpEvent(
            pointer: 1,
            position: Offset(100, 100),
            timeStamp: Duration(milliseconds: 50),
          ),
        );
        controller.handlePointerUp(
          const PointerUpEvent(
            pointer: 2,
            position: Offset(120, 100),
            timeStamp: Duration(milliseconds: 60),
          ),
        );
        expect(clicks, isEmpty);
      },
    );

    test(
      'two-finger pinch in Trackpad mode zooms viewport without emitting clicks or scrolls',
      () {
        final viewport = LiveScreenViewportController();
        addTearDown(viewport.dispose);
        viewport.syncLayout(
          viewportSize: const Size(400, 200),
          aspectRatio: 2.0,
        );

        final zoomController = TrackpadGestureController(
          onMouseMove: (dx, dy) => moves.add({'dx': dx, 'dy': dy}),
          onMouseScroll: (dx, dy) => scrolls.add({'dx': dx, 'dy': dy}),
          onMouseClick: (button, {action = 'click'}) async {
            clicks.add({'button': button, 'action': action});
          },
          onDirectTap:
              (button, {required normalizedX, required normalizedY}) async {
                directTaps.add({
                  'button': button,
                  'normalizedX': normalizedX,
                  'normalizedY': normalizedY,
                });
              },
          isInputBlocked: () => inputBlocked,
          getAspectRatio: () => 2.0,
          viewportController: viewport,
        );
        addTearDown(zoomController.dispose);

        zoomController.handlePointerDown(
          const PointerDownEvent(
            pointer: 1,
            position: Offset(170, 100),
            timeStamp: Duration(milliseconds: 10),
          ),
        );
        zoomController.handlePointerDown(
          const PointerDownEvent(
            pointer: 2,
            position: Offset(230, 100),
            timeStamp: Duration(milliseconds: 15),
          ),
        );
        zoomController.handleScaleStart(
          ScaleStartDetails(
            focalPoint: const Offset(200, 100),
            localFocalPoint: const Offset(200, 100),
            pointerCount: 2,
          ),
        );

        zoomController.handlePointerMove(
          const PointerMoveEvent(
            pointer: 1,
            position: Offset(140, 100),
            timeStamp: Duration(milliseconds: 30),
          ),
        );
        zoomController.handleScaleUpdate(
          ScaleUpdateDetails(
            focalPoint: const Offset(185, 100),
            localFocalPoint: const Offset(185, 100),
            focalPointDelta: const Offset(-15, 0),
            scale: 1.5,
            pointerCount: 2,
          ),
        );

        zoomController.handlePointerMove(
          const PointerMoveEvent(
            pointer: 2,
            position: Offset(260, 100),
            timeStamp: Duration(milliseconds: 35),
          ),
        );
        zoomController.handleScaleUpdate(
          ScaleUpdateDetails(
            focalPoint: const Offset(200, 100),
            localFocalPoint: const Offset(200, 100),
            focalPointDelta: const Offset(15, 0),
            scale: 2.0,
            pointerCount: 2,
          ),
        );

        zoomController.handleScaleEnd(ScaleEndDetails(pointerCount: 0));
        zoomController.handlePointerUp(
          const PointerUpEvent(
            pointer: 1,
            position: Offset(140, 100),
            timeStamp: Duration(milliseconds: 50),
          ),
        );
        zoomController.handlePointerUp(
          const PointerUpEvent(
            pointer: 2,
            position: Offset(260, 100),
            timeStamp: Duration(milliseconds: 55),
          ),
        );

        // Stray tap immediately after pinch is suppressed.
        zoomController.handleTrackpadTap();

        expect(viewport.scale, closeTo(2.0, 0.01));
        expect(viewport.isZoomed, isTrue);
        expect(scrolls, isEmpty);
        expect(moves, isEmpty);
        expect(clicks, isEmpty);
      },
    );

    test(
      'two-finger parallel drag in Trackpad mode scrolls without zooming even when zoomed',
      () {
        final viewport = LiveScreenViewportController();
        addTearDown(viewport.dispose);
        viewport.syncLayout(
          viewportSize: const Size(400, 200),
          aspectRatio: 2.0,
        );
        viewport.setScaleAt(scale: 2.0, focalPoint: const Offset(200, 100));

        final scrollController = TrackpadGestureController(
          onMouseMove: (dx, dy) => moves.add({'dx': dx, 'dy': dy}),
          onMouseScroll: (dx, dy) => scrolls.add({'dx': dx, 'dy': dy}),
          onMouseClick: (button, {action = 'click'}) async {
            clicks.add({'button': button, 'action': action});
          },
          onDirectTap:
              (button, {required normalizedX, required normalizedY}) async {},
          isInputBlocked: () => false,
          getAspectRatio: () => 2.0,
          viewportController: viewport,
        );
        addTearDown(scrollController.dispose);

        scrollController.handlePointerDown(
          const PointerDownEvent(
            pointer: 1,
            position: Offset(180, 100),
            timeStamp: Duration(milliseconds: 10),
          ),
        );
        scrollController.handlePointerDown(
          const PointerDownEvent(
            pointer: 2,
            position: Offset(220, 100),
            timeStamp: Duration(milliseconds: 15),
          ),
        );
        scrollController.handleScaleStart(
          ScaleStartDetails(
            focalPoint: const Offset(200, 100),
            localFocalPoint: const Offset(200, 100),
            pointerCount: 2,
          ),
        );

        // Finger 1 moves first, then finger 2 moves identically in parallel.
        scrollController.handlePointerMove(
          const PointerMoveEvent(
            pointer: 1,
            position: Offset(180, 140),
            timeStamp: Duration(milliseconds: 30),
          ),
        );
        scrollController.handleScaleUpdate(
          ScaleUpdateDetails(
            focalPoint: const Offset(200, 120),
            localFocalPoint: const Offset(200, 120),
            focalPointDelta: const Offset(0, 20),
            scale: 1.414,
            pointerCount: 2,
          ),
        );

        scrollController.handlePointerMove(
          const PointerMoveEvent(
            pointer: 2,
            position: Offset(220, 140),
            timeStamp: Duration(milliseconds: 35),
          ),
        );
        scrollController.handleScaleUpdate(
          ScaleUpdateDetails(
            focalPoint: const Offset(200, 140),
            localFocalPoint: const Offset(200, 140),
            focalPointDelta: const Offset(0, 20),
            scale: 1.0,
            pointerCount: 2,
          ),
        );

        scrollController.handleScaleEnd(ScaleEndDetails(pointerCount: 0));
        scrollController.handlePointerUp(
          const PointerUpEvent(
            pointer: 1,
            position: Offset(180, 140),
            timeStamp: Duration(milliseconds: 50),
          ),
        );
        scrollController.handlePointerUp(
          const PointerUpEvent(
            pointer: 2,
            position: Offset(220, 140),
            timeStamp: Duration(milliseconds: 55),
          ),
        );

        expect(scrolls, isNotEmpty);
        expect(scrolls.first['dy'], equals(40));
        expect(viewport.scale, closeTo(2.0, 0.001));
        expect(clicks, isEmpty);
      },
    );

    test(
      'direct-touch tap while zoomed inverts coordinates and keeps screen ripple position',
      () async {
        final viewport = LiveScreenViewportController();
        addTearDown(viewport.dispose);
        viewport.syncLayout(
          viewportSize: const Size(400, 200),
          aspectRatio: 2.0,
        );
        viewport.setScaleAt(scale: 2.0, focalPoint: const Offset(200, 100));

        final zoomedController = TrackpadGestureController(
          onMouseMove: (dx, dy) => moves.add({'dx': dx, 'dy': dy}),
          onMouseScroll: (dx, dy) => scrolls.add({'dx': dx, 'dy': dy}),
          onMouseClick: (button, {action = 'click'}) async {},
          onDirectTap:
              (button, {required normalizedX, required normalizedY}) async {
                directTaps.add({
                  'button': button,
                  'normalizedX': normalizedX,
                  'normalizedY': normalizedY,
                });
              },
          isInputBlocked: () => false,
          getAspectRatio: () => 2.0,
          viewportController: viewport,
          initialDirectTouchMode: true,
        );
        addTearDown(zoomedController.dispose);

        // Screen (0, 0) at 2x zoom centered on (200, 100) maps to unzoomed (100, 50) -> (0.25, 0.25).
        await zoomedController.handleDirectTapAt(
          Offset.zero,
          const Size(400, 200),
        );
        expect(directTaps, hasLength(1));
        expect(directTaps.last['normalizedX'], closeTo(0.25, 0.001));
        expect(directTaps.last['normalizedY'], closeTo(0.25, 0.001));
        expect(zoomedController.tapRipplePosition, Offset.zero);
      },
    );

    test(
      'setSettings scales single-finger moves in handlePanUpdate and handleScaleUpdate and notifies listeners',
      () {
        var notifications = 0;
        controller.addListener(() => notifications++);

        expect(controller.settings, TrackpadSettings.defaults);

        controller.setSettings(const TrackpadSettings(pointerSensitivity: 2.0));
        expect(notifications, 1);
        expect(controller.settings.pointerSensitivity, 2.0);

        // Setting identical values is a no-op.
        controller.setSettings(const TrackpadSettings(pointerSensitivity: 2.0));
        expect(notifications, 1);

        // handlePanUpdate single-finger move.
        controller.handlePointerDown(
          const PointerDownEvent(
            pointer: 1,
            position: Offset(50, 50),
            timeStamp: Duration(milliseconds: 10),
          ),
        );
        controller.handlePanUpdate(const Offset(10.0, -3.5));
        expect(moves, [
          {'dx': 20.0, 'dy': -7.0},
        ]);

        // handleScaleUpdate single-finger move.
        controller.handleScaleUpdate(
          ScaleUpdateDetails(
            focalPoint: const Offset(60, 40),
            localFocalPoint: const Offset(60, 40),
            focalPointDelta: const Offset(-4.0, 2.5),
            scale: 1.0,
            pointerCount: 1,
          ),
        );
        expect(moves.last, {'dx': -8.0, 'dy': 5.0});
      },
    );

    test(
      'scroll speed scaling, fractional remainder accumulation, and scroll inversion work across updates',
      () {
        controller.settings = const TrackpadSettings(
          scrollSpeed: 0.25,
          invertScroll: false,
        );

        controller.handlePointerDown(
          const PointerDownEvent(
            pointer: 1,
            position: Offset(100, 100),
            timeStamp: Duration(milliseconds: 10),
          ),
        );
        controller.handlePointerDown(
          const PointerDownEvent(
            pointer: 2,
            position: Offset(140, 100),
            timeStamp: Duration(milliseconds: 15),
          ),
        );

        // Four small updates of dy=1.0 at 0.25x accumulate to total dy=1.
        for (var i = 0; i < 4; i++) {
          controller.handlePanUpdate(const Offset(0.0, 1.0));
        }
        final totalDy = scrolls.fold<int>(0, (sum, e) => sum + e['dy']!);
        expect(totalDy, 1);

        // Invert scroll flips sign of both dx and dy.
        scrolls.clear();
        controller.setSettings(
          const TrackpadSettings(scrollSpeed: 2.0, invertScroll: true),
        );
        controller.handlePanUpdate(const Offset(3.0, -4.0));
        expect(scrolls, [
          {'dx': -6, 'dy': 8},
        ]);
      },
    );

    test('two-finger scale scroll applies scrollSpeed and invertScroll', () {
      controller.setSettings(
        const TrackpadSettings(scrollSpeed: 1.5, invertScroll: true),
      );

      controller.handlePointerDown(
        const PointerDownEvent(
          pointer: 1,
          position: Offset(180, 100),
          timeStamp: Duration(milliseconds: 10),
        ),
      );
      controller.handlePointerDown(
        const PointerDownEvent(
          pointer: 2,
          position: Offset(220, 100),
          timeStamp: Duration(milliseconds: 15),
        ),
      );
      controller.handleScaleStart(
        ScaleStartDetails(
          focalPoint: const Offset(200, 100),
          localFocalPoint: const Offset(200, 100),
          pointerCount: 2,
        ),
      );

      controller.handlePointerMove(
        const PointerMoveEvent(
          pointer: 1,
          position: Offset(180, 120),
          timeStamp: Duration(milliseconds: 25),
        ),
      );
      controller.handleScaleUpdate(
        ScaleUpdateDetails(
          focalPoint: const Offset(200, 110),
          localFocalPoint: const Offset(200, 110),
          focalPointDelta: const Offset(0, 10),
          scale: 1.0,
          pointerCount: 2,
        ),
      );

      controller.handlePointerMove(
        const PointerMoveEvent(
          pointer: 2,
          position: Offset(220, 120),
          timeStamp: Duration(milliseconds: 30),
        ),
      );
      controller.handleScaleUpdate(
        ScaleUpdateDetails(
          focalPoint: const Offset(200, 120),
          localFocalPoint: const Offset(200, 120),
          focalPointDelta: const Offset(0, 10),
          scale: 1.0,
          pointerCount: 2,
        ),
      );

      // Pending delta = (0, 20), scaled by -1.5 => (0, -30).
      expect(scrolls, [
        {'dx': 0, 'dy': -30},
      ]);

      // Subsequent scroll update in locked scroll mode also scales & inverts.
      controller.handleScaleUpdate(
        ScaleUpdateDetails(
          focalPoint: const Offset(200, 130),
          localFocalPoint: const Offset(200, 130),
          focalPointDelta: const Offset(2, 10),
          scale: 1.0,
          pointerCount: 2,
        ),
      );
      expect(scrolls.last, {'dx': -3, 'dy': -15});
    });

    test(
      'fractional scroll remainder resets when pointerCount drops below 2 or settings change',
      () {
        controller.setSettings(const TrackpadSettings(scrollSpeed: 0.4));

        // Gesture 1: accumulate 0.4 remainder (below 0.5 rounding threshold -> not emitted).
        controller.handlePointerDown(
          const PointerDownEvent(
            pointer: 1,
            position: Offset(100, 100),
            timeStamp: Duration(milliseconds: 10),
          ),
        );
        controller.handlePointerDown(
          const PointerDownEvent(
            pointer: 2,
            position: Offset(140, 100),
            timeStamp: Duration(milliseconds: 15),
          ),
        );
        controller.handlePanUpdate(const Offset(0.0, 1.0));
        expect(scrolls, isEmpty);

        // Lift one finger -> pointerCount drops below 2, remainder must reset.
        controller.handlePointerUp(
          const PointerUpEvent(
            pointer: 2,
            position: Offset(140, 100),
            timeStamp: Duration(milliseconds: 30),
          ),
        );
        expect(controller.pointerCount, 1);

        // Put second finger back down and send another 0.4 -> should NOT emit 1 (0.4 + 0.4 = 0.8 would have rounded to 1).
        controller.handlePointerDown(
          const PointerDownEvent(
            pointer: 3,
            position: Offset(140, 100),
            timeStamp: Duration(milliseconds: 40),
          ),
        );
        controller.handlePanUpdate(const Offset(0.0, 1.0));
        expect(scrolls, isEmpty);

        // Changing settings also resets remainder so next 0.4 does not combine with previous 0.4.
        controller.setSettings(const TrackpadSettings(scrollSpeed: 0.45));
        controller.handlePanUpdate(const Offset(0.0, 1.0));
        expect(scrolls, isEmpty);
      },
    );
  });

  group('TrackpadSettings & TrackpadSettingsStore', () {
    test(
      'sanitizes out-of-range, NaN, and infinite values to valid bounds',
      () {
        final low = TrackpadSettings.sanitized(
          pointerSensitivity: 0.01,
          scrollSpeed: -5.0,
          invertScroll: true,
        );
        expect(low.pointerSensitivity, TrackpadSettings.minPointerSensitivity);
        expect(low.scrollSpeed, TrackpadSettings.minScrollSpeed);
        expect(low.invertScroll, isTrue);

        final high = TrackpadSettings.sanitized(
          pointerSensitivity: 10.0,
          scrollSpeed: 99.0,
        );
        expect(high.pointerSensitivity, TrackpadSettings.maxPointerSensitivity);
        expect(high.scrollSpeed, TrackpadSettings.maxScrollSpeed);

        final invalid = TrackpadSettings.sanitized(
          pointerSensitivity: double.nan,
          scrollSpeed: double.infinity,
        );
        expect(
          invalid.pointerSensitivity,
          TrackpadSettings.defaultPointerSensitivity,
        );
        expect(invalid.scrollSpeed, TrackpadSettings.defaultScrollSpeed);

        final negInf = TrackpadSettings.sanitized(
          pointerSensitivity: double.negativeInfinity,
          scrollSpeed: double.nan,
        );
        expect(negInf, TrackpadSettings.defaults);
        expect(negInf.isDefault, isTrue);
      },
    );

    test(
      'persists, loads, clamps, and resets settings via SharedPreferences',
      () async {
        SharedPreferences.setMockInitialValues({});
        const store = TrackpadSettingsStore();

        expect(await store.load(), TrackpadSettings.defaults);

        const custom = TrackpadSettings(
          pointerSensitivity: 2.25,
          scrollSpeed: 0.5,
          invertScroll: true,
        );
        await store.save(custom);
        expect(await store.load(), custom);

        // Out-of-range and NaN values already in prefs are clamped on load.
        SharedPreferences.setMockInitialValues({
          TrackpadSettingsStore.pointerSensitivityKey: 9.5,
          TrackpadSettingsStore.scrollSpeedKey: double.nan,
          TrackpadSettingsStore.invertScrollKey: true,
        });
        final clamped = await store.load();
        expect(
          clamped.pointerSensitivity,
          TrackpadSettings.maxPointerSensitivity,
        );
        expect(clamped.scrollSpeed, TrackpadSettings.defaultScrollSpeed);
        expect(clamped.invertScroll, isTrue);

        final afterReset = await store.reset();
        expect(afterReset, TrackpadSettings.defaults);
        expect(await store.load(), TrackpadSettings.defaults);
      },
    );
  });
}
