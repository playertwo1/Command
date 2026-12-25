import 'package:command/src/desktop_stream/live_screen_viewport_controller.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('LiveScreenViewportController', () {
    test('clamps scale between 1.0 and 6.0 and tracks isZoomed threshold', () {
      final controller = LiveScreenViewportController();
      addTearDown(controller.dispose);

      controller.syncLayout(
        viewportSize: const Size(400, 200),
        aspectRatio: 2.0,
      );

      expect(controller.scale, closeTo(1.0, 1e-6));
      expect(controller.isZoomed, isFalse);

      // Below minScale snaps to 1.0 identity.
      controller.setScaleAt(scale: 0.4, focalPoint: const Offset(200, 100));
      expect(controller.scale, closeTo(1.0, 1e-6));
      expect(controller.translation, Offset.zero);
      expect(controller.isZoomed, isFalse);

      // Above maxScale clamps to 6.0.
      controller.setScaleAt(scale: 12.0, focalPoint: const Offset(200, 100));
      expect(
        controller.scale,
        closeTo(LiveScreenViewportController.maxScale, 1e-6),
      );
      expect(controller.isZoomed, isTrue);

      // Reset restores 1.0 identity.
      controller.reset();
      expect(controller.scale, closeTo(1.0, 1e-6));
      expect(controller.translation, Offset.zero);
      expect(controller.isZoomed, isFalse);
    });

    test('focal-point zoom keeps the focal content point stationary', () {
      final controller = LiveScreenViewportController();
      addTearDown(controller.dispose);

      controller.syncLayout(
        viewportSize: const Size(400, 200),
        aspectRatio: 2.0,
      );

      const focal = Offset(100, 50);
      controller.beginGesture(focal);
      controller.updateGesture(scale: 2.0, focalPoint: focal);

      expect(controller.scale, closeTo(2.0, 1e-6));
      // Content point (100, 50) transformed by matrix should stay at (100, 50).
      final mapped = MatrixUtils.transformPoint(controller.transform, focal);
      expect(mapped.dx, closeTo(focal.dx, 1e-3));
      expect(mapped.dy, closeTo(focal.dy, 1e-3));
    });

    test(
      'clamps pan translation to rendered frame bounds for exact-fit, pillarbox, and letterbox',
      () {
        final controller = LiveScreenViewportController();
        addTearDown(controller.dispose);

        // Exact-fit 400x200 (2:1) at 2x -> tx in [-400, 0], ty in [-200, 0]
        controller.syncLayout(
          viewportSize: const Size(400, 200),
          aspectRatio: 2.0,
        );
        controller.setScaleAt(scale: 2.0, focalPoint: const Offset(200, 100));
        controller.panBy(const Offset(5000, 5000));
        expect(controller.translation.dx, closeTo(0.0, 1e-3));
        expect(controller.translation.dy, closeTo(0.0, 1e-3));

        controller.panBy(const Offset(-5000, -5000));
        expect(controller.translation.dx, closeTo(-400.0, 1e-3));
        expect(controller.translation.dy, closeTo(-200.0, 1e-3));

        // Pillarbox: 400x200 container, 1:1 image -> frameRect is [100..300] x [0..200].
        // At 3x: boundX1 = -300, boundX2 = 400 - 900 = -500 -> tx in [-500, -300].
        controller.syncLayout(
          viewportSize: const Size(400, 200),
          aspectRatio: 1.0,
        );
        controller.setScaleAt(scale: 3.0, focalPoint: const Offset(200, 100));
        controller.panBy(const Offset(5000, 0));
        expect(controller.translation.dx, closeTo(-300.0, 1e-3));
        controller.panBy(const Offset(-5000, 0));
        expect(controller.translation.dx, closeTo(-500.0, 1e-3));

        // Letterbox: 200x400 container, 1:1 image -> frameRect is [0..200] x [100..300].
        // At 3x: boundY1 = -300, boundY2 = 400 - 900 = -500 -> ty in [-500, -300].
        controller.syncLayout(
          viewportSize: const Size(200, 400),
          aspectRatio: 1.0,
        );
        controller.setScaleAt(scale: 3.0, focalPoint: const Offset(100, 200));
        controller.panBy(const Offset(0, 5000));
        expect(controller.translation.dy, closeTo(-300.0, 1e-3));
        controller.panBy(const Offset(0, -5000));
        expect(controller.translation.dy, closeTo(-500.0, 1e-3));
      },
    );

    test(
      'syncLayout resets zoom when size, aspectRatio, orientation, or targetId changes',
      () {
        final controller = LiveScreenViewportController();
        addTearDown(controller.dispose);

        controller.syncLayout(
          viewportSize: const Size(400, 200),
          aspectRatio: 16 / 9,
          orientation: Orientation.landscape,
          targetId: 'pc-1',
        );

        // 1) Size change resets zoom.
        controller.setScaleAt(scale: 2.5, focalPoint: const Offset(200, 100));
        expect(controller.isZoomed, isTrue);
        controller.syncLayout(
          viewportSize: const Size(300, 200),
          aspectRatio: 16 / 9,
          orientation: Orientation.landscape,
          targetId: 'pc-1',
        );
        expect(controller.scale, closeTo(1.0, 1e-6));

        // 2) Aspect ratio change resets zoom.
        controller.setScaleAt(scale: 2.5, focalPoint: const Offset(150, 100));
        expect(controller.isZoomed, isTrue);
        controller.syncLayout(
          viewportSize: const Size(300, 200),
          aspectRatio: 4 / 3,
          orientation: Orientation.landscape,
          targetId: 'pc-1',
        );
        expect(controller.scale, closeTo(1.0, 1e-6));

        // 3) Orientation change resets zoom.
        controller.setScaleAt(scale: 2.5, focalPoint: const Offset(150, 100));
        expect(controller.isZoomed, isTrue);
        controller.syncLayout(
          viewportSize: const Size(300, 200),
          aspectRatio: 4 / 3,
          orientation: Orientation.portrait,
          targetId: 'pc-1',
        );
        expect(controller.scale, closeTo(1.0, 1e-6));

        // 4) Target PC change resets zoom.
        controller.setScaleAt(scale: 2.5, focalPoint: const Offset(150, 100));
        expect(controller.isZoomed, isTrue);
        controller.syncLayout(
          viewportSize: const Size(300, 200),
          aspectRatio: 4 / 3,
          orientation: Orientation.portrait,
          targetId: 'pc-2',
        );
        expect(controller.scale, closeTo(1.0, 1e-6));
      },
    );

    test(
      'zoomIn and zoomOut step around viewport center and expose boundary flags',
      () {
        final controller = LiveScreenViewportController();
        addTearDown(controller.dispose);

        controller.syncLayout(
          viewportSize: const Size(400, 200),
          aspectRatio: 2.0,
        );

        expect(controller.canZoomIn, isTrue);
        expect(controller.canZoomOut, isFalse);

        // Zoom out at minScale is a no-op.
        controller.zoomOut();
        expect(controller.scale, closeTo(1.0, 1e-6));
        expect(controller.translation, Offset.zero);

        // Step zoom in around viewport center (200, 100).
        controller.zoomIn();
        expect(
          controller.scale,
          closeTo(1.0 + LiveScreenViewportController.defaultZoomStep, 1e-6),
        );
        expect(controller.canZoomOut, isTrue);
        expect(controller.canZoomIn, isTrue);
        final mappedCenter = MatrixUtils.transformPoint(
          controller.transform,
          const Offset(200, 100),
        );
        expect(mappedCenter.dx, closeTo(200.0, 1e-3));
        expect(mappedCenter.dy, closeTo(100.0, 1e-3));

        // Zoom out returns cleanly to 1.0 identity.
        controller.zoomOut();
        expect(controller.scale, closeTo(1.0, 1e-6));
        expect(controller.translation, Offset.zero);
        expect(controller.canZoomOut, isFalse);

        // Zoom to maxScale disables canZoomIn.
        controller.zoomIn(step: 10.0);
        expect(
          controller.scale,
          closeTo(LiveScreenViewportController.maxScale, 1e-6),
        );
        expect(controller.canZoomIn, isFalse);
        expect(controller.canZoomOut, isTrue);
      },
    );
  });
}
