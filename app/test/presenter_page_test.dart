import 'dart:async';

import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/desktop_stream/desktop_stream_controller.dart';
import 'package:command/src/remote_input/presenter_page.dart';
import 'package:command/src/remote_input/presenter_platform_controls.dart';
import 'package:command/src/remote_input/presenter_timer_controller.dart';
import 'package:command/src/remote_input/remote_input_card.dart';
import 'package:command/src/remote_input/trackpad_page.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sensors_plus/sensors_plus.dart';

class _MockPresenterClient extends CommandClient {
  _MockPresenterClient({super.baseUrl = 'https://test.deck'});

  final List<String> calls = [];
  final List<String> keyCalls = [];
  final List<Map<String, double>> moveCalls = [];

  Exception? startException;
  Exception? keyException;

  @override
  Future<RemoteControlSessionInfo> startRemoteInputSession({
    String? deviceId,
  }) async {
    calls.add('startRemoteInputSession:${deviceId ?? ''}');
    if (startException != null) {
      throw startException!;
    }
    return RemoteControlSessionInfo(
      sessionId: 'sess-presenter',
      deviceId: deviceId ?? 'pc-1',
      timeoutSeconds: 60,
      isActive: true,
    );
  }

  @override
  Future<void> endRemoteInputSession({String? deviceId}) async {
    calls.add('endRemoteInputSession:${deviceId ?? ''}');
  }

  @override
  Future<void> sendKeyInput(String key, {String? deviceId}) async {
    calls.add('sendKeyInput:$key');
    keyCalls.add(key);
    if (keyException != null) {
      throw keyException!;
    }
  }

  @override
  Future<void> sendMouseMove(double dx, double dy, {String? deviceId}) async {
    calls.add('sendMouseMove');
    moveCalls.add({'dx': dx, 'dy': dy});
  }
}

