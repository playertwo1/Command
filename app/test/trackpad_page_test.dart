import 'dart:async';
import 'dart:convert';
import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/desktop_stream/desktop_stream_controller.dart';
import 'package:command/src/desktop_stream/screen_coordinate_mapper.dart';
import 'package:command/src/remote_input/pointer_input_queue.dart';
import 'package:command/src/remote_input/remote_input_card.dart';
import 'package:command/src/remote_input/trackpad_bottom_actions.dart';
import 'package:command/src/remote_input/trackpad_header_widgets.dart';
import 'package:command/src/remote_input/trackpad_page.dart';
import 'package:command/src/remote_input/trackpad_settings.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class MockRemoteInputClient extends CommandClient {
  MockRemoteInputClient({super.baseUrl = 'https://test.deck'});

  final List<String> calls = [];
  final List<Map<String, dynamic>> moveCalls = [];
  final List<Map<String, dynamic>> clickCalls = [];
  final List<Map<String, dynamic>> scrollCalls = [];
  final List<String> keyCalls = [];
  final List<String> textCalls = [];

  bool throwOnStart = false;
  Exception? startException;
  Future<void> Function(double dx, double dy)? onMove;
  Future<void> Function(int deltaX, int deltaY)? onScroll;
  Future<void> Function(String key)? onKey;
  Future<void> Function(String text)? onText;
  Exception? inputException;

  @override
  Future<RemoteControlSessionInfo> startRemoteInputSession({
    String? deviceId,
  }) async {
    calls.add('startRemoteInputSession');
    if (throwOnStart && startException != null) {
      throw startException!;
    }
    return RemoteControlSessionInfo(
      sessionId: 'sess-test',
      deviceId: deviceId ?? 'dev-test',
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
    moveCalls.add({'dx': dx, 'dy': dy});
    if (onMove != null) {
      await onMove!(dx, dy);
    }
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
    calls.add('sendMouseClick');
    if (inputException != null) {
      throw inputException!;
    }
    final map = <String, dynamic>{'button': button, 'action': action};
    if (normalizedX != null) map['normalizedX'] = normalizedX;
    if (normalizedY != null) map['normalizedY'] = normalizedY;
    if (displayId != null) map['displayId'] = displayId;
    clickCalls.add(map);
  }

  @override
  Future<void> sendMouseScroll(
    int deltaX,
    int deltaY, {
    String? deviceId,
  }) async {
    calls.add('sendMouseScroll');
    scrollCalls.add({'deltaX': deltaX, 'deltaY': deltaY});
    if (onScroll != null) {
      await onScroll!(deltaX, deltaY);
    }
  }

  @override
  Future<void> sendKeyInput(String key, {String? deviceId}) async {
    calls.add('sendKeyInput');
    keyCalls.add(key);
    if (onKey != null) {
      await onKey!(key);
    }
    if (inputException != null) {
      throw inputException!;
    }
  }

  @override
  Future<void> sendTextInput(String text, {String? deviceId}) async {
    calls.add('sendTextInput');
    textCalls.add(text);
    if (onText != null) {
      await onText!(text);
    }
    if (inputException != null) {
      throw inputException!;
    }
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

  Widget buildTestableWidget(Widget child) {
    return MaterialApp(home: child);
  }

  group('TrackpadPage UI & Gestures', () {
    testWidgets(
      'Trackpad does not force orientation on Android during push, cover, pop, and reentry',
      variant: TargetPlatformVariant.only(TargetPlatform.android),
      (tester) async {
        final messenger = tester.binding.defaultBinaryMessenger;
        final calls = <List<Object?>>[];
        messenger.setMockMethodCallHandler(SystemChannels.platform, (
          call,
        ) async {
          if (call.method == 'SystemChrome.setPreferredOrientations') {
            calls.add(List<Object?>.from(call.arguments as List));
          }
          return null;
        });
        addTearDown(
          () =>
              messenger.setMockMethodCallHandler(SystemChannels.platform, null),
        );

        final navigator = GlobalKey<NavigatorState>();
        final client = MockRemoteInputClient();
        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: navigator,
            navigatorObservers: [trackpadRouteObserver],
            home: const Scaffold(),
          ),
        );
        void enterTrackpad() => navigator.currentState!.push(
          MaterialPageRoute<void>(builder: (_) => TrackpadPage(client: client)),
        );

        enterTrackpad();
        await tester.pumpAndSettle();
        navigator.currentState!.push(
          MaterialPageRoute<void>(builder: (_) => const Scaffold()),
        );
        await tester.pumpAndSettle();
        navigator.currentState!.pop();
        await tester.pumpAndSettle();
        navigator.currentState!.pop();
        await tester.pumpAndSettle();
        enterTrackpad();
        await tester.pumpAndSettle();
        navigator.currentState!.pop();
        await tester.pumpAndSettle();

        expect(calls, isEmpty);
      },
    );

    testWidgets(
      'portrait and landscape viewports render without overflow with keyboard open and closed',
      (tester) async {
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final viewports = <Size>[
          const Size(390, 844),
          const Size(360, 800),
          const Size(844, 390),
        ];

        for (final size in viewports) {
          await tester.binding.setSurfaceSize(size);
          final client = MockRemoteInputClient();
          await tester.pumpWidget(
            buildTestableWidget(
              TrackpadPage(
                client: client,
                initialPc: pcA,
                availablePcs: const [pcA],
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(
            tester.takeException(),
            isNull,
            reason: 'closed keyboard at $size',
          );

          for (final key in const [
            Key('left-click-button'),
            Key('toggle-drag-lock-button'),
            Key('middle-click-button'),
            Key('scroll-up-button'),
            Key('toggle-keyboard-button'),
            Key('scroll-down-button'),
            Key('right-click-button'),
          ]) {
            final finder = find.byKey(key);
            expect(
              finder.hitTestable(),
              findsOneWidget,
              reason: '$key at $size',
            );
            final btnSize = tester.getSize(finder);
            expect(
              btnSize.width,
              greaterThanOrEqualTo(44.0),
              reason: '$key width at $size',
            );
            expect(
              btnSize.height,
              greaterThanOrEqualTo(44.0),
              reason: '$key height at $size',
            );
          }

          // Open keyboard panel and verify stability.
          await tester.tap(find.byKey(const Key('toggle-keyboard-button')));
          await tester.pumpAndSettle();
          expect(
            tester.takeException(),
            isNull,
            reason: 'open keyboard at $size',
          );
          expect(
            find.byKey(const Key('live-text-input')).hitTestable(),
            findsOneWidget,
          );
          expect(
            find.byKey(const Key('trackpad-gesture-area')),
            findsOneWidget,
          );

          // Close keyboard panel.
          await tester.tap(find.byKey(const Key('toggle-keyboard-button')));
          await tester.pumpAndSettle();
          expect(
            tester.takeException(),
            isNull,
            reason: 're-closed keyboard at $size',
          );
        }
      },
    );

    testWidgets(
      'drag-lock toggle supports keyboard Enter/Space, shortcut, and disables in direct-touch mode',
      (tester) async {
        final client = MockRemoteInputClient();
        await tester.pumpWidget(
          buildTestableWidget(
            TrackpadPage(
              client: client,
              initialPc: pcA,
              availablePcs: const [pcA],
            ),
          ),
        );
        await tester.pumpAndSettle();

        final dragLockFinder = find.byKey(const Key('toggle-drag-lock-button'));
        expect(dragLockFinder, findsOneWidget);

        // Move keyboard focus to toggle-drag-lock-button's own focus node.
        final focusFinder = find.descendant(
          of: dragLockFinder,
          matching: find.byType(Focus),
        );
        expect(focusFinder, findsWidgets);
        final focusElement = tester.element(focusFinder.first);
        final focusWidget = focusElement.widget as Focus;
        if (focusWidget.focusNode != null) {
          focusWidget.focusNode!.requestFocus();
        } else {
          Focus.of(
            tester.element(
              find
                  .descendant(
                    of: focusFinder.first,
                    matching: find.byType(Semantics),
                  )
                  .first,
            ),
          ).requestFocus();
        }
        await tester.pump();

        // Enter engages drag-lock.
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(client.clickCalls, [
          {'button': 'left', 'action': 'down'},
        ]);
        expect(find.byKey(const Key('drag-lock-pill')), findsOneWidget);

        // Space releases drag-lock.
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pumpAndSettle();
        expect(client.clickCalls, [
          {'button': 'left', 'action': 'down'},
          {'button': 'left', 'action': 'up'},
        ]);
        expect(find.byKey(const Key('drag-lock-pill')), findsNothing);

        // Keyboard shortcut Ctrl+Shift+D engages and releases drag-lock.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyD);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
        expect(client.clickCalls.last, {'button': 'left', 'action': 'down'});
        expect(find.byKey(const Key('drag-lock-pill')), findsOneWidget);

        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyD);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
        expect(client.clickCalls.last, {'button': 'left', 'action': 'up'});
        expect(find.byKey(const Key('drag-lock-pill')), findsNothing);

        // Switch to direct-touch mode -> drag-lock button is disabled.
        await tester.tap(find.byKey(const Key('toggle-input-mode-button')));
        await tester.pumpAndSettle();

        final disabledButton = tester.widget<AccessibleIconButton>(
          dragLockFinder,
        );
        expect(disabledButton.onPressed, isNull);

        final countBeforeTap = client.clickCalls.length;
        await tester.tap(dragLockFinder, warnIfMissed: false);
        await tester.pumpAndSettle();
        expect(client.clickCalls.length, countBeforeTap);
        expect(find.byKey(const Key('drag-lock-pill')), findsNothing);
      },
    );

    testWidgets(
      'stateful trackpad buttons expose hasToggledState and accurate isToggled transitions',
      (tester) async {
        final handle = tester.ensureSemantics();
        try {
          final client = MockRemoteInputClient();
          await tester.pumpWidget(
            buildTestableWidget(
              TrackpadPage(
                client: client,
                initialPc: pcA,
                availablePcs: const [pcA],
              ),
            ),
          );
          await tester.pumpAndSettle();

          // 1. toggle-stream-button (starts true -> tap -> false)
          final streamFinder = find.byKey(const Key('toggle-stream-button'));
          expect(
            tester.getSemantics(streamFinder),
            matchesSemantics(
              hasToggledState: true,
              isToggled: true,
              isButton: true,
              hasEnabledState: true,
              isEnabled: true,
              isFocusable: true,
              hasFocusAction: true,
              hasTapAction: true,
              label: tr('Pausar vídeo'),
            ),
          );
          await tester.tap(streamFinder);
          await tester.pumpAndSettle();
          expect(
            tester.getSemantics(streamFinder),
            matchesSemantics(
              hasToggledState: true,
              isToggled: false,
              isButton: true,
              hasEnabledState: true,
              isEnabled: true,
              isFocusable: true,
              hasFocusAction: true,
              hasTapAction: true,
              label: tr('Transmitir vídeo'),
            ),
          );

          // 2. toggle-input-mode-button (starts false -> tap -> true -> tap -> false)
          final inputModeFinder = find.byKey(
            const Key('toggle-input-mode-button'),
          );
          expect(
            tester.getSemantics(inputModeFinder),
            matchesSemantics(
              hasToggledState: true,
              isToggled: false,
              isButton: true,
              hasEnabledState: true,
              isEnabled: true,
              isFocusable: true,
              hasFocusAction: true,
              hasTapAction: true,
              label: tr('Mudar para Toque Direto'),
            ),
          );
          await tester.tap(inputModeFinder);
          await tester.pumpAndSettle();
          expect(
            tester.getSemantics(inputModeFinder),
            matchesSemantics(
              hasToggledState: true,
              isToggled: true,
              isButton: true,
              hasEnabledState: true,
              isEnabled: true,
              isFocusable: true,
              hasFocusAction: true,
              hasTapAction: true,
              label: tr('Mudar para Trackpad'),
            ),
          );
          // Switch back to trackpad mode so drag-lock is enabled.
          await tester.tap(inputModeFinder);
          await tester.pumpAndSettle();

          // 3. toggle-keyboard-button (starts false -> tap -> true)
          final keyboardFinder = find.byKey(
            const Key('toggle-keyboard-button'),
          );
          expect(
            tester.getSemantics(keyboardFinder),
            matchesSemantics(
              hasToggledState: true,
              isToggled: false,
              isButton: true,
              hasEnabledState: true,
              isEnabled: true,
              isFocusable: true,
              hasFocusAction: true,
              hasTapAction: true,
              label: tr('Alternar Teclado'),
            ),
          );
          await tester.tap(keyboardFinder);
          await tester.pumpAndSettle();
          expect(
            tester.getSemantics(keyboardFinder),
            matchesSemantics(
              hasToggledState: true,
              isToggled: true,
              isButton: true,
              hasEnabledState: true,
              isEnabled: true,
              isFocusable: true,
              hasFocusAction: true,
              hasTapAction: true,
              label: tr('Alternar Teclado'),
            ),
          );

          // 4. toggle-drag-lock-button (starts false -> tap -> true -> tap -> false)
          final dragLockFinder = find.byKey(
            const Key('toggle-drag-lock-button'),
          );
          expect(
            tester.getSemantics(dragLockFinder),
            matchesSemantics(
              hasToggledState: true,
              isToggled: false,
              isButton: true,
              hasEnabledState: true,
              isEnabled: true,
              isFocusable: true,
              hasFocusAction: true,
              hasTapAction: true,
              label: tr('Travar arraste'),
            ),
          );
          await tester.tap(dragLockFinder);
          await tester.pumpAndSettle();
          expect(
            tester.getSemantics(dragLockFinder),
            matchesSemantics(
              hasToggledState: true,
              isToggled: true,
              isButton: true,
              hasEnabledState: true,
              isEnabled: true,
              isFocusable: true,
              hasFocusAction: true,
              hasTapAction: true,
              label: tr('Soltar arraste'),
            ),
          );
          await tester.tap(dragLockFinder);
          await tester.pumpAndSettle();
          expect(
            tester.getSemantics(dragLockFinder),
            matchesSemantics(
              hasToggledState: true,
              isToggled: false,
              isButton: true,
              hasEnabledState: true,
              isEnabled: true,
              isFocusable: true,
              hasFocusAction: true,
              hasTapAction: true,
              label: tr('Travar arraste'),
            ),
          );
        } finally {
          handle.dispose();
        }
      },
    );

    testWidgets(
      'TrackpadStatusBadge and TrackpadErrorBanner expose liveRegion semantics and announce without stealing focus',
      (tester) async {
        final handle = tester.ensureSemantics();
        final announcements = <Map<String, dynamic>>[];
        tester.binding.defaultBinaryMessenger
            .setMockDecodedMessageHandler<dynamic>(
              SystemChannels.accessibility,
              (dynamic message) async {
                if (message is Map && message['type'] == 'announce') {
                  announcements.add(
                    Map<String, dynamic>.from(message['data'] as Map),
                  );
                }
                return null;
              },
            );
        addTearDown(() {
          tester.binding.defaultBinaryMessenger
              .setMockDecodedMessageHandler<dynamic>(
                SystemChannels.accessibility,
                null,
              );
        });

        try {
          final focusNode = FocusNode();
          addTearDown(focusNode.dispose);

          // Verify TrackpadErrorBanner liveRegion, assertiveness, and focus preservation.
          var bannerStatus = RemoteInputStatus.locked;
          late StateSetter setBannerState;
          await tester.pumpWidget(
            buildTestableWidget(
              StatefulBuilder(
                builder: (context, setState) {
                  setBannerState = setState;
                  return Scaffold(
                    body: Column(
                      children: [
                        ElevatedButton(
                          focusNode: focusNode,
                          onPressed: () {},
                          child: const Text('Keep Focus'),
                        ),
                        TrackpadErrorBanner(
                          status: bannerStatus,
                          statusMessage: null,
                          visible: true,
                          onReconnect: () {},
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          );
          focusNode.requestFocus();
          await tester.pump();
          expect(focusNode.hasFocus, isTrue);

          final bannerRegion = tester.widget<AccessibleStatusRegion>(
            find.descendant(
              of: find.byType(TrackpadErrorBanner),
              matching: find.byType(AccessibleStatusRegion),
            ),
          );
          expect(bannerRegion.assertiveness, Assertiveness.assertive);
          expect(
            tester
                .getSemantics(find.byType(TrackpadErrorBanner))
                .getSemanticsData()
                .flagsCollection
                .isLiveRegion,
            isTrue,
          );
          expect(announcements, hasLength(1));
          expect(announcements.last['assertiveness'], 1);
          expect(focusNode.hasFocus, isTrue);

          // Forbidden and expired use polite assertiveness.
          setBannerState(() => bannerStatus = RemoteInputStatus.forbidden);
          await tester.pump();
          await tester.pump();
          expect(
            tester
                .widget<AccessibleStatusRegion>(
                  find.descendant(
                    of: find.byType(TrackpadErrorBanner),
                    matching: find.byType(AccessibleStatusRegion),
                  ),
                )
                .assertiveness,
            Assertiveness.polite,
          );
          expect(announcements, hasLength(2));
          expect(announcements.last['assertiveness'], isNot(1));
          expect(focusNode.hasFocus, isTrue);

          setBannerState(() => bannerStatus = RemoteInputStatus.expired);
          await tester.pump();
          await tester.pump();
          expect(
            tester
                .widget<AccessibleStatusRegion>(
                  find.descendant(
                    of: find.byType(TrackpadErrorBanner),
                    matching: find.byType(AccessibleStatusRegion),
                  ),
                )
                .assertiveness,
            Assertiveness.polite,
          );

          // Conflict and error use assertive assertiveness.
          for (final status in const [
            RemoteInputStatus.conflict,
            RemoteInputStatus.error,
          ]) {
            setBannerState(() => bannerStatus = status);
            await tester.pump();
            await tester.pump();
            expect(
              tester
                  .widget<AccessibleStatusRegion>(
                    find.descendant(
                      of: find.byType(TrackpadErrorBanner),
                      matching: find.byType(AccessibleStatusRegion),
                    ),
                  )
                  .assertiveness,
              Assertiveness.assertive,
            );
          }

          // Verify TrackpadPage suppresses duplicate badge announcement when error banner is visible.
          announcements.clear();
          final lockedClient = MockRemoteInputClient()
            ..throwOnStart = true
            ..startException = const RemoteInputLockedException('PC bloqueado');
          await tester.pumpWidget(
            buildTestableWidget(
              TrackpadPage(
                client: lockedClient,
                initialPc: pcA,
                availablePcs: const [pcA],
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.byType(TrackpadStatusBadge), findsOneWidget);
          expect(find.byType(TrackpadErrorBanner), findsOneWidget);
          expect(
            tester
                .getSemantics(find.byType(TrackpadStatusBadge))
                .getSemanticsData()
                .flagsCollection
                .isLiveRegion,
            isTrue,
          );
          expect(
            tester
                .getSemantics(find.byType(TrackpadErrorBanner))
                .getSemanticsData()
                .flagsCollection
                .isLiveRegion,
            isTrue,
          );

          final badgeRegion = tester.widget<AccessibleStatusRegion>(
            find.descendant(
              of: find.byType(TrackpadStatusBadge),
              matching: find.byType(AccessibleStatusRegion),
            ),
          );
          expect(badgeRegion.announce, isFalse);
          expect(
            announcements.where((a) => a['message'] == 'Bloqueado'),
            isEmpty,
          );
          expect(
            announcements.where((a) => a['message'] == 'PC bloqueado'),
            hasLength(1),
          );
        } finally {
          handle.dispose();
        }
      },
    );

    testWidgets(
      'landscape direct touch ignores pillarbox bars and maps consistently after resize',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(900, 420));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final client = MockRemoteInputClient();
        final streamCtrl = DesktopStreamController();
        addTearDown(streamCtrl.dispose);

        await tester.pumpWidget(
          buildTestableWidget(
            TrackpadPage(
              client: client,
              initialPc: pcA,
              availablePcs: const [pcA],
              streamController: streamCtrl,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Imagem 1:1 num container paisagem largo -> barras pretas (pillarbox) nas laterais
        streamCtrl.setStreamStateForTesting(isPlaying: false, aspectRatio: 1.0);
        await tester.tap(find.byKey(const Key('toggle-input-mode-button')));
        await tester.pumpAndSettle();

        final area = find.byKey(const Key('trackpad-gesture-area'));
        final rect = tester.getRect(area);
        expect(rect.width, greaterThan(rect.height * 1.5));

        // Toque na barra preta esquerda não deve enviar clique
        await tester.tapAt(Offset(rect.left + 8, rect.center.dy));
        await tester.pump();
        expect(client.clickCalls, isEmpty);

        // Toque no centro da imagem envia (0.5, 0.5)
        await tester.tapAt(rect.center);
        await tester.pump(const Duration(milliseconds: 400));
        expect(client.clickCalls, hasLength(1));
        expect(client.clickCalls.last['normalizedX'], closeTo(0.5, 0.02));
        expect(client.clickCalls.last['normalizedY'], closeTo(0.5, 0.02));

        // Simula rotação para retrato (letterbox topo/base) e confirma mapeamento consistente
        await tester.binding.setSurfaceSize(const Size(420, 900));
        await tester.pumpAndSettle();
        final portraitRect = tester.getRect(area);
        expect(portraitRect.height, greaterThan(portraitRect.width));

        await tester.tapAt(
          Offset(portraitRect.center.dx, portraitRect.top + 8),
        );
        await tester.pump();
        expect(client.clickCalls, hasLength(1));

        await tester.tapAt(portraitRect.center);
        await tester.pump(const Duration(milliseconds: 400));
        expect(client.clickCalls, hasLength(2));
        expect(client.clickCalls.last['normalizedX'], closeTo(0.5, 0.02));
        expect(client.clickCalls.last['normalizedY'], closeTo(0.5, 0.02));
      },
    );

    testWidgets(
      'compact landscape keeps keyboard, target and trackpad reachable',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(720, 300));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final client = MockRemoteInputClient();
        await tester.pumpWidget(
          buildTestableWidget(
            TrackpadPage(
              client: client,
              initialPc: pcA,
              availablePcs: const [pcA],
            ),
          ),
        );
        await tester.pumpAndSettle();

        final area = find.byKey(const Key('trackpad-gesture-area'));
        await tester.tap(find.byKey(const Key('toggle-keyboard-button')));
        await tester.pumpAndSettle();

        expect(tester.getSize(area).height, greaterThan(80));
        expect(find.text('Desktop Alpha').hitTestable(), findsOneWidget);
        expect(
          find.byKey(const Key('live-text-input')).hitTestable(),
          findsOneWidget,
        );
        expect(
          find.byTooltip('Qualidade do vídeo').hitTestable(),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('renders trackpad page, buttons, and connects on init', (
      tester,
    ) async {
      final client = MockRemoteInputClient();

      await tester.pumpWidget(
        buildTestableWidget(
          TrackpadPage(
            client: client,
            initialPc: pcA,
            availablePcs: const [pcA],
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Trackpad & Teclado'), findsOneWidget);
      expect(find.text('Conectado'), findsOneWidget);
      expect(find.text('Desktop Alpha'), findsOneWidget);
      expect(find.byKey(const Key('trackpad-gesture-area')), findsOneWidget);
      expect(find.byKey(const Key('left-click-button')), findsOneWidget);
      expect(find.byKey(const Key('right-click-button')), findsOneWidget);
      expect(find.byKey(const Key('toggle-keyboard-button')), findsOneWidget);

      expect(client.calls, contains('startRemoteInputSession'));
    });

    testWidgets('mouse clicks via bottom buttons and trackpad tap', (
      tester,
    ) async {
      final client = MockRemoteInputClient();

      await tester.pumpWidget(
        buildTestableWidget(
          TrackpadPage(
            client: client,
            initialPc: pcA,
            availablePcs: const [pcA],
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Clique esquerdo pelo botão inferior
      await tester.tap(find.byKey(const Key('left-click-button')));
      await tester.pump();
      expect(client.clickCalls.last, {'button': 'left', 'action': 'click'});

      // Clique direito pelo botão inferior
      await tester.tap(find.byKey(const Key('right-click-button')));
      await tester.pump();
      expect(client.clickCalls.last, {'button': 'right', 'action': 'click'});

      // Toque simples no trackpad -> clique esquerdo
      await tester.tap(find.byKey(const Key('trackpad-gesture-area')));
      await tester.pumpAndSettle();
      expect(client.clickCalls.last, {'button': 'left', 'action': 'click'});

      // Duplo toque no trackpad -> clique duplo esquerdo
      await tester.tap(find.byKey(const Key('trackpad-gesture-area')));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(find.byKey(const Key('trackpad-gesture-area')));
      await tester.pumpAndSettle();
      expect(client.clickCalls.last, {
        'button': 'left',
        'action': 'double_click',
      });
    });

    testWidgets(
      'two-finger tap triggers right-click without stray left-click',
      (tester) async {
        final client = MockRemoteInputClient();

        await tester.pumpWidget(
          buildTestableWidget(
            TrackpadPage(
              client: client,
              initialPc: pcA,
              availablePcs: const [pcA],
            ),
          ),
        );
        await tester.pumpAndSettle();

        final center = tester.getCenter(
          find.byKey(const Key('trackpad-gesture-area')),
        );
        final finger1 = await tester.startGesture(
          center - const Offset(20, 0),
          pointer: 1,
        );
        await tester.pump(const Duration(milliseconds: 20));
        final finger2 = await tester.startGesture(
          center + const Offset(20, 0),
          pointer: 2,
        );
        await tester.pump(const Duration(milliseconds: 60));
        await finger1.up();
        await tester.pump(const Duration(milliseconds: 20));
        await finger2.up();
        await tester.pumpAndSettle();

        expect(client.clickCalls, [
          {'button': 'right', 'action': 'click'},
        ]);
      },
    );

    testWidgets('two-finger scroll does not trigger right-click', (
      tester,
    ) async {
      final client = MockRemoteInputClient();

      await tester.pumpWidget(
        buildTestableWidget(
          TrackpadPage(
            client: client,
            initialPc: pcA,
            availablePcs: const [pcA],
          ),
        ),
      );
      await tester.pumpAndSettle();

      final center = tester.getCenter(
        find.byKey(const Key('trackpad-gesture-area')),
      );
      final finger1 = await tester.startGesture(
        center - const Offset(20, 0),
        pointer: 1,
      );
      final finger2 = await tester.startGesture(
        center + const Offset(20, 0),
        pointer: 2,
      );
      await tester.pump(const Duration(milliseconds: 20));
      await finger1.moveBy(const Offset(0, 40));
      await finger2.moveBy(const Offset(0, 40));
      await tester.pump(const Duration(milliseconds: 20));
      await finger1.up();
      await finger2.up();
      await tester.pumpAndSettle();

      expect(client.scrollCalls, isNotEmpty);
      expect(client.clickCalls, isEmpty);
    });

    testWidgets('drag gesture on trackpad sends mouse move deltas', (
      tester,
    ) async {
      final client = MockRemoteInputClient();

      await tester.pumpWidget(
        buildTestableWidget(
          TrackpadPage(
            client: client,
            initialPc: pcA,
            availablePcs: const [pcA],
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.drag(
        find.byKey(const Key('trackpad-gesture-area')),
        const Offset(25, -15),
      );
      await tester.pumpAndSettle();

      expect(client.moveCalls, isNotEmpty);
      expect(
        client.moveCalls.any((call) => (call['dx'] as double) > 0),
        isTrue,
      );
    });

    testWidgets('virtual keyboard panel shortcuts and text input', (
      tester,
    ) async {
      final client = MockRemoteInputClient();

      await tester.pumpWidget(
        buildTestableWidget(
          TrackpadPage(
            client: client,
            initialPc: pcA,
            availablePcs: const [pcA],
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Painel inicialmente oculto
      expect(find.byKey(const Key('shortcut-Esc')), findsNothing);

      // Alterna exibição do teclado virtual
      await tester.tap(find.byKey(const Key('toggle-keyboard-button')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('shortcut-Esc')), findsOneWidget);
      expect(find.byKey(const Key('shortcut-Tab')), findsOneWidget);
      expect(find.byKey(const Key('shortcut-Ctrl+C')), findsOneWidget);
      expect(find.byKey(const Key('shortcut-Enter')), findsOneWidget);

      // Dispara atalho Esc
      await tester.tap(find.byKey(const Key('shortcut-Esc')));
      await tester.pump();
      expect(client.keyCalls, contains('Esc'));

      // Dispara atalho Ctrl+C
      await tester.tap(find.byKey(const Key('shortcut-Ctrl+C')));
      await tester.pump();
      expect(client.keyCalls, contains('Ctrl+C'));

      // Alterna para o modo Compor, digita texto no campo e envia
      await tester.tap(find.byKey(const Key('keyboard-mode-compose')));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('remote-text-input')),
        'Hello PC',
      );
      await tester.pump();

      await tester.tap(find.byKey(const Key('send-text-button')));
      await tester.pump();

      expect(client.textCalls, contains('Hello PC'));
      expect(find.text('Hello PC'), findsNothing); // limpo após envio
    });

    testWidgets(
      'live mode defaults on open, focuses input, and streams ASCII & accented Unicode in FIFO order',
      (tester) async {
        final client = MockRemoteInputClient();

        await tester.pumpWidget(
          buildTestableWidget(
            TrackpadPage(
              client: client,
              initialPc: pcA,
              availablePcs: const [pcA],
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('toggle-keyboard-button')));
        await tester.pumpAndSettle();

        // Defaults to Live mode with live-text-input visible and focused.
        final liveFinder = find.byKey(const Key('live-text-input'));
        expect(liveFinder, findsOneWidget);
        expect(find.byKey(const Key('remote-text-input')), findsNothing);
        expect(find.byKey(const Key('send-text-button')), findsNothing);

        final liveField = tester.widget<TextField>(liveFinder);
        expect(liveField.autocorrect, isFalse);
        expect(liveField.enableSuggestions, isFalse);
        expect(liveField.focusNode?.hasFocus, isTrue);

        // Type printable ASCII and accented Unicode without tapping Send.
        await tester.enterText(liveFinder, 'hello ');
        await tester.pump();
        await tester.enterText(liveFinder, 'café ação');
        await tester.pump();

        expect(client.textCalls, ['hello ', 'café ação']);
        expect(liveField.focusNode?.hasFocus, isTrue);
      },
    );

    testWidgets(
      'live mode sends Backspace on empty buffer and Enter while keeping focus',
      (tester) async {
        final client = MockRemoteInputClient();

        await tester.pumpWidget(
          buildTestableWidget(
            TrackpadPage(
              client: client,
              initialPc: pcA,
              availablePcs: const [pcA],
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('toggle-keyboard-button')));
        await tester.pumpAndSettle();

        final liveFinder = find.byKey(const Key('live-text-input'));
        final liveField = tester.widget<TextField>(liveFinder);
        expect(liveField.focusNode?.hasFocus, isTrue);

        // Simulate Backspace deleting the sentinel on an empty live buffer.
        tester.testTextInput.enterText('');
        await tester.pump();
        expect(client.keyCalls, ['Backspace']);
        expect(liveField.focusNode?.hasFocus, isTrue);

        // Pressing Backspace a second time also works because the sentinel is restored.
        tester.testTextInput.enterText('');
        await tester.pump();
        expect(client.keyCalls, ['Backspace', 'Backspace']);
        expect(liveField.focusNode?.hasFocus, isTrue);

        // Simulate pressing Enter on the soft keyboard.
        await tester.testTextInput.receiveAction(TextInputAction.send);
        await tester.pump();
        expect(client.keyCalls, ['Backspace', 'Backspace', 'Enter']);
        expect(liveField.focusNode?.hasFocus, isTrue);
      },
    );

    testWidgets(
      'live mode combines active modifier chip with typed character and clears chip',
      (tester) async {
        final client = MockRemoteInputClient();

        await tester.pumpWidget(
          buildTestableWidget(
            TrackpadPage(
              client: client,
              initialPc: pcA,
              availablePcs: const [pcA],
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('toggle-keyboard-button')));
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.byKey(const Key('modifier-Ctrl')));
        await tester.tap(find.byKey(const Key('modifier-Ctrl')));
        await tester.pump();

        final ctrlChipBefore = tester.widget<FilterChip>(
          find.byKey(const Key('modifier-Ctrl')),
        );
        expect(ctrlChipBefore.selected, isTrue);

        await tester.enterText(find.byKey(const Key('live-text-input')), 'f');
        await tester.pump();

        expect(client.keyCalls, ['Ctrl+f']);
        expect(client.textCalls, isEmpty);

        final ctrlChipAfter = tester.widget<FilterChip>(
          find.byKey(const Key('modifier-Ctrl')),
        );
        expect(ctrlChipAfter.selected, isFalse);

        // Subsequent typing sends plain text without Ctrl.
        await tester.enterText(
          find.byKey(const Key('live-text-input')),
          'find',
        );
        await tester.pump();
        expect(client.textCalls, ['find']);
      },
    );

    testWidgets(
      'switching between Live and Compose modes works and Compose does not force unfocus on send',
      (tester) async {
        final client = MockRemoteInputClient();

        await tester.pumpWidget(
          buildTestableWidget(
            TrackpadPage(
              client: client,
              initialPc: pcA,
              availablePcs: const [pcA],
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('toggle-keyboard-button')));
        await tester.pumpAndSettle();

        // Switch to Compose mode.
        await tester.tap(find.byKey(const Key('keyboard-mode-compose')));
        await tester.pumpAndSettle();

        final composeFinder = find.byKey(const Key('remote-text-input'));
        expect(composeFinder, findsOneWidget);
        expect(find.byKey(const Key('send-text-button')), findsOneWidget);
        expect(find.byKey(const Key('live-text-input')), findsNothing);

        await tester.enterText(composeFinder, 'Batch message');
        await tester.pump();
        final composeField = tester.widget<TextField>(composeFinder);
        expect(composeField.focusNode?.hasFocus, isTrue);

        await tester.tap(find.byKey(const Key('send-text-button')));
        await tester.pump();

        expect(client.textCalls, ['Batch message']);
        expect(composeField.controller?.text, isEmpty);
        expect(composeField.focusNode?.hasFocus, isTrue);

        // Switch back to Live mode and verify focus returns to live input.
        await tester.tap(find.byKey(const Key('keyboard-mode-live')));
        await tester.pumpAndSettle();

        final liveFinder = find.byKey(const Key('live-text-input'));
        expect(liveFinder, findsOneWidget);
        expect(
          tester.widget<TextField>(liveFinder).focusNode?.hasFocus,
          isTrue,
        );
      },
    );

    testWidgets(
      'closing keyboard panel and switching PC reset pending keyboard queue items',
      (tester) async {
        final clientA = MockRemoteInputClient(baseUrl: 'https://pc-a.local');
        final clientB = MockRemoteInputClient(baseUrl: 'https://pc-b.local');
        final firstGate = Completer<void>();

        clientA.onText = (text) async {
          if (clientA.textCalls.length == 1) {
            await firstGate.future;
          }
        };

        await tester.pumpWidget(
          buildTestableWidget(
            TrackpadPage(
              initialPc: pcA,
              availablePcs: const [pcA, pcB],
              clientForPc: (pc) => pc.id == 'pc-1' ? clientA : clientB,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('toggle-keyboard-button')));
        await tester.pumpAndSettle();

        final liveFinder = find.byKey(const Key('live-text-input'));
        await tester.enterText(liveFinder, 'first');
        await tester.pump();
        await tester.enterText(liveFinder, 'buffered-that-must-drop');
        await tester.pump();

        expect(clientA.textCalls, ['first']);

        // Closing keyboard panel resets the queue so buffered text never fires.
        await tester.tap(find.byKey(const Key('toggle-keyboard-button')));
        await tester.pumpAndSettle();

        firstGate.complete();
        await tester.pump();

        expect(clientA.textCalls, ['first']);

        // Reopen, queue again, and switch PC while request is in flight.
        final secondGate = Completer<void>();
        clientA.onText = (text) async {
          if (clientA.textCalls.length == 2) {
            await secondGate.future;
          }
        };

        await tester.tap(find.byKey(const Key('toggle-keyboard-button')));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('live-text-input')),
          'second',
        );
        await tester.pump();
        await tester.enterText(
          find.byKey(const Key('live-text-input')),
          'stale-for-pc-a',
        );
        await tester.pump();

        expect(clientA.textCalls, ['first', 'second']);

        await tester.tap(find.byKey(const Key('pc-selector-button')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Laptop Beta').last);
        await tester.pumpAndSettle();

        secondGate.complete();
        await tester.pump();

        expect(clientA.textCalls, ['first', 'second']);
        expect(clientB.textCalls, isEmpty);
      },
    );

    testWidgets(
      'session error during live typing resets keyboard queue and shows status banner',
      (tester) async {
        final client = MockRemoteInputClient();
        final firstGate = Completer<void>();

        client.onText = (text) async {
          if (client.textCalls.length == 1) {
            await firstGate.future;
            throw const RemoteInputLockedException(
              'Sessão bloqueada durante digitação.',
            );
          }
        };

        await tester.pumpWidget(
          buildTestableWidget(
            TrackpadPage(
              client: client,
              initialPc: pcA,
              availablePcs: const [pcA],
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('toggle-keyboard-button')));
        await tester.pumpAndSettle();

        final liveFinder = find.byKey(const Key('live-text-input'));
        await tester.enterText(liveFinder, 'first');
        await tester.pump();
        await tester.enterText(liveFinder, 'queued-after-error');
        await tester.pump();

        expect(client.textCalls, ['first']);

        firstGate.complete();
        await tester.pumpAndSettle();

        expect(client.textCalls, ['first']);
        expect(find.text('Bloqueado'), findsOneWidget);
        expect(
          find.text('Sessão bloqueada durante digitação.'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'expanded shortcut groups and modifier toggles build combos and reset',
      (tester) async {
        final client = MockRemoteInputClient();

        await tester.pumpWidget(
          buildTestableWidget(
            TrackpadPage(
              client: client,
              initialPc: pcA,
              availablePcs: const [pcA],
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('toggle-keyboard-button')));
        await tester.pumpAndSettle();

        // Novos grupos de teclas disponíveis
        expect(find.byKey(const Key('shortcut-Up')), findsOneWidget);
        expect(find.byKey(const Key('shortcut-Left')), findsOneWidget);
        expect(find.byKey(const Key('shortcut-Home')), findsOneWidget);
        expect(find.byKey(const Key('shortcut-PgUp')), findsOneWidget);
        expect(find.byKey(const Key('shortcut-Delete')), findsOneWidget);
        expect(find.byKey(const Key('shortcut-F1')), findsOneWidget);
        expect(find.byKey(const Key('shortcut-F4')), findsOneWidget);
        expect(find.byKey(const Key('shortcut-F12')), findsOneWidget);

        // Combina Alt + F4 e verifica reset dos modificadores após o envio
        await tester.ensureVisible(find.byKey(const Key('modifier-Alt')));
        await tester.tap(find.byKey(const Key('modifier-Alt')));
        await tester.pump();
        await tester.ensureVisible(find.byKey(const Key('shortcut-F4')));
        await tester.tap(find.byKey(const Key('shortcut-F4')));
        await tester.pump();
        expect(client.keyCalls.last, 'Alt+F4');

        // Próximo toque em F4 não deve carregar o modificador Alt anterior
        await tester.tap(find.byKey(const Key('shortcut-F4')));
        await tester.pump();
        expect(client.keyCalls.last, 'F4');

        // Combina Ctrl + Shift + Left
        await tester.ensureVisible(find.byKey(const Key('modifier-Ctrl')));
        await tester.tap(find.byKey(const Key('modifier-Ctrl')));
        await tester.tap(find.byKey(const Key('modifier-Shift')));
        await tester.pump();
        await tester.ensureVisible(find.byKey(const Key('shortcut-Left')));
        await tester.tap(find.byKey(const Key('shortcut-Left')));
        await tester.pump();
        expect(client.keyCalls.last, 'Ctrl+Shift+Left');

        // Fechar o painel deve limpar modificadores ativos
        await tester.ensureVisible(find.byKey(const Key('modifier-Win')));
        await tester.tap(find.byKey(const Key('modifier-Win')));
        await tester.pump();
        await tester.tap(find.byKey(const Key('toggle-keyboard-button')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('toggle-keyboard-button')));
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.byKey(const Key('shortcut-Home')));
        await tester.tap(find.byKey(const Key('shortcut-Home')));
        await tester.pump();
        expect(client.keyCalls.last, 'Home');
      },
    );

    testWidgets('switching target PC manages remote session lifecycle', (
      tester,
    ) async {
      final clientA = MockRemoteInputClient(baseUrl: 'https://pc-a.local');
      final clientB = MockRemoteInputClient(baseUrl: 'https://pc-b.local');

      await tester.pumpWidget(
        buildTestableWidget(
          TrackpadPage(
            initialPc: pcA,
            availablePcs: const [pcA, pcB],
            clientForPc: (pc) => pc.id == 'pc-1' ? clientA : clientB,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(clientA.calls, contains('startRemoteInputSession'));
      expect(find.text('Desktop Alpha'), findsOneWidget);

      // Abre menu de PCs e seleciona Laptop Beta
      await tester.tap(find.byKey(const Key('pc-selector-button')));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Laptop Beta').last);
      await tester.pumpAndSettle();

      expect(clientA.calls, contains('endRemoteInputSession'));
      expect(clientB.calls, contains('startRemoteInputSession'));
      expect(find.text('Laptop Beta'), findsOneWidget);
    });

    testWidgets('locked session displays 423 banner and badge', (tester) async {
      final client = MockRemoteInputClient();
      client.throwOnStart = true;
      client.startException = const RemoteInputLockedException(
        'Sessão do Windows bloqueada.',
      );

      await tester.pumpWidget(
        buildTestableWidget(
          TrackpadPage(
            client: client,
            initialPc: pcA,
            availablePcs: const [pcA],
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Bloqueado'), findsOneWidget);
      expect(find.text('Sessão do Windows bloqueada.'), findsOneWidget);
    });

    testWidgets('forbidden session displays 403 banner and badge', (
      tester,
    ) async {
      final client = MockRemoteInputClient();
      client.throwOnStart = true;
      client.startException = const RemoteInputForbiddenException(
        'Permissão insuficiente.',
      );

      await tester.pumpWidget(
        buildTestableWidget(
          TrackpadPage(
            client: client,
            initialPc: pcA,
            availablePcs: const [pcA],
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Somente leitura'), findsOneWidget);
      expect(find.text('Permissão insuficiente.'), findsOneWidget);
    });

    testWidgets('conflict session displays 409 conflict banner and badge', (
      tester,
    ) async {
      final client = MockRemoteInputClient();
      client.throwOnStart = true;
      client.startException = const RemoteInputConflictException(
        'Outro dispositivo já está controlando esta sessão.',
        'tablet-01',
      );

      await tester.pumpWidget(
        buildTestableWidget(
          TrackpadPage(
            client: client,
            initialPc: pcA,
            availablePcs: const [pcA],
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Em uso'), findsOneWidget);
      expect(
        find.text('Outro dispositivo já está controlando esta sessão.'),
        findsOneWidget,
      );
    });

    testWidgets(
      'expired session shows idle-timeout banner and reconnects cleanly',
      (tester) async {
        final client = MockRemoteInputClient();

        await tester.pumpWidget(
          buildTestableWidget(
            TrackpadPage(
              client: client,
              initialPc: pcA,
              availablePcs: const [pcA],
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Conectado'), findsOneWidget);

        // Simula expiração por inatividade (HTTP 409 NO_ACTIVE_SESSION) ao enviar clique
        client.inputException = const RemoteInputSessionExpiredException(
          'NO_ACTIVE_SESSION',
        );
        await tester.tap(find.byKey(const Key('left-click-button')));
        await tester.pumpAndSettle();

        expect(find.text('Expirada'), findsOneWidget);
        expect(find.text('Em uso'), findsNothing);
        expect(
          find.text(
            'Sessão expirada por inatividade (60s). Toque para reconectar.',
          ),
          findsOneWidget,
        );

        // Reconecta usando o botão do banner
        client.inputException = null;
        final startCountBefore = client.calls
            .where((c) => c == 'startRemoteInputSession')
            .length;
        await tester.tap(find.byTooltip('Tentar reconectar'));
        await tester.pumpAndSettle();

        final startCountAfter = client.calls
            .where((c) => c == 'startRemoteInputSession')
            .length;
        expect(startCountAfter, startCountBefore + 1);
        expect(find.text('Conectado'), findsOneWidget);
        expect(find.text('Expirada'), findsNothing);
      },
    );

    testWidgets('mode toggle switches between trackpad and direct touch', (
      tester,
    ) async {
      final client = MockRemoteInputClient();

      await tester.pumpWidget(
        buildTestableWidget(
          TrackpadPage(
            client: client,
            initialPc: pcA,
            availablePcs: const [pcA],
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Inicialmente em modo Trackpad
      expect(find.text('Trackpad'), findsOneWidget);

      // Alterna via botão do AppBar
      await tester.tap(find.byKey(const Key('toggle-input-mode-button')));
      await tester.pumpAndSettle();

      expect(find.text('Toque Direto'), findsOneWidget);

      // Alterna de volta via pílula flutuante no canto da área
      await tester.tap(find.byKey(const Key('mode-pill-toggle')));
      await tester.pumpAndSettle();

      expect(find.text('Trackpad'), findsOneWidget);
    });

    testWidgets(
      'direct touch mode sends mouse click with normalized coordinates',
      (tester) async {
        final client = MockRemoteInputClient();

        await tester.pumpWidget(
          buildTestableWidget(
            TrackpadPage(
              client: client,
              initialPc: pcA,
              availablePcs: const [pcA],
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Muda para toque direto
        await tester.tap(find.byKey(const Key('toggle-input-mode-button')));
        await tester.pumpAndSettle();

        // Toca no centro da área de toque
        await tester.tap(find.byKey(const Key('trackpad-gesture-area')));
        await tester.pumpAndSettle();

        expect(client.clickCalls, isNotEmpty);
        final lastClick = client.clickCalls.last;
        expect(lastClick['button'], 'left');
        expect(lastClick['normalizedX'], isNotNull);
        expect(lastClick['normalizedY'], isNotNull);
        expect(
          (lastClick['normalizedX'] as double) >= 0.0 &&
              (lastClick['normalizedX'] as double) <= 1.0,
          isTrue,
        );
        expect(
          (lastClick['normalizedY'] as double) >= 0.0 &&
              (lastClick['normalizedY'] as double) <= 1.0,
          isTrue,
        );
      },
    );

    testWidgets('toggle-stream-button pauses and resumes screen video stream', (
      tester,
    ) async {
      final client = MockRemoteInputClient();

      await tester.pumpWidget(
        buildTestableWidget(
          TrackpadPage(
            client: client,
            initialPc: pcA,
            availablePcs: const [pcA],
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Stream inicialmente ativado (ícone videocam)
      expect(find.byIcon(Icons.videocam), findsOneWidget);

      // Pausa stream
      await tester.tap(find.byKey(const Key('toggle-stream-button')));
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.videocam_off), findsOneWidget);

      // Retoma stream
      await tester.tap(find.byKey(const Key('toggle-stream-button')));
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.videocam), findsOneWidget);
    });

    testWidgets('live desktop stream frame displays in trackpad background', (
      tester,
    ) async {
      final client = MockRemoteInputClient();
      final streamCtrl = DesktopStreamController();

      final dummyImageBytes = Uint8List.fromList([
        0x89,
        0x50,
        0x4E,
        0x47,
        0x0D,
        0x0A,
        0x1A,
        0x0A,
        0x00,
        0x00,
        0x00,
        0x0D,
        0x49,
        0x48,
        0x44,
        0x52,
        0x00,
        0x00,
        0x00,
        0x01,
        0x00,
        0x00,
        0x00,
        0x01,
        0x08,
        0x06,
        0x00,
        0x00,
        0x00,
        0x1F,
        0x15,
        0xC4,
        0x89,
        0x00,
        0x00,
        0x00,
        0x0A,
        0x49,
        0x44,
        0x41,
        0x54,
        0x78,
        0x9C,
        0x63,
        0x00,
        0x01,
        0x00,
        0x00,
        0x05,
        0x00,
        0x01,
        0x0D,
        0x0A,
        0x2D,
        0xB4,
        0x00,
        0x00,
        0x00,
        0x00,
        0x49,
        0x45,
        0x4E,
        0x44,
        0xAE,
        0x42,
        0x60,
        0x82,
      ]);

      await tester.pumpWidget(
        buildTestableWidget(
          TrackpadPage(
            client: client,
            initialPc: pcA,
            availablePcs: const [pcA],
            streamController: streamCtrl,
          ),
        ),
      );
      await tester.pumpAndSettle();

      streamCtrl.setStreamStateForTesting(
        isPlaying: true,
        frame: dummyImageBytes,
        fps: 12,
        aspectRatio: 16.0 / 9.0,
      );
      await tester.pump();

      expect(find.byType(Image), findsOneWidget);
      expect(find.text('12 FPS'), findsOneWidget);
    });

    testWidgets(
      'coalesces 120 rapid onPanUpdate moves while first request is pending',
      (tester) async {
        final client = MockRemoteInputClient();
        final gates = <Completer<void>>[];
        var inFlight = 0;
        var peakConcurrent = 0;

        client.onMove = (dx, dy) async {
          inFlight++;
          if (inFlight > peakConcurrent) peakConcurrent = inFlight;
          final gate = Completer<void>();
          gates.add(gate);
          await gate.future;
          inFlight--;
        };

        await tester.pumpWidget(
          buildTestableWidget(
            TrackpadPage(
              client: client,
              initialPc: pcA,
              availablePcs: const [pcA],
            ),
          ),
        );
        await tester.pumpAndSettle();

        final gestureDetector = tester.widget<GestureDetector>(
          find.byKey(const Key('trackpad-gesture-area')),
        );
        expect(gestureDetector.onScaleUpdate, isNotNull);

        for (var i = 0; i < 120; i++) {
          gestureDetector.onScaleUpdate!(
            ScaleUpdateDetails(
              focalPoint: Offset(100.0 + i, 100.0),
              focalPointDelta: const Offset(1.5, -0.25),
              pointerCount: 1,
            ),
          );
        }
        await tester.pump();

        // Only the first request is in flight while 119 deltas coalesce.
        expect(client.moveCalls, hasLength(1));
        expect(peakConcurrent, 1);
        expect(client.moveCalls.first['dx'], closeTo(1.5, 1e-9));
        expect(client.moveCalls.first['dy'], closeTo(-0.25, 1e-9));

        // Complete first request and advance past cadence window.
        gates.first.complete();
        await tester.pump(PointerInputQueue.defaultMinDispatchInterval);

        expect(client.moveCalls, hasLength(2));
        expect(peakConcurrent, 1);
        expect(client.moveCalls[1]['dx'], closeTo(119 * 1.5, 1e-9));
        expect(client.moveCalls[1]['dy'], closeTo(119 * -0.25, 1e-9));

        gates[1].complete();
        await tester.pump(PointerInputQueue.defaultMinDispatchInterval);
      },
    );

    testWidgets(
      'coalesces rapid scroll events with single-flight ordering and total displacement',
      (tester) async {
        final client = MockRemoteInputClient();
        final gates = <Completer<void>>[];
        var inFlight = 0;
        var peakConcurrent = 0;

        client.onScroll = (deltaX, deltaY) async {
          inFlight++;
          if (inFlight > peakConcurrent) peakConcurrent = inFlight;
          final gate = Completer<void>();
          gates.add(gate);
          await gate.future;
          inFlight--;
        };

        await tester.pumpWidget(
          buildTestableWidget(
            TrackpadPage(
              client: client,
              initialPc: pcA,
              availablePcs: const [pcA],
            ),
          ),
        );
        await tester.pumpAndSettle();

        final center = tester.getCenter(
          find.byKey(const Key('trackpad-gesture-area')),
        );
        final pointer = TestPointer(1, PointerDeviceKind.mouse);
        await tester.sendEventToBinding(pointer.hover(center));

        for (var i = 0; i < 40; i++) {
          await tester.sendEventToBinding(pointer.scroll(const Offset(2, -10)));
        }
        await tester.pump();

        expect(client.scrollCalls, hasLength(1));
        expect(peakConcurrent, 1);
        expect(client.scrollCalls.first, {'deltaX': 2, 'deltaY': -10});

        gates.first.complete();
        await tester.pump(PointerInputQueue.defaultMinDispatchInterval);

        expect(client.scrollCalls, hasLength(2));
        expect(peakConcurrent, 1);
        expect(client.scrollCalls[1], {'deltaX': 39 * 2, 'deltaY': 39 * -10});

        gates[1].complete();
        await tester.pump(PointerInputQueue.defaultMinDispatchInterval);
      },
    );

    testWidgets('splits coalesced move deltas exceeding 1000 pixels per axis', (
      tester,
    ) async {
      final client = MockRemoteInputClient();
      final firstGate = Completer<void>();
      var isFirst = true;

      client.onMove = (dx, dy) async {
        if (isFirst) {
          isFirst = false;
          await firstGate.future;
        }
      };

      await tester.pumpWidget(
        buildTestableWidget(
          TrackpadPage(
            client: client,
            initialPc: pcA,
            availablePcs: const [pcA],
          ),
        ),
      );
      await tester.pumpAndSettle();

      final gestureDetector = tester.widget<GestureDetector>(
        find.byKey(const Key('trackpad-gesture-area')),
      );

      // First move holds queue open.
      gestureDetector.onScaleUpdate!(
        ScaleUpdateDetails(
          focalPoint: Offset.zero,
          focalPointDelta: const Offset(10, 0),
          pointerCount: 1,
        ),
      );
      await tester.pump();

      // Accumulate 2500px on X and -1250px on Y while first request is pending.
      for (var i = 0; i < 5; i++) {
        gestureDetector.onScaleUpdate!(
          ScaleUpdateDetails(
            focalPoint: Offset.zero,
            focalPointDelta: const Offset(500, -250),
            pointerCount: 1,
          ),
        );
      }

      firstGate.complete();
      for (var i = 0; i < 6; i++) {
        await tester.pump(PointerInputQueue.defaultMinDispatchInterval);
      }

      expect(client.moveCalls.length, 4); // 10, 1000, 1000, 500
      for (final call in client.moveCalls) {
        expect((call['dx'] as double).abs(), lessThanOrEqualTo(1000.0));
        expect((call['dy'] as double).abs(), lessThanOrEqualTo(1000.0));
      }
      final totalDx = client.moveCalls.fold<double>(
        0,
        (sum, c) => sum + (c['dx'] as double),
      );
      final totalDy = client.moveCalls.fold<double>(
        0,
        (sum, c) => sum + (c['dy'] as double),
      );
      expect(totalDx, closeTo(2510.0, 1e-9));
      expect(totalDy, closeTo(-1250.0, 1e-9));
    });

    testWidgets(
      'flushes pending move deltas before discrete relative mouse click',
      (tester) async {
        final client = MockRemoteInputClient();
        final firstGate = Completer<void>();
        var isFirst = true;

        client.onMove = (dx, dy) async {
          if (isFirst) {
            isFirst = false;
            await firstGate.future;
          }
        };

        await tester.pumpWidget(
          buildTestableWidget(
            TrackpadPage(
              client: client,
              initialPc: pcA,
              availablePcs: const [pcA],
            ),
          ),
        );
        await tester.pumpAndSettle();

        final gestureDetector = tester.widget<GestureDetector>(
          find.byKey(const Key('trackpad-gesture-area')),
        );

        gestureDetector.onScaleUpdate!(
          ScaleUpdateDetails(
            focalPoint: Offset.zero,
            focalPointDelta: const Offset(10, 0),
            pointerCount: 1,
          ),
        );
        gestureDetector.onScaleUpdate!(
          ScaleUpdateDetails(
            focalPoint: Offset.zero,
            focalPointDelta: const Offset(30, 15),
            pointerCount: 1,
          ),
        );
        await tester.pump();

        // Tap left-click button while first move is still in flight and second is buffered.
        await tester.tap(find.byKey(const Key('left-click-button')));
        await tester.pump();

        // Click must not have fired yet.
        expect(client.clickCalls, isEmpty);

        // Complete first move -> buffered move flushes, then click fires.
        firstGate.complete();
        await tester.pump();
        await tester.pump();

        expect(client.moveCalls, hasLength(2));
        expect(client.clickCalls, hasLength(1));
        final moveLastIdx = client.calls.lastIndexOf('sendMouseMove');
        final clickIdx = client.calls.indexOf('sendMouseClick');
        expect(moveLastIdx, lessThan(clickIdx));
      },
    );

    testWidgets(
      'switching PC discards buffered deltas so no stale requests fire for old PC',
      (tester) async {
        final clientA = MockRemoteInputClient(baseUrl: 'https://pc-a.local');
        final clientB = MockRemoteInputClient(baseUrl: 'https://pc-b.local');
        final firstGateA = Completer<void>();

        clientA.onMove = (dx, dy) async {
          if (clientA.moveCalls.length == 1) {
            await firstGateA.future;
          }
        };

        await tester.pumpWidget(
          buildTestableWidget(
            TrackpadPage(
              initialPc: pcA,
              availablePcs: const [pcA, pcB],
              clientForPc: (pc) => pc.id == 'pc-1' ? clientA : clientB,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final gestureDetector = tester.widget<GestureDetector>(
          find.byKey(const Key('trackpad-gesture-area')),
        );
        gestureDetector.onScaleUpdate!(
          ScaleUpdateDetails(
            focalPoint: Offset.zero,
            focalPointDelta: const Offset(10, 0),
            pointerCount: 1,
          ),
        );
        gestureDetector.onScaleUpdate!(
          ScaleUpdateDetails(
            focalPoint: Offset.zero,
            focalPointDelta: const Offset(99, 99),
            pointerCount: 1,
          ),
        );
        await tester.pump();
        expect(clientA.moveCalls, hasLength(1));

        // Switch to Laptop Beta while deltas are buffered for Desktop Alpha.
        await tester.tap(find.byKey(const Key('pc-selector-button')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Laptop Beta').last);
        await tester.pumpAndSettle();

        // Resolve old in-flight request for PC A after switching.
        firstGateA.complete();
        await tester.pump(const Duration(milliseconds: 50));

        // Buffered (99, 99) must never be sent to PC A or PC B.
        expect(clientA.moveCalls, hasLength(1));
        expect(clientB.moveCalls, isEmpty);
      },
    );

    testWidgets(
      'disposing TrackpadPage discards buffered deltas and fires no stale requests',
      (tester) async {
        final client = MockRemoteInputClient();
        final firstGate = Completer<void>();

        client.onMove = (dx, dy) async {
          if (client.moveCalls.length == 1) {
            await firstGate.future;
          }
        };

        await tester.pumpWidget(
          buildTestableWidget(
            TrackpadPage(
              client: client,
              initialPc: pcA,
              availablePcs: const [pcA],
            ),
          ),
        );
        await tester.pumpAndSettle();

        final gestureDetector = tester.widget<GestureDetector>(
          find.byKey(const Key('trackpad-gesture-area')),
        );
        gestureDetector.onScaleUpdate!(
          ScaleUpdateDetails(
            focalPoint: Offset.zero,
            focalPointDelta: const Offset(10, 0),
            pointerCount: 1,
          ),
        );
        gestureDetector.onScaleUpdate!(
          ScaleUpdateDetails(
            focalPoint: Offset.zero,
            focalPointDelta: const Offset(80, 40),
            pointerCount: 1,
          ),
        );
        await tester.pump();
        expect(client.moveCalls, hasLength(1));

        // Unmount TrackpadPage while deltas are buffered.
        await tester.pumpWidget(buildTestableWidget(const SizedBox.shrink()));
        firstGate.complete();
        await tester.pump(const Duration(milliseconds: 50));

        expect(client.moveCalls, hasLength(1));
      },
    );

    testWidgets('throttles repeated RemoteInputRateLimitException SnackBars', (
      tester,
    ) async {
      final client = MockRemoteInputClient();
      var callCount = 0;

      client.onMove = (dx, dy) async {
        callCount++;
        throw RemoteInputRateLimitException('Rate limit #$callCount');
      };

      await tester.pumpWidget(
        buildTestableWidget(
          TrackpadPage(
            client: client,
            initialPc: pcA,
            availablePcs: const [pcA],
          ),
        ),
      );
      await tester.pumpAndSettle();

      final gestureDetector = tester.widget<GestureDetector>(
        find.byKey(const Key('trackpad-gesture-area')),
      );

      // Trigger 3 rate-limited dispatches within the cooldown window.
      for (var i = 0; i < 3; i++) {
        gestureDetector.onScaleUpdate!(
          ScaleUpdateDetails(
            focalPoint: Offset.zero,
            focalPointDelta: const Offset(10, 0),
            pointerCount: 1,
          ),
        );
        await tester.pump(PointerInputQueue.defaultMinDispatchInterval);
      }

      expect(callCount, 3);
      // Only the first SnackBar should be shown; #2 and #3 were throttled.
      expect(find.text('Rate limit #1'), findsOneWidget);
      expect(find.text('Rate limit #2'), findsNothing);
      expect(find.text('Rate limit #3'), findsNothing);

      // Advance past SnackBar cooldown so next error displays a new SnackBar.
      await tester.pump(const Duration(seconds: 5));
      gestureDetector.onScaleUpdate!(
        ScaleUpdateDetails(
          focalPoint: Offset.zero,
          focalPointDelta: const Offset(10, 0),
          pointerCount: 1,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(callCount, 4);
      expect(find.text('Rate limit #4'), findsOneWidget);
    });

    testWidgets(
      'single-pointer scroll-up and scroll-down buttons meet >= 24x24 target and send vertical scroll events',
      (tester) async {
        final client = MockRemoteInputClient();
        await tester.pumpWidget(
          buildTestableWidget(
            TrackpadPage(
              client: client,
              initialPc: pcA,
              availablePcs: const [pcA],
            ),
          ),
        );
        await tester.pumpAndSettle();

        final scrollUpFinder = find.byKey(const Key('scroll-up-button'));
        final scrollDownFinder = find.byKey(const Key('scroll-down-button'));
        expect(scrollUpFinder, findsOneWidget);
        expect(scrollDownFinder, findsOneWidget);

        // Hit targets >= 24x24 logical pixels (WCAG 2.2 SC 2.5.8).
        final upSize = tester.getSize(scrollUpFinder);
        final downSize = tester.getSize(scrollDownFinder);
        expect(upSize.width, greaterThanOrEqualTo(24.0));
        expect(upSize.height, greaterThanOrEqualTo(24.0));
        expect(downSize.width, greaterThanOrEqualTo(24.0));
        expect(downSize.height, greaterThanOrEqualTo(24.0));

        await tester.tap(scrollUpFinder);
        await tester.pump(const Duration(milliseconds: 50));
        expect(client.scrollCalls, hasLength(1));
        expect(client.scrollCalls.last['deltaX'], 0);
        expect(client.scrollCalls.last['deltaY'], greaterThan(0));

        await tester.tap(scrollDownFinder);
        await tester.pump(const Duration(milliseconds: 50));
        expect(client.scrollCalls, hasLength(2));
        expect(client.scrollCalls.last['deltaX'], 0);
        expect(client.scrollCalls.last['deltaY'], lessThan(0));
      },
    );

    testWidgets(
      'focusing trackpad surface shows >= 3.0:1 focus ring and PageUp/PageDown send vertical scroll events',
      (tester) async {
        final client = MockRemoteInputClient();
        final theme = buildAppTheme(const ThemeSettings(), Brightness.dark);

        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: TrackpadPage(
              client: client,
              initialPc: pcA,
              availablePcs: const [pcA],
            ),
          ),
        );
        await tester.pumpAndSettle();

        final focusSurface = find.byKey(const Key('trackpad-focus-surface'));
        expect(focusSurface, findsOneWidget);

        // Tab to focus the trackpad surface so keyboard focus highlight is shown.
        final trackpadFocus = Focus.of(
          tester.element(
            find.descendant(
              of: focusSurface,
              matching: find.byKey(const Key('trackpad-gesture-area')),
            ),
          ),
        );
        for (var i = 0; i < 15 && !trackpadFocus.hasFocus; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
        }
        expect(trackpadFocus.hasFocus, isTrue);

        final decoratedBox = tester.widget<DecoratedBox>(
          find.descendant(
            of: focusSurface,
            matching: find.byWidgetPredicate(
              (w) =>
                  w is DecoratedBox &&
                  w.position == DecorationPosition.foreground,
            ),
          ),
        );
        final decoration = decoratedBox.decoration as BoxDecoration;
        expect(decoration.border, isNotNull);
        final ringColor = (decoration.border! as Border).top.color;
        expect(
          AccessibleSurface.contrastRatio(ringColor, const Color(0xFF0F0D17)),
          greaterThanOrEqualTo(3.0),
        );

        // PageUp sends positive vertical scroll, PageDown sends negative vertical scroll.
        await tester.sendKeyEvent(LogicalKeyboardKey.pageUp);
        await tester.pump(const Duration(milliseconds: 50));
        expect(client.scrollCalls, hasLength(1));
        expect(client.scrollCalls.last['deltaX'], 0);
        expect(client.scrollCalls.last['deltaY'], greaterThan(0));

        await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
        await tester.pump(const Duration(milliseconds: 50));
        expect(client.scrollCalls, hasLength(2));
        expect(client.scrollCalls.last['deltaX'], 0);
        expect(client.scrollCalls.last['deltaY'], lessThan(0));
      },
    );

    testWidgets(
      'pinching TrackpadSurface zooms, maps zoomed direct taps accurately, and resets via 100% chip',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(640, 640));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final dummyJpeg = base64Decode(
          '/9j/4AAQSkZJRgABAQEAYABgAAD/2wBDAAMCAgMCAgMDAwMEAwMEBQgFBQQEBQoHBwYIDAoMDAsKCwsNDhIQDQ4RDgsLEBYQERMUFRUVDA8XGBYUGBIUFRT/2wBDAQMEBAUEBQkFBQkUDQsNFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBT/wAARCAABAAEDASIAAhEBAxEB/8QAHwAAAQUBAQEBAQEAAAAAAAAAAAECAwQFBgcICQoL/8QAtRAAAgEDAwIEAwUFBAQAAAF9AQIDAAQRBRIhMUEGE1FhByJxFDKBkaEII0KxwRVS0fAkM2JyggkKFhcYGRolJicoKSo0NTY3ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlqc3R1dnd4eXqDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uHi4+Tl5ufo6erx8vP09fb3+Pn6/8QAHwEAAwEBAQEBAQEBAQAAAAAAAAECAwQFBgcICQoL/8QAtREAAgECBAQDBAcFBAQAAQJ3AAECAxEEBSExBhJBUQdhcRMiMoEIFEKRobHBCSMzUvAVYnLRChYkNOEl8RcYGRomJygpKjU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6goOEhYaHiImKkpOUlZaXmJmaoqOkpaanqKmqsrO0tba3uLm6wsPExcbHyMnK0tPU1dbX2Nna4uPk5ebn6Onq8vP09fb3+Pn6/9oADAMBAAIRAxEAPwD8qqKKKAP/2Q==',
        );
        final client = MockRemoteInputClient();
        final streamCtrl = DesktopStreamController();
        addTearDown(streamCtrl.dispose);

        await tester.pumpWidget(
          buildTestableWidget(
            TrackpadPage(
              client: client,
              initialPc: pcA,
              availablePcs: const [pcA, pcB],
              streamController: streamCtrl,
            ),
          ),
        );
        await tester.pumpAndSettle();

        streamCtrl.setStreamStateForTesting(
          isPlaying: true,
          frame: dummyJpeg,
          fps: 15,
          aspectRatio: 1.0,
        );
        await tester.pumpAndSettle();

        // Switch to Direct Touch mode.
        await tester.tap(find.byKey(const Key('toggle-input-mode-button')));
        await tester.pumpAndSettle();

        final area = find.byKey(const Key('trackpad-gesture-area'));
        final rect = tester.getRect(area);
        final center = rect.center;

        // Pinch out around center (two steps so scale exceeds 1.5x after breaking touch slop).
        final f1 = await tester.startGesture(
          center - const Offset(30, 0),
          pointer: 1,
        );
        final f2 = await tester.startGesture(
          center + const Offset(30, 0),
          pointer: 2,
        );
        await tester.pump();
        await f1.moveBy(const Offset(-30, 0));
        await f2.moveBy(const Offset(30, 0));
        await tester.pump();
        await f1.moveBy(const Offset(-30, 0));
        await f2.moveBy(const Offset(30, 0));
        await tester.pump();
        await f1.up();
        await f2.up();
        await tester.pumpAndSettle();

        // Pinch must not emit clicks or scroll events, and 100% reset chip appears.
        expect(client.clickCalls, isEmpty);
        expect(client.scrollCalls, isEmpty);
        final resetChip = find.byKey(const Key('trackpad-zoom-reset-chip'));
        expect(resetChip, findsOneWidget);

        final transformWidget = tester.widget<Transform>(
          find.byKey(const Key('trackpad-viewport-transform')),
        );
        expect(transformWidget.transform.storage[0], greaterThan(1.5));

        // Tap at top-left quadrant while zoomed -> matches exact inverted coordinate
        // and is pulled closer to center (0.5, 0.5) than an unzoomed tap at the same screen offset.
        final tapPoint = Offset(
          rect.left + rect.width * 0.25,
          rect.top + rect.height * 0.25,
        );
        final localTap = tapPoint - rect.topLeft;
        final expectedZoomed = ScreenCoordinateMapper.mapContainerToNormalized(
          localPosition: localTap,
          containerSize: rect.size,
          imageAspectRatio: 1.0,
          viewportTransform: transformWidget.transform,
        )!;
        final unzoomed = ScreenCoordinateMapper.mapContainerToNormalized(
          localPosition: localTap,
          containerSize: rect.size,
          imageAspectRatio: 1.0,
        )!;

        await tester.tapAt(tapPoint);
        await tester.pump(const Duration(milliseconds: 400));

        expect(client.clickCalls, hasLength(1));
        expect(
          client.clickCalls.last['normalizedX'],
          closeTo(expectedZoomed.dx, 0.005),
        );
        expect(
          client.clickCalls.last['normalizedY'],
          closeTo(expectedZoomed.dy, 0.005),
        );
        expect(
          client.clickCalls.last['normalizedX'],
          greaterThan(unzoomed.dx + 0.08),
        );
        expect(
          client.clickCalls.last['normalizedY'],
          greaterThan(unzoomed.dy + 0.08),
        );

        // Tapping 100% chip resets transform to identity and disables the reset button.
        await tester.tap(resetChip);
        await tester.pumpAndSettle();
        expect(tester.widget<AccessibleSurface>(resetChip).onTap, isNull);

        final resetTransform = tester.widget<Transform>(
          find.byKey(const Key('trackpad-viewport-transform')),
        );
        expect(resetTransform.transform.storage[0], closeTo(1.0, 0.001));
      },
    );

    testWidgets(
      'resizing container, changing aspectRatio, or switching PC resets TrackpadSurface zoom to 1.0',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(600, 600));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final dummyJpeg = base64Decode(
          '/9j/4AAQSkZJRgABAQEAYABgAAD/2wBDAAMCAgMCAgMDAwMEAwMEBQgFBQQEBQoHBwYIDAoMDAsKCwsNDhIQDQ4RDgsLEBYQERMUFRUVDA8XGBYUGBIUFRT/2wBDAQMEBAUEBQkFBQkUDQsNFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBT/wAARCAABAAEDASIAAhEBAxEB/8QAHwAAAQUBAQEBAQEAAAAAAAAAAAECAwQFBgcICQoL/8QAtRAAAgEDAwIEAwUFBAQAAAF9AQIDAAQRBRIhMUEGE1FhByJxFDKBkaEII0KxwRVS0fAkM2JyggkKFhcYGRolJicoKSo0NTY3ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlqc3R1dnd4eXqDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uHi4+Tl5ufo6erx8vP09fb3+Pn6/8QAHwEAAwEBAQEBAQEBAQAAAAAAAAECAwQFBgcICQoL/8QAtREAAgECBAQDBAcFBAQAAQJ3AAECAxEEBSExBhJBUQdhcRMiMoEIFEKRobHBCSMzUvAVYnLRChYkNOEl8RcYGRomJygpKjU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6goOEhYaHiImKkpOUlZaXmJmaoqOkpaanqKmqsrO0tba3uLm6wsPExcbHyMnK0tPU1dbX2Nna4uPk5ebn6Onq8vP09fb3+Pn6/9oADAMBAAIRAxEAPwD8qqKKKAP/2Q==',
        );
        final clientA = MockRemoteInputClient(baseUrl: 'https://pc-a.local');
        final clientB = MockRemoteInputClient(baseUrl: 'https://pc-b.local');
        final streamCtrl = DesktopStreamController();
        addTearDown(streamCtrl.dispose);

        await tester.pumpWidget(
          buildTestableWidget(
            TrackpadPage(
              initialPc: pcA,
              availablePcs: const [pcA, pcB],
              clientForPc: (pc) => pc.id == 'pc-1' ? clientA : clientB,
              streamController: streamCtrl,
            ),
          ),
        );
        await tester.pumpAndSettle();

        streamCtrl.setStreamStateForTesting(
          isPlaying: true,
          frame: dummyJpeg,
          fps: 15,
          aspectRatio: 1.0,
        );
        await tester.pumpAndSettle();

        Future<void> pinchZoomIn() async {
          final center = tester.getCenter(
            find.byKey(const Key('trackpad-gesture-area')),
          );
          final f1 = await tester.startGesture(
            center - const Offset(30, 0),
            pointer: 20,
          );
          final f2 = await tester.startGesture(
            center + const Offset(30, 0),
            pointer: 21,
          );
          await tester.pump();
          await f1.moveBy(const Offset(-30, 0));
          await f2.moveBy(const Offset(30, 0));
          await tester.pump();
          await f1.up();
          await f2.up();
          await tester.pumpAndSettle();
        }

        // 1) Pinch in Trackpad mode -> zoomed, then resize container -> resets to 1.0.
        await pinchZoomIn();
        expect(
          tester
              .widget<AccessibleSurface>(
                find.byKey(const Key('trackpad-zoom-reset-chip')),
              )
              .onTap,
          isNotNull,
        );
        expect(clientA.scrollCalls, isEmpty);
        expect(clientA.clickCalls, isEmpty);

        await tester.binding.setSurfaceSize(const Size(900, 420));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<AccessibleSurface>(
                find.byKey(const Key('trackpad-zoom-reset-chip')),
              )
              .onTap,
          isNull,
        );
        expect(
          tester
              .widget<Transform>(
                find.byKey(const Key('trackpad-viewport-transform')),
              )
              .transform
              .storage[0],
          closeTo(1.0, 0.001),
        );

        // 2) Zoom again, then change stream aspectRatio -> resets to 1.0.
        await pinchZoomIn();
        expect(
          tester
              .widget<AccessibleSurface>(
                find.byKey(const Key('trackpad-zoom-reset-chip')),
              )
              .onTap,
          isNotNull,
        );
        streamCtrl.setStreamStateForTesting(aspectRatio: 16 / 9);
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<AccessibleSurface>(
                find.byKey(const Key('trackpad-zoom-reset-chip')),
              )
              .onTap,
          isNull,
        );

        // 3) Zoom again, then switch active PC -> resets to 1.0.
        await pinchZoomIn();
        expect(
          tester
              .widget<AccessibleSurface>(
                find.byKey(const Key('trackpad-zoom-reset-chip')),
              )
              .onTap,
          isNotNull,
        );

        await tester.tap(find.byKey(const Key('pc-selector-button')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Laptop Beta').last);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('trackpad-zoom-reset-chip')), findsNothing);
      },
    );

    testWidgets(
      'live-text-input and remote-text-input expose persistent semantic labels and exclude liveSentinel overlay',
      (tester) async {
        final handle = tester.ensureSemantics();
        final previousLang = AppLanguage.choice.value;
        addTearDown(() => AppLanguage.choice.value = previousLang);
        AppLanguage.choice.value = 'en';

        try {
          final client = MockRemoteInputClient();
          await tester.pumpWidget(
            buildTestableWidget(
              TrackpadPage(
                client: client,
                initialPc: pcA,
                availablePcs: const [pcA],
              ),
            ),
          );
          await tester.pumpAndSettle();

          await tester.tap(find.byKey(const Key('toggle-keyboard-button')));
          await tester.pumpAndSettle();

          // Live mode: LabeledTextField with IME flags disabled and semantic label exposed.
          final liveField = tester.widget<TextField>(
            find.byKey(const Key('live-text-input')),
          );
          expect(liveField.decoration?.labelText, 'Live typing');
          expect(liveField.autocorrect, isFalse);
          expect(liveField.enableSuggestions, isFalse);
          expect(liveField.enableIMEPersonalizedLearning, isFalse);

          final liveLabeled = find.ancestor(
            of: find.byKey(const Key('live-text-input')),
            matching: find.byType(LabeledTextField),
          );
          expect(liveLabeled, findsOneWidget);
          expect(
            tester.getSemantics(liveLabeled).label,
            contains('Live typing to PC'),
          );

          // Decorative liveSentinel placeholder overlay is rendered visually but excluded from semantics.
          expect(
            find.text('Type here — sent live to the PC...'),
            findsOneWidget,
          );
          expect(
            find.bySemanticsLabel('Type here — sent live to the PC...'),
            findsNothing,
          );

          // Switch to Compose mode: remote-text-input exposes persistent label even after typing.
          await tester.tap(find.byKey(const Key('keyboard-mode-compose')));
          await tester.pumpAndSettle();

          final composeFinder = find.byKey(const Key('remote-text-input'));
          final composeField = tester.widget<TextField>(composeFinder);
          expect(composeField.decoration?.labelText, 'Text to send to PC');
          expect(
            composeField.decoration?.hintText,
            'Type text to send to the PC...',
          );

          await tester.enterText(composeFinder, 'Hello');
          await tester.pump();

          final composeEditable = find.descendant(
            of: composeFinder,
            matching: find.byType(EditableText),
          );
          final composeSemantics = tester.getSemantics(composeEditable);
          expect(composeSemantics.label, contains('Text to send to PC'));
          expect(composeSemantics.flagsCollection.isTextField, isTrue);
        } finally {
          handle.dispose();
        }
      },
    );

    testWidgets(
      'long-press left button engages drag-lock, shows pill, and tap releases it',
      (tester) async {
        final client = MockRemoteInputClient();
        await tester.pumpWidget(
          buildTestableWidget(
            TrackpadPage(
              client: client,
              initialPc: pcA,
              availablePcs: const [pcA],
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('drag-lock-pill')), findsNothing);

        // Long-press left-click button to engage drag-lock.
        await tester.longPress(find.byKey(const Key('left-click-button')));
        await tester.pumpAndSettle();

        expect(client.clickCalls, [
          {'button': 'left', 'action': 'down'},
        ]);
        expect(find.byKey(const Key('drag-lock-pill')), findsOneWidget);
        expect(find.text('Arrastando'), findsOneWidget);

        // Tap trackpad surface to release drag-lock (sends 'up', not 'click').
        await tester.tap(find.byKey(const Key('trackpad-gesture-area')));
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pumpAndSettle();

        expect(client.clickCalls, [
          {'button': 'left', 'action': 'down'},
          {'button': 'left', 'action': 'up'},
        ]);
        expect(find.byKey(const Key('drag-lock-pill')), findsNothing);

        // Re-engage and release via the status pill.
        await tester.longPress(find.byKey(const Key('left-click-button')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('drag-lock-pill')), findsOneWidget);

        await tester.tap(find.byKey(const Key('drag-lock-pill')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('drag-lock-pill')), findsNothing);
        expect(client.clickCalls.last, {'button': 'left', 'action': 'up'});
      },
    );

    testWidgets(
      'three-finger tap and middle-click button send middle click with >= 44x44 target',
      (tester) async {
        final client = MockRemoteInputClient();
        await tester.pumpWidget(
          buildTestableWidget(
            TrackpadPage(
              client: client,
              initialPc: pcA,
              availablePcs: const [pcA],
            ),
          ),
        );
        await tester.pumpAndSettle();

        final middleFinder = find.byKey(const Key('middle-click-button'));
        expect(middleFinder, findsOneWidget);
        final middleSize = tester.getSize(middleFinder);
        expect(middleSize.width, greaterThanOrEqualTo(44.0));
        expect(middleSize.height, greaterThanOrEqualTo(44.0));

        await tester.tap(middleFinder);
        await tester.pump();
        expect(client.clickCalls, [
          {'button': 'middle', 'action': 'click'},
        ]);

        // Three-finger tap on trackpad surface sends middle click without stray left click.
        final center = tester.getCenter(
          find.byKey(const Key('trackpad-gesture-area')),
        );
        final f1 = await tester.startGesture(
          center - const Offset(30, 0),
          pointer: 11,
        );
        await tester.pump(const Duration(milliseconds: 15));
        final f2 = await tester.startGesture(center, pointer: 12);
        await tester.pump(const Duration(milliseconds: 15));
        final f3 = await tester.startGesture(
          center + const Offset(30, 0),
          pointer: 13,
        );
        await tester.pump(const Duration(milliseconds: 50));
        await f1.up();
        await tester.pump(const Duration(milliseconds: 15));
        await f2.up();
        await tester.pump(const Duration(milliseconds: 15));
        await f3.up();
        await tester.pumpAndSettle();

        expect(client.clickCalls, [
          {'button': 'middle', 'action': 'click'},
          {'button': 'middle', 'action': 'click'},
        ]);
      },
    );

    testWidgets(
      'narrow portrait width renders bottom controls and drag-lock pill without overflow',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(420, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final client = MockRemoteInputClient();

        await tester.pumpWidget(
          buildTestableWidget(
            TrackpadPage(
              client: client,
              initialPc: pcA,
              availablePcs: const [pcA],
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('left-click-button')).hitTestable(),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('middle-click-button')).hitTestable(),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('right-click-button')).hitTestable(),
          findsOneWidget,
        );
        expect(
          tester.getSize(find.byKey(const Key('middle-click-button'))).width,
          greaterThanOrEqualTo(44.0),
        );
        expect(tester.takeException(), isNull);

        await tester.longPress(find.byKey(const Key('left-click-button')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('drag-lock-pill')).hitTestable(),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);

        // Verify TrackpadBottomActions itself does not overflow even at 320px width (both unlocked and locked).
        for (final locked in [false, true]) {
          await tester.pumpWidget(
            buildTestableWidget(
              Scaffold(
                body: Center(
                  child: SizedBox(
                    width: 320,
                    child: TrackpadBottomActions(
                      showKeyboardPanel: false,
                      isDragLocked: locked,
                      onLeftClick: () {},
                      onToggleDragLock: () {},
                      onMiddleClick: () {},
                      onRightClick: () {},
                      onToggleKeyboard: () {},
                      onScroll: (_, __) {},
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(
            tester.getSize(find.byKey(const Key('middle-click-button'))).width,
            greaterThanOrEqualTo(44.0),
          );
          expect(
            tester.getSize(find.byKey(const Key('middle-click-button'))).height,
            greaterThanOrEqualTo(44.0),
          );
          expect(tester.takeException(), isNull);
        }
      },
    );

    testWidgets(
      'drag-lock automatically releases on mode switch, PC switch, app background, and page dispose',
      (tester) async {
        final clientA = MockRemoteInputClient(baseUrl: 'https://pc-a.local');
        final clientB = MockRemoteInputClient(baseUrl: 'https://pc-b.local');

        await tester.pumpWidget(
          buildTestableWidget(
            TrackpadPage(
              initialPc: pcA,
              availablePcs: const [pcA, pcB],
              clientForPc: (pc) => pc.id == 'pc-1' ? clientA : clientB,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Mode switch to direct-touch releases drag-lock.
        await tester.longPress(find.byKey(const Key('left-click-button')));
        await tester.pumpAndSettle();
        expect(clientA.clickCalls.last, {'button': 'left', 'action': 'down'});

        await tester.tap(find.byKey(const Key('toggle-input-mode-button')));
        await tester.pumpAndSettle();
        expect(clientA.clickCalls.last, {'button': 'left', 'action': 'up'});
        expect(find.byKey(const Key('drag-lock-pill')), findsNothing);

        // Switch back to trackpad mode.
        await tester.tap(find.byKey(const Key('toggle-input-mode-button')));
        await tester.pumpAndSettle();

        // 2. App backgrounding releases drag-lock.
        await tester.longPress(find.byKey(const Key('left-click-button')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('drag-lock-pill')), findsOneWidget);

        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await tester.pump();
        expect(clientA.clickCalls.last, {'button': 'left', 'action': 'up'});

        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('drag-lock-pill')), findsNothing);

        // 3. PC switch releases drag-lock on PC A before ending session.
        await tester.longPress(find.byKey(const Key('left-click-button')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('drag-lock-pill')), findsOneWidget);

        await tester.tap(find.byKey(const Key('pc-selector-button')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Laptop Beta').last);
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('drag-lock-pill')), findsNothing);
        expect(clientA.clickCalls.last, {'button': 'left', 'action': 'up'});
        final lastClickIdx = clientA.calls.lastIndexOf('sendMouseClick');
        final endSessionIdx = clientA.calls.lastIndexOf(
          'endRemoteInputSession',
        );
        expect(lastClickIdx, lessThan(endSessionIdx));

        // 4. Page dispose while drag-locked releases left button before endSession.
        await tester.longPress(find.byKey(const Key('left-click-button')));
        await tester.pumpAndSettle();
        expect(clientB.clickCalls.last, {'button': 'left', 'action': 'down'});

        await tester.pumpWidget(buildTestableWidget(const SizedBox.shrink()));
        await tester.pumpAndSettle();

        expect(clientB.clickCalls.last, {'button': 'left', 'action': 'up'});
        expect(
          clientB.calls.lastIndexOf('sendMouseClick'),
          lessThan(clientB.calls.lastIndexOf('endRemoteInputSession')),
        );
      },
    );

    testWidgets(
      'drag-lock releases when another route is pushed or trackpad route is popped',
      (tester) async {
        final navigator = GlobalKey<NavigatorState>();
        final client = MockRemoteInputClient();

        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: navigator,
            navigatorObservers: [trackpadRouteObserver],
            home: const Scaffold(),
          ),
        );

        navigator.currentState!.push(
          MaterialPageRoute<void>(
            builder: (_) => TrackpadPage(
              client: client,
              initialPc: pcA,
              availablePcs: const [pcA],
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Engage drag-lock, then push another route -> didPushNext releases drag-lock.
        await tester.longPress(find.byKey(const Key('left-click-button')));
        await tester.pumpAndSettle();
        expect(client.clickCalls.last, {'button': 'left', 'action': 'down'});

        navigator.currentState!.push(
          MaterialPageRoute<void>(builder: (_) => const Scaffold()),
        );
        await tester.pumpAndSettle();
        expect(client.clickCalls.last, {'button': 'left', 'action': 'up'});

        // Return to TrackpadPage, re-engage drag-lock, then pop -> didPop releases drag-lock.
        navigator.currentState!.pop();
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('drag-lock-pill')), findsNothing);

        await tester.longPress(find.byKey(const Key('left-click-button')));
        await tester.pumpAndSettle();
        expect(client.clickCalls.last, {'button': 'left', 'action': 'down'});

        navigator.currentState!.pop();
        await tester.pumpAndSettle();
        expect(client.clickCalls.last, {'button': 'left', 'action': 'up'});
      },
    );

    testWidgets(
      '360dp portrait uses two-tier bottom bar, untruncated labels, and overflow header menu',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(360, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final previousLang = AppLanguage.choice.value;
        addTearDown(() => AppLanguage.choice.value = previousLang);
        AppLanguage.choice.value = 'en';

        final clientA = MockRemoteInputClient(baseUrl: 'https://pc-a.local');
        final clientB = MockRemoteInputClient(baseUrl: 'https://pc-b.local');

        await tester.pumpWidget(
          buildTestableWidget(
            TrackpadPage(
              initialPc: pcA,
              availablePcs: const [pcA, pcB],
              clientForPc: (pc) => pc.id == 'pc-1' ? clientA : clientB,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('Trackpad & Keyboard'), findsOneWidget);
        expect(find.text('Connected'), findsOneWidget);
        expect(
          find.byKey(const Key('trackpad-overflow-menu-button')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('toggle-stream-button')), findsNothing);
        expect(find.byKey(const Key('toggle-input-mode-button')), findsNothing);

        // Two-tier layout: utility row sits above primary mouse row.
        final middleRect = tester.getRect(
          find.byKey(const Key('middle-click-button')),
        );
        final scrollUpRect = tester.getRect(
          find.byKey(const Key('scroll-up-button')),
        );
        final keyboardRect = tester.getRect(
          find.byKey(const Key('toggle-keyboard-button')),
        );
        final scrollDownRect = tester.getRect(
          find.byKey(const Key('scroll-down-button')),
        );
        final leftRect = tester.getRect(
          find.byKey(const Key('left-click-button')),
        );
        final rightRect = tester.getRect(
          find.byKey(const Key('right-click-button')),
        );

        expect(middleRect.bottom, lessThanOrEqualTo(leftRect.top));
        expect(scrollUpRect.bottom, lessThanOrEqualTo(leftRect.top));
        expect(keyboardRect.bottom, lessThanOrEqualTo(rightRect.top));
        expect(scrollDownRect.bottom, lessThanOrEqualTo(rightRect.top));
        expect(middleRect.height, greaterThanOrEqualTo(44.0));
        expect(leftRect.height, greaterThanOrEqualTo(44.0));
        expect(rightRect.height, greaterThanOrEqualTo(44.0));

        // Verify Left Click and Right Click render completely without ellipsis.
        bool isTruncated(String text) {
          final finder = find.text(text);
          expect(finder, findsOneWidget);
          final textWidget = tester.widget<Text>(finder);
          final size = tester.getSize(finder);
          final painter = TextPainter(
            text: TextSpan(text: text, style: textWidget.style),
            maxLines: 1,
            textDirection: TextDirection.ltr,
          )..layout(maxWidth: size.width + 0.5);
          return painter.didExceedMaxLines;
        }

        expect(isTruncated('Left Click'), isFalse);
        expect(isTruncated('Right Click'), isFalse);

        // Long-press left button and verify Dragging renders without ellipsis.
        await tester.longPress(find.byKey(const Key('left-click-button')));
        await tester.pumpAndSettle();
        expect(isTruncated('Dragging'), isFalse);

        // Open overflow menu and switch PC.
        await tester.tap(
          find.byKey(const Key('trackpad-overflow-menu-button')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Pause video'), findsOneWidget);
        expect(find.text('Switch to Direct Touch'), findsOneWidget);
        expect(find.text('Laptop Beta'), findsOneWidget);

        await tester.tap(find.text('Laptop Beta').last);
        await tester.pumpAndSettle();
        expect(clientA.calls, contains('endRemoteInputSession'));
        expect(clientB.calls, contains('startRemoteInputSession'));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '640x360 landscape with side keyboard uses two-tier bottom bar without label clipping',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(640, 360));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final previousLang = AppLanguage.choice.value;
        addTearDown(() => AppLanguage.choice.value = previousLang);
        AppLanguage.choice.value = 'en';

        final client = MockRemoteInputClient();
        await tester.pumpWidget(
          buildTestableWidget(
            TrackpadPage(
              client: client,
              initialPc: pcA,
              availablePcs: const [pcA],
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Open side keyboard (reserves 268.8dp, leaving 371.2dp for trackpad column).
        await tester.tap(find.byKey(const Key('toggle-keyboard-button')));
        await tester.pumpAndSettle();

        final middleRect = tester.getRect(
          find.byKey(const Key('middle-click-button')),
        );
        final leftRect = tester.getRect(
          find.byKey(const Key('left-click-button')),
        );
        final rightRect = tester.getRect(
          find.byKey(const Key('right-click-button')),
        );
        final surfaceRect = tester.getRect(
          find.byKey(const Key('trackpad-gesture-area')),
        );

        expect(middleRect.bottom, lessThanOrEqualTo(leftRect.top));
        expect(leftRect.height, greaterThanOrEqualTo(44.0));
        expect(rightRect.height, greaterThanOrEqualTo(44.0));
        expect(surfaceRect.height, greaterThan(100.0));

        for (final label in ['Left Click', 'Right Click']) {
          final finder = find.text(label);
          expect(finder, findsOneWidget);
          final textWidget = tester.widget<Text>(finder);
          final size = tester.getSize(finder);
          final painter = TextPainter(
            text: TextSpan(text: label, style: textWidget.style),
            maxLines: 1,
            textDirection: TextDirection.ltr,
          )..layout(maxWidth: size.width + 0.5);
          expect(painter.didExceedMaxLines, isFalse);
        }

        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '328dp trackpad surface wraps top overlay pills with zero overlap during drag-lock and streaming',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(360, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final client = MockRemoteInputClient();
        final streamCtrl = DesktopStreamController();
        addTearDown(streamCtrl.dispose);

        final dummyImageBytes = Uint8List.fromList([
          0x89,
          0x50,
          0x4E,
          0x47,
          0x0D,
          0x0A,
          0x1A,
          0x0A,
          0x00,
          0x00,
          0x00,
          0x0D,
          0x49,
          0x48,
          0x44,
          0x52,
          0x00,
          0x00,
          0x00,
          0x01,
          0x00,
          0x00,
          0x00,
          0x01,
          0x08,
          0x06,
          0x00,
          0x00,
          0x00,
          0x1F,
          0x15,
          0xC4,
          0x89,
          0x00,
          0x00,
          0x00,
          0x0A,
          0x49,
          0x44,
          0x41,
          0x54,
          0x78,
          0x9C,
          0x63,
          0x00,
          0x01,
          0x00,
          0x00,
          0x05,
          0x00,
          0x01,
          0x0D,
          0x0A,
          0x2D,
          0xB4,
          0x00,
          0x00,
          0x00,
          0x00,
          0x49,
          0x45,
          0x4E,
          0x44,
          0xAE,
          0x42,
          0x60,
          0x82,
        ]);

        await tester.pumpWidget(
          buildTestableWidget(
            TrackpadPage(
              client: client,
              initialPc: pcA,
              availablePcs: const [pcA],
              streamController: streamCtrl,
            ),
          ),
        );
        await tester.pumpAndSettle();

        streamCtrl.setStreamStateForTesting(
          isPlaying: true,
          frame: dummyImageBytes,
          fps: 30,
          aspectRatio: 16.0 / 9.0,
        );
        await tester.pump();

        await tester.longPress(find.byKey(const Key('left-click-button')));
        await tester.pumpAndSettle();

        final dragLockRect = tester.getRect(
          find.byKey(const Key('drag-lock-pill')),
        );
        final fpsRect = tester.getRect(
          find.byKey(const Key('stream-fps-pill')),
        );
        final modeRect = tester.getRect(
          find.byKey(const Key('mode-pill-toggle')),
        );

        expect(find.text('30 FPS'), findsOneWidget);
        expect(dragLockRect.overlaps(fpsRect), isFalse);
        expect(dragLockRect.overlaps(modeRect), isFalse);
        expect(fpsRect.overlaps(modeRect), isFalse);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'all RemoteInputStatus badges and banners render localized plain-language labels in PT and EN',
      (tester) async {
        final previousLang = AppLanguage.choice.value;
        addTearDown(() => AppLanguage.choice.value = previousLang);

        const expectedPt = <RemoteInputStatus, String>{
          RemoteInputStatus.connecting: 'Conectando',
          RemoteInputStatus.connected: 'Conectado',
          RemoteInputStatus.locked: 'Bloqueado',
          RemoteInputStatus.forbidden: 'Somente leitura',
          RemoteInputStatus.conflict: 'Em uso',
          RemoteInputStatus.expired: 'Expirada',
          RemoteInputStatus.error: 'Erro',
        };

        const expectedEn = <RemoteInputStatus, String>{
          RemoteInputStatus.connecting: 'Connecting',
          RemoteInputStatus.connected: 'Connected',
          RemoteInputStatus.locked: 'Locked',
          RemoteInputStatus.forbidden: 'Viewer only',
          RemoteInputStatus.conflict: 'In use',
          RemoteInputStatus.expired: 'Expired',
          RemoteInputStatus.error: 'Error',
        };

        for (final entry in [('pt', expectedPt), ('en', expectedEn)]) {
          AppLanguage.choice.value = entry.$1;
          for (final status in RemoteInputStatus.values) {
            await tester.pumpWidget(
              buildTestableWidget(
                Scaffold(
                  body: Column(
                    children: [
                      TrackpadStatusBadge(status: status),
                      TrackpadErrorBanner(
                        status: status,
                        statusMessage: null,
                        visible: true,
                        onReconnect: () {},
                      ),
                    ],
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();

            expect(find.text(entry.$2[status]!), findsOneWidget);
            expect(find.textContaining('423'), findsNothing);
            expect(find.textContaining('403'), findsNothing);
            expect(find.textContaining('409'), findsNothing);
            expect(find.textContaining('ViewerOnly'), findsNothing);
          }
        }
      },
    );
  });

  group('RemoteInputCard Widget', () {
    testWidgets('renders RemoteInputCard and triggers onOpenTrackpad', (
      tester,
    ) async {
      bool opened = false;

      await tester.pumpWidget(
        buildTestableWidget(
          Scaffold(
            body: RemoteInputCard(
              targetPc: pcA,
              onOpenTrackpad: () => opened = true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Trackpad & Teclado Remoto'), findsOneWidget);
      expect(find.text('Alvo: Desktop Alpha'), findsOneWidget);
      expect(find.byKey(const Key('open-trackpad-button')), findsOneWidget);

      await tester.tap(find.byKey(const Key('open-trackpad-button')));
      await tester.pump();

      expect(opened, isTrue);
    });
  });

  group('TrackpadPage Settings Sheet & Persistence', () {
    testWidgets(
      'wide TrackpadAppBar opens settings sheet, persists changes, and resets to defaults',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(800, 600));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        SharedPreferences.setMockInitialValues({});

        final client = MockRemoteInputClient();
        await tester.pumpWidget(
          buildTestableWidget(
            TrackpadPage(
              client: client,
              initialPc: pcA,
              availablePcs: const [pcA],
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Wide toolbar displays the trackpad settings icon button.
        final settingsBtn = find.byKey(
          const Key('open-trackpad-settings-appbar-button'),
        );
        expect(settingsBtn, findsOneWidget);

        await tester.tap(settingsBtn);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        final pointerSlider = find.byKey(
          const Key('trackpad-pointer-sensitivity-slider'),
        );
        final scrollSlider = find.byKey(
          const Key('trackpad-scroll-speed-slider'),
        );
        final invertSwitch = find.byKey(
          const Key('trackpad-invert-scroll-switch'),
        );
        final resetButton = find.byKey(
          const Key('trackpad-settings-reset-button'),
        );

        expect(pointerSlider, findsOneWidget);
        expect(scrollSlider, findsOneWidget);
        expect(invertSwitch, findsOneWidget);
        expect(resetButton, findsOneWidget);

        // Adjust pointer sensitivity slider towards max.
        await tester.drag(pointerSlider, const Offset(200, 0));
        await tester.pumpAndSettle();

        // Adjust scroll speed slider towards min.
        await tester.drag(scrollSlider, const Offset(-150, 0));
        await tester.pumpAndSettle();

        // Toggle invert scroll switch.
        await tester.tap(invertSwitch);
        await tester.pumpAndSettle();

        const store = TrackpadSettingsStore();
        final saved = await store.load();
        expect(saved.pointerSensitivity, greaterThan(1.0));
        expect(saved.scrollSpeed, lessThan(1.0));
        expect(saved.invertScroll, isTrue);

        // Reset to defaults.
        await tester.tap(resetButton);
        await tester.pumpAndSettle();

        expect(await store.load(), TrackpadSettings.defaults);
        expect(
          tester.widget<Slider>(pointerSlider).value,
          TrackpadSettings.defaultPointerSensitivity,
        );
        expect(
          tester.widget<Slider>(scrollSlider).value,
          TrackpadSettings.defaultScrollSpeed,
        );
        expect(tester.widget<SwitchListTile>(invertSwitch).value, isFalse);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'compact TrackpadAppBar exposes settings in overflow menu and loads persisted settings',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(390, 844));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        SharedPreferences.setMockInitialValues({
          TrackpadSettingsStore.pointerSensitivityKey: 2.0,
          TrackpadSettingsStore.scrollSpeedKey: 1.5,
          TrackpadSettingsStore.invertScrollKey: true,
        });

        final client = MockRemoteInputClient();
        await tester.pumpWidget(
          buildTestableWidget(
            TrackpadPage(
              client: client,
              initialPc: pcA,
              availablePcs: const [pcA],
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Single-finger drag should be scaled by persisted pointerSensitivity (2.0).
        final surface = find.byKey(const Key('trackpad-gesture-area'));
        final center = tester.getCenter(surface);
        final gesture = await tester.startGesture(center);
        await gesture.moveBy(const Offset(20, 0));
        await tester.pump();
        await gesture.moveBy(const Offset(20, 0));
        await tester.pump();
        await gesture.up();
        await tester.pumpAndSettle();

        final totalDx = client.moveCalls.fold<double>(
          0.0,
          (sum, call) => sum + (call['dx'] as double),
        );
        expect(totalDx, greaterThanOrEqualTo(40.0));

        // Open compact overflow menu and tap trackpad settings item.
        await tester.tap(
          find.byKey(const Key('trackpad-overflow-menu-button')),
        );
        await tester.pumpAndSettle();

        final overflowItem = find.byKey(
          const Key('open-trackpad-settings-overflow-item'),
        );
        expect(overflowItem, findsOneWidget);

        await tester.tap(overflowItem);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        expect(
          tester
              .widget<Slider>(
                find.byKey(const Key('trackpad-pointer-sensitivity-slider')),
              )
              .value,
          2.0,
        );
        expect(
          tester
              .widget<Slider>(
                find.byKey(const Key('trackpad-scroll-speed-slider')),
              )
              .value,
          1.5,
        );
        expect(
          tester
              .widget<SwitchListTile>(
                find.byKey(const Key('trackpad-invert-scroll-switch')),
              )
              .value,
          isTrue,
        );
      },
    );
  });

  group('TrackpadAppBar Responsive Breakpoint & 48dp Touch Targets', () {
    const multiDisplays = [
      DisplayInfo(
        id: 'DISPLAY1',
        name: 'Monitor 1',
        index: 1,
        isPrimary: true,
        width: 1920,
        height: 1080,
      ),
      DisplayInfo(
        id: 'DISPLAY2',
        name: 'Monitor 2',
        index: 2,
        isPrimary: false,
        width: 2560,
        height: 1440,
      ),
    ];

    testWidgets(
      'wide TrackpadAppBar actions all measure at least 48x48dp without overflow at 640dp breakpoint',
      (tester) async {
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.binding.setSurfaceSize(
          const Size(TrackpadAppBar.compactWidthBreakpoint, 800),
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              appBar: TrackpadAppBar(
                streamEnabled: true,
                directTouchMode: false,
                streamPreset: StreamQualityPreset.medium,
                activePc: pcA,
                availablePcs: const [pcA, pcB],
                displays: multiDisplays,
                selectedDisplayId: 'DISPLAY1',
                status: RemoteInputStatus.connected,
                onSelectPreset: (_) {},
                onToggleStream: () {},
                onToggleInputMode: () {},
                onOpenPresenter: () {},
                onOpenTrackpadSettings: () {},
                onSelectPc: (_) {},
                onSelectDisplay: (_) {},
              ),
              body: const SizedBox.shrink(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const Key('trackpad-overflow-menu-button')),
          findsNothing,
        );

        final qualityFinder = find.byType(PopupMenuButton<StreamQualityPreset>);
        final toggleStreamFinder = find.byKey(
          const Key('toggle-stream-button'),
        );
        final toggleInputFinder = find.byKey(
          const Key('toggle-input-mode-button'),
        );
        final presenterFinder = find.byKey(
          const Key('open-presenter-appbar-button'),
        );
        final settingsFinder = find.byKey(
          const Key('open-trackpad-settings-appbar-button'),
        );

        for (final entry in [
          ('quality', qualityFinder),
          ('toggle-stream-button', toggleStreamFinder),
          ('toggle-input-mode-button', toggleInputFinder),
          ('open-presenter-appbar-button', presenterFinder),
          ('open-trackpad-settings-appbar-button', settingsFinder),
        ]) {
          expect(entry.$2, findsOneWidget, reason: '${entry.$1} visible');
          final size = tester.getSize(entry.$2);
          expect(
            size.width,
            greaterThanOrEqualTo(kMinInteractiveDimension),
            reason: '${entry.$1} width >= 48dp',
          );
          expect(
            size.height,
            greaterThanOrEqualTo(kMinInteractiveDimension),
            reason: '${entry.$1} height >= 48dp',
          );
        }
      },
    );

    testWidgets(
      'TrackpadAppBar switches to overflow menu below 640dp breakpoint with zero clipping',
      (tester) async {
        addTearDown(() => tester.binding.setSurfaceSize(null));

        for (final width in [560.0, 639.0]) {
          await tester.binding.setSurfaceSize(Size(width, 800));

          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                appBar: TrackpadAppBar(
                  streamEnabled: true,
                  directTouchMode: false,
                  streamPreset: StreamQualityPreset.medium,
                  activePc: pcA,
                  availablePcs: const [pcA, pcB],
                  displays: multiDisplays,
                  selectedDisplayId: 'DISPLAY1',
                  status: RemoteInputStatus.connected,
                  onSelectPreset: (_) {},
                  onToggleStream: () {},
                  onToggleInputMode: () {},
                  onOpenPresenter: () {},
                  onSelectPc: (_) {},
                  onSelectDisplay: (_) {},
                ),
                body: const SizedBox.shrink(),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull, reason: 'width $width');
          expect(
            find.byKey(const Key('trackpad-overflow-menu-button')),
            findsOneWidget,
            reason: 'overflow menu at width $width',
          );
          expect(find.byKey(const Key('toggle-stream-button')), findsNothing);
          expect(
            find.byKey(const Key('toggle-input-mode-button')),
            findsNothing,
          );
          expect(
            find.byKey(const Key('open-presenter-appbar-button')),
            findsNothing,
          );
        }
      },
    );

    testWidgets(
      'keyboard panel exposes Windows shortcut chips and sends expected keys',
      (tester) async {
        final client = MockRemoteInputClient();
        await tester.pumpWidget(
          buildTestableWidget(
            TrackpadPage(
              client: client,
              initialPc: pcA,
              availablePcs: const [pcA],
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('toggle-keyboard-button')));
        await tester.pumpAndSettle();

        const expectedShortcuts = [
          'Win+D',
          'Ctrl+Shift+Esc',
          'Alt+F4',
          'Win+Ctrl+Left',
          'Win+Ctrl+Right',
        ];

        for (final shortcut in expectedShortcuts) {
          final chip = find.byKey(Key('shortcut-$shortcut'));
          await tester.ensureVisible(chip);
          await tester.pumpAndSettle();
          expect(chip, findsOneWidget);
          await tester.tap(chip);
          await tester.pumpAndSettle();
        }

        expect(client.keyCalls, containsAllInOrder(expectedShortcuts));
      },
    );
  });
}
