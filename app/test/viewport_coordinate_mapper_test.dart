import 'dart:ui';

import 'package:command/src/remote_input/viewport_coordinate_mapper.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ViewportCoordinateMapper (U3)', () {
    test('maps center and corners accurately and rejects letterbox margins', () {
      // Viewport 400x400 displaying 16:9 (1600x900) => drawn height 225, top margin 87.5
      const mapper = ViewportCoordinateMapper(
        viewportSize: Size(400, 400),
        frameSize: Size(1600, 900),
      );

      final rect = mapper.containedFrameRect;
      expect(rect.left, closeTo(0, 0.01));
      expect(rect.top, closeTo(87.5, 0.01));
      expect(rect.width, closeTo(400, 0.01));
      expect(rect.height, closeTo(225, 0.01));

      // Center tap => (0.5, 0.5)
      final center = mapper.mapTapToNormalized(const Offset(200, 200));
      expect(center, isNotNull);
      expect(center!.dx, closeTo(0.5, 0.001));
      expect(center.dy, closeTo(0.5, 0.001));

      // Top margin tap => rejected
      expect(mapper.mapTapToNormalized(const Offset(200, 20)), isNull);
      // Bottom margin tap => rejected
      expect(mapper.mapTapToNormalized(const Offset(200, 380)), isNull);
    });

    test('applies zoom and pan consistently', () {
      const mapper = ViewportCoordinateMapper(
        viewportSize: Size(400, 200),
        frameSize: Size(1920, 960), // fills exact viewport
        zoom: 2.0,
        panOffset: Offset(50, 0),
      );

      // Center shifted right by pan 50 => maps back to (0.5, 0.5)
      final mapped = mapper.mapTapToNormalized(const Offset(250, 100));
      expect(mapped, isNotNull);
      expect(mapped!.dx, closeTo(0.5, 0.001));
      expect(mapped.dy, closeTo(0.5, 0.001));
    });

    test('invalidates tap when generation changes (monitor/DPI/rotation)', () {
      const mapper = ViewportCoordinateMapper(
        viewportSize: Size(400, 200),
        frameSize: Size(1920, 960),
        generation: 3,
      );

      expect(mapper.mapTapToNormalized(const Offset(200, 100), expectedGeneration: 2), isNull);
      expect(mapper.mapTapToNormalized(const Offset(200, 100), expectedGeneration: 3), isNotNull);
    });

    test('maps negative monitor origin pixels properly', () {
      const leftMonitor = RemoteMonitorBounds(
        index: 1,
        deviceName: r'\\.\DISPLAY2',
        x: -1920,
        y: 0,
        width: 1920,
        height: 1080,
        isPrimary: false,
        scaleFactor: 1.5,
      );

      final topLeft = leftMonitor.toPhysicalPixel(0, 0);
      final bottomRight = leftMonitor.toPhysicalPixel(1, 1);
      expect(topLeft, const Offset(-1920, 0));
      expect(bottomRight, const Offset(-1, 1079));
    });

    test('splits large relative deltas without losing total distance', () {
      final steps = ViewportCoordinateMapper.splitRelativeDelta(2500, -1200);
      final sumX = steps.fold<double>(0, (acc, e) => acc + e.dx);
      final sumY = steps.fold<double>(0, (acc, e) => acc + e.dy);
      expect(sumX, closeTo(2500, 0.001));
      expect(sumY, closeTo(-1200, 0.001));
      expect(steps.every((e) => e.dx.abs() <= 1000 && e.dy.abs() <= 1000), isTrue);
    });
  });
}
