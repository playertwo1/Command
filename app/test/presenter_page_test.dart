import 'dart:async';
import 'dart:ui' show Tristate;

import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/desktop_stream/desktop_stream_controller.dart';
import 'package:command/src/remote_input/presenter_page.dart';
import 'package:command/src/remote_input/presenter_platform_controls.dart';
import 'package:command/src/remote_input/presenter_timer_controller.dart';
import 'package:command/src/remote_input/remote_input_card.dart';
import 'package:command/src/remote_input/trackpad_page.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sensors_plus/sensors_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
      variant: TargetPlatformVariant.only(TargetPlatform.android),
      (tester) async {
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
      variant: TargetPlatformVariant.only(TargetPlatform.android),
      (tester) async {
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

      expect(find.text(tr('Bloqueado')), findsOneWidget);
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

    testWidgets(
      'supports Tab focus traversal with visible 2.5px focus ring and Enter/Space activation across slideshow, pointer toggle, nudge pad, and slide controls',
      (tester) async {
        installChannelMocks(tester);
        SharedPreferences.setMockInitialValues({});
        AppLanguage.choice.value = 'en';
        addTearDown(() => AppLanguage.choice.value = 'auto');

        final client = _MockPresenterClient();
        final gyroStream = StreamController<GyroscopeEvent>.broadcast();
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

        Future<void> tabToControl(Key key) async {
          final target = find.byKey(key);
          expect(target, findsOneWidget);
          for (var i = 0; i < 30; i++) {
            await tester.sendKeyEvent(LogicalKeyboardKey.tab);
            await tester.pump();
            final focusNode = FocusManager.instance.primaryFocus;
            final ctx = focusNode?.context;
            if (ctx != null) {
              var matched = false;
              ctx.visitAncestorElements((ancestor) {
                if (ancestor.widget.key == key) {
                  matched = true;
                  return false;
                }
                return true;
              });
              if (matched || ctx.widget.key == key) {
                return;
              }
            }
          }
          fail('Could not reach $key via Tab traversal');
        }

        // Verify Tab reaches slideshow action tile, shows 2.5px outer focus ring, and Enter activates it.
        await tabToControl(const Key('presenter-action-start'));
        final actionRingBox = tester.widget<DecoratedBox>(
          find.descendant(
            of: find.byKey(const Key('presenter-action-start')),
            matching: find.byWidgetPredicate(
              (w) =>
                  w is DecoratedBox &&
                  w.position == DecorationPosition.foreground,
            ),
          ),
        );
        final actionBorder =
            (actionRingBox.decoration as BoxDecoration).border as Border?;
        expect(actionBorder, isNotNull);
        expect(actionBorder!.top.width, 2.5);
        expect(actionBorder.top.strokeAlign, BorderSide.strokeAlignOutside);

        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump(const Duration(milliseconds: 30));
        expect(client.keyCalls, contains(PresenterKeys.startFromBeginning));

        // Tab to pointer button and toggle on/off via Space and Enter.
        await tabToControl(const Key('presenter-pointer-button'));
        expect(gyroStream.hasListener, isFalse);

        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pump();
        expect(gyroStream.hasListener, isTrue);

        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        expect(gyroStream.hasListener, isFalse);

        // Tab to nudge pad expand toggle and expand with Space.
        await tabToControl(const Key('presenter-nudge-pad-toggle'));
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('presenter-nudge-pad')), findsOneWidget);

        // Tab to nudge-left and nudge-up buttons and activate with Enter / Space.
        await tabToControl(const Key('presenter-nudge-left'));
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump(const Duration(milliseconds: 30));

        await tabToControl(const Key('presenter-nudge-up'));
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pump(const Duration(milliseconds: 30));

        expect(client.moveCalls, hasLength(2));
        expect(client.moveCalls[0]['dx'], -PresenterPage.pointerNudgeStep);
        expect(client.moveCalls[0]['dy'], 0.0);
        expect(client.moveCalls[1]['dx'], 0.0);
        expect(client.moveCalls[1]['dy'], -PresenterPage.pointerNudgeStep);

        // Tab to Next slide button and activate with Space.
        await tabToControl(const Key('presenter-next-button'));
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pump(const Duration(milliseconds: 30));
        expect(client.keyCalls, contains(PresenterKeys.nextSlide));
      },
    );

    testWidgets(
      'exposes single concise semantic labels without duplicate child text nodes, plus accurate enabled and toggled states',
      (tester) async {
        installChannelMocks(tester);
        SharedPreferences.setMockInitialValues({});
        AppLanguage.choice.value = 'en';
        addTearDown(() => AppLanguage.choice.value = 'auto');

        final semanticsHandle = tester.ensureSemantics();
        try {
          final client = _MockPresenterClient();
          final gyroStream = StreamController<GyroscopeEvent>.broadcast();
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

          // Slide navigation button: single label, button role, enabled, no child text nodes.
          final nextNode = tester.getSemantics(
            find.byKey(const Key('presenter-next-button')),
          );
          expect(nextNode.label, 'Next slide');
          expect(nextNode.flagsCollection.isButton, isTrue);
          expect(nextNode.flagsCollection.isEnabled, Tristate.isTrue);
          expect(nextNode.childrenCount, 0);

          // Slideshow action tile: single label with shortcut, button role, no child text nodes.
          final startNode = tester.getSemantics(
            find.byKey(const Key('presenter-action-start')),
          );
          expect(startNode.label, 'Start from beginning (F5)');
          expect(startNode.flagsCollection.isButton, isTrue);
          expect(startNode.flagsCollection.isEnabled, Tristate.isTrue);
          expect(startNode.childrenCount, 0);

          // Pointer button: single label, button role, toggled=false initially, toggled=true after toggle.
          final pointerNodeBefore = tester.getSemantics(
            find.byKey(const Key('presenter-pointer-button')),
          );
          expect(pointerNodeBefore.label, 'Pointer — Hold to point');
          expect(pointerNodeBefore.flagsCollection.isButton, isTrue);
          expect(pointerNodeBefore.flagsCollection.isEnabled, Tristate.isTrue);
          expect(pointerNodeBefore.flagsCollection.isToggled, Tristate.isFalse);
          expect(pointerNodeBefore.childrenCount, 0);

          // Toggle pointer via semantics action (as TalkBack/VoiceOver/Switch Access does).
          tester.semantics.tap(
            find.semantics.byLabel('Pointer — Hold to point'),
          );
          await tester.pump();

          final pointerNodeAfter = tester.getSemantics(
            find.byKey(const Key('presenter-pointer-button')),
          );
          expect(pointerNodeAfter.label, 'Pointer — Pointing…');
          expect(pointerNodeAfter.flagsCollection.isToggled, Tristate.isTrue);
          expect(pointerNodeAfter.childrenCount, 0);

          // Verify disabled semantics when session is locked (423).
          final lockedClient = _MockPresenterClient()
            ..startException =
                const RemoteInputLockedException('Windows session locked');
          await tester.pumpWidget(
            wrap(
              PresenterPage(
                key: const ValueKey('locked-presenter'),
                client: lockedClient,
                initialPc: pcA,
                availablePcs: const [pcA],
                initialGyroAvailability: false,
              ),
            ),
          );
          await tester.pumpAndSettle();

          final disabledNextNode = tester.getSemantics(
            find.byKey(const Key('presenter-next-button')),
          );
          expect(disabledNextNode.label, 'Next slide');
          expect(disabledNextNode.flagsCollection.isButton, isTrue);
          expect(disabledNextNode.flagsCollection.isEnabled, Tristate.isFalse);
          expect(disabledNextNode.childrenCount, 0);
        } finally {
          semanticsHandle.dispose();
        }
      },
    );

    testWidgets(
      'disabling motion pointer in Presenter Options stops gyro stream, shows directional nudge pad, and persists across route re-entry',
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
      (tester) async {
        installChannelMocks(tester);
        SharedPreferences.setMockInitialValues({});
        AppLanguage.choice.value = 'en';
        addTearDown(() => AppLanguage.choice.value = 'auto');

        final client = _MockPresenterClient();
        final gyroStream = StreamController<GyroscopeEvent>.broadcast();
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

        expect(find.byKey(const Key('presenter-pointer-button')), findsOneWidget);
        expect(find.byKey(const Key('presenter-nudge-pad')), findsNothing);

        // Open Presenter Options sheet and turn off motion pointer.
        await tester.tap(find.byKey(const Key('presenter-options-button')));
        await tester.pumpAndSettle();

        expect(find.text('Presenter options'), findsOneWidget);
        expect(
          find.byKey(const Key('presenter-option-motion-switch')),
          findsOneWidget,
        );
        // Non-Android host hides the Android-only volume toggle.
        expect(
          find.byKey(const Key('presenter-option-volume-switch')),
          findsNothing,
        );

        await tester.tap(find.byKey(const Key('presenter-option-motion-switch')));
        await tester.pumpAndSettle();

        // Dismiss sheet.
        await tester.tap(find.byKey(const Key('presenter-options-close')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('presenter-pointer-button')), findsNothing);
        expect(find.byKey(const Key('presenter-nudge-pad')), findsOneWidget);

        // Directional nudge buttons send clamped relative moves.
        await tester.tap(find.byKey(const Key('presenter-nudge-right')));
        await tester.pump(const Duration(milliseconds: 30));
        await tester.tap(find.byKey(const Key('presenter-nudge-down')));
        await tester.pump(const Duration(milliseconds: 30));

        expect(client.moveCalls, hasLength(2));
        expect(client.moveCalls[0]['dx'], PresenterPage.pointerNudgeStep);
        expect(client.moveCalls[0]['dy'], 0.0);
        expect(client.moveCalls[1]['dx'], 0.0);
        expect(client.moveCalls[1]['dy'], PresenterPage.pointerNudgeStep);

        // Re-entering PresenterPage preserves motion-disabled state.
        await tester.pumpWidget(
          wrap(
            PresenterPage(
              key: const ValueKey('reentered-presenter'),
              client: client,
              initialPc: pcA,
              availablePcs: const [pcA],
              gyroStreamFactory: () => gyroStream.stream,
              initialGyroAvailability: true,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('presenter-pointer-button')), findsNothing);
        expect(find.byKey(const Key('presenter-nudge-pad')), findsOneWidget);
      },
    );

    testWidgets(
      'disabling Android volume-key navigation immediately calls setVolumeKeyIntercept(false), ignores volume keys, and persists across route re-entry',
      variant: TargetPlatformVariant.only(TargetPlatform.android),
      (tester) async {
        installChannelMocks(tester);
        SharedPreferences.setMockInitialValues({});
        AppLanguage.choice.value = 'en';
        addTearDown(() => AppLanguage.choice.value = 'auto');

        final client = _MockPresenterClient();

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

        expect(find.text('Volume keys navigate slides'), findsOneWidget);

        // Open Presenter Options sheet and turn off Android volume-key navigation.
        await tester.tap(find.byKey(const Key('presenter-options-button')));
        await tester.pumpAndSettle();

        final volumeSwitch = find.byKey(
          const Key('presenter-option-volume-switch'),
        );
        expect(volumeSwitch, findsOneWidget);

        presenterChannelCalls.clear();
        await tester.tap(volumeSwitch);
        await tester.pumpAndSettle();

        expect(
          presenterChannelCalls.any(
            (c) =>
                c.method == 'setVolumeKeyIntercept' &&
                c.arguments['enabled'] == false,
          ),
          isTrue,
        );

        // Close sheet.
        await tester.tap(find.byKey(const Key('presenter-options-close')));
        await tester.pumpAndSettle();

        // Hint text is hidden and volume keys no longer advance slides.
        expect(find.text('Volume keys navigate slides'), findsNothing);
        await sendNativeVolumeKey(tester, 'down');
        await tester.pump(const Duration(milliseconds: 30));
        expect(client.keyCalls, isEmpty);

        // Re-entering PresenterPage restores disabled volume-key intercept.
        presenterChannelCalls.clear();
        await tester.pumpWidget(
          wrap(
            PresenterPage(
              key: const ValueKey('reentered-android-presenter'),
              client: client,
              initialPc: pcA,
              availablePcs: const [pcA],
              initialGyroAvailability: false,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final interceptCalls = presenterChannelCalls
            .where((c) => c.method == 'setVolumeKeyIntercept')
            .toList();
        expect(interceptCalls, isNotEmpty);
        expect(interceptCalls.last.arguments['enabled'], isFalse);

        await sendNativeVolumeKey(tester, 'down');
        await tester.pump(const Duration(milliseconds: 30));
        expect(client.keyCalls, isEmpty);
      },
    );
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
      'TrackpadPage AppBar opens PresenterPage and returns without locking orientation',
      variant: TargetPlatformVariant.only(TargetPlatform.android),
      (tester) async {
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
        // TrackpadPage does not lock device orientation (WCAG 2.2 SC 1.3.4).
        final orientationCallsOnPush = platformChannelCalls
            .where((c) => c.method == 'SystemChrome.setPreferredOrientations')
            .toList();
        expect(orientationCallsOnPush, isEmpty);

        // Popping PresenterPage returns to TrackpadPage without forcing landscape.
        platformChannelCalls.clear();
        await tester.pageBack();
        await tester.pumpAndSettle();

        expect(find.byType(TrackpadPage), findsOneWidget);
        final orientationCallsOnPop = platformChannelCalls
            .where((c) => c.method == 'SystemChrome.setPreferredOrientations')
            .toList();
        expect(orientationCallsOnPop, isEmpty);
      },
    );
  });
}
