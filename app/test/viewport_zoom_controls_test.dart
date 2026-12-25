import 'dart:convert';
import 'dart:ui' as ui;

import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/desktop_stream/desktop_fullscreen_viewer_page.dart';
import 'package:command/src/desktop_stream/desktop_stream_controller.dart';
import 'package:command/src/home/screenshot_viewer.dart';
import 'package:command/src/remote_input/trackpad_page.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _ZoomTestRemoteInputClient extends CommandClient {
  _ZoomTestRemoteInputClient() : super(baseUrl: 'http://192.168.1.50:5000');

  final List<Map<String, int>> scrollCalls = [];
  final List<Map<String, dynamic>> clickCalls = [];

  @override
  Future<RemoteControlSessionInfo> startRemoteInputSession({
    String? deviceId,
  }) async {
    return RemoteControlSessionInfo(
      sessionId: 'sess-zoom',
      deviceId: deviceId ?? 'dev-zoom',
      timeoutSeconds: 60,
      isActive: true,
    );
  }

  @override
  Future<void> endRemoteInputSession({String? deviceId}) async {}

  @override
  Future<void> sendMouseScroll(
    int deltaX,
    int deltaY, {
    String? deviceId,
  }) async {
    scrollCalls.add({'deltaX': deltaX, 'deltaY': deltaY});
  }

  @override
  Future<void> sendMouseClick(
    String button, {
    String action = 'click',
    double? normalizedX,
    double? normalizedY,
    String? deviceId,
    String? displayId,
  }) async {
    clickCalls.add({'button': button, 'action': action});
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final dummyJpeg = base64Decode(
    '/9j/4AAQSkZJRgABAQEAYABgAAD/2wBDAAMCAgMCAgMDAwMEAwMEBQgFBQQEBQoHBwYIDAoMDAsKCwsNDhIQDQ4RDgsLEBYQERMUFRUVDA8XGBYUGBIUFRT/2wBDAQMEBAUEBQkFBQkUDQsNFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBT/wAARCAABAAEDASIAAhEBAxEB/8QAHwAAAQUBAQEBAQEAAAAAAAAAAAECAwQFBgcICQoL/8QAtRAAAgEDAwIEAwUFBAQAAAF9AQIDAAQRBRIhMUEGE1FhByJxFDKBkaEII0KxwRVS0fAkM2JyggkKFhcYGRolJicoKSo0NTY3ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlqc3R1dnd4eXqDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uHi4+Tl5ufo6erx8vP09fb3+Pn6/8QAHwEAAwEBAQEBAQEBAQAAAAAAAAECAwQFBgcICQoL/8QAtREAAgECBAQDBAcFBAQAAQJ3AAECAxEEBSExBhJBUQdhcRMiMoEIFEKRobHBCSMzUvAVYnLRChYkNOEl8RcYGRomJygpKjU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6goOEhYaHiImKkpOUlZaXmJmaoqOkpaanqKmqsrO0tba3uLm6wsPExcbHyMnK0tPU1dbX2Nna4uPk5ebn6Onq8vP09fb3+Pn6/9oADAMBAAIRAxEAPwD8qqKKKAP/2Q==',
  );

  late Uint8List testPngBytes;

  setUpAll(() async {
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawRect(
      const ui.Rect.fromLTWH(0, 0, 320, 180),
      ui.Paint()..color = const ui.Color(0xFF1E293B),
    );
    final image = await recorder.endRecording().toImage(320, 180);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    testPngBytes = png!.buffer.asUint8List();
    image.dispose();
  });

  Future<void> sendShortcut(
    WidgetTester tester,
    LogicalKeyboardKey modifier,
    LogicalKeyboardKey key, {
    LogicalKeyboardKey? extraModifier,
  }) async {
    await tester.sendKeyDownEvent(modifier);
    if (extraModifier != null) {
      await tester.sendKeyDownEvent(extraModifier);
    }
    await tester.sendKeyEvent(key);
    if (extraModifier != null) {
      await tester.sendKeyUpEvent(extraModifier);
    }
    await tester.sendKeyUpEvent(modifier);
    await tester.pumpAndSettle();
  }

  group('ViewportZoomControls', () {
    testWidgets(
      'enforces >= 48x48 targets, boundary disabled states, semantics, and polite live announcements',
      (tester) async {
        final handle = tester.ensureSemantics();
        final previousLang = AppLanguage.choice.value;
        addTearDown(() => AppLanguage.choice.value = previousLang);
        AppLanguage.choice.value = 'en';

        try {
          final announcements = <Map<String, dynamic>>[];
          tester.binding.defaultBinaryMessenger
              .setMockDecodedMessageHandler<dynamic>(
                SystemChannels.accessibility,
                (message) async {
                  if (message is Map && message['type'] == 'announce') {
                    announcements.add(
                      Map<String, dynamic>.from(message['data'] as Map),
                    );
                  }
                  return null;
                },
              );
          addTearDown(
            () => tester.binding.defaultBinaryMessenger
                .setMockDecodedMessageHandler<dynamic>(
                  SystemChannels.accessibility,
                  null,
                ),
          );

          double scale = 1.0;
          late StateSetter setLocalState;

          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: Center(
                  child: StatefulBuilder(
                    builder: (context, setState) {
                      setLocalState = setState;
                      return ViewportZoomControls(
                        zoomOutKey: const Key('test-zoom-out'),
                        resetKey: const Key('test-zoom-reset'),
                        zoomInKey: const Key('test-zoom-in'),
                        scale: scale,
                        canZoomIn: scale < 2.0,
                        canZoomOut: scale > 1.0,
                        onZoomIn: () => setState(() => scale += 0.5),
                        onZoomOut: () => setState(() => scale -= 0.5),
                        onReset: () => setState(() => scale = 1.0),
                      );
                    },
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          // Initial mount must not emit a spurious announcement.
          expect(announcements, isEmpty);

          // Verify >= 48x48 (and >= 24x24 WCAG 2.2 SC 2.5.8) hit target sizes.
          for (final key in const [
            Key('test-zoom-out'),
            Key('test-zoom-reset'),
            Key('test-zoom-in'),
          ]) {
            final size = tester.getSize(find.byKey(key));
            expect(size.width, greaterThanOrEqualTo(48.0));
            expect(size.height, greaterThanOrEqualTo(48.0));
          }

          // At minScale (100%): zoom-out and reset are disabled; zoom-in is enabled.
          expect(
            tester
                .widget<AccessibleIconButton>(
                  find.byKey(const Key('test-zoom-out')),
                )
                .onPressed,
            isNull,
          );
          expect(
            tester
                .widget<AccessibleSurface>(
                  find.byKey(const Key('test-zoom-reset')),
                )
                .onTap,
            isNull,
          );
          expect(
            tester
                .widget<AccessibleIconButton>(
                  find.byKey(const Key('test-zoom-in')),
                )
                .onPressed,
            isNotNull,
          );
          expect(find.text('100%'), findsOneWidget);

          // Tap zoom-in -> 150%, enables zoom-out & reset, emits polite announcement.
          await tester.tap(find.byKey(const Key('test-zoom-in')));
          await tester.pumpAndSettle();
          expect(find.text('150%'), findsOneWidget);
          expect(
            tester
                .widget<AccessibleIconButton>(
                  find.byKey(const Key('test-zoom-out')),
                )
                .onPressed,
            isNotNull,
          );
          expect(
            tester
                .widget<AccessibleSurface>(
                  find.byKey(const Key('test-zoom-reset')),
                )
                .onTap,
            isNotNull,
          );
          expect(announcements, hasLength(1));
          expect(announcements.last['message'], 'Zoom 150%');

          // Reach maxScale (200%) -> zoom-in disables.
          setLocalState(() => scale = 2.0);
          await tester.pumpAndSettle();
          expect(find.text('200%'), findsOneWidget);
          expect(
            tester
                .widget<AccessibleIconButton>(
                  find.byKey(const Key('test-zoom-in')),
                )
                .onPressed,
            isNull,
          );
          expect(announcements, hasLength(2));
          expect(announcements.last['message'], 'Zoom 200%');

          // Tap reset -> 100%, announces 100%, disables reset & zoom-out.
          await tester.tap(find.byKey(const Key('test-zoom-reset')));
          await tester.pumpAndSettle();
          expect(find.text('100%'), findsOneWidget);
          expect(announcements, hasLength(3));
          expect(announcements.last['message'], 'Zoom 100%');
        } finally {
          handle.dispose();
        }
      },
    );
  });

  group('DesktopFullScreenViewerPage zoom controls & shortcuts', () {
    testWidgets(
      'supports single-pointer buttons, Ctrl/Cmd zoom shortcuts, updated mouse hint, and narrow 360px layout',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(360, 640));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final controller = DesktopStreamController();
        final mockClient = _ZoomTestRemoteInputClient();
        addTearDown(controller.dispose);
        controller.setStreamStateForTesting(
          isPlaying: true,
          frame: dummyJpeg,
          fps: 24,
          aspectRatio: 16 / 9,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: DesktopFullScreenViewerPage(
              controller: controller,
              baseUrl: 'http://192.168.1.50:5000',
              client: mockClient,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Always visible at 100% with zoom-out & reset disabled, FPS & mode visible.
        expect(
          find.byKey(const ValueKey('desktop_viewport_zoom_controls')),
          findsOneWidget,
        );
        expect(find.text('24 FPS'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('desktop_mode_toggle_button')),
          findsOneWidget,
        );
        expect(find.text('100%'), findsOneWidget);
        expect(
          tester
              .widget<AccessibleIconButton>(
                find.byKey(const ValueKey('desktop_zoom_out_button')),
              )
              .onPressed,
          isNull,
        );
        expect(
          tester
              .widget<AccessibleSurface>(
                find.byKey(const ValueKey('desktop_zoom_reset_chip')),
              )
              .onTap,
          isNull,
        );

        // Single-pointer tap zoom-in -> 125%.
        await tester.tap(find.byKey(const ValueKey('desktop_zoom_in_button')));
        await tester.pumpAndSettle();
        expect(find.text('125%'), findsOneWidget);
        expect(
          tester
              .widget<Transform>(
                find.byKey(const ValueKey('desktop_viewport_transform')),
              )
              .transform
              .storage[0],
          closeTo(1.25, 1e-3),
        );

        // Keyboard Ctrl+= -> 150%.
        await sendShortcut(
          tester,
          LogicalKeyboardKey.controlLeft,
          LogicalKeyboardKey.equal,
        );
        expect(find.text('150%'), findsOneWidget);

        // Keyboard Cmd+NumpadAdd -> 175%.
        await sendShortcut(
          tester,
          LogicalKeyboardKey.metaLeft,
          LogicalKeyboardKey.numpadAdd,
        );
        expect(find.text('175%'), findsOneWidget);

        // Keyboard Ctrl+- -> 150%.
        await sendShortcut(
          tester,
          LogicalKeyboardKey.controlLeft,
          LogicalKeyboardKey.minus,
        );
        expect(find.text('150%'), findsOneWidget);

        // Keyboard Ctrl+NumpadSubtract -> 125%.
        await sendShortcut(
          tester,
          LogicalKeyboardKey.controlLeft,
          LogicalKeyboardKey.numpadSubtract,
        );
        expect(find.text('125%'), findsOneWidget);

        // Keyboard Ctrl+0 -> resets to 100%.
        await sendShortcut(
          tester,
          LogicalKeyboardKey.controlLeft,
          LogicalKeyboardKey.digit0,
        );
        expect(find.text('100%'), findsOneWidget);
        expect(
          tester
              .widget<AccessibleSurface>(
                find.byKey(const ValueKey('desktop_zoom_reset_chip')),
              )
              .onTap,
          isNull,
        );

        // Cycle Touch -> View -> Mouse and verify hint no longer says "2 dedos: Rolar/Zoom".
        await tester.tap(
          find.byKey(const ValueKey('desktop_mode_toggle_button')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('desktop_mode_toggle_button')),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('2 dedos: Rolar/Zoom'), findsNothing);
        expect(find.textContaining('Controles ou pinça'), findsOneWidget);

        await tester.pumpWidget(const SizedBox());
      },
    );
  });

  group('TrackpadPage & TrackpadSurface zoom controls & shortcuts', () {
    testWidgets(
      'supports zoom buttons and Ctrl/Cmd shortcuts without conflicting with PageUp/PageDown or Ctrl+Shift+D',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(600, 600));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        const pc = PcProfile(
          id: 'pc-zoom',
          name: 'Zoom PC',
          ip: '192.168.1.50',
          port: '5000',
        );
        final client = _ZoomTestRemoteInputClient();
        final streamCtrl = DesktopStreamController();
        addTearDown(streamCtrl.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: TrackpadPage(
              initialPc: pc,
              availablePcs: const [pc],
              clientForPc: (_) => client,
              streamController: streamCtrl,
            ),
          ),
        );
        await tester.pumpAndSettle();

        streamCtrl.setStreamStateForTesting(
          isPlaying: true,
          frame: dummyJpeg,
          fps: 15,
          aspectRatio: 16 / 9,
        );
        await tester.pumpAndSettle();

        // Controls are visible at 100% with zoom-out & reset disabled.
        expect(
          find.byKey(const Key('trackpad-viewport-zoom-controls')),
          findsOneWidget,
        );
        expect(find.text('100%'), findsOneWidget);
        expect(
          tester
              .widget<AccessibleIconButton>(
                find.byKey(const Key('trackpad-zoom-out-button')),
              )
              .onPressed,
          isNull,
        );

        // Tap zoom-in -> 125%.
        await tester.tap(find.byKey(const Key('trackpad-zoom-in-button')));
        await tester.pumpAndSettle();
        expect(find.text('125%'), findsOneWidget);

        // Ctrl+= -> 150%, Ctrl+- -> 125%, Ctrl+0 -> 100%.
        await sendShortcut(
          tester,
          LogicalKeyboardKey.controlLeft,
          LogicalKeyboardKey.equal,
        );
        expect(find.text('150%'), findsOneWidget);

        await sendShortcut(
          tester,
          LogicalKeyboardKey.controlLeft,
          LogicalKeyboardKey.minus,
        );
        expect(find.text('125%'), findsOneWidget);

        await sendShortcut(
          tester,
          LogicalKeyboardKey.controlLeft,
          LogicalKeyboardKey.digit0,
        );
        expect(find.text('100%'), findsOneWidget);

        // Ctrl+Shift+D still toggles drag-lock without breaking zoom.
        await sendShortcut(
          tester,
          LogicalKeyboardKey.controlLeft,
          LogicalKeyboardKey.keyD,
          extraModifier: LogicalKeyboardKey.shiftLeft,
        );
        expect(find.byKey(const Key('drag-lock-pill')), findsOneWidget);
        expect(client.clickCalls, isNotEmpty);

        // Focus trackpad surface and verify PageUp/PageDown still scroll.
        final focusDetector = tester.widget<FocusableActionDetector>(
          find.byKey(const Key('trackpad-focus-surface')),
        );
        focusDetector.focusNode!.requestFocus();
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.pageUp);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
        await tester.pumpAndSettle();
        expect(client.scrollCalls, hasLength(2));

        await tester.pumpWidget(const SizedBox());
      },
    );
  });

  group('ScreenshotViewerPage zoom controls & shortcuts', () {
    final testInfo = ScreenshotInfo(
      id: 'sc_zoom_1',
      requestId: 'req_zoom_1',
      width: 1920,
      height: 1080,
      sizeBytes: 102400,
      createdAtUtc: DateTime.utc(2026, 12, 25, 12, 0),
      expiresAtUtc: DateTime.utc(2026, 12, 25, 12, 10),
    );

    testWidgets(
      'supports zoom in/out/reset via buttons and shortcuts in view mode, and hides/disables in annotation modes',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(800, 600));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          MaterialApp(
            home: ScreenshotViewerPage(
              info: testInfo,
              imageBytes: testPngBytes,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final viewerFinder = find.byKey(
          const Key('screenshot-interactive-viewer'),
        );
        expect(viewerFinder, findsOneWidget);
        final controller = tester
            .widget<InteractiveViewer>(viewerFinder)
            .transformationController!;

        // In view mode (AnnotationMode.none), controls are visible at 100%,
        // zoom-out is enabled (minScale 0.5), reset is disabled.
        expect(
          find.byKey(const Key('screenshot-viewport-zoom-controls')),
          findsOneWidget,
        );
        expect(find.text('100%'), findsOneWidget);
        expect(
          tester
              .widget<AccessibleIconButton>(
                find.byKey(const Key('screenshot-zoom-out-button')),
              )
              .onPressed,
          isNotNull,
        );
        expect(
          tester
              .widget<AccessibleSurface>(
                find.byKey(const Key('screenshot-zoom-reset-button')),
              )
              .onTap,
          isNull,
        );

        // Tap zoom-out down to 50% (minScale) -> disables zoom-out, enables reset.
        await tester.tap(find.byKey(const Key('screenshot-zoom-out-button')));
        await tester.pumpAndSettle();
        expect(find.text('75%'), findsOneWidget);
        expect(controller.value.storage[0], closeTo(0.75, 1e-3));

        await tester.tap(find.byKey(const Key('screenshot-zoom-out-button')));
        await tester.pumpAndSettle();
        expect(find.text('50%'), findsOneWidget);
        expect(controller.value.storage[0], closeTo(0.50, 1e-3));
        expect(
          tester
              .widget<AccessibleIconButton>(
                find.byKey(const Key('screenshot-zoom-out-button')),
              )
              .onPressed,
          isNull,
        );
        expect(
          tester
              .widget<AccessibleSurface>(
                find.byKey(const Key('screenshot-zoom-reset-button')),
              )
              .onTap,
          isNotNull,
        );

        // Reset via button -> 100%.
        await tester.tap(find.byKey(const Key('screenshot-zoom-reset-button')));
        await tester.pumpAndSettle();
        expect(find.text('100%'), findsOneWidget);
        expect(controller.value.getMaxScaleOnAxis(), closeTo(1.0, 1e-3));

        // Keyboard Ctrl+= -> 125%, Cmd+0 -> 100%.
        await sendShortcut(
          tester,
          LogicalKeyboardKey.controlLeft,
          LogicalKeyboardKey.equal,
        );
        expect(find.text('125%'), findsOneWidget);
        expect(controller.value.getMaxScaleOnAxis(), closeTo(1.25, 1e-3));

        await sendShortcut(
          tester,
          LogicalKeyboardKey.metaLeft,
          LogicalKeyboardKey.digit0,
        );
        expect(find.text('100%'), findsOneWidget);
        expect(controller.value.getMaxScaleOnAxis(), closeTo(1.0, 1e-3));

        // Switch to AnnotationMode.rectangle -> hides zoom controls and ignores shortcuts.
        await tester.tap(find.byIcon(Icons.crop_square));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('screenshot-viewport-zoom-controls')),
          findsNothing,
        );
        await sendShortcut(
          tester,
          LogicalKeyboardKey.controlLeft,
          LogicalKeyboardKey.equal,
        );
        expect(controller.value.getMaxScaleOnAxis(), closeTo(1.0, 1e-3));

        // Switch to AnnotationMode.pen -> zoom controls remain hidden.
        await tester.tap(find.byIcon(Icons.edit_outlined));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('screenshot-viewport-zoom-controls')),
          findsNothing,
        );

        // Switch back to AnnotationMode.none -> zoom controls return at 100%.
        await tester.tap(find.byIcon(Icons.pan_tool_outlined));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('screenshot-viewport-zoom-controls')),
          findsOneWidget,
        );
        expect(find.text('100%'), findsOneWidget);

        await tester.pumpWidget(const SizedBox());
      },
    );
  });
}
