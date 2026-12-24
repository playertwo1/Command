import 'package:command/core/core.dart';
import 'package:command/src/stream_deck/actions/action_catalog.dart';
import 'package:command/src/stream_deck/actions/action_picker.dart';
import 'package:command/src/stream_deck/actions/action_schema.dart';
import 'package:command/src/stream_deck/actions/schema_action_form.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() {
    ActionCatalog.instance.schemas.value = fallbackActionCatalog;
  });

  test('fallbackActionCatalog includes privileged type_text schema', () {
    final schema = fallbackActionCatalog.firstWhere(
      (s) => s.type == 'type_text',
    );

    expect(schema.category, 'Sistema');
    expect(schema.privileged, isTrue);
    expect(schema.editor, isNull);

    final textField = schema.fields.firstWhere((f) => f.key == 'text');
    expect(textField.kind, 'multiline');
    expect(textField.required, isTrue);
    expect(textField.max, 500);

    final pressEnterField = schema.fields.firstWhere(
      (f) => f.key == 'pressEnter',
    );
    expect(pressEnterField.kind, 'toggle');
    expect(pressEnterField.defaultValue, 'false');
  });

  test('ActionPicker classifies type_text as privileged', () {
    expect(ActionPicker.isPrivilegedType('type_text'), isTrue);
    expect(
      ActionPicker.isPrivileged(
        DeckAction(
          type: 'type_text',
          parameters: {'text': 'hello', 'pressEnter': 'false'},
        ),
      ),
      isTrue,
    );
  });

  testWidgets(
    'local ActionPicker renders 5-line text field and pressEnter toggle via SchemaActionForm',
    (tester) async {
      DeckAction? latest;
      final formKey = GlobalKey<FormState>();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Form(
                key: formKey,
                child: ActionPicker(
                  initial: DeckAction(type: 'type_text', parameters: {}),
                  onChanged: (a) => latest = a,
                  remote: false,
                  suggestLabel: (_) {},
                  suggestIcon: (_) {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(SchemaActionForm), findsOneWidget);

      final textFieldFinder = find.byKey(const ValueKey('f_text'));
      expect(textFieldFinder, findsOneWidget);
      final textField = tester.widget<TextField>(
        find.descendant(of: textFieldFinder, matching: find.byType(TextField)),
      );
      expect(textField.maxLines, 5);
      expect(textField.maxLength, 500);

      // Empty text fails form validation cleanly.
      expect(formKey.currentState!.validate(), isFalse);
      await tester.pump();
      expect(find.text(tr('Campo obrigatório.')), findsOneWidget);

      // Typing valid multiline text passes validation and updates params.
      await tester.enterText(textFieldFinder, 'Linha 1\nLinha 2');
      await tester.pump();
      expect(formKey.currentState!.validate(), isTrue);
      expect(latest?.type, 'type_text');
      expect(latest?.parameters['text'], 'Linha 1\nLinha 2');
      expect(latest?.parameters['pressEnter'], 'false');

      // Toggling pressEnter updates param to 'true'.
      final switchTile = find.byType(SwitchListTile);
      expect(switchTile, findsOneWidget);
      await tester.tap(switchTile);
      await tester.pump();
      expect(latest?.parameters['pressEnter'], 'true');
    },
  );

  testWidgets(
    'SchemaActionForm rejects pre-populated text exceeding 500 chars',
    (tester) async {
      final formKey = GlobalKey<FormState>();
      final schema = fallbackActionCatalog.firstWhere(
        (s) => s.type == 'type_text',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Form(
              key: formKey,
              child: SchemaActionForm(
                schema: schema,
                initial: {'text': 'a' * 501},
                onChanged: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(formKey.currentState!.validate(), isFalse);
      await tester.pump();
      expect(
        find.text(tr('Máximo de {max} caracteres.', {'max': '500'})),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'remote ActionPicker locks existing type_text button with notice',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ActionPicker(
                initial: DeckAction(
                  type: 'type_text',
                  parameters: {'text': 'Olá\nmundo', 'pressEnter': 'true'},
                ),
                onChanged: (_) {},
                remote: true,
                suggestLabel: (_) {},
                suggestIcon: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.lock_outline), findsOneWidget);
      expect(
        find.text(tr('Digitar texto: {text}', {'text': 'Olá mundo'})),
        findsOneWidget,
      );
      expect(find.byType(SchemaActionForm), findsNothing);
    },
  );

  testWidgets('remote ActionPicker hides type_text on new button creation', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: ActionPicker(
              initial: null,
              onChanged: (_) {},
              remote: true,
              suggestLabel: (_) {},
              suggestIcon: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(ActionPicker.typePickerKey));
    await tester.pumpAndSettle();
    expect(find.text('Digitar texto'), findsNothing);
  });
}
