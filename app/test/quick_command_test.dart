import 'package:command/core/core.dart';
import 'package:command/src/home/local_quick_command_bar.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() => AppLanguage.choice.value = 'pt');

  group('QuickCommandParser unit tests', () {
    test('reconhece intenções determinísticas locais', () {
      final obsidian = QuickCommandParser.parseLocalIntent('abrir obsidian');
      expect(obsidian, isNotNull);
      expect(obsidian!.actionType, 'app.launch');
      expect(obsidian.targetId, 'obsidian');
      expect(obsidian.title, 'Abrir Obsidian');
      expect(obsidian.requiresConfirmation, isTrue);

      final orbit = QuickCommandParser.parseLocalIntent('Abrir Orbit');
      expect(orbit, isNotNull);
      expect(orbit!.actionType, 'app.launch');
      expect(orbit.targetId, 'orbit');

      final notepadOpen1 = QuickCommandParser.parseLocalIntent(
        'abrir bloco de notas',
      );
      expect(notepadOpen1, isNotNull);
      expect(notepadOpen1!.actionType, 'app.launch');
      expect(notepadOpen1.targetId, 'test_notepad');

      final notepadOpen2 = QuickCommandParser.parseLocalIntent('abrir notepad');
      expect(notepadOpen2, isNotNull);
      expect(notepadOpen2!.actionType, 'app.launch');
      expect(notepadOpen2.targetId, 'test_notepad');

      final notepadKill1 = QuickCommandParser.parseLocalIntent(
        'fechar bloco de notas',
      );
      expect(notepadKill1, isNotNull);
      expect(notepadKill1!.actionType, 'app.kill');
      expect(notepadKill1.targetId, 'test_notepad');

      final notepadKill2 = QuickCommandParser.parseLocalIntent(
        'encerrar notepad',
      );
      expect(notepadKill2, isNotNull);
      expect(notepadKill2!.actionType, 'app.kill');
      expect(notepadKill2.targetId, 'test_notepad');

      final screen1 = QuickCommandParser.parseLocalIntent('capturar tela');
      expect(screen1, isNotNull);
      expect(screen1!.actionType, 'screenshot.capture');
      expect(screen1.targetId, 'primary_monitor');

      final screen2 = QuickCommandParser.parseLocalIntent('print');
      expect(screen2, isNotNull);
      expect(screen2!.actionType, 'screenshot.capture');
      expect(screen2.targetId, 'primary_monitor');
    });

    test('retorna null para comandos que não estão na lista local', () {
      expect(
        QuickCommandParser.parseLocalIntent('qual o uso de cpu agora?'),
        isNull,
      );
      expect(
        QuickCommandParser.parseLocalIntent('pesquisar na internet'),
        isNull,
      );
      expect(QuickCommandParser.parseLocalIntent(''), isNull);
    });

    test('reconhece intenções em inglês e aliases com títulos localizados', () {
      AppLanguage.choice.value = 'en';

      for (final phrase in [
        'open obsidian',
        'Open Obsidian',
        'launch   obsidian',
      ]) {
        final action = QuickCommandParser.parseLocalIntent(phrase);
        expect(action, isNotNull, reason: 'Should parse "$phrase"');
        expect(action!.actionType, 'app.launch');
        expect(action.targetId, 'obsidian');
        expect(action.title, 'Open Obsidian');
        expect(action.reason, 'Local quick command');
      }

      for (final phrase in ['open orbit', 'launch orbit']) {
        final action = QuickCommandParser.parseLocalIntent(phrase);
        expect(action, isNotNull, reason: 'Should parse "$phrase"');
        expect(action!.actionType, 'app.launch');
        expect(action.targetId, 'orbit');
        expect(action.title, 'Open Orbit');
      }

      for (final phrase in ['open notepad', 'launch notepad']) {
        final action = QuickCommandParser.parseLocalIntent(phrase);
        expect(action, isNotNull, reason: 'Should parse "$phrase"');
        expect(action!.actionType, 'app.launch');
        expect(action.targetId, 'test_notepad');
        expect(action.title, 'Open Notepad');
      }

      for (final phrase in ['close notepad', 'kill notepad', 'stop notepad']) {
        final action = QuickCommandParser.parseLocalIntent(phrase);
        expect(action, isNotNull, reason: 'Should parse "$phrase"');
        expect(action!.actionType, 'app.kill');
        expect(action.targetId, 'test_notepad');
        expect(action.title, 'Close Notepad');
      }

      for (final phrase in [
        'take screenshot',
        'Take Screenshot',
        'screenshot',
        'capture screen',
        'take a screenshot',
      ]) {
        final action = QuickCommandParser.parseLocalIntent(phrase);
        expect(action, isNotNull, reason: 'Should parse "$phrase"');
        expect(action!.actionType, 'screenshot.capture');
        expect(action.targetId, 'primary_monitor');
        expect(action.title, 'Take Screenshot');
      }

      // Every localized suggestion must parse cleanly in both EN and PT.
      for (final suggestion in QuickCommandParser.localizedSuggestions()) {
        expect(
          QuickCommandParser.parseLocalIntent(suggestion),
          isNotNull,
          reason: 'EN suggestion "$suggestion" must parse',
        );
      }

      AppLanguage.choice.value = 'pt';
      for (final suggestion in QuickCommandParser.localizedSuggestions()) {
        expect(
          QuickCommandParser.parseLocalIntent(suggestion),
          isNotNull,
          reason: 'PT suggestion "$suggestion" must parse',
        );
      }
    });
  });

  group('LocalQuickCommandBar widget tests', () {
    testWidgets(
      'renderiza input e processa comando local com confirmação obrigatória',
      (tester) async {
        QuickCommandAction? executedAction;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Center(
                child: LocalQuickCommandBar(
                  targetPcName: 'BOOKFAEL',
                  onTriggerAction: (action) async {
                    executedAction = action;
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(TextField), findsOneWidget);

        // Digita comando local
        await tester.enterText(find.byType(TextField), 'abrir obsidian');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();

        // Diálogo de confirmação deve ser exibido
        expect(find.text('Confirmar Ação Rápida'), findsOneWidget);
        expect(find.text('Abrir Obsidian'), findsOneWidget);
        expect(find.text('PC-alvo: BOOKFAEL'), findsOneWidget);
        expect(find.text('Cancelar'), findsOneWidget);
        expect(find.text('Executar Agora'), findsOneWidget);

        // Clica em Cancelar
        await tester.tap(find.text('Cancelar'));
        await tester.pumpAndSettle();

        expect(executedAction, isNull);
        expect(find.text('Confirmar Ação Rápida'), findsNothing);

        // Digita novamente e agora executa
        await tester.enterText(find.byType(TextField), 'abrir obsidian');
        await tester.tap(find.byIcon(Icons.arrow_forward_rounded));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Executar Agora'));
        await tester.pumpAndSettle();

        expect(executedAction, isNotNull);
        expect(executedAction!.targetId, 'obsidian');
        expect(executedAction!.actionType, 'app.launch');
        expect(find.textContaining('executada com sucesso'), findsOneWidget);
      },
    );

    testWidgets('recusa comando fora da lista local', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(child: LocalQuickCommandBar(targetPcName: 'BOOKFAEL')),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byType(TextField),
        'diagnosticar gargalo no pc',
      );
      await tester.tap(find.byIcon(Icons.arrow_forward_rounded));
      await tester.pumpAndSettle();

      expect(
        find.textContaining('Comando não reconhecido localmente'),
        findsOneWidget,
      );
      expect(find.text('Confirmar Ação Rápida'), findsNothing);
    });

    testWidgets('não informa sucesso quando a ação falha', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: LocalQuickCommandBar(
                targetPcName: 'BOOKFAEL',
                onTriggerAction: (_) async {
                  throw StateError('Bridge indisponível');
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'abrir obsidian');
      await tester.tap(find.byIcon(Icons.arrow_forward_rounded));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Executar Agora'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Falha ao executar ação'), findsOneWidget);
      expect(find.textContaining('executada com sucesso'), findsNothing);
    });

    testWidgets('executa comando em inglês e chips de sugestão localizados', (
      tester,
    ) async {
      AppLanguage.choice.value = 'en';
      QuickCommandAction? executedAction;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: LocalQuickCommandBar(
                targetPcName: 'WORKSTATION',
                onTriggerAction: (action) async {
                  executedAction = action;
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Suggestion chips render in English.
      expect(find.text('Open Obsidian'), findsOneWidget);
      expect(find.text('Take screenshot'), findsOneWidget);
      expect(find.text('Open Notepad'), findsOneWidget);
      expect(find.text('Close Notepad'), findsOneWidget);

      // Tap "Take screenshot" suggestion chip -> opens English confirmation dialog.
      await tester.tap(find.byKey(const Key('quick_command_chip_1')));
      await tester.pumpAndSettle();

      expect(find.text('Confirm Quick Action'), findsOneWidget);
      expect(find.text('Take Screenshot'), findsOneWidget);
      expect(find.text('Run Now'), findsOneWidget);
      expect(find.text('Cancel'), findsOneWidget);

      await tester.tap(find.text('Run Now'));
      await tester.pumpAndSettle();

      expect(executedAction, isNotNull);
      expect(executedAction!.actionType, 'screenshot.capture');
      expect(executedAction!.targetId, 'primary_monitor');
      expect(find.text('Action "Take Screenshot" completed!'), findsOneWidget);
    });

    testWidgets(
      'expõe labelText persistente na árvore de semântica mesmo após digitar',
      (tester) async {
        final handle = tester.ensureSemantics();
        AppLanguage.choice.value = 'en';

        try {
          await tester.pumpWidget(
            const MaterialApp(
              home: Scaffold(
                body: Center(
                  child: LocalQuickCommandBar(targetPcName: 'WORKSTATION'),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.byType(LabeledTextField), findsOneWidget);
          final field = tester.widget<TextField>(find.byType(TextField));
          expect(field.decoration?.labelText, 'Quick command');
          expect(
            field.decoration?.hintText,
            'Quick command (e.g. open obsidian, take screenshot)...',
          );

          await tester.enterText(find.byType(TextField), 'open obsidian');
          await tester.pump();

          final editable = find.descendant(
            of: find.byType(LabeledTextField),
            matching: find.byType(EditableText),
          );
          final semantics = tester.getSemantics(editable);
          expect(semantics.label, contains('Quick command'));
          expect(semantics.flagsCollection.isTextField, isTrue);
        } finally {
          handle.dispose();
        }
      },
    );
  });
}
