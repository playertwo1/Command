import 'dart:async';

import 'package:command/src/remote_input/presenter_gyro_controller.dart';
import 'package:command/src/remote_input/trackpad_settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sensors_plus/sensors_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('PresenterGyroController.computeCursorDelta', () {
    test('applies deadband threshold to suppress hand tremor', () {
      final delta = PresenterGyroController.computeCursorDelta(
        x: 0.05,
        y: 0.03,
        z: 0.03,
        dtSeconds: 0.02,
      );

      expect(delta.dx, 0.0);
      expect(delta.dy, 0.0);
    });

    test('converts yaw and pitch angular velocity into cursor deltas', () {
      final delta = PresenterGyroController.computeCursorDelta(
        x: -0.5, // pitching down -> positive dy
        y: -0.4,
        z: -0.2, // turning right -> positive dx
        dtSeconds: 0.02,
        sensitivity: 500.0,
      );

      expect(delta.dx, closeTo(6.0, 0.001));
      expect(delta.dy, closeTo(5.0, 0.001));
    });

    test(
      'clamps extreme angular velocity deltas strictly within [-1000, 1000]',
      () {
        final positiveExtreme = PresenterGyroController.computeCursorDelta(
          x: -500.0,
          y: -500.0,
          z: -500.0,
          dtSeconds: 0.1,
          sensitivity: 1000.0,
        );
        expect(positiveExtreme.dx, 1000.0);
        expect(positiveExtreme.dy, 1000.0);

        final negativeExtreme = PresenterGyroController.computeCursorDelta(
          x: 500.0,
          y: 500.0,
          z: 500.0,
          dtSeconds: 0.1,
          sensitivity: 1000.0,
        );
        expect(negativeExtreme.dx, -1000.0);
        expect(negativeExtreme.dy, -1000.0);
      },
    );

    test('rejects NaN and infinite values safely', () {
      final nanDelta = PresenterGyroController.computeCursorDelta(
        x: double.nan,
        y: 1.0,
        z: 1.0,
        dtSeconds: 0.02,
      );
      expect(nanDelta.dx, 0.0);
      expect(nanDelta.dy, 0.0);

      final infDelta = PresenterGyroController.computeCursorDelta(
        x: 1.0,
        y: double.infinity,
        z: 0.0,
        dtSeconds: 0.02,
      );
      expect(infDelta.dx, 0.0);
      expect(infDelta.dy, 0.0);
    });
  });

  group('PresenterGyroController streaming and availability', () {
    test(
      'streams moves while pointing and cancels subscription on release',
      () async {
        final moves = <({double dx, double dy})>[];
        final streamController = StreamController<GyroscopeEvent>();
        addTearDown(streamController.close);

        final controller = PresenterGyroController(
          onMove: (dx, dy) => moves.add((dx: dx, dy: dy)),
          isInputBlocked: () => false,
          gyroStreamFactory: () => streamController.stream,
          initialAvailability: true,
        );
        addTearDown(controller.dispose);

        expect(controller.isAvailable, isTrue);
        expect(controller.isPointing, isFalse);

        controller.startPointing();
        expect(controller.isPointing, isTrue);
        expect(streamController.hasListener, isTrue);

        final t0 = DateTime(2026, 12, 19, 10, 0, 0);
        streamController.add(GyroscopeEvent(-0.5, -0.5, 0.0, t0));
        streamController.add(
          GyroscopeEvent(
            0.01,
            0.01,
            0.0,
            t0.add(const Duration(milliseconds: 20)),
          ),
        ); // below deadband -> ignored
        streamController.add(
          GyroscopeEvent(
            -200.0,
            200.0,
            0.0,
            t0.add(const Duration(milliseconds: 40)),
          ),
        );
        await Future<void>.delayed(Duration.zero);

        expect(moves, hasLength(2));
        expect(moves[0].dx, greaterThan(0));
        expect(moves[0].dy, greaterThan(0));
        expect(moves[1].dx, -1000.0);
        expect(moves[1].dy, 1000.0);

        controller.stopPointing();
        await Future<void>.delayed(Duration.zero);
        expect(controller.isPointing, isFalse);
        expect(streamController.hasListener, isFalse);
      },
    );

    test(
      'hides availability cleanly when hardware probe reports no gyroscope',
      () async {
        final controller = PresenterGyroController(
          onMove: (_, __) {},
          isInputBlocked: () => false,
          checkHardwareGyroscope: () async => false,
          initialAvailability: true,
        );
        addTearDown(controller.dispose);

        await controller.probeAvailability();
        expect(controller.isAvailable, isFalse);

        controller.startPointing();
        expect(controller.isPointing, isFalse);
      },
    );

    test(
      'gracefully disables gyroscope when sensor stream throws error',
      () async {
        final streamController = StreamController<GyroscopeEvent>();
        addTearDown(streamController.close);

        final controller = PresenterGyroController(
          onMove: (_, __) {},
          isInputBlocked: () => false,
          gyroStreamFactory: () => streamController.stream,
          initialAvailability: true,
        );
        addTearDown(controller.dispose);

        controller.startPointing();
        expect(controller.isPointing, isTrue);

        streamController.addError(UnsupportedError('No gyroscope sensor'));
        await Future<void>.delayed(Duration.zero);

        expect(controller.isAvailable, isFalse);
        expect(controller.isPointing, isFalse);
      },
    );

    test('stops pointing when input becomes blocked', () async {
      var blocked = false;
      final moves = <({double dx, double dy})>[];
      final streamController = StreamController<GyroscopeEvent>();
      addTearDown(streamController.close);

      final controller = PresenterGyroController(
        onMove: (dx, dy) => moves.add((dx: dx, dy: dy)),
        isInputBlocked: () => blocked,
        gyroStreamFactory: () => streamController.stream,
        initialAvailability: true,
      );
      addTearDown(controller.dispose);

      controller.startPointing();
      blocked = true;
      streamController.add(GyroscopeEvent(-1.0, -1.0, 0.0, DateTime(2026)));
      await Future<void>.delayed(Duration.zero);

      expect(moves, isEmpty);
      expect(controller.isPointing, isFalse);
    });

    test(
      'setMotionEnabled(false) stops active stream and refuses startPointing until re-enabled',
      () async {
        final moves = <({double dx, double dy})>[];
        var factoryCalls = 0;
        StreamController<GyroscopeEvent> activeStream =
            StreamController<GyroscopeEvent>();
        addTearDown(() => activeStream.close());

        final controller = PresenterGyroController(
          onMove: (dx, dy) => moves.add((dx: dx, dy: dy)),
          isInputBlocked: () => false,
          gyroStreamFactory: () {
            factoryCalls++;
            return activeStream.stream;
          },
          initialAvailability: true,
        );
        addTearDown(controller.dispose);

        expect(controller.isMotionEnabled, isTrue);

        controller.startPointing();
        expect(controller.isPointing, isTrue);
        expect(activeStream.hasListener, isTrue);
        expect(factoryCalls, 1);

        // Disabling motion cancels active stream immediately.
        controller.setMotionEnabled(false);
        await Future<void>.delayed(Duration.zero);
        expect(controller.isMotionEnabled, isFalse);
        expect(controller.isPointing, isFalse);
        expect(activeStream.hasListener, isFalse);

        // startPointing is refused while motion is disabled.
        controller.startPointing();
        expect(controller.isPointing, isFalse);
        expect(factoryCalls, 1);

        // Re-enabling motion allows startPointing again.
        activeStream = StreamController<GyroscopeEvent>();
        addTearDown(() => activeStream.close());
        controller.setMotionEnabled(true);
        controller.startPointing();
        expect(controller.isPointing, isTrue);
        expect(factoryCalls, 2);
        expect(moves, isEmpty);
      },
    );

    test(
      'setSensitivity updates sensitivity and ignores invalid values',
      () async {
        final moves = <({double dx, double dy})>[];
        final streamController = StreamController<GyroscopeEvent>();
        addTearDown(streamController.close);

        final controller = PresenterGyroController(
          onMove: (dx, dy) => moves.add((dx: dx, dy: dy)),
          isInputBlocked: () => false,
          gyroStreamFactory: () => streamController.stream,
          initialAvailability: true,
          sensitivity: 600.0,
        );
        addTearDown(controller.dispose);

        controller.setSensitivity(double.nan);
        controller.setSensitivity(double.infinity);
        controller.setSensitivity(0.0);
        controller.setSensitivity(-50.0);
        expect(controller.sensitivity, 600.0);

        controller.setSensitivity(1200.0);
        expect(controller.sensitivity, 1200.0);

        controller.startPointing();
        final t0 = DateTime(2026, 12, 19, 10, 0, 0);
        streamController.add(GyroscopeEvent(-0.5, -0.5, 0.0, t0));
        await Future<void>.delayed(Duration.zero);

        expect(moves, hasLength(1));
        expect(moves.single.dx, closeTo(12.0, 0.01));
        expect(moves.single.dy, closeTo(12.0, 0.01));
      },
    );
  });

  group('TrackpadSettingsStore air-mouse preferences', () {
    test('loads, saves, clamps, and resets gyro air-mouse settings', () async {
      SharedPreferences.setMockInitialValues({});
      const store = TrackpadSettingsStore();

      final initial = await store.load();
      expect(initial.gyroMouseEnabled, isFalse);
      expect(initial.gyroSensitivity, 1.0);
      expect(initial.isDefault, isTrue);

      final saved = await store.save(
        const TrackpadSettings(
          gyroMouseEnabled: true,
          gyroSensitivity: 9.0, // clamped to 3.0
        ),
      );
      expect(saved.gyroMouseEnabled, isTrue);
      expect(saved.gyroSensitivity, TrackpadSettings.maxGyroSensitivity);
      expect(saved.isDefault, isFalse);

      final reloaded = await store.load();
      expect(reloaded.gyroMouseEnabled, isTrue);
      expect(reloaded.gyroSensitivity, TrackpadSettings.maxGyroSensitivity);

      final reset = await store.reset();
      expect(reset, TrackpadSettings.defaults);
      final afterReset = await store.load();
      expect(afterReset.gyroMouseEnabled, isFalse);
      expect(afterReset.gyroSensitivity, 1.0);
    });
  });
}
