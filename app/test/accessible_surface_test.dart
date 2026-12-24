import 'dart:ui' show Tristate;

import 'package:command/core/core.dart';
import 'package:command/src/config/appearance_settings_page.dart';
import 'package:command/src/home/local_quick_command_bar.dart';
import 'package:command/src/remote_input/trackpad_page.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:command/src/stream_deck/widgets/connection_chip.dart';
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
      'supports onHoldStart/onHoldEnd via pointer down/up/cancel, Space/Enter key hold, focus-loss release, and semantic toggle',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final events = <String>[];

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
            home: Scaffold(
              body: Row(
                children: [
                  AccessibleSurface(
                    key: const Key('hold-surface'),
                    semanticLabel: 'Push to talk',
                    onHoldStart: () => events.add('start'),
                    onHoldEnd: () => events.add('end'),
                    child: const SizedBox(width: 48, height: 48),
                  ),
                  AccessibleSurface(
                    key: const Key('next-focus-surface'),
                    semanticLabel: 'Outro botão',
                    onTap: () {},
                    child: const SizedBox(width: 48, height: 48),
                  ),
                ],
              ),
            ),
          ),
        );

        final holdFinder = find.byKey(const Key('hold-surface'));

        // Pointer down/up lifecycle.
        final gesture = await tester.startGesture(tester.getCenter(holdFinder));
        await tester.pump();
        expect(events, ['start']);
        await gesture.up();
        await tester.pump();
        expect(events, ['start', 'end']);

        // Pointer cancel releases active hold.
        events.clear();
        final cancelGesture = await tester.startGesture(
          tester.getCenter(holdFinder),
        );
        await tester.pump();
        expect(events, ['start']);
        await cancelGesture.cancel();
        await tester.pump();
        expect(events, ['start', 'end']);

        // Keyboard Tab focus -> Space key down / repeat / key up.
        events.clear();
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
        await tester.sendKeyDownEvent(LogicalKeyboardKey.space);
        await tester.pump();
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.space);
        await tester.pump();
        expect(events, ['start']);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.space);
        await tester.pump();
        expect(events, ['start', 'end']);

        // Enter key down + Tab focus loss automatically releases hold.
        events.clear();
        await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        expect(events, ['start']);
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
        expect(events, ['start', 'end']);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        expect(events, ['start', 'end']);

        // Screen-reader semantic tap toggles hold on and off with toggled state.
        events.clear();
        expect(
          tester.getSemantics(holdFinder).flagsCollection.isToggled,
          Tristate.isFalse,
        );
        tester.semantics.tap(find.semantics.byLabel('Push to talk'));
        await tester.pumpAndSettle();
        expect(events, ['start']);
        expect(
          tester.getSemantics(holdFinder).flagsCollection.isToggled,
          Tristate.isTrue,
        );
        tester.semantics.tap(find.semantics.byLabel('Push to talk'));
        await tester.pumpAndSettle();
        expect(events, ['start', 'end']);
        expect(
          tester.getSemantics(holdFinder).flagsCollection.isToggled,
          Tristate.isFalse,
        );

        semantics.dispose();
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
      'DeckTile delegates hold mode to AccessibleSurface for pointer and keyboard Space hold',
      (tester) async {
        final events = <String>[];
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
            home: Scaffold(
              body: SizedBox(
                width: 96,
                height: 96,
                child: DeckTile(
                  key: const Key('deck-tile-hold'),
                  semanticLabel: 'Segurar microfone',
                  onHoldStart: () => events.add('hold-start'),
                  onHoldEnd: () => events.add('hold-end'),
                  child: const Text('PTT'),
                ),
              ),
            ),
          ),
        );

        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
        await tester.sendKeyDownEvent(LogicalKeyboardKey.space);
        await tester.pump();
        expect(events, ['hold-start']);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.space);
        await tester.pump();
        expect(events, ['hold-start', 'hold-end']);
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
