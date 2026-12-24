import 'dart:ui' show CheckedState;

import 'package:command/core/core.dart';
import 'package:command/src/stream_deck/actions/action_catalog.dart';
import 'package:command/src/stream_deck/actions/action_picker.dart';
import 'package:command/src/stream_deck/actions/action_schema.dart';
import 'package:command/src/stream_deck/actions/action_type_picker_dialog.dart';
import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Widget _wrap(Widget child) => MaterialApp(
  home: Scaffold(
    body: SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: child,
    ),
  ),
);

void main() {
  final savedSchemas = List<ActionSchema>.from(
    ActionCatalog.instance.schemas.value,
  );

  setUp(() {
    ActionCatalog.instance.schemas.value = fallbackActionCatalog;
  });

  tearDown(() {
    ActionCatalog.instance.schemas.value = List<ActionSchema>.from(
      savedSchemas,
    );
  });

  group('ActionTypePickerLogic', () {
    test('empty query includes none and preserves category grouping', () {
      final grouped = ActionTypePickerLogic.groupedOptions(
        fallbackActionCatalog,
        '',
        noneLabel: 'Nenhuma',
      );

      expect(grouped['']?.map((e) => e.type), ['none']);
      expect(grouped.keys.where((k) => k.isNotEmpty).toList(), [
        'Sistema',
        'Mídia',
        'Utilidades',
        'Streaming',
        'Casa',
        'Navegação',
      ]);
      expect(grouped['Navegação']?.map((e) => e.type), [
        'open_profile',
        'back',
      ]);
    });

    test(
      'accent-insensitive search matches title, category, type, and description',
      () {
        // Accent-insensitive title match ('midia' -> 'Mídia')
        final byTitle = ActionTypePickerLogic.groupedOptions(
          fallbackActionCatalog,
          'midia',
          noneLabel: 'Nenhuma',
        );
        expect(byTitle.containsKey(''), isFalse);
        expect(byTitle.keys, ['Mídia']);
        expect(byTitle['Mídia']?.map((e) => e.type), ['media', 'mixer']);

        // Accent-insensitive category match ('navegacao' -> 'Navegação')
        final byCategory = ActionTypePickerLogic.groupedOptions(
          fallbackActionCatalog,
          'navegacao',
          noneLabel: 'Nenhuma',
        );
        expect(byCategory.keys, ['Navegação']);
        expect(byCategory['Navegação']?.map((e) => e.type), [
          'open_profile',
          'back',
        ]);

        // Type match ('type_text')
        final byType = ActionTypePickerLogic.groupedOptions(
          fallbackActionCatalog,
          'type_text',
          noneLabel: 'Nenhuma',
        );
        expect(byType.keys, ['Sistema']);
        expect(byType['Sistema']?.map((e) => e.type), ['type_text']);

        // Description match ('perfil anterior' -> 'back')
        final byDescription = ActionTypePickerLogic.groupedOptions(
          fallbackActionCatalog,
          'perfil anterior',
          noneLabel: 'Nenhuma',
        );
        expect(byDescription.keys, ['Navegação']);
        expect(byDescription['Navegação']?.map((e) => e.type), ['back']);
      },
    );

    test('preserves category grouping across multiple matching categories', () {
      // 'abrir' matches 'Abrir app autorizado', 'Abrir programa' (Sistema)
      // and 'Abrir perfil' (Navegação).
      final grouped = ActionTypePickerLogic.groupedOptions(
        fallbackActionCatalog,
        'abrir',
        noneLabel: 'Nenhuma',
      );
      expect(grouped.keys.toList(), ['Sistema', 'Navegação']);
      expect(grouped['Sistema']?.map((e) => e.type), [
        'catalog_app',
        'launch_app',
      ]);
      expect(grouped['Navegação']?.map((e) => e.type), ['open_profile']);
    });

    test('matches none option by localized label or none keyword', () {
      final byLabel = ActionTypePickerLogic.groupedOptions(
        fallbackActionCatalog,
        'nenhuma',
        noneLabel: 'Nenhuma',
      );
      expect(byLabel['']?.map((e) => e.type), ['none']);

      final byKeyword = ActionTypePickerLogic.groupedOptions(
        fallbackActionCatalog,
        'none',
        noneLabel: 'Nenhuma',
      );
      expect(byKeyword['']?.map((e) => e.type), ['none']);
    });

    test('returns empty map when nothing matches', () {
      final grouped = ActionTypePickerLogic.groupedOptions(
        fallbackActionCatalog,
        'zzzz-inexistente',
        noneLabel: 'Nenhuma',
      );
      expect(grouped, isEmpty);
    });
  });

  group('ActionTypePickerDialog & ActionPicker integration', () {
    testWidgets(
      'accent-insensitive search filters by title and category, and clear button resets',
      (tester) async {
        DeckAction? emitted;
        await tester.pumpWidget(
          _wrap(
            ActionPicker(
              initial: null,
              onChanged: (a) => emitted = a,
              remote: false,
              suggestLabel: (_) {},
              suggestIcon: (_) {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(ActionPicker.typePickerKey));
        await tester.pumpAndSettle();

        expect(find.byType(ActionTypePickerDialog), findsOneWidget);
        expect(find.text('SISTEMA'), findsOneWidget);

        // Search by accent-insensitive category name ('navegacao' -> 'Navegação').
        await tester.enterText(
          find.byKey(ActionTypePickerDialog.searchFieldKey),
          'navegacao',
        );
        await tester.pumpAndSettle();

        expect(find.text('NAVEGAÇÃO'), findsOneWidget);
        expect(find.text('Abrir perfil'), findsOneWidget);
        expect(find.text('Voltar'), findsOneWidget);
        expect(find.text('SISTEMA'), findsNothing);

        // Clear search restores categories.
        await tester.tap(find.byIcon(Icons.clear));
        await tester.pumpAndSettle();
        expect(find.text('SISTEMA'), findsOneWidget);

        // Search by accent-insensitive title ('acao' -> 'Multi-ação') and tap.
        await tester.enterText(
          find.byKey(ActionTypePickerDialog.searchFieldKey),
          'acao',
        );
        await tester.pumpAndSettle();
        expect(find.text('Multi-ação'), findsOneWidget);

        await tester.tap(find.text('Multi-ação'));
        await tester.pumpAndSettle();

        expect(find.byType(ActionTypePickerDialog), findsNothing);
        expect(emitted?.type, 'multi');
      },
    );

    testWidgets(
      'supports ArrowDown, ArrowUp, Enter, and Escape keyboard navigation',
      (tester) async {
        DeckAction? emitted = DeckAction(type: 'media', parameters: const {});
        await tester.pumpWidget(
          _wrap(
            ActionPicker(
              initial: emitted,
              onChanged: (a) => emitted = a,
              remote: false,
              suggestLabel: (_) {},
              suggestIcon: (_) {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Open dialog and press Escape -> closes without changing current action.
        await tester.tap(find.byKey(ActionPicker.typePickerKey));
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();

        expect(find.byType(ActionTypePickerDialog), findsNothing);
        expect(emitted?.type, 'media');

        // Reopen, filter to 'navegacao' ([open_profile, back]), ArrowDown to 'back',
        // ArrowUp back to 'open_profile', ArrowDown to 'back', then Enter.
        await tester.tap(find.byKey(ActionPicker.typePickerKey));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(ActionTypePickerDialog.searchFieldKey),
          'navegacao',
        );
        await tester.pumpAndSettle();

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();

        expect(find.byType(ActionTypePickerDialog), findsNothing);
        expect(emitted?.type, 'back');
      },
    );

    testWidgets('shows empty state when no actions match', (tester) async {
      await tester.pumpWidget(
        _wrap(
          ActionPicker(
            initial: null,
            onChanged: (_) {},
            remote: false,
            suggestLabel: (_) {},
            suggestIcon: (_) {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(ActionPicker.typePickerKey));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(ActionTypePickerDialog.searchFieldKey),
        'nao-existe-xyz',
      );
      await tester.pumpAndSettle();

      expect(find.text(tr('Nenhuma ação encontrada')), findsOneWidget);
    });

    testWidgets('selecting none clears the action and emits null', (
      tester,
    ) async {
      DeckAction? emitted = DeckAction(type: 'back', parameters: const {});
      var changeCount = 0;

      await tester.pumpWidget(
        _wrap(
          ActionPicker(
            initial: emitted,
            onChanged: (a) {
              changeCount++;
              emitted = a;
            },
            remote: false,
            suggestLabel: (_) {},
            suggestIcon: (_) {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Voltar'), findsOneWidget);

      await tester.tap(find.byKey(ActionPicker.typePickerKey));
      await tester.pumpAndSettle();

      await tester.tap(find.text(tr('Nenhuma')));
      await tester.pumpAndSettle();

      expect(changeCount, 1);
      expect(emitted, isNull);
      expect(find.text(tr('Nenhuma')), findsOneWidget);
    });

    testWidgets(
      'locked remote ActionPicker disables trigger and does not open dialog',
      (tester) async {
        await tester.pumpWidget(
          _wrap(
            ActionPicker(
              initial: DeckAction(
                type: 'launch_app',
                parameters: const {'path': r'C:\Windows\notepad.exe'},
              ),
              onChanged: (_) {},
              remote: true,
              suggestLabel: (_) {},
              suggestIcon: (_) {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(ActionPicker.typePickerKey));
        await tester.pumpAndSettle();

        expect(find.byType(ActionTypePickerDialog), findsNothing);
      },
    );

    testWidgets(
      'unknown action type renders safely and is preserved on dismiss',
      (tester) async {
        var changed = false;
        await tester.pumpWidget(
          _wrap(
            ActionPicker(
              initial: DeckAction(
                type: 'future_plugin',
                parameters: const {'k': 'v'},
              ),
              onChanged: (_) => changed = true,
              remote: false,
              suggestLabel: (_) {},
              suggestIcon: (_) {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.text(tr('{type} (desconhecido)', {'type': 'future_plugin'})),
          findsOneWidget,
        );

        await tester.tap(find.byKey(ActionPicker.typePickerKey));
        await tester.pumpAndSettle();
        expect(find.byType(ActionTypePickerDialog), findsOneWidget);

        await tester.tap(find.text(tr('Fechar')));
        await tester.pumpAndSettle();

        expect(changed, isFalse);
        expect(
          find.text(tr('{type} (desconhecido)', {'type': 'future_plugin'})),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'mobile viewports with soft keyboard insets render without overflow and disable search autofocus on Android',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        try {
          for (final scenario in const [
            (size: Size(360, 640), keyboard: 300.0),
            (size: Size(640, 360), keyboard: 200.0),
          ]) {
            tester.view.physicalSize = scenario.size;
            tester.view.devicePixelRatio = 1.0;
            tester.view.viewInsets = FakeViewPadding(bottom: scenario.keyboard);

            await tester.pumpWidget(
              _wrap(
                ActionPicker(
                  initial: DeckAction(type: 'media', parameters: const {}),
                  onChanged: (_) {},
                  remote: false,
                  suggestLabel: (_) {},
                  suggestIcon: (_) {},
                ),
              ),
            );
            await tester.pumpAndSettle();

            await tester.tap(find.byKey(ActionPicker.typePickerKey));
            await tester.pumpAndSettle();

            expect(tester.takeException(), isNull);
            expect(find.byType(ActionTypePickerDialog), findsOneWidget);
            final searchField = tester.widget<TextField>(
              find.descendant(
                of: find.byKey(ActionTypePickerDialog.searchFieldKey),
                matching: find.byType(TextField),
              ),
            );
            expect(searchField.autofocus, isFalse);

            await tester.tap(find.text(tr('Fechar')));
            await tester.pumpAndSettle();
          }
        } finally {
          debugDefaultTargetPlatformOverride = null;
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
          tester.view.resetViewInsets();
        }
      },
    );

    testWidgets(
      'current action type exposes checked semantics in ActionTypePickerDialog',
      (tester) async {
        final semantics = tester.ensureSemantics();
        try {
          await tester.pumpWidget(
            _wrap(
              ActionPicker(
                initial: DeckAction(type: 'media', parameters: const {}),
                onChanged: (_) {},
                remote: false,
                suggestLabel: (_) {},
                suggestIcon: (_) {},
              ),
            ),
          );
          await tester.pumpAndSettle();

          await tester.tap(find.byKey(ActionPicker.typePickerKey));
          await tester.pumpAndSettle();

          await tester.enterText(
            find.byKey(ActionTypePickerDialog.searchFieldKey),
            'midia',
          );
          await tester.pumpAndSettle();

          final currentItem = find.ancestor(
            of: find.text(tr('Mídia')),
            matching: find.byType(ListTile),
          );
          expect(currentItem, findsOneWidget);
          final node = tester.getSemantics(currentItem);
          expect(node.flagsCollection.isChecked, CheckedState.isTrue);
        } finally {
          semantics.dispose();
        }
      },
    );
  });
}
