import 'dart:ui' show Tristate;

import 'package:command/core/core.dart';
import 'package:command/src/config/appearance_settings_page.dart';
import 'package:command/src/home/local_quick_command_bar.dart';
import 'package:command/src/remote_input/trackpad_page.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:command/src/stream_deck/layout/grid_placement.dart';
import 'package:command/src/stream_deck/widgets/connection_chip.dart';
import 'package:command/src/stream_deck/widgets/mobile_deck_grid.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeTrackpadClient extends CommandClient {
  _FakeTrackpadClient() : super(baseUrl: 'https://test.deck');

  @override
  Future<RemoteControlSessionInfo> startRemoteInputSession({
    String? deviceId,
  }) async {
    return RemoteControlSessionInfo(
      sessionId: 'sess-a11y',
      deviceId: deviceId ?? 'dev-a11y',
      timeoutSeconds: 60,
      isActive: true,
    );
  }

  @override
  Future<void> endRemoteInputSession({String? deviceId}) async {}
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AppLanguage.choice.value = 'pt';
    ThemeController.instance.update(const ThemeSettings());
  });

  group('AccessibleSurface core primitive', () {
    testWidgets(
      'enforces minimum 24x24 target size and renders visible focus ring on Tab',
      (tester) async {
        var tapped = 0;
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
            home: Scaffold(
              body: Center(
                child: AccessibleSurface(
                  key: const Key('tiny-surface'),
                  semanticLabel: 'Ação mínima',
                  onTap: () => tapped++,
                  child: const SizedBox(width: 8, height: 8),
                ),
              ),
            ),
          ),
        );

        final size = tester.getSize(find.byKey(const Key('tiny-surface')));
        expect(size.width, greaterThanOrEqualTo(24.0));
        expect(size.height, greaterThanOrEqualTo(24.0));

        // Tab to focus the surface and verify foreground focus border is painted.
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();

        final decoratedBox = tester.widget<DecoratedBox>(
          find.descendant(
            of: find.byKey(const Key('tiny-surface')),
            matching: find.byWidgetPredicate(
              (w) =>
                  w is DecoratedBox &&
                  w.position == DecorationPosition.foreground,
            ),
          ),
        );
        final decoration = decoratedBox.decoration as BoxDecoration;
        expect(decoration.border, isNotNull);

        // Enter and Space both activate onTap.
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(tapped, 1);

        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pumpAndSettle();
        expect(tapped, 2);
      },
    );

    testWidgets(
      'resolveFocusColor guarantees >= 3.0:1 contrast across all presets in dark and light modes',
      (tester) async {
        for (final preset in kThemePresets) {
          for (final brightness in Brightness.values) {
            final theme = buildAppTheme(
              ThemeSettings(presetId: preset.id),
              brightness,
            );
            late Color resolved;
            await tester.pumpWidget(
              MaterialApp(
                key: ValueKey('${preset.id}-$brightness'),
                theme: theme,
                home: Builder(
                  builder: (context) {
                    resolved = AccessibleSurface.resolveFocusColor(context);
                    return const SizedBox.shrink();
                  },
                ),
              ),
            );
            final ratio = AccessibleSurface.contrastRatio(
              resolved,
              theme.scaffoldBackgroundColor,
            );
            expect(
              ratio,
              greaterThanOrEqualTo(3.0),
              reason:
                  'Preset ${preset.id} ($brightness) focus color $resolved vs '
                  '${theme.scaffoldBackgroundColor} had contrast $ratio < 3.0',
            );
          }
        }
      },
    );

    testWidgets(
      'supports onDoubleTap via Shift+Enter, CustomSemanticsAction, and touch while omitting handler when null',
      (tester) async {
        final semantics = tester.ensureSemantics();
        var taps = 0;
        var doubleTaps = 0;

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
            home: Scaffold(
              body: Row(
                children: [
                  AccessibleSurface(
                    key: const Key('double-tap-surface'),
                    semanticLabel: 'Botão com duplo toque',
                    onTap: () => taps++,
                    onDoubleTap: () => doubleTaps++,
                    onDoubleTapHint: 'Executar ação secundária',
                    child: const SizedBox(width: 48, height: 48),
                  ),
                  AccessibleSurface(
                    key: const Key('single-tap-only-surface'),
                    semanticLabel: 'Botão simples',
                    onTap: () => taps++,
                    child: const SizedBox(width: 48, height: 48),
                  ),
                ],
              ),
            ),
          ),
        );

        // Single-tap-only surface must NOT register GestureDetector.onDoubleTap (preserves 300ms latency).
        final singleDetector = tester.widget<GestureDetector>(
          find.descendant(
            of: find.byKey(const Key('single-tap-only-surface')),
            matching: find.byType(GestureDetector),
          ),
        );
        expect(singleDetector.onDoubleTap, isNull);

        // Double-tap surface registers GestureDetector.onDoubleTap and CustomSemanticsAction.
        final doubleDetector = tester.widget<GestureDetector>(
          find.descendant(
            of: find.byKey(const Key('double-tap-surface')),
            matching: find.byType(GestureDetector),
          ),
        );
        expect(doubleDetector.onDoubleTap, isNotNull);

        final node = tester.getSemantics(
          find.byKey(const Key('double-tap-surface')),
        );
        final customIds = node.getSemanticsData().customSemanticsActionIds;
        expect(customIds, isNotNull);
        expect(customIds, isNotEmpty);
        final actionId = customIds!.single;
        final action = CustomSemanticsAction.getAction(actionId);
        expect(action?.label, 'Executar ação secundária');

        // Invoke CustomSemanticsAction via SemanticsOwner.
        node.owner!.performAction(
          node.id,
          SemanticsAction.customAction,
          actionId,
        );
        await tester.pumpAndSettle();
        expect(doubleTaps, 1);

        // Tab to focus the double-tap surface and press Shift+Enter.
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.pumpAndSettle();
        expect(doubleTaps, 2);
        expect(taps, 0);

        // Touch double-tap still works.
        final center = tester.getCenter(
          find.byKey(const Key('double-tap-surface')),
        );
        await tester.tapAt(center);
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tapAt(center);
        await tester.pumpAndSettle();
        expect(doubleTaps, 3);

        semantics.dispose();
      },
    );

    testWidgets(
      'treats tap-down-only surfaces as interactive with focus ring and semantics',
      (tester) async {
        final semantics = tester.ensureSemantics();
        var downs = 0;
        try {
          await tester.pumpWidget(
            MaterialApp(
              theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
              home: Scaffold(
                body: Center(
                  child: AccessibleSurface(
                    key: const Key('tap-down-only-surface'),
                    semanticLabel: 'Superfície de toque inicial',
                    onTapDown: (_) => downs++,
                    child: const SizedBox(width: 48, height: 48),
                  ),
                ),
              ),
            ),
          );

          final surfaceFinder = find.byKey(const Key('tap-down-only-surface'));
          final node = tester.getSemantics(surfaceFinder);
          expect(node.flagsCollection.isButton, isTrue);
          expect(node.flagsCollection.isEnabled, Tristate.isTrue);
          expect(node.label, 'Superfície de toque inicial');

          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pumpAndSettle();

          final decoratedBox = tester.widget<DecoratedBox>(
            find.descendant(
              of: surfaceFinder,
              matching: find.byWidgetPredicate(
                (w) =>
                    w is DecoratedBox &&
                    w.position == DecorationPosition.foreground,
              ),
            ),
          );
          expect((decoratedBox.decoration as BoxDecoration).border, isNotNull);

          final gesture = await tester.startGesture(
            tester.getCenter(surfaceFinder),
          );
          await tester.pump();
          expect(downs, 1);
          await gesture.up();
          await tester.pumpAndSettle();
        } finally {
          semantics.dispose();
        }
      },
    );

    testWidgets(
      'supports press-and-hold pointer down/up/cancel, keyboard hold/repeat/release/Escape/focus-loss/dispose, and semantic tap toggle',
      (tester) async {
        final semantics = tester.ensureSemantics();
        var holdStarts = 0;
        var holdEnds = 0;
        var showHoldSurface = true;
        late StateSetter setHostState;

        try {
          await tester.pumpWidget(
            MaterialApp(
              theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
              home: Scaffold(
                body: StatefulBuilder(
                  builder: (context, setState) {
                    setHostState = setState;
                    return Row(
                      children: [
                        if (showHoldSurface)
                          AccessibleSurface(
                            key: const Key('hold-surface'),
                            semanticLabel: 'Falar no rádio',
                            onHoldStart: () => holdStarts++,
                            onHoldEnd: () => holdEnds++,
                            child: const SizedBox(width: 64, height: 64),
                          ),
                        AccessibleSurface(
                          key: const Key('next-surface'),
                          semanticLabel: 'Próximo controle',
                          onTap: () {},
                          child: const SizedBox(width: 64, height: 64),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
          );

          final holdFinder = find.byKey(const Key('hold-surface'));

          // 1. Semantics initial state: button, enabled, label, default hint, toggled: false.
          var node = tester.getSemantics(holdFinder);
          expect(node.flagsCollection.isButton, isTrue);
          expect(node.flagsCollection.isEnabled, Tristate.isTrue);
          expect(node.flagsCollection.isToggled, Tristate.isFalse);
          expect(node.label, 'Falar no rádio');
          expect(node.hint, 'Mantenha pressionado ou toque para alternar');
          expect(
            node.getSemanticsData().hasAction(SemanticsAction.tap),
            isTrue,
          );

          // 2. Pointer down -> onHoldStart once; pointer up -> onHoldEnd once.
          final pointerUpGesture = await tester.startGesture(
            tester.getCenter(holdFinder),
          );
          await tester.pump();
          expect(holdStarts, 1);
          expect(holdEnds, 0);
          expect(
            tester.getSemantics(holdFinder).flagsCollection.isToggled,
            Tristate.isTrue,
          );

          await pointerUpGesture.up();
          await tester.pumpAndSettle();
          expect(holdStarts, 1);
          expect(holdEnds, 1);
          expect(
            tester.getSemantics(holdFinder).flagsCollection.isToggled,
            Tristate.isFalse,
          );

          // 3. Pointer down -> cancel -> onHoldEnd once.
          final pointerCancelGesture = await tester.startGesture(
            tester.getCenter(holdFinder),
          );
          await tester.pump();
          expect(holdStarts, 2);
          expect(holdEnds, 1);

          await pointerCancelGesture.cancel();
          await tester.pumpAndSettle();
          expect(holdStarts, 2);
          expect(holdEnds, 2);

          // 4. Tab focuses the surface and renders the foreground focus ring.
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pumpAndSettle();

          final decoratedBox = tester.widget<DecoratedBox>(
            find.descendant(
              of: holdFinder,
              matching: find.byWidgetPredicate(
                (w) =>
                    w is DecoratedBox &&
                    w.position == DecorationPosition.foreground,
              ),
            ),
          );
          expect((decoratedBox.decoration as BoxDecoration).border, isNotNull);

          // 5. Space KeyDown -> onHoldStart once; KeyRepeat ignored; KeyUp -> onHoldEnd once.
          await tester.sendKeyDownEvent(LogicalKeyboardKey.space);
          await tester.pump();
          expect(holdStarts, 3);
          expect(holdEnds, 2);

          await tester.sendKeyRepeatEvent(LogicalKeyboardKey.space);
          await tester.sendKeyRepeatEvent(LogicalKeyboardKey.space);
          await tester.pump();
          expect(holdStarts, 3);
          expect(holdEnds, 2);

          await tester.sendKeyUpEvent(LogicalKeyboardKey.space);
          await tester.pump();
          expect(holdStarts, 3);
          expect(holdEnds, 3);

          // 6. Enter KeyDown -> Escape releases hold once; subsequent KeyUp does not double-fire.
          await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
          await tester.pump();
          expect(holdStarts, 4);
          expect(holdEnds, 3);

          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pump();
          expect(holdStarts, 4);
          expect(holdEnds, 4);

          await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
          await tester.pump();
          expect(holdEnds, 4);

          // 7. Focus loss while holding releases hold once.
          await tester.sendKeyDownEvent(LogicalKeyboardKey.space);
          await tester.pump();
          expect(holdStarts, 5);
          expect(holdEnds, 4);

          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pumpAndSettle();
          expect(holdEnds, 5);

          await tester.sendKeyUpEvent(LogicalKeyboardKey.space);
          await tester.pump();
          expect(holdEnds, 5);

          // 8. Screen-reader SemanticsAction.tap toggles between hold start and hold end.
          tester.semantics.tap(find.semantics.byLabel('Falar no rádio'));
          await tester.pumpAndSettle();
          expect(holdStarts, 6);
          expect(holdEnds, 5);
          expect(
            tester.getSemantics(holdFinder).flagsCollection.isToggled,
            Tristate.isTrue,
          );

          tester.semantics.tap(find.semantics.byLabel('Falar no rádio'));
          await tester.pumpAndSettle();
          expect(holdStarts, 6);
          expect(holdEnds, 6);
          expect(
            tester.getSemantics(holdFinder).flagsCollection.isToggled,
            Tristate.isFalse,
          );

          // 9. Disposing while actively holding invokes onHoldEnd once.
          tester.semantics.tap(find.semantics.byLabel('Falar no rádio'));
          await tester.pumpAndSettle();
          expect(holdStarts, 7);
          expect(holdEnds, 6);

          setHostState(() => showHoldSurface = false);
          await tester.pumpAndSettle();
          expect(holdEnds, 7);
        } finally {
          semantics.dispose();
        }
      },
    );
  });

  group('DeckTile & DeckEmptyTile accessibility', () {
    testWidgets(
      'supports Tab focus, Enter/Space tap, Shift+F10 longPress, semantics, and haptics',
      (tester) async {
        final hapticCalls = <String>[];
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            if (call.method == 'HapticFeedback.vibrate') {
              hapticCalls.add('${call.arguments}');
            }
            return null;
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            null,
          ),
        );

        final semantics = tester.ensureSemantics();
        var tileTaps = 0;
        var tileLongPresses = 0;
        var emptyTaps = 0;

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
            home: Scaffold(
              body: Row(
                children: [
                  SizedBox(
                    width: 96,
                    height: 96,
                    child: DeckTile(
                      key: const Key('deck-tile-1'),
                      active: true,
                      haptic: 'light',
                      semanticLabel: 'Mudo microfone',
                      onTap: () => tileTaps++,
                      onLongPress: () => tileLongPresses++,
                      child: const Text('Mudo'),
                    ),
                  ),
                  SizedBox(
                    width: 96,
                    height: 96,
                    child: DeckEmptyTile(
                      key: const Key('deck-empty-1'),
                      onTap: () => emptyTaps++,
                    ),
                  ),
                  const SizedBox(
                    width: 96,
                    height: 96,
                    child: DeckEmptyTile(key: Key('deck-empty-decorative')),
                  ),
                ],
              ),
            ),
          ),
        );

        // Semantics for DeckTile: button, toggled: true, label, onLongPressHint.
        final tileSemantics = tester.getSemantics(
          find.byKey(const Key('deck-tile-1')),
        );
        expect(tileSemantics.flagsCollection.isButton, isTrue);
        expect(tileSemantics.flagsCollection.isToggled, Tristate.isTrue);
        expect(tileSemantics.label, contains('Mudo microfone'));
        expect(
          tileSemantics.getSemanticsData().hasAction(SemanticsAction.longPress),
          isTrue,
        );

        // Semantics for DeckEmptyTile: button, localized empty-slot label.
        final emptySemantics = tester.getSemantics(
          find.byKey(const Key('deck-empty-1')),
        );
        expect(emptySemantics.flagsCollection.isButton, isTrue);
        expect(emptySemantics.label, 'Adicionar botão');

        // Decorative DeckEmptyTile (no callbacks) is not wrapped in AccessibleSurface.
        expect(
          find.descendant(
            of: find.byKey(const Key('deck-empty-decorative')),
            matching: find.byType(AccessibleSurface),
          ),
          findsNothing,
        );

        // Keyboard Tab -> DeckTile -> Enter, Space, Shift+F10.
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();

        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(tileTaps, 1);

        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pumpAndSettle();
        expect(tileTaps, 2);

        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.f10);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.pumpAndSettle();
        expect(tileLongPresses, 1);

        // Tab -> DeckEmptyTile -> Enter.
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();

        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(emptyTaps, 1);

        // Touch tap preserves onTapDown haptics and onLongPress editing flow.
        await tester.tap(find.byKey(const Key('deck-tile-1')));
        await tester.pumpAndSettle();
        expect(tileTaps, 3);
        expect(hapticCalls, isNotEmpty);

        await tester.longPress(find.byKey(const Key('deck-tile-1')));
        await tester.pumpAndSettle();
        expect(tileLongPresses, 2);

        semantics.dispose();
      },
    );

    testWidgets(
      'DeckTile forwards onDoubleTap to AccessibleSurface and omits handler when null',
      (tester) async {
        final semantics = tester.ensureSemantics();
        var doubleTaps = 0;

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
            home: Scaffold(
              body: Row(
                children: [
                  SizedBox(
                    width: 96,
                    height: 96,
                    child: DeckTile(
                      key: const Key('deck-tile-double'),
                      semanticLabel: 'Cena OBS',
                      onTap: () {},
                      onDoubleTap: () => doubleTaps++,
                      child: const Text('Cena'),
                    ),
                  ),
                  SizedBox(
                    width: 96,
                    height: 96,
                    child: DeckTile(
                      key: const Key('deck-tile-single'),
                      semanticLabel: 'Apenas toque',
                      onTap: () {},
                      child: const Text('Simples'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );

        final singleDetector = tester.widget<GestureDetector>(
          find.descendant(
            of: find.byKey(const Key('deck-tile-single')),
            matching: find.byType(GestureDetector),
          ),
        );
        expect(singleDetector.onDoubleTap, isNull);

        final node = tester.getSemantics(
          find.byKey(const Key('deck-tile-double')),
        );
        final customIds = node.getSemanticsData().customSemanticsActionIds;
        expect(customIds, isNotNull);
        expect(
          CustomSemanticsAction.getAction(customIds!.single)?.label,
          'Executar ação de toque duplo',
        );

        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.pumpAndSettle();
        expect(doubleTaps, 1);

        semantics.dispose();
      },
    );

    testWidgets(
      'hold-to-press DeckTile via MobileDeckGrid supports pointer, keyboard, semantics toggle, focus ring, haptics, and localized hints',
      (tester) async {
        final hapticCalls = <String>[];
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            if (call.method == 'HapticFeedback.vibrate') {
              hapticCalls.add('${call.arguments}');
            }
            return null;
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            null,
          ),
        );

        final semantics = tester.ensureSemantics();
        var holdStarts = 0;
        var holdEnds = 0;
        var normalPresses = 0;

        final holdButton = DeckButton(
          id: 'ptt-btn',
          label: 'Push to Talk',
          row: 0,
          column: 0,
          holdToPress: true,
          haptic: 'light',
          action: DeckAction(type: 'hotkey', parameters: const {'keys': 'F13'}),
        );
        final otherButton = DeckButton(
          id: 'tap-btn',
          label: 'Mute',
          row: 0,
          column: 1,
          action: DeckAction(type: 'hotkey', parameters: const {'keys': 'F14'}),
        );
        final profile = DeckProfile(
          id: 'p1',
          name: 'Stream',
          buttons: [holdButton, otherButton],
        );
        const grid = DeckGridFit(columns: 2, rows: 1, cell: 100, spacing: 12);

        try {
          await tester.pumpWidget(
            MaterialApp(
              theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
              home: Scaffold(
                body: MobileDeckGrid(
                  profile: profile,
                  grid: grid,
                  editMode: false,
                  offline: false,
                  savingDrag: false,
                  failedButtonId: null,
                  onButtonPress: (_, {gesture = 'tap'}) => normalPresses++,
                  onButtonHoldStart: (_) => holdStarts++,
                  onButtonHoldEnd: (_) => holdEnds++,
                  onShowButtonMenu: (_, {gridRows, gridColumns}) {},
                  onEditButton: (_, {gridRows, gridColumns}) {},
                  onMoveDraggedButton: (_, _, _, _) {},
                  onSwapDraggedButtons: (_, _) {},
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final pttTile = find.ancestor(
            of: find.text('Push to Talk'),
            matching: find.byType(DeckTile),
          );
          expect(pttTile, findsOneWidget);

          // Semantics expose button role, enabled, label, Portuguese hold hint, and toggled=false.
          final semBefore = tester.getSemantics(pttTile);
          expect(semBefore.flagsCollection.isButton, isTrue);
          expect(semBefore.flagsCollection.isEnabled, Tristate.isTrue);
          expect(semBefore.flagsCollection.isToggled, Tristate.isFalse);
          expect(semBefore.label, contains('Push to Talk'));
          expect(
            semBefore.hint,
            'Segure para manter pressionado ou toque para alternar',
          );

          // Pointer down -> onHoldStart + pressed overlay + haptic; pointer up -> onHoldEnd + clears overlay.
          final gesture = await tester.startGesture(tester.getCenter(pttTile));
          await tester.pump();
          expect(holdStarts, 1);
          expect(holdEnds, 0);
          expect(normalPresses, 0);
          expect(hapticCalls, isNotEmpty);
          expect(find.byKey(DeckTile.pressedOverlayKey), findsOneWidget);

          await gesture.up();
          await tester.pumpAndSettle();
          expect(holdEnds, 1);
          expect(find.byKey(DeckTile.pressedOverlayKey), findsNothing);

          // Pointer cancel also invokes onHoldEnd and clears pressed overlay.
          final cancelGesture = await tester.startGesture(
            tester.getCenter(pttTile),
          );
          await tester.pump();
          expect(holdStarts, 2);
          expect(find.byKey(DeckTile.pressedOverlayKey), findsOneWidget);

          await cancelGesture.cancel();
          await tester.pumpAndSettle();
          expect(holdEnds, 2);
          expect(find.byKey(DeckTile.pressedOverlayKey), findsNothing);

          // Tab focuses the hold-to-press tile and paints the foreground focus border.
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pumpAndSettle();

          final decoratedBox = tester.widget<DecoratedBox>(
            find.descendant(
              of: pttTile,
              matching: find.byWidgetPredicate(
                (w) =>
                    w is DecoratedBox &&
                    w.position == DecorationPosition.foreground,
              ),
            ),
          );
          expect((decoratedBox.decoration as BoxDecoration).border, isNotNull);

          // Space down -> holdStart once (ignore repeats), Space up -> holdEnd once.
          await tester.sendKeyDownEvent(LogicalKeyboardKey.space);
          await tester.pump();
          expect(holdStarts, 3);
          expect(holdEnds, 2);
          expect(find.byKey(DeckTile.pressedOverlayKey), findsOneWidget);

          await tester.sendKeyRepeatEvent(LogicalKeyboardKey.space);
          await tester.pump();
          expect(holdStarts, 3);

          await tester.sendKeyUpEvent(LogicalKeyboardKey.space);
          await tester.pumpAndSettle();
          expect(holdEnds, 3);
          expect(find.byKey(DeckTile.pressedOverlayKey), findsNothing);

          // Enter down -> focus move via Tab releases hold.
          await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
          await tester.pump();
          expect(holdStarts, 4);
          expect(holdEnds, 3);

          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pumpAndSettle();
          expect(holdEnds, 4);
          await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
          await tester.pump();
          expect(holdEnds, 4);

          // SemanticsAction.tap toggles between onHoldStart and onHoldEnd and updates toggled state.
          final pttNode = tester.getSemantics(pttTile);
          pttNode.owner!.performAction(pttNode.id, SemanticsAction.tap);
          await tester.pumpAndSettle();
          expect(holdStarts, 5);
          expect(holdEnds, 4);
          expect(
            tester.getSemantics(pttTile).flagsCollection.isToggled,
            Tristate.isTrue,
          );
          expect(find.byKey(DeckTile.pressedOverlayKey), findsOneWidget);

          pttNode.owner!.performAction(pttNode.id, SemanticsAction.tap);
          await tester.pumpAndSettle();
          expect(holdStarts, 5);
          expect(holdEnds, 5);
          expect(
            tester.getSemantics(pttTile).flagsCollection.isToggled,
            Tristate.isFalse,
          );
          expect(find.byKey(DeckTile.pressedOverlayKey), findsNothing);

          // Verify English hold hint translation.
          AppLanguage.choice.value = 'en';
          await tester.pumpWidget(
            MaterialApp(
              theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
              home: Scaffold(
                body: SizedBox(
                  width: 96,
                  height: 96,
                  child: DeckTile(
                    key: const Key('en-hold-tile'),
                    semanticLabel: 'Push to Talk',
                    onHoldStart: () {},
                    onHoldEnd: () {},
                    child: const Text('PTT'),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(
            tester.getSemantics(find.byKey(const Key('en-hold-tile'))).hint,
            'Hold to keep pressed, or tap to toggle',
          );
        } finally {
          semantics.dispose();
        }
      },
    );

    testWidgets(
      'hold-to-press DeckTile releases active hold and pressed highlight when parent scrollable scrolls',
      (tester) async {
        var holdStarts = 0;
        var holdEnds = 0;

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
            home: Scaffold(
              body: SingleChildScrollView(
                child: Column(
                  children: [
                    SizedBox(
                      width: 120,
                      height: 120,
                      child: DeckTile(
                        haptic: 'off',
                        semanticLabel: 'Segurar',
                        onHoldStart: () => holdStarts++,
                        onHoldEnd: () => holdEnds++,
                        child: const Text('ScrollHold'),
                      ),
                    ),
                    const SizedBox(height: 1200),
                  ],
                ),
              ),
            ),
          ),
        );

        final gesture = await tester.startGesture(
          tester.getCenter(find.text('ScrollHold')),
        );
        await tester.pump(const Duration(milliseconds: 120));
        expect(holdStarts, 1);
        expect(holdEnds, 0);
        expect(find.byKey(DeckTile.pressedOverlayKey), findsOneWidget);

        await gesture.moveBy(const Offset(0, -120));
        await tester.pump();
        expect(holdEnds, 1);
        expect(find.byKey(DeckTile.pressedOverlayKey), findsNothing);

        await gesture.up();
        await tester.pumpAndSettle();
        expect(holdEnds, 1);
      },
    );
  });

  group('AppearanceSettingsPage presets and accent swatches', () {
    testWidgets(
      'exposes button role, selected state, localized swatch names, and keyboard activation',
      (tester) async {
        final semantics = tester.ensureSemantics();

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
            home: const AppearanceSettingsPage(),
          ),
        );
        await tester.pumpAndSettle();

        // Scroll to Tema & Cor de destaque sections.
        final presetFinder = find.bySemanticsLabel('Neon');
        await tester.scrollUntilVisible(
          presetFinder,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();

        final ametistaSemantics = tester.getSemantics(
          find.bySemanticsLabel('Ametista').first,
        );
        expect(ametistaSemantics.flagsCollection.isButton, isTrue);
        expect(ametistaSemantics.flagsCollection.isSelected, Tristate.isTrue);

        final neonFinder = find.bySemanticsLabel('Neon');
        final neonSemantics = tester.getSemantics(neonFinder);
        expect(neonSemantics.flagsCollection.isButton, isTrue);
        expect(neonSemantics.flagsCollection.isSelected, Tristate.isFalse);

        // Focus Neon preset card and activate with Enter.
        final neonSurface = find.ancestor(
          of: find.text('Neon'),
          matching: find.byType(AccessibleSurface),
        );
        final neonFocus = Focus.of(
          tester.element(
            find
                .descendant(
                  of: neonSurface,
                  matching: find.byType(GestureDetector),
                )
                .first,
          ),
        );
        neonFocus.requestFocus();
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();

        expect(ThemeController.instance.settings.value.presetId, 'neon');

        // Scroll to Cor de destaque and verify every accent swatch has a localized label.
        await tester.scrollUntilVisible(
          find.bySemanticsLabel('Violeta'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();

        expect(find.bySemanticsLabel('Do tema'), findsOneWidget);
        for (final choice in kAccentChoices) {
          final name = accentColorName(choice.color);
          expect(
            find.bySemanticsLabel(name),
            findsWidgets,
            reason:
                'Missing semantic label "$name" for accent color ${choice.color}',
          );
        }

        // Activate Azul swatch via keyboard Space.
        final azulFinder = find.bySemanticsLabel('Azul');
        final azulSemanticsBefore = tester.getSemantics(azulFinder);
        expect(azulSemanticsBefore.flagsCollection.isButton, isTrue);
        expect(
          azulSemanticsBefore.flagsCollection.isSelected,
          Tristate.isFalse,
        );

        final azulFocus = Focus.of(
          tester.element(
            find
                .descendant(
                  of: azulFinder,
                  matching: find.byType(GestureDetector),
                )
                .first,
          ),
        );
        azulFocus.requestFocus();
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pumpAndSettle();

        expect(
          ThemeController.instance.settings.value.accent?.toARGB32(),
          0xFF42A5F5,
        );
        final azulSemanticsAfter = tester.getSemantics(azulFinder);
        expect(azulSemanticsAfter.flagsCollection.isSelected, Tristate.isTrue);

        semantics.dispose();
      },
    );
  });

  group('TrackpadPage mode-pill-toggle accessibility', () {
    testWidgets(
      'meets >= 28px height, exposes toggled semantics, and toggles via keyboard Enter/Space',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final client = _FakeTrackpadClient();

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
            home: TrackpadPage(client: client),
          ),
        );
        await tester.pumpAndSettle();

        final pillFinder = find.byKey(const Key('mode-pill-toggle'));
        expect(pillFinder, findsOneWidget);

        // Layout size >= 24x24 and height >= 28px.
        final size = tester.getSize(pillFinder);
        expect(size.width, greaterThanOrEqualTo(24.0));
        expect(size.height, greaterThanOrEqualTo(28.0));

        // Semantics: button, toggled: false initially, localized label.
        final semBefore = tester.getSemantics(pillFinder);
        expect(semBefore.flagsCollection.isButton, isTrue);
        expect(semBefore.flagsCollection.isToggled, Tristate.isFalse);
        expect(semBefore.label, 'Modo: Trackpad. Alternar para Toque Direto');

        // Focus mode-pill-toggle and press Space to toggle to Direct Touch.
        final pillFocus = Focus.of(
          tester.element(
            find
                .descendant(
                  of: pillFinder,
                  matching: find.byType(GestureDetector),
                )
                .first,
          ),
        );
        pillFocus.requestFocus();
        await tester.pumpAndSettle();

        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pumpAndSettle();

        final semAfter = tester.getSemantics(pillFinder);
        expect(semAfter.flagsCollection.isToggled, Tristate.isTrue);
        expect(semAfter.label, 'Modo: Toque Direto. Alternar para Trackpad');

        // Press Enter to toggle back to Trackpad.
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(
          tester.getSemantics(pillFinder).flagsCollection.isToggled,
          Tristate.isFalse,
        );

        semantics.dispose();
      },
    );
  });

  group('LocalQuickCommandBar submit button target size and tooltip', () {
    testWidgets(
      'measures at least 32x32 logical pixels and exposes localized tooltip',
      (tester) async {
        final semantics = tester.ensureSemantics();

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
            home: const Scaffold(
              body: Center(
                child: LocalQuickCommandBar(targetPcName: 'TEST-PC'),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final submitFinder = find.byType(IconButton);
        expect(submitFinder, findsOneWidget);

        final size = tester.getSize(submitFinder);
        expect(size.width, greaterThanOrEqualTo(32.0));
        expect(size.height, greaterThanOrEqualTo(32.0));

        final iconButton = tester.widget<IconButton>(submitFinder);
        expect(iconButton.tooltip, 'Executar comando rápido');

        semantics.dispose();
      },
    );
  });

  group('AccessibleSurface ink-splash + excludeSemantics migration', () {
    testWidgets(
      'preserves SemanticsAction.tap, button role, focus ring, and Enter/Space when excludeSemantics and enableInkSplash are true',
      (tester) async {
        final semantics = tester.ensureSemantics();
        try {
          var taps = 0;
          await tester.pumpWidget(
            MaterialApp(
              theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
              home: Scaffold(
                body: Center(
                  child: AccessibleSurface(
                    key: const Key('ink-excluded-surface'),
                    semanticLabel: 'Copiar endereço',
                    tooltip: 'Copiar',
                    selected: true,
                    excludeSemantics: true,
                    enableInkSplash: true,
                    minWidth: 48,
                    minHeight: 48,
                    borderRadius: BorderRadius.circular(6),
                    onTap: () => taps++,
                    child: const Text('http://localhost:4787/discord'),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final surfaceFinder = find.byKey(const Key('ink-excluded-surface'));
          final node = tester.getSemantics(surfaceFinder);
          expect(node.label, 'Copiar endereço');
          expect(node.flagsCollection.isButton, isTrue);
          expect(node.flagsCollection.isSelected, Tristate.isTrue);
          expect(
            node.getSemanticsData().hasAction(SemanticsAction.tap),
            isTrue,
          );

          // Screen-reader semantic tap invokes onTap even with excludeSemantics: true.
          tester.semantics.tap(find.semantics.byLabel('Copiar endereço'));
          await tester.pumpAndSettle();
          expect(taps, 1);

          // Tab focuses surface, paints focus ring, and Enter/Space invoke onTap.
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pumpAndSettle();

          final decoratedBox = tester.widget<DecoratedBox>(
            find.descendant(
              of: surfaceFinder,
              matching: find.byWidgetPredicate(
                (w) =>
                    w is DecoratedBox &&
                    w.position == DecorationPosition.foreground,
              ),
            ),
          );
          expect((decoratedBox.decoration as BoxDecoration).border, isNotNull);

          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pumpAndSettle();
          expect(taps, 2);

          await tester.sendKeyEvent(LogicalKeyboardKey.space);
          await tester.pumpAndSettle();
          expect(taps, 3);
        } finally {
          semantics.dispose();
        }
      },
    );

    testWidgets(
      'ConnectionChip uses AccessibleSurface with focus ring and semantic tap',
      (tester) async {
        final semantics = tester.ensureSemantics();
        try {
          final signalR = SignalRService();
          signalR.connectionStatus.value = 'Connected';
          var taps = 0;

          await tester.pumpWidget(
            MaterialApp(
              theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
              home: Scaffold(
                body: Center(
                  child: ConnectionChip(
                    signalRService: signalR,
                    onTap: () => taps++,
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final chipSurface = find.descendant(
            of: find.byType(ConnectionChip),
            matching: find.byType(AccessibleSurface),
          );
          expect(chipSurface, findsOneWidget);

          final node = tester.getSemantics(chipSurface);
          expect(node.flagsCollection.isButton, isTrue);
          expect(
            node.getSemanticsData().hasAction(SemanticsAction.tap),
            isTrue,
          );

          tester.semantics.tap(find.semantics.byLabel(tr('Conectado ao PC')));
          await tester.pumpAndSettle();
          expect(taps, 1);

          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pumpAndSettle();

          final decoratedBox = tester.widget<DecoratedBox>(
            find.descendant(
              of: chipSurface,
              matching: find.byWidgetPredicate(
                (w) =>
                    w is DecoratedBox &&
                    w.position == DecorationPosition.foreground,
              ),
            ),
          );
          expect((decoratedBox.decoration as BoxDecoration).border, isNotNull);

          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pumpAndSettle();
          expect(taps, 2);
        } finally {
          semantics.dispose();
        }
      },
    );
  });
}
