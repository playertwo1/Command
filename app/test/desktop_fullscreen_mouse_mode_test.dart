import 'dart:convert';
import 'package:command/core/core.dart';
import 'package:command/src/desktop_stream/desktop_live_stream_viewer.dart';
import 'package:command/src/desktop_stream/desktop_stream_controller.dart';
import 'package:command/src/remote_input/trackpad_settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _RecordingMouseRemoteInputClient extends CommandClient {
  _RecordingMouseRemoteInputClient({super.baseUrl = 'https://test.deck'});

  final List<String> calls = [];
  final List<Offset> moveCalls = [];
  final List<({int deltaX, int deltaY})> scrollCalls = [];
  final List<Map<String, dynamic>> clickCalls = [];

  @override
  Future<RemoteControlSessionInfo> startRemoteInputSession({
    String? deviceId,
  }) async {
    calls.add('startRemoteInputSession');
    return RemoteControlSessionInfo(
      sessionId: 'sess-mouse',
      deviceId: deviceId ?? 'dev-mouse',
      timeoutSeconds: 60,
      isActive: true,
    );
  }

  @override
  Future<void> endRemoteInputSession({String? deviceId}) async {
    calls.add('endRemoteInputSession');
  }

  @override
  Future<void> sendMouseMove(double dx, double dy, {String? deviceId}) async {
    calls.add('sendMouseMove');
    moveCalls.add(Offset(dx, dy));
  }

  @override
  Future<void> sendMouseScroll(
    int deltaX,
    int deltaY, {
    String? deviceId,
  }) async {
    calls.add('sendMouseScroll');
    scrollCalls.add((deltaX: deltaX, deltaY: deltaY));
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
    calls.add('sendMouseClick:$button:$action');
    clickCalls.add({
      'button': button,
      'action': action,
      if (normalizedX != null) 'normalizedX': normalizedX,
      if (normalizedY != null) 'normalizedY': normalizedY,
      if (displayId != null) 'displayId': displayId,
    });
  }
}

class _InMemoryTrackpadSettingsStore extends TrackpadSettingsStore {
  final TrackpadSettings _initial;

  const _InMemoryTrackpadSettingsStore(this._initial);

  @override
  Future<TrackpadSettings> load() async => _initial;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final dummyJpeg = base64Decode(
    '/9j/4AAQSkZJRgABAQEAYABgAAD/2wBDAAMCAgMCAgMDAwMEAwMEBQgFBQQEBQoHBwYIDAoMDAsKCwsNDhIQDQ4RDgsLEBYQERMUFRUVDA8XGBYUGBIUFRT/2wBDAQMEBAUEBQkFBQkUDQsNFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBT/wAARCAABAAEDASIAAhEBAxEB/8QAHwAAAQUBAQEBAQEAAAAAAAAAAAECAwQFBgcICQoL/8QAtRAAAgEDAwIEAwUFBAQAAAF9AQIDAAQRBRIhMUEGE1FhByJxFDKBkaEII0KxwRVS0fAkM2JyggkKFhcYGRolJicoKSo0NTY3ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlqc3R1dnd4eXqDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uHi4+Tl5ufo6erx8vP09fb3+Pn6/8QAHwEAAwEBAQEBAQEBAQAAAAAAAAECAwQFBgcICQoL/8QAtREAAgECBAQDBAcFBAQAAQJ3AAECAxEEBSExBhJBUQdhcRMiMoEIFEKRobHBCSMzUvAVYnLRChYkNOEl8RcYGRomJygpKjU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6goOEhYaHiImKkpOUlZaXmJmaoqOkpaanqKmqsrO0tba3uLm6wsPExcbHyMnK0tPU1dbX2Nna4uPk5ebn6Onq8vP09fb3+Pn6/9oADAMBAAIRAxEAPwD8qqKKKAP/2Q==',
  );

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Future<void> switchToMouseMode(WidgetTester tester) async {
    final modeBtn = find.byKey(const ValueKey('desktop_mode_toggle_button'));
    // Touch -> View
    await tester.tap(modeBtn);
    await tester.pumpAndSettle();
    // View -> Mouse
    await tester.tap(modeBtn);
    await tester.pumpAndSettle();
  }

