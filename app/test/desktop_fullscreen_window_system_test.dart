import 'dart:async';
import 'dart:convert';

import 'package:command/core/core.dart';
import 'package:command/src/desktop_stream/desktop_fullscreen_overlays.dart';
import 'package:command/src/desktop_stream/desktop_live_stream_viewer.dart';
import 'package:command/src/desktop_stream/desktop_stream_controller.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _RecordingWindowSystemClient extends CommandClient {
  _RecordingWindowSystemClient({super.baseUrl = 'https://test.deck'});

  final List<String> keyCalls = [];
  final List<({String action, bool confirmed})> powerCalls = [];
  final List<({int handle, String action, bool confirmed})> windowActionCalls =
      [];
  final List<bool> privacyCalls = [];
  bool privacyEnabled = false;
  bool micUplinkActive = false;
  Completer<bool>? privacyCompleter;

  @override
  Future<Map<String, dynamic>> getMicUplinkStatus({String? deviceId}) async => {
    'ready': true,
    'active': micUplinkActive,
  };

  List<DesktopWindow> windowsToReturn = const [
    DesktopWindow(
      handle: 1001,
      title: 'Visual Studio Code',
      processName: 'Code',
      processId: 4001,
      isFocused: true,
      isMinimized: false,
    ),
    DesktopWindow(
      handle: 1002,
      title: 'Spotify - Daily Mix',
      processName: 'Spotify',
      processId: 4002,
      isFocused: false,
      isMinimized: true,
    ),
  ];

  @override
  Future<RemoteControlSessionInfo> startRemoteInputSession({
    String? deviceId,
  }) async {
    return RemoteControlSessionInfo(
      sessionId: 'sess-win',
      deviceId: deviceId ?? 'dev-win',
      timeoutSeconds: 60,
      isActive: true,
    );
  }

  @override
  Future<void> endRemoteInputSession({String? deviceId}) async {}

  @override
  Future<void> sendKeyInput(String key, {String? deviceId}) async {
    keyCalls.add(key);
  }

  @override
  Future<PowerActionResult> executePowerAction({
    required String action,
    required bool confirmed,
    int? delaySeconds,
    bool replaceExisting = false,
    String? requestId,
    String? deviceId,
  }) async {
    powerCalls.add((action: action, confirmed: confirmed));
    return PowerActionResult(
      success: true,
      action: action,
      status: 'succeeded',
    );
  }

  @override
  Future<List<DesktopWindow>> getWindows() async => windowsToReturn;

  @override
  Future<WindowActionResult> performWindowAction({
    required int handle,
    required String action,
    bool confirmed = false,
  }) async {
    windowActionCalls.add((
      handle: handle,
      action: action,
      confirmed: confirmed,
    ));
    return WindowActionResult(success: true, handle: handle, action: action);
  }

  @override
  Future<bool> getPrivacyMode({String? deviceId}) async => privacyEnabled;

  @override
  Future<bool> setPrivacyMode(bool enabled, {String? deviceId}) async {
    privacyCalls.add(enabled);
    if (privacyCompleter != null) {
      final result = await privacyCompleter!.future;
      privacyEnabled = result;
      return result;
    }
    privacyEnabled = enabled;
    return enabled;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final dummyJpeg = base64Decode(
    '/9j/4AAQSkZJRgABAQEAYABgAAD/2wBDAAMCAgMCAgMDAwMEAwMEBQgFBQQEBQoHBwYIDAoMDAsKCwsNDhIQDQ4RDgsLEBYQERMUFRUVDA8XGBYUGBIUFRT/2wBDAQMEBAUEBQkFBQkUDQsNFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBT/wAARCAABAAEDASIAAhEBAxEB/8QAHwAAAQUBAQEBAQEAAAAAAAAAAAECAwQFBgcICQoL/8QAtRAAAgEDAwIEAwUFBAQAAAF9AQIDAAQRBRIhMUEGE1FhByJxFDKBkaEII0KxwRVS0fAkM2JyggkKFhcYGRolJicoKSo0NTY3ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlqc3R1dnd4eXqDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uHi4+Tl5ufo6erx8vP09fb3+Pn6/8QAHwEAAwEBAQEBAQEBAQAAAAAAAAECAwQFBgcICQoL/8QAtREAAgECBAQDBAcFBAQAAQJ3AAECAxEEBSExBhJBUQdhcRMiMoEIFEKRobHBCSMzUvAVYnLRChYkNOEl8RcYGRomJygpKjU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6goOEhYaHiImKkpOUlZaXmJmaoqOkpaanqKmqsrO0tba3uLm6wsPExcbHyMnK0tPU1dbX2Nna4uPk5ebn6Onq8vP09fb3+Pn6/9oADAMBAAIRAxEAPwD8qqKKKAP/2Q==',
  );

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('DesktopFullScreenViewerPage System Menu & Window Switcher', () {
    testWidgets(
      'system menu sends Ctrl+Shift+Esc and Win+D, and confirms lock and display_off',
      (tester) async {
        final controller = DesktopStreamController();
        final mockClient = _RecordingWindowSystemClient();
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

        final systemMenuBtn = find.byKey(
          const ValueKey('desktop_system_menu_button'),
        );
        expect(systemMenuBtn, findsOneWidget);

        // 1) Task Manager -> Ctrl+Shift+Esc
        await tester.tap(systemMenuBtn);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('desktop_system_action_task_manager')),
        );
        await tester.pumpAndSettle();
        expect(mockClient.keyCalls, contains('Ctrl+Shift+Esc'));

        // 2) Show Desktop -> Win+D
        await tester.tap(systemMenuBtn);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('desktop_system_action_show_desktop')),
        );
        await tester.pumpAndSettle();
        expect(mockClient.keyCalls, contains('Win+D'));

        // 3) Lock PC -> cancel does not execute, confirm executes with confirmed: true
        await tester.tap(systemMenuBtn);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('desktop_system_action_lock')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text(tr('Cancelar')));
        await tester.pumpAndSettle();
        expect(mockClient.powerCalls, isEmpty);

        await tester.tap(systemMenuBtn);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('desktop_system_action_lock')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('confirm_system_power_lock')),
        );
        await tester.pumpAndSettle();
        expect(
          mockClient.powerCalls,
          contains((action: 'lock', confirmed: true)),
        );

        // 4) Display Off -> confirm executes display_off with confirmed: true
        await tester.tap(systemMenuBtn);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('desktop_system_action_display_off')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('confirm_system_power_display_off')),
        );
        await tester.pumpAndSettle();
        expect(
          mockClient.powerCalls,
          contains((action: 'display_off', confirmed: true)),
        );

        await tester.pumpWidget(const SizedBox());
        controller.dispose();
      },
    );

    testWidgets(
      'window switcher lists windows, focuses on tap, and requires confirmation to close',
      (tester) async {
        final controller = DesktopStreamController();
        final mockClient = _RecordingWindowSystemClient();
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

        final switcherBtn = find.byKey(
          const ValueKey('desktop_window_switcher_button'),
        );
        expect(switcherBtn, findsOneWidget);

        // Open window switcher sheet
        await tester.tap(switcherBtn);
        await tester.pumpAndSettle();

        expect(find.text('Visual Studio Code'), findsOneWidget);
        expect(find.text('Spotify'), findsOneWidget);

        // Minimize Spotify
        await tester.tap(find.byKey(const ValueKey('window_minimize_1002')));
        await tester.pumpAndSettle();
        expect(
          mockClient.windowActionCalls,
          contains((handle: 1002, action: 'minimize', confirmed: false)),
        );

        // Maximize Spotify
        await tester.tap(find.byKey(const ValueKey('window_maximize_1002')));
        await tester.pumpAndSettle();
        expect(
          mockClient.windowActionCalls,
          contains((handle: 1002, action: 'maximize', confirmed: false)),
        );

        // Close Spotify: cancel first -> no close call
        await tester.tap(find.byKey(const ValueKey('window_close_1002')));
        await tester.pumpAndSettle();
        await tester.tap(find.text(tr('Cancelar')));
        await tester.pumpAndSettle();
        expect(
          mockClient.windowActionCalls.where((c) => c.action == 'close'),
          isEmpty,
        );

        // Close Spotify: confirm -> sends close with confirmed: true
        await tester.tap(find.byKey(const ValueKey('window_close_1002')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('confirm_close_window_1002')),
        );
        await tester.pumpAndSettle();
        expect(
          mockClient.windowActionCalls,
          contains((handle: 1002, action: 'close', confirmed: true)),
        );

        // Tap Visual Studio Code to focus (closes sheet on success)
        await tester.tap(find.byKey(const ValueKey('window_item_1001')));
        await tester.pumpAndSettle();
        expect(
          mockClient.windowActionCalls,
          contains((handle: 1001, action: 'focus', confirmed: false)),
        );

        await tester.pumpWidget(const SizedBox());
        controller.dispose();
      },
    );

    testWidgets(
      'snapshot button captures MJPEG frame and system menu toggles host privacy mode',
      (tester) async {
        final controller = DesktopStreamController();
        final mockClient = _RecordingWindowSystemClient();
        controller.setStreamStateForTesting(
          isPlaying: true,
          frame: dummyJpeg,
          fps: 15,
        );

        final sharedMimeTypes = <String?>[];
        await tester.pumpWidget(
          MaterialApp(
            home: DesktopFullScreenViewerPage(
              controller: controller,
              baseUrl: 'http://192.168.1.100:5000',
              client: mockClient,
              onShareFile: (file, _) async {
                sharedMimeTypes.add(file.mimeType);
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Snapshot button is visible and captures frame
        final snapshotBtn = find.byKey(
          const ValueKey('desktop_snapshot_button'),
        );
        expect(snapshotBtn, findsOneWidget);
        await tester.ensureVisible(snapshotBtn);
        await tester.tap(snapshotBtn);
        await tester.pumpAndSettle();
        expect(sharedMimeTypes, ['image/jpeg']);
        expect(
          find.text(tr('Snapshot capturado com sucesso.')),
          findsOneWidget,
        );

        // Toggle privacy mode ON via system menu
        final systemMenuBtn = find.byKey(
          const ValueKey('desktop_system_menu_button'),
        );
        await tester.tap(systemMenuBtn);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('desktop_system_action_privacy_mode')),
        );
        await tester.pumpAndSettle();

        expect(mockClient.privacyCalls, [true]);
        expect(
          find.byKey(const ValueKey('desktop_privacy_mode_badge')),
          findsOneWidget,
        );

        // Toggle privacy mode OFF
        await tester.tap(systemMenuBtn);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('desktop_system_action_privacy_mode')),
        );
        await tester.pumpAndSettle();

        expect(mockClient.privacyCalls, [true, false]);
        expect(
          find.byKey(const ValueKey('desktop_privacy_mode_badge')),
          findsNothing,
        );

        await tester.pumpWidget(const SizedBox());
        controller.dispose();
      },
    );

    testWidgets(
      'non-error status banners show checkmark icon, auto-dismiss after 4s, support manual dismiss, and yield to audio error',
      (tester) async {
        final mockClient = _RecordingWindowSystemClient();
        final controller = DesktopStreamController(
          audioSupportedForTesting: true,
        );
        controller.setStreamStateForTesting(
          isPlaying: true,
          frame: dummyJpeg,
          fps: 15,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: DesktopFullScreenViewerPage(
              controller: controller,
              baseUrl: 'https://test.deck',
              client: mockClient,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Trigger a non-error status banner via privacy mode toggle.
        await tester.tap(
          find.byKey(const ValueKey('desktop_system_menu_button')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('desktop_system_action_privacy_mode')),
        );
        await tester.pumpAndSettle();

        expect(find.byType(DesktopFullScreenStatusBanner), findsOneWidget);
        expect(find.byIcon(Icons.check_circle_outline), findsOneWidget);
        expect(find.byIcon(Icons.lock_outline), findsNothing);
        expect(
          find.byKey(
            const ValueKey('desktop_fullscreen_banner_dismiss_button'),
          ),
          findsOneWidget,
        );

        // Audio error takes priority over non-error status banner.
        await controller.handleAudioMethodCall(
          const MethodCall('onAudioError', {'message': 'Falha no áudio'}),
        );
        await tester.pump();
        expect(
          find.byKey(const ValueKey('desktop_fullscreen_audio_error_banner')),
          findsOneWidget,
        );

        // Clear audio error -> non-error banner returns, then auto-dismisses after 4s.
        controller.clearAudioError();
        await tester.pump();
        expect(find.byType(DesktopFullScreenStatusBanner), findsOneWidget);

        await tester.pump(const Duration(seconds: 4));
        expect(find.byType(DesktopFullScreenStatusBanner), findsNothing);

        // Trigger again and dismiss manually via close button.
        final privacyPill = find.byKey(
          const ValueKey('desktop_privacy_mode_badge'),
        );
        await tester.ensureVisible(privacyPill);
        await tester.tap(privacyPill);
        await tester.pump();
        expect(find.byType(DesktopFullScreenStatusBanner), findsOneWidget);
        await tester.tap(
          find.byKey(
            const ValueKey('desktop_fullscreen_banner_dismiss_button'),
          ),
        );
        await tester.pump();
        expect(find.byType(DesktopFullScreenStatusBanner), findsNothing);

        await tester.pumpWidget(const SizedBox());
        controller.dispose();
      },
    );

    testWidgets(
      'syncs initial host privacy state, shows loading indicator while toggling, and disables via interactive pill',
      (tester) async {
        final mockClient = _RecordingWindowSystemClient()
          ..privacyEnabled = true;
        final controller = DesktopStreamController();
        controller.setStreamStateForTesting(
          isPlaying: true,
          frame: dummyJpeg,
          fps: 15,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: DesktopFullScreenViewerPage(
              controller: controller,
              baseUrl: 'https://test.deck',
              client: mockClient,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Initial sync shows privacy pill with close icon.
        final privacyPill = find.byKey(
          const ValueKey('desktop_privacy_mode_badge'),
        );
        expect(privacyPill, findsOneWidget);
        expect(
          find.descendant(of: privacyPill, matching: find.byIcon(Icons.close)),
          findsOneWidget,
        );

        // Tap pill with a pending completer -> shows loading indicator inline.
        final completer = Completer<bool>();
        mockClient.privacyCompleter = completer;
        await tester.ensureVisible(privacyPill);
        await tester.tap(privacyPill);
        await tester.pump();

        expect(
          find.descendant(
            of: privacyPill,
            matching: find.byType(AccessibleProgressIndicator),
          ),
          findsOneWidget,
        );

        completer.complete(false);
        await tester.pumpAndSettle();

        expect(mockClient.privacyCalls, [false]);
        expect(privacyPill, findsNothing);

        // Drain 4s auto-dismiss timer cleanly.
        await tester.pump(const Duration(seconds: 4));
        await tester.pumpWidget(const SizedBox());
        controller.dispose();
      },
    );
  });
}