void main() {
  const pcA = SavedPc(
    id: 'pc-1',
    name: 'Desktop Alpha',
    ip: '192.168.1.10',
    port: '4787',
  );
  const pcB = SavedPc(
    id: 'pc-2',
    name: 'Laptop Beta',
    ip: '192.168.1.20',
    port: '4787',
  );

  const presenterChannel = MethodChannel(PresenterPlatformControls.channelName);

  late List<MethodCall> platformChannelCalls;
  late List<MethodCall> presenterChannelCalls;
  late bool mockHasGyroscope;

  void installChannelMocks(WidgetTester tester) {
    platformChannelCalls = [];
    presenterChannelCalls = [];
    mockHasGyroscope = true;

    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        platformChannelCalls.add(call);
        return null;
      },
    );

    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      presenterChannel,
      (call) async {
        presenterChannelCalls.add(call);
        if (call.method == 'hasGyroscope') {
          return mockHasGyroscope;
        }
        return null;
      },
    );

    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      );
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        presenterChannel,
        null,
      );
    });
  }

  Future<void> sendNativeVolumeKey(WidgetTester tester, String direction) async {
    final encoded = const StandardMethodCodec().encodeMethodCall(
      MethodCall('onVolumeKey', direction),
    );
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      PresenterPlatformControls.channelName,
      encoded,
      (_) {},
    );
  }

  Widget wrap(Widget child) {
    return MaterialApp(
      navigatorObservers: [trackpadRouteObserver],
      home: child,
    );
  }

  group('PresenterPage', () {
    testWidgets(
      'connects session, shows active PC & badge, disables desktop stream, and sends all allowlisted keys with haptics',
      (tester) async {
        installChannelMocks(tester);
        AppLanguage.choice.value = 'en';
        addTearDown(() => AppLanguage.choice.value = 'auto');

        final client = _MockPresenterClient();
        final streamController = DesktopStreamController(decodePreview: false);
        addTearDown(streamController.dispose);

        await tester.pumpWidget(
          wrap(
            PresenterPage(
              client: client,
              initialPc: pcA,
              availablePcs: const [pcA, pcB],
              streamController: streamController,
              initialGyroAvailability: true,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(client.calls, contains('startRemoteInputSession:pc-1'));
        expect(streamController.isPlaying, isFalse);
        expect(find.text('Desktop Alpha'), findsOneWidget);
        expect(find.text('Connected'), findsOneWidget);

        // Tap Next, Previous, Start, Start Current, Blank, End.
        await tester.tap(find.byKey(const Key('presenter-next-button')));
        await tester.pump(const Duration(milliseconds: 30));

        await tester.tap(find.byKey(const Key('presenter-prev-button')));
        await tester.pump(const Duration(milliseconds: 30));

        await tester.tap(find.byKey(const Key('presenter-action-start')));
        await tester.pump(const Duration(milliseconds: 30));

        await tester.tap(find.byKey(const Key('presenter-action-current')));
        await tester.pump(const Duration(milliseconds: 30));

        await tester.tap(find.byKey(const Key('presenter-action-blank')));
        await tester.pump(const Duration(milliseconds: 30));

        await tester.tap(find.byKey(const Key('presenter-action-end')));
        await tester.pump(const Duration(milliseconds: 30));

        expect(client.keyCalls, [
          PresenterKeys.nextSlide,
          PresenterKeys.previousSlide,
          PresenterKeys.startFromBeginning,
          PresenterKeys.startFromCurrent,
          PresenterKeys.blankScreen,
          PresenterKeys.endSlideshow,
        ]);

        final haptics = platformChannelCalls
            .where((c) => c.method == 'HapticFeedback.vibrate')
            .toList();
        expect(haptics.length, greaterThanOrEqualTo(6));
      },
    );

    testWidgets(
      'enables Android keep-screen-on & volume-key intercept, handles volume keys, and restores on background & dispose',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        installChannelMocks(tester);

        final client = _MockPresenterClient();

        await tester.pumpWidget(
          wrap(
            PresenterPage(
              client: client,
              initialPc: pcA,
              availablePcs: const [pcA],
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          presenterChannelCalls.any(
            (c) => c.method == 'setKeepScreenOn' && c.arguments['enabled'] == true,
          ),
          isTrue,
        );
        expect(
          presenterChannelCalls.any(
            (c) =>
                c.method == 'setVolumeKeyIntercept' &&
                c.arguments['enabled'] == true,
          ),
          isTrue,
        );

        // Volume down -> Next (PgDn), Volume up -> Previous (PgUp).
        await sendNativeVolumeKey(tester, 'down');
        await tester.pump(const Duration(milliseconds: 30));
        await sendNativeVolumeKey(tester, 'up');
        await tester.pump(const Duration(milliseconds: 30));

        expect(client.keyCalls, [PresenterKeys.nextSlide, PresenterKeys.previousSlide]);

        // Backgrounding immediately disables volume-key intercept and keep-screen-on.
        presenterChannelCalls.clear();
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await tester.pump();

        expect(
          presenterChannelCalls.any(
            (c) =>
                c.method == 'setVolumeKeyIntercept' &&
                c.arguments['enabled'] == false,
          ),
          isTrue,
        );
        expect(
          presenterChannelCalls.any(
            (c) =>
                c.method == 'setKeepScreenOn' && c.arguments['enabled'] == false,
          ),
          isTrue,
        );

        // Resuming re-enables both.
        presenterChannelCalls.clear();
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pump();

        expect(
          presenterChannelCalls.any(
            (c) => c.method == 'setKeepScreenOn' && c.arguments['enabled'] == true,
          ),
          isTrue,
        );
        expect(
          presenterChannelCalls.any(
            (c) =>
                c.method == 'setVolumeKeyIntercept' &&
                c.arguments['enabled'] == true,
          ),
          isTrue,
        );

        // Disposing clears flags and ends session.
        presenterChannelCalls.clear();
        await tester.pumpWidget(wrap(const SizedBox.shrink()));
        await tester.pumpAndSettle();

        expect(
          presenterChannelCalls.any(
            (c) =>
                c.method == 'setVolumeKeyIntercept' &&
                c.arguments['enabled'] == false,
          ),
          isTrue,
        );
        expect(
          presenterChannelCalls.any(
            (c) =>
                c.method == 'setKeepScreenOn' && c.arguments['enabled'] == false,
          ),
          isTrue,
        );
        expect(client.calls, contains('endRemoteInputSession:pc-1'));
      },
    );

    testWidgets(
      'hold-to-point Pointer button streams clamped gyro moves and stops on release',
      (tester) async {
        installChannelMocks(tester);

        final client = _MockPresenterClient();
        final gyroStream = StreamController<GyroscopeEvent>();
        addTearDown(gyroStream.close);

        await tester.pumpWidget(
          wrap(
            PresenterPage(
              client: client,
              initialPc: pcA,
              availablePcs: const [pcA],
              gyroStreamFactory: () => gyroStream.stream,
              initialGyroAvailability: true,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final pointerFinder = find.byKey(const Key('presenter-pointer-button'));
        expect(pointerFinder, findsOneWidget);

        final gesture = await tester.startGesture(tester.getCenter(pointerFinder));
        await tester.pump();
        expect(gyroStream.hasListener, isTrue);

        final t0 = DateTime(2026, 12, 19, 12, 0, 0);
        gyroStream.add(GyroscopeEvent(-0.5, -0.5, 0.0, t0));
        await tester.pump(const Duration(milliseconds: 30));

        expect(client.moveCalls, isNotEmpty);
        expect(client.moveCalls.first['dx']!.abs(), lessThanOrEqualTo(1000.0));
        expect(client.moveCalls.first['dy']!.abs(), lessThanOrEqualTo(1000.0));

        await gesture.up();
        await tester.pump();
        expect(gyroStream.hasListener, isFalse);
      },
    );

    testWidgets(
      'hides Pointer button cleanly when gyroscope hardware is missing while keeping slide and timer controls active',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        installChannelMocks(tester);
        mockHasGyroscope = false;

        final client = _MockPresenterClient();

        await tester.pumpWidget(
          wrap(
            PresenterPage(
              client: client,
              initialPc: pcA,
              availablePcs: const [pcA],
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('presenter-pointer-button')), findsNothing);
        expect(find.byKey(const Key('presenter-next-button')), findsOneWidget);
        expect(find.byKey(const Key('presenter-prev-button')), findsOneWidget);

        await tester.tap(find.byKey(const Key('presenter-next-button')));
        await tester.pump(const Duration(milliseconds: 30));
        expect(client.keyCalls, [PresenterKeys.nextSlide]);
      },
    );

    testWidgets(
      'timer start, pause, and reset update MM:SS display without dropping slide input',
      (tester) async {
        installChannelMocks(tester);

        var now = DateTime(2026, 12, 19, 12, 0, 0);
        final timerController = PresenterTimerController(
          now: () => now,
          tickInterval: const Duration(milliseconds: 100),
        );
        addTearDown(timerController.dispose);

        final client = _MockPresenterClient();

        await tester.pumpWidget(
          wrap(
            PresenterPage(
              client: client,
              initialPc: pcA,
              availablePcs: const [pcA],
              timerController: timerController,
              initialGyroAvailability: false,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('00:00'), findsOneWidget);

        await tester.tap(find.byKey(const Key('presenter-timer-toggle')));
        await tester.pump();

        now = now.add(const Duration(seconds: 75));
        await tester.pump(const Duration(milliseconds: 150));
        expect(find.text('01:15'), findsOneWidget);

        // Slide tap while timer is running still dispatches cleanly.
        await tester.tap(find.byKey(const Key('presenter-next-button')));
        await tester.pump(const Duration(milliseconds: 30));
        expect(client.keyCalls, [PresenterKeys.nextSlide]);

        // Pause timer.
        await tester.tap(find.byKey(const Key('presenter-timer-toggle')));
        await tester.pump();
        now = now.add(const Duration(seconds: 30));
        await tester.pump(const Duration(milliseconds: 150));
        expect(find.text('01:15'), findsOneWidget);

        // Reset timer.
        await tester.tap(find.byKey(const Key('presenter-timer-reset')));
        await tester.pump();
        expect(find.text('00:00'), findsOneWidget);
      },
    );

    testWidgets('shows locked (423) error banner and blocks slide keys', (tester) async {
      installChannelMocks(tester);

      final client = _MockPresenterClient()
        ..startException = const RemoteInputLockedException('Windows session locked');

      await tester.pumpWidget(
        wrap(
          PresenterPage(
            client: client,
            initialPc: pcA,
            availablePcs: const [pcA],
            initialGyroAvailability: false,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Bloqueado (423)'), findsOneWidget);
      expect(find.text('Windows session locked'), findsOneWidget);

      await tester.tap(find.byKey(const Key('presenter-next-button')));
      await tester.pump(const Duration(milliseconds: 30));
      expect(client.keyCalls, isEmpty);
    });

    testWidgets('shows rate-limit (429) warning SnackBar', (tester) async {
      installChannelMocks(tester);

      final client = _MockPresenterClient()
        ..keyException = const RemoteInputRateLimitException('Too many events');

      await tester.pumpWidget(
        wrap(
          PresenterPage(
            client: client,
            initialPc: pcA,
            availablePcs: const [pcA],
            initialGyroAvailability: false,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('presenter-next-button')));
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('Too many events'), findsOneWidget);
    });
  });

  group('Presenter entry points', () {
    testWidgets('RemoteInputCard renders Presenter button and triggers onOpenPresenter', (tester) async {
      var openedPresenter = false;

      await tester.pumpWidget(
        wrap(
          Scaffold(
            body: RemoteInputCard(
              targetPc: pcA,
              onOpenPresenter: () => openedPresenter = true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final presenterButton = find.byKey(const Key('open-presenter-button'));
      expect(presenterButton, findsOneWidget);

      await tester.tap(presenterButton);
      await tester.pump();
      expect(openedPresenter, isTrue);
    });

    testWidgets(
      'TrackpadPage AppBar opens PresenterPage and restores landscape orientation on return',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        installChannelMocks(tester);

        final client = _MockPresenterClient();
        final streamController = DesktopStreamController(decodePreview: false);
        addTearDown(streamController.dispose);

        await tester.pumpWidget(
          wrap(
            TrackpadPage(
              client: client,
              initialPc: pcA,
              availablePcs: const [pcA],
              streamController: streamController,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final openPresenterButton =
            find.byKey(const Key('open-presenter-appbar-button'));
        expect(openPresenterButton, findsOneWidget);

        platformChannelCalls.clear();
        await tester.tap(openPresenterButton);
        await tester.pumpAndSettle();

        expect(find.byType(PresenterPage), findsOneWidget);
        // TrackpadPage cleared landscape orientation when PresenterPage was pushed on top.
        final orientationCallsOnPush = platformChannelCalls
            .where((c) => c.method == 'SystemChrome.setPreferredOrientations')
            .toList();
        expect(orientationCallsOnPush, isNotEmpty);
        expect(orientationCallsOnPush.last.arguments, isEmpty);

        // Popping PresenterPage restores TrackpadPage landscape orientation.
        platformChannelCalls.clear();
        await tester.pageBack();
        await tester.pumpAndSettle();

        expect(find.byType(TrackpadPage), findsOneWidget);
        final orientationCallsOnPop = platformChannelCalls
            .where((c) => c.method == 'SystemChrome.setPreferredOrientations')
            .toList();
        expect(orientationCallsOnPop, isNotEmpty);
        expect(
          orientationCallsOnPop.last.arguments,
          containsAll(<String>[
            'DeviceOrientation.landscapeLeft',
            'DeviceOrientation.landscapeRight',
          ]),
        );
      },
    );
  });
}
