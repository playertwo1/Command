import 'package:command/src/desktop_stream/desktop_fullscreen_overlays.dart';
import 'package:command/src/desktop_stream/desktop_stream_controller.dart';
import 'package:command/src/desktop_stream/desktop_live_stream_viewer.dart';
import 'package:command/src/desktop_stream/live_screen_viewport_controller.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const audioChannel = MethodChannel('command/pc_audio_stream');

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(audioChannel, null);
  });

  group('DesktopStreamController PC audio state machine', () {
    test(
      'transitions idle -> connecting -> playing -> error (503/409) -> idle',
      () async {
        final methodCalls = <MethodCall>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(audioChannel, (call) async {
              methodCalls.add(call);
              return null;
            });

        final controller = DesktopStreamController(
          audioSupportedForTesting: true,
        );
        addTearDown(controller.dispose);

        expect(controller.audioState, PcAudioStreamState.idle);

        await controller.setAudioEnabled(
          true,
          baseUrl: 'https://192.168.0.10:4787',
          bearerToken: 'tok-1',
        );
        expect(controller.audioState, PcAudioStreamState.connecting);
        expect(controller.audioEnabled, isTrue);
        expect(methodCalls.last.method, 'start');

        // Handshake completes
        await controller.handleAudioMethodCall(
          const MethodCall('onAudioConnected'),
        );
        expect(controller.audioState, PcAudioStreamState.playing);
        expect(controller.audioErrorMessage, isNull);

        // HTTP 503 error surfaces dedicated message
        await controller.handleAudioMethodCall(
          const MethodCall('onAudioError', {
            'code': 'AUDIO_UNAVAILABLE',
            'statusCode': 503,
            'message': 'Service Unavailable',
          }),
        );
        expect(controller.audioState, PcAudioStreamState.error);
        expect(controller.audioEnabled, isFalse);
        expect(controller.audioErrorMessage, contains('indisponível'));

        // Retry -> STREAM_BUSY (409)
        await controller.setAudioEnabled(
          true,
          baseUrl: 'https://192.168.0.10:4787',
        );
        expect(controller.audioState, PcAudioStreamState.connecting);
        await controller.handleAudioMethodCall(
          const MethodCall('onAudioError', {
            'code': 'STREAM_BUSY',
            'statusCode': 409,
          }),
        );
        expect(controller.audioState, PcAudioStreamState.error);
        expect(controller.audioErrorMessage, contains('outro dispositivo'));

        // Closed from playing returns to idle
        await controller.setAudioEnabled(
          true,
          baseUrl: 'https://192.168.0.10:4787',
        );
        await controller.handleAudioMethodCall(
          const MethodCall('onAudioConnected'),
        );
        await controller.handleAudioMethodCall(
          const MethodCall('onAudioClosed'),
        );
        expect(controller.audioState, PcAudioStreamState.idle);
        expect(controller.audioEnabled, isFalse);
      },
    );

    test(
      'gates unsupported non-Android platforms from activating audio',
      () async {
        final controller = DesktopStreamController(
          audioSupportedForTesting: false,
        );
        addTearDown(controller.dispose);

        await controller.setAudioEnabled(
          true,
          baseUrl: 'http://192.168.0.10:4787',
        );
        expect(controller.audioState, PcAudioStreamState.idle);
        expect(controller.audioEnabled, isFalse);
      },
    );
  });

  group('Live screen audio UI & fullscreen toggle', () {
    testWidgets(
      'hides audio toggle on unsupported platform and shows error strip with retry on supported platform',
      (tester) async {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(audioChannel, (_) async => null);

        // Unsupported platform hides toggle
        final unsupportedController = DesktopStreamController(
          audioSupportedForTesting: false,
        );
        addTearDown(unsupportedController.dispose);
        unsupportedController.setStreamStateForTesting(isPlaying: true);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: DesktopLiveStreamViewer(
                  controller: unsupportedController,
                  baseUrl: 'http://192.168.0.10:4787',
                ),
              ),
            ),
          ),
        );
        expect(find.byKey(const Key('live-stream-audio-toggle')), findsNothing);

        // Supported platform shows toggle, error strip, and retry action
        final supportedController = DesktopStreamController(
          audioSupportedForTesting: true,
        );
        addTearDown(supportedController.dispose);
        supportedController.setStreamStateForTesting(isPlaying: true);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: DesktopLiveStreamViewer(
                  controller: supportedController,
                  baseUrl: 'http://192.168.0.10:4787',
                ),
              ),
            ),
          ),
        );
        expect(
          find.byKey(const Key('live-stream-audio-toggle')),
          findsOneWidget,
        );

        await supportedController.handleAudioMethodCall(
          const MethodCall('onAudioError', {
            'code': 'AUDIO_UNAVAILABLE',
            'statusCode': 503,
          }),
        );
        await tester.pump();

        expect(
          find.byKey(const Key('live-stream-audio-error-strip')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('live-stream-audio-retry')),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const Key('live-stream-audio-retry')));
        await tester.pump();
        expect(supportedController.audioState, PcAudioStreamState.connecting);
      },
    );

    testWidgets(
      'DesktopFullScreenTopBar renders audio toggle only when supported and invokes callback',
      (tester) async {
        var toggleCount = 0;
        final controller = DesktopStreamController(
          audioSupportedForTesting: true,
        );
        final viewport = LiveScreenViewportController();
        addTearDown(() {
          controller.dispose();
          viewport.dispose();
        });
        controller.setStreamStateForTesting(isPlaying: true);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Stack(
                children: [
                  DesktopFullScreenTopBar(
                    controller: controller,
                    viewportController: viewport,
                    showKeyboardPanel: false,
                    interactionMode: DesktopFullScreenInteractionMode.touch,
                    isDragLocked: false,
                    displays: const [],
                    selectedDisplayId: null,
                    onBack: () {},
                    onToggleKeyboard: () {},
                    onCycleMode: () {},
                    onToggleDragLock: () {},
                    onSelectDisplay: (_) {},
                    onSelectPreset: (_) {},
                    onTogglePlayback: () {},
                    onToggleAudio: () => toggleCount++,
                  ),
                ],
              ),
            ),
          ),
        );

        final audioBtn = find.byKey(
          const ValueKey('desktop_fullscreen_audio_toggle_button'),
        );
        expect(audioBtn, findsOneWidget);
        await tester.tap(audioBtn);
        expect(toggleCount, 1);
      },
    );
  });
}