  group('DesktopFullScreenViewerPage Relative Mouse Mode', () {
    testWidgets(
      'cycles across Touch -> Zoom -> Mouse -> Touch and shows drag-lock only in Mouse mode',
      (tester) async {
        final controller = DesktopStreamController();
        final mockClient = _RecordingMouseRemoteInputClient();
        controller.setStreamStateForTesting(
          isPlaying: true,
          frame: dummyJpeg,
          fps: 15,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: DesktopFullScreenViewerPage(
              controller: controller,
              baseUrl: 'http://192.168.1.100:5000',
              client: mockClient,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final modeBtn = find.byKey(
          const ValueKey('desktop_mode_toggle_button'),
        );
        final dragLockBtn = find.byKey(
          const ValueKey('desktop_drag_lock_toggle_button'),
        );

        // Initial: Touch mode
        expect(find.byIcon(Icons.touch_app), findsWidgets);
        expect(dragLockBtn, findsNothing);

        // 1st tap: Zoom/View mode
        await tester.tap(modeBtn);
        await tester.pumpAndSettle();
        expect(find.byIcon(Icons.pan_tool_outlined), findsOneWidget);
        expect(dragLockBtn, findsNothing);

        // 2nd tap: Mouse mode
        await tester.tap(modeBtn);
        await tester.pumpAndSettle();
        expect(find.byIcon(Icons.mouse_outlined), findsWidgets);
        expect(dragLockBtn, findsOneWidget);

        // 3rd tap: back to Touch mode
        await tester.tap(modeBtn);
        await tester.pumpAndSettle();
        expect(find.byIcon(Icons.touch_app), findsWidgets);
        expect(dragLockBtn, findsNothing);

        await tester.pumpWidget(const SizedBox());
        controller.dispose();
      },
    );

    testWidgets(
      'Mouse mode sends relative moves scaled by TrackpadSettings.pointerSensitivity',
      (tester) async {
        final controller = DesktopStreamController();
        final mockClient = _RecordingMouseRemoteInputClient();
        controller.setStreamStateForTesting(
          isPlaying: true,
          frame: dummyJpeg,
          fps: 15,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: DesktopFullScreenViewerPage(
              controller: controller,
              baseUrl: 'http://192.168.1.100:5000',
              client: mockClient,
              settingsStore: const _InMemoryTrackpadSettingsStore(
                TrackpadSettings(
                  pointerSensitivity: 2.0,
                  scrollSpeed: 1.5,
                  invertScroll: false,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await switchToMouseMode(tester);

        final detector = find.byKey(
          const ValueKey('desktop_preview_gesture_detector'),
        );
        await tester.drag(detector, const Offset(80, -40));
        await tester.pump(const Duration(milliseconds: 50));

        expect(mockClient.moveCalls, isNotEmpty);
        final totalDx = mockClient.moveCalls.fold<double>(
          0,
          (s, o) => s + o.dx,
        );
        final totalDy = mockClient.moveCalls.fold<double>(
          0,
          (s, o) => s + o.dy,
        );
        // After ~20px touch slop, ~60px * 2.0 sensitivity = ~120px (> raw 80px).
        expect(totalDx, greaterThan(80.0));
        expect(totalDy, lessThan(-40.0));

        await tester.pumpWidget(const SizedBox());
        controller.dispose();
      },
    );

    testWidgets(
      'Mouse mode disambiguates parallel two-finger scroll vs pinch-zoom',
      (tester) async {
        final controller = DesktopStreamController();
        final mockClient = _RecordingMouseRemoteInputClient();
        controller.setStreamStateForTesting(
          isPlaying: true,
          frame: dummyJpeg,
          fps: 15,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: DesktopFullScreenViewerPage(
              controller: controller,
              baseUrl: 'http://192.168.1.100:5000',
              client: mockClient,
              settingsStore: const _InMemoryTrackpadSettingsStore(
                TrackpadSettings(
                  pointerSensitivity: 1.0,
                  scrollSpeed: 2.0,
                  invertScroll: true,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await switchToMouseMode(tester);

        final detector = find.byKey(
          const ValueKey('desktop_preview_gesture_detector'),
        );
        final center = tester.getCenter(detector);

        // 1) Parallel two-finger drag -> scroll (with invertScroll: true)
        final p1 = await tester.startGesture(center + const Offset(-40, 0));
        final p2 = await tester.startGesture(center + const Offset(40, 0));
        await tester.pump();
        for (var i = 0; i < 4; i++) {
          await p1.moveBy(const Offset(0, 10));
          await p2.moveBy(const Offset(0, 10));
          await tester.pump(const Duration(milliseconds: 25));
        }
        await p1.up();
        await p2.up();
        await tester.pump(const Duration(milliseconds: 50));

        expect(mockClient.scrollCalls, isNotEmpty);
        final totalScrollY = mockClient.scrollCalls.fold<int>(
          0,
          (s, e) => s + e.deltaY,
        );
        // Dragging down (+Y) with invertScroll=true produces negative scrollY
        expect(totalScrollY, lessThan(0));

        final transformBeforePinch = tester
            .widget<Transform>(
              find.byKey(const ValueKey('desktop_viewport_transform')),
            )
            .transform;
        expect(transformBeforePinch.storage[0], closeTo(1.0, 0.01));

        // 2) Pinch-out two-finger gesture -> viewport zoom (no new scrolls)
        final scrollCountBeforePinch = mockClient.scrollCalls.length;
        final z1 = await tester.startGesture(center + const Offset(-30, 0));
        final z2 = await tester.startGesture(center + const Offset(30, 0));
        await tester.pump();
        await z1.moveBy(const Offset(-40, 0));
        await z2.moveBy(const Offset(40, 0));
        await tester.pump(const Duration(milliseconds: 25));
        await z1.up();
        await z2.up();
        await tester.pumpAndSettle();

        final transformAfterPinch = tester
            .widget<Transform>(
              find.byKey(const ValueKey('desktop_viewport_transform')),
            )
            .transform;
        expect(transformAfterPinch.storage[0], greaterThan(1.1));
        expect(mockClient.scrollCalls.length, equals(scrollCountBeforePinch));

        await tester.pumpWidget(const SizedBox());
        controller.dispose();
      },
    );

    testWidgets(
      'Mouse mode supports single tap, double tap, long press, two-finger tap, and three-finger tap',
      (tester) async {
        final controller = DesktopStreamController();
        final mockClient = _RecordingMouseRemoteInputClient();
        controller.setStreamStateForTesting(
          isPlaying: true,
          frame: dummyJpeg,
          fps: 15,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: DesktopFullScreenViewerPage(
              controller: controller,
              baseUrl: 'http://192.168.1.100:5000',
              client: mockClient,
            ),
          ),
        );
        await tester.pumpAndSettle();
        await switchToMouseMode(tester);

        final detector = find.byKey(
          const ValueKey('desktop_preview_gesture_detector'),
        );
        final center = tester.getCenter(detector);

        // Single tap -> left click
        await tester.tapAt(center);
        await tester.pump(const Duration(milliseconds: 400));
        expect(
          mockClient.clickCalls.any(
            (c) => c['button'] == 'left' && c['action'] == 'click',
          ),
          isTrue,
        );

        // Double tap -> double_click
        mockClient.clickCalls.clear();
        await tester.tapAt(center);
        await tester.pump(const Duration(milliseconds: 60));
        await tester.tapAt(center);
        await tester.pump(const Duration(milliseconds: 400));
        expect(
          mockClient.clickCalls.any(
            (c) => c['button'] == 'left' && c['action'] == 'double_click',
          ),
          isTrue,
        );

        // Long press -> right click
        mockClient.clickCalls.clear();
        await tester.longPressAt(center);
        await tester.pumpAndSettle();
        expect(
          mockClient.clickCalls.any(
            (c) => c['button'] == 'right' && c['action'] == 'click',
          ),
          isTrue,
        );

        // Two-finger tap -> right click
        mockClient.clickCalls.clear();
        final t1 = await tester.startGesture(center + const Offset(-20, 0));
        final t2 = await tester.startGesture(center + const Offset(20, 0));
        await tester.pump(const Duration(milliseconds: 40));
        await t1.up();
        await t2.up();
        await tester.pump(const Duration(milliseconds: 400));
        expect(
          mockClient.clickCalls.any(
            (c) => c['button'] == 'right' && c['action'] == 'click',
          ),
          isTrue,
        );

        // Three-finger tap -> middle click
        mockClient.clickCalls.clear();
        final m1 = await tester.startGesture(center + const Offset(-30, 0));
        final m2 = await tester.startGesture(center);
        final m3 = await tester.startGesture(center + const Offset(30, 0));
        await tester.pump(const Duration(milliseconds: 40));
        await m1.up();
        await m2.up();
        await m3.up();
        await tester.pump(const Duration(milliseconds: 400));
        expect(
          mockClient.clickCalls.any(
            (c) => c['button'] == 'middle' && c['action'] == 'click',
          ),
          isTrue,
        );

        await tester.pumpWidget(const SizedBox());
        controller.dispose();
      },
    );

    testWidgets(
      'Drag lock sends left down and releases with left up on toggle, mode change, and page disposal',
      (tester) async {
        final controller = DesktopStreamController();
        final mockClient = _RecordingMouseRemoteInputClient();
        controller.setStreamStateForTesting(
          isPlaying: true,
          frame: dummyJpeg,
          fps: 15,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: DesktopFullScreenViewerPage(
              controller: controller,
              baseUrl: 'http://192.168.1.100:5000',
              client: mockClient,
            ),
          ),
        );
        await tester.pumpAndSettle();
        await switchToMouseMode(tester);

        final dragLockBtn = find.byKey(
          const ValueKey('desktop_drag_lock_toggle_button'),
        );
        final modeBtn = find.byKey(
          const ValueKey('desktop_mode_toggle_button'),
        );

        // Toggle drag lock ON -> left down
        await tester.tap(dragLockBtn);
        await tester.pumpAndSettle();
        expect(find.byIcon(Icons.lock), findsOneWidget);
        expect(mockClient.calls, contains('sendMouseClick:left:down'));

        // Mode change out of Mouse mode -> releases with left up
        await tester.tap(modeBtn);
        await tester.pumpAndSettle();
        expect(mockClient.calls, contains('sendMouseClick:left:up'));

        // Switch back to Mouse mode, lock again, and dispose page -> releases with left up before endSession
        mockClient.calls.clear();
        await switchToMouseMode(tester);
        await tester.tap(dragLockBtn);
        await tester.pumpAndSettle();
        expect(mockClient.calls, contains('sendMouseClick:left:down'));

        await tester.pumpWidget(const SizedBox());
        await tester.pump();
        final upIdx = mockClient.calls.indexOf('sendMouseClick:left:up');
        final endIdx = mockClient.calls.indexOf('endRemoteInputSession');
        expect(upIdx, isNonNegative);
        expect(endIdx, greaterThan(upIdx));

        controller.dispose();
      },
    );
  });
}
