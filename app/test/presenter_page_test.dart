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
import 'package:flutter/rendering.dart';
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

  Widget wrap(Widget child, {TextScaler textScaler = TextScaler.noScaling}) {
    return MaterialApp(
      navigatorObservers: [trackpadRouteObserver],
      builder: (context, inner) {
        final mq = MediaQuery.of(context);
        return MediaQuery(
          data: mq.copyWith(textScaler: textScaler),
          child: inner!,
        );
      },
      home: child,
    );
  }

  void setViewport(WidgetTester tester, Size size) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
  }

  void expectTextNotTruncated(
    WidgetTester tester,
    Key tileKey,
    String expectedLabel,
  ) {
    final textFinder = find.descendant(
      of: find.byKey(tileKey),
      matching: find.text(expectedLabel),
    );
    expect(textFinder, findsOneWidget);

    final textWidget = tester.widget<Text>(textFinder);
    final renderParagraph = tester.renderObject<RenderParagraph>(textFinder);
    final textScaler =
        MediaQuery.textScalerOf(tester.element(textFinder));

    final painter = TextPainter(
      text: TextSpan(
        text: textWidget.data,
        style: DefaultTextStyle.of(tester.element(textFinder))
            .style
            .merge(textWidget.style),
      ),
      maxLines: textWidget.maxLines,
      textDirection: TextDirection.ltr,
      textScaler: textScaler,
    )..layout(maxWidth: renderParagraph.size.width + 0.5);

    expect(
      painter.didExceedMaxLines,
      isFalse,
      reason: 'Label "$expectedLabel" in $tileKey was truncated at width '
          '${renderParagraph.size.width.toStringAsFixed(1)}px',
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
      '800x360 landscape renders two-pane layout with >=88px visible slide buttons in connected and locked states',
      variant: TargetPlatformVariant.only(TargetPlatform.android),
      (tester) async {
        installChannelMocks(tester);
        setViewport(tester, const Size(800, 360));
        AppLanguage.choice.value = 'pt';
        addTearDown(() => AppLanguage.choice.value = 'auto');

        // Connected state.
        final connectedClient = _MockPresenterClient();
        await tester.pumpWidget(
          wrap(
            PresenterPage(
              client: connectedClient,
              initialPc: pcA,
              availablePcs: const [pcA],
              initialGyroAvailability: true,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        final prevRect =
            tester.getRect(find.byKey(const Key('presenter-prev-button')));
        final nextRect =
            tester.getRect(find.byKey(const Key('presenter-next-button')));
        final timerRect =
            tester.getRect(find.byKey(const Key('presenter-timer-display')));

        expect(prevRect.height, greaterThanOrEqualTo(88.0));
        expect(nextRect.height, greaterThanOrEqualTo(88.0));
        expect(prevRect.top, greaterThanOrEqualTo(0.0));
        expect(prevRect.bottom, lessThanOrEqualTo(360.0));
        expect(nextRect.top, greaterThanOrEqualTo(0.0));
        expect(nextRect.bottom, lessThanOrEqualTo(360.0));
        // Two-pane layout keeps slide buttons in the right pane beside the left controls.
        expect(prevRect.left, greaterThan(timerRect.left));
        expect(nextRect.left, greaterThan(timerRect.left));

        // Slide buttons are immediately tappable without scrolling.
        await tester.tap(find.byKey(const Key('presenter-next-button')));
        await tester.pump(const Duration(milliseconds: 30));
        await tester.tap(find.byKey(const Key('presenter-prev-button')));
        await tester.pump(const Duration(milliseconds: 30));
        expect(connectedClient.keyCalls, [
          PresenterKeys.nextSlide,
          PresenterKeys.previousSlide,
        ]);

        // Locked state with TrackpadErrorBanner visible.
        final lockedClient = _MockPresenterClient()
          ..startException =
              const RemoteInputLockedException('Windows session locked');
        await tester.pumpWidget(
          wrap(
            PresenterPage(
              key: const ValueKey('locked-landscape'),
              client: lockedClient,
              initialPc: pcA,
              availablePcs: const [pcA],
              initialGyroAvailability: true,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('Windows session locked'), findsOneWidget);

        final lockedPrevRect =
            tester.getRect(find.byKey(const Key('presenter-prev-button')));
        final lockedNextRect =
            tester.getRect(find.byKey(const Key('presenter-next-button')));
        expect(lockedPrevRect.height, greaterThanOrEqualTo(88.0));
        expect(lockedNextRect.height, greaterThanOrEqualTo(88.0));
        expect(lockedPrevRect.bottom, lessThanOrEqualTo(360.0));
        expect(lockedNextRect.bottom, lessThanOrEqualTo(360.0));
      },
    );

    testWidgets(
      '360x640 portrait at 1.0x, 1.5x, and 2.0x text scales renders without overflow and keeps controls reachable',
      variant: TargetPlatformVariant.only(TargetPlatform.android),
      (tester) async {
        installChannelMocks(tester);
        setViewport(tester, const Size(360, 640));
        AppLanguage.choice.value = 'pt';
        addTearDown(() => AppLanguage.choice.value = 'auto');

        for (final scale in [1.0, 1.5, 2.0]) {
          for (final locked in [false, true]) {
            final errors = <FlutterErrorDetails>[];
            final previousOnError = FlutterError.onError;
            FlutterError.onError = (details) {
              errors.add(details);
            };
            try {
              final client = _MockPresenterClient();
              if (locked) {
                client.startException =
                    const RemoteInputLockedException('Sessão bloqueada');
              }

              await tester.pumpWidget(
                wrap(
                  PresenterPage(
                    key: ValueKey('portrait-$scale-$locked'),
                    client: client,
                    initialPc: pcA,
                    availablePcs: const [pcA],
                    initialGyroAvailability: true,
                  ),
                  textScaler: TextScaler.linear(scale),
                ),
              );
              await tester.pumpAndSettle();
              expect(
                errors,
                isEmpty,
                reason: 'Overflow at 360x640 scale=$scale locked=$locked:\n'
                    '${errors.map((e) => e.toString()).join('\n---\n')}',
              );

              // Scroll to reach Next button at the bottom of the portrait layout.
              final nextButton = find.byKey(const Key('presenter-next-button'));
              await tester.scrollUntilVisible(
                nextButton,
                160.0,
                scrollable: find.byType(Scrollable).first,
              );
              await tester.pumpAndSettle();
              expect(
                errors,
                isEmpty,
                reason: 'Overflow after scroll at 360x640 scale=$scale locked=$locked:\n'
                    '${errors.map((e) => e.toString()).join('\n---\n')}',
              );

              if (!locked) {
                await tester.tap(nextButton);
                await tester.pump(const Duration(milliseconds: 30));
                expect(client.keyCalls, contains(PresenterKeys.nextSlide));
              }
            } finally {
              FlutterError.onError = previousOnError;
            }
          }
        }
      },
    );

    testWidgets(
      'Portuguese slideshow action labels render without truncation at 320x568 and 360x640',
      (tester) async {
        installChannelMocks(tester);
        AppLanguage.choice.value = 'pt';
        addTearDown(() => AppLanguage.choice.value = 'auto');

        for (final viewport in [const Size(320, 568), const Size(360, 640)]) {
          setViewport(tester, viewport);
          final client = _MockPresenterClient();

          await tester.pumpWidget(
            wrap(
              PresenterPage(
                key: ValueKey('pt-${viewport.width}x${viewport.height}'),
                client: client,
                initialPc: pcA,
                availablePcs: const [pcA],
                initialGyroAvailability: true,
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          // Verify 2x2 grid arrangement on narrow portrait screens.
          final startRect =
              tester.getRect(find.byKey(const Key('presenter-action-start')));
          final currentRect =
              tester.getRect(find.byKey(const Key('presenter-action-current')));
          final blankRect =
              tester.getRect(find.byKey(const Key('presenter-action-blank')));
          final endRect =
              tester.getRect(find.byKey(const Key('presenter-action-end')));

          expect(startRect.top, closeTo(currentRect.top, 1.0));
          expect(blankRect.top, greaterThan(startRect.bottom));
          expect(blankRect.top, closeTo(endRect.top, 1.0));

          expectTextNotTruncated(
            tester,
            const Key('presenter-action-start'),
            'Iniciar do início',
          );
          expectTextNotTruncated(
            tester,
            const Key('presenter-action-current'),
            'Slide atual',
          );
          expectTextNotTruncated(
            tester,
            const Key('presenter-action-blank'),
            'Tela preta',
          );
          expectTextNotTruncated(
            tester,
            const Key('presenter-action-end'),
            'Encerrar',
          );
        }
      },
    );

    testWidgets(
      'presenter-pointer-button exposes accessible semantics, toggles via Enter/Space and semantic tap, preserves touch hold without double-trigger, and stops on background or blocked state',
      (tester) async {
        installChannelMocks(tester);
        final semanticsHandle = tester.ensureSemantics();
        try {
          AppLanguage.choice.value = 'pt';
          addTearDown(() => AppLanguage.choice.value = 'auto');

          final client = _MockPresenterClient();
          var gyroStream = StreamController<GyroscopeEvent>.broadcast();
          addTearDown(() => gyroStream.close());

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

          // Focusable descendant exists for keyboard navigation.
          final focusFinder = find.descendant(
            of: pointerFinder,
            matching: find.byType(Focus),
          );
          expect(focusFinder, findsWidgets);

          // Verify button semantics, tap action, initial toggled=false, and non-duplicated label.
          var semanticsData = tester.getSemantics(pointerFinder).getSemanticsData();
          expect(semanticsData.flagsCollection.isButton, isTrue);
          expect(semanticsData.hasAction(SemanticsAction.tap), isTrue);
          expect(semanticsData.flagsCollection.isToggled, isNot(Tristate.isTrue));
          expect(semanticsData.label, equals('Ponteiro'));
          expect(semanticsData.label, isNot(contains('Segure para apontar')));

          // Focus the pointer button and toggle ON with Enter.
          final pointerListenerFinder = find.descendant(
            of: pointerFinder,
            matching: find.byType(Listener),
          );
          final focusNode = Focus.of(tester.element(pointerListenerFinder.first));
          focusNode.requestFocus();
          await tester.pump();

          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pump();
          expect(gyroStream.hasListener, isTrue);

          semanticsData = tester.getSemantics(pointerFinder).getSemanticsData();
          expect(semanticsData.flagsCollection.isToggled, equals(Tristate.isTrue));

          final t0 = DateTime(2026, 12, 19, 12, 0, 0);
          gyroStream.add(GyroscopeEvent(-0.4, -0.4, 0.0, t0));
          await tester.pump(const Duration(milliseconds: 30));
          expect(client.moveCalls, isNotEmpty);

          // Toggle OFF with Space.
          await tester.sendKeyEvent(LogicalKeyboardKey.space);
          await tester.pump();
          expect(gyroStream.hasListener, isFalse);

          semanticsData = tester.getSemantics(pointerFinder).getSemanticsData();
          expect(semanticsData.flagsCollection.isToggled, equals(Tristate.isFalse));

          // Semantic tap toggles ON and OFF cleanly.
          tester.semantics.tap(find.semantics.byLabel('Ponteiro'));
          await tester.pump();
          expect(gyroStream.hasListener, isTrue);
          expect(
            tester.getSemantics(pointerFinder).getSemanticsData().flagsCollection.isToggled,
            equals(Tristate.isTrue),
          );

          // Backgrounding automatically stops a latched pointer session.
          tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
          await tester.pump();
          expect(gyroStream.hasListener, isFalse);
          expect(
            tester.getSemantics(pointerFinder).getSemanticsData().flagsCollection.isToggled,
            equals(Tristate.isFalse),
          );

          tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
          await tester.pump();

          // Touch hold starts pointing and stops cleanly on release without double-triggering back ON.
          client.moveCalls.clear();
          final gesture = await tester.startGesture(tester.getCenter(pointerFinder));
          await tester.pump();
          expect(gyroStream.hasListener, isTrue);

          gyroStream.add(
            GyroscopeEvent(-0.3, -0.3, 0.0, t0.add(const Duration(milliseconds: 50))),
          );
          await tester.pump(const Duration(milliseconds: 30));
          expect(client.moveCalls, isNotEmpty);

          await gesture.up();
          await tester.pumpAndSettle();
          expect(gyroStream.hasListener, isFalse);
          expect(
            tester.getSemantics(pointerFinder).getSemanticsData().flagsCollection.isToggled,
            equals(Tristate.isFalse),
          );

          // Latched pointer stops automatically when session enters a blocked state.
          tester.semantics.tap(find.semantics.byLabel('Ponteiro'));
          await tester.pump();
          expect(gyroStream.hasListener, isTrue);

          client.keyException = const RemoteInputLockedException('PC locked');
          await tester.tap(find.byKey(const Key('presenter-next-button')));
          await tester.pumpAndSettle();
          expect(gyroStream.hasListener, isFalse);
        } finally {
          semanticsHandle.dispose();
        }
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
