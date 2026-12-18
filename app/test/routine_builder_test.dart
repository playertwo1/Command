import 'package:command/core/core.dart';
import 'package:command/src/routines/routine_builder_page.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeRoutineClient extends CommandClient {
  int saveCalls = 0;
  RoutineDefinitionData? lastSavedRoutine;

  FakeRoutineClient() : super(baseUrl: 'http://localhost:4787');

  @override
  Future<RoutineDefinitionData> saveRoutine(RoutineDefinitionData routine) async {
    saveCalls++;
    lastSavedRoutine = routine;
    return routine;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Routine Models Serialization', () {
    test('RoutineStepData: serialização e parsing com delay', () {
      const step = RoutineStepData(
        stepId: 'step_1',
        actionType: 'app.launch',
        targetId: 'obsidian',
        delayMs: 1500,
        continueOnError: true,
      );

      final json = step.toJson();
      final fromJson = RoutineStepData.fromJson(json);

      expect(fromJson.stepId, 'step_1');
      expect(fromJson.actionType, 'app.launch');
      expect(fromJson.targetId, 'obsidian');
      expect(fromJson.delayMs, 1500);
      expect(fromJson.continueOnError, isTrue);

      final pascalJson = {
        'StepId': 'step_p',
        'ActionType': 'screenshot.capture',
        'TargetId': 'primary',
        'DelayAfterMs': 2000,
        'ContinueOnError': false,
      };
      final fromPascal = RoutineStepData.fromJson(pascalJson);
      expect(fromPascal.stepId, 'step_p');
      expect(fromPascal.actionType, 'screenshot.capture');
      expect(fromPascal.targetId, 'primary');
      expect(fromPascal.delayMs, 2000);
      expect(fromPascal.continueOnError, isFalse);
    });

    test('RoutineDefinitionData: serialização e parsing com lista de passos', () {
      const def = RoutineDefinitionData(
        id: 'r_study',
        name: 'Modo Estudo',
        description: 'Abre apps de estudo',
        icon: 'auto_mode',
        isPreset: true,
        requiresConfirmation: true,
        steps: [
          RoutineStepData(
            stepId: 's1',
            actionType: 'app.launch',
            targetId: 'obsidian',
          ),
        ],
      );

      final json = def.toJson();
      final fromJson = RoutineDefinitionData.fromJson(json);

      expect(fromJson.id, 'r_study');
      expect(fromJson.name, 'Modo Estudo');
      expect(fromJson.isPreset, isTrue);
      expect(fromJson.steps.length, 1);
      expect(fromJson.steps.first.targetId, 'obsidian');
    });

    test('RoutineExecutionResult: serialização e resultados de passos', () {
      final json = {
        'routineId': 'r_focus',
        'routineName': 'Limpeza de Foco',
        'overallStatus': 'succeeded',
        'stepResults': [
          {
            'stepId': 's1',
            'actionType': 'app.kill',
            'targetId': 'test_notepad',
            'status': 'succeeded',
            'durationMs': 120,
          },
          {
            'stepId': 's2',
            'actionType': 'screenshot.capture',
            'targetId': 'primary',
            'status': 'skipped',
            'durationMs': 0,
          }
        ],
      };

      final res = RoutineExecutionResult.fromJson(json);
      expect(res.routineId, 'r_focus');
      expect(res.overallStatus, 'succeeded');
      expect(res.stepResults.length, 2);
      expect(res.stepResults.first.status, 'succeeded');
      expect(res.stepResults.last.status, 'skipped');
    });
  });

  group('RoutineBuilderPage Widget Tests', () {
    testWidgets('valida campos obrigatórios antes de salvar', (tester) async {
      final client = FakeRoutineClient();

      await tester.pumpWidget(
        MaterialApp(
          home: RoutineBuilderPage(client: client),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Nova Rotina'), findsOneWidget);
      expect(find.text('Nome da Rotina'), findsOneWidget);
      expect(find.text('Descrição'), findsOneWidget);

      // Tenta salvar sem preencher nada
      await tester.tap(find.text('Salvar Rotina'));
      await tester.pumpAndSettle();

      expect(find.text('O nome da rotina é obrigatório.'), findsOneWidget);
      expect(client.saveCalls, 0);

      // Preenche o nome mas sem passos
      final nameFinder = find.widgetWithText(TextField, 'Nome da Rotina');
      await tester.enterText(nameFinder, 'Rotina Vazia');
      await tester.pumpAndSettle();

      await tester.tap(find.text('Salvar Rotina'));
      await tester.pumpAndSettle();

      expect(find.text('Adicione pelo menos um passo na rotina.'), findsOneWidget);
      expect(client.saveCalls, 0);
    });

    testWidgets('adiciona passo, configura valores e salva rotina com sucesso', (tester) async {
      final client = FakeRoutineClient();
      RoutineDefinitionData? savedData;

      await tester.pumpWidget(
        MaterialApp(
          home: RoutineBuilderPage(
            client: client,
            onSaved: (routine) => savedData = routine,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Preenche nome e descrição
      final nameFinder = find.widgetWithText(TextField, 'Nome da Rotina');
      await tester.enterText(nameFinder, 'Modo Dev Custom');
      final descFinder = find.widgetWithText(TextField, 'Descrição');
      await tester.enterText(descFinder, 'Abre Orbit e monitor');
      await tester.pumpAndSettle();

      // Adiciona um passo
      await tester.tap(find.text('Adicionar Passo'));
      await tester.pumpAndSettle();

      expect(find.text('Passos da Sequência (1)'), findsOneWidget);
      expect(find.text('Passo 1'), findsOneWidget);
      expect(find.text('Continuar se falhar'), findsOneWidget);

      // Clica em Salvar (AppBar action)
      await tester.tap(find.byIcon(Icons.check));
      await tester.pumpAndSettle();

      expect(client.saveCalls, 1);
      expect(client.lastSavedRoutine, isNotNull);
      expect(client.lastSavedRoutine!.name, 'Modo Dev Custom');
      expect(client.lastSavedRoutine!.steps.length, 1);
      expect(savedData, isNotNull);
      expect(savedData!.name, 'Modo Dev Custom');
    });

    testWidgets('trocar tipo de ação atualiza dropdown de alvo sem seleção obsoleta', (tester) async {
      final client = FakeRoutineClient();

      await tester.pumpWidget(
        MaterialApp(
          home: RoutineBuilderPage(client: client),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Adicionar Passo'));
      await tester.pumpAndSettle();

      // Inicialmente o passo é app.launch -> mostra "Aplicativo a Iniciar".
      expect(find.text('Iniciar Aplicativo'), findsOneWidget);
      expect(find.text('Aplicativo a Iniciar'), findsOneWidget);

      // Troca para Controle de Mídia -> deve resetar alvo para play_pause ("Reproduzir / Pausar").
      await tester.tap(find.text('Iniciar Aplicativo'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Controle de Mídia').last);
      await tester.pumpAndSettle();

      expect(find.text('Comando de Mídia'), findsOneWidget);
      expect(find.text('Reproduzir / Pausar'), findsOneWidget);

      // Troca para Energia do PC -> deve resetar alvo para lock ("Bloquear Sessão (Lock)").
      await tester.tap(find.text('Controle de Mídia'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Energia do PC').last);
      await tester.pumpAndSettle();

      expect(find.text('Ação de Energia'), findsOneWidget);
      expect(find.text('Bloquear Sessão (Lock)'), findsOneWidget);
      expect(find.text('Reproduzir / Pausar'), findsNothing);
    });

    testWidgets('remover primeiro passo preserva o tipo de ação selecionado no passo restante', (tester) async {
      final client = FakeRoutineClient();
      const initial = RoutineDefinitionData(
        id: 'r_del',
        name: 'Rotina Multi',
        description: 'Dois passos distintos',
        icon: 'auto_mode',
        isPreset: false,
        requiresConfirmation: true,
        steps: [
          RoutineStepData(
            stepId: 'step_a',
            actionType: 'media.control',
            targetId: 'next',
          ),
          RoutineStepData(
            stepId: 'step_b',
            actionType: 'power.action',
            targetId: 'sleep',
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: RoutineBuilderPage(client: client, initialRoutine: initial),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Controle de Mídia'), findsOneWidget);
      expect(find.text('Energia do PC'), findsOneWidget);

      // Remove o primeiro passo (media.control).
      await tester.tap(find.byIcon(Icons.delete_outline).first);
      await tester.pumpAndSettle();

      // O passo restante deve manter power.action e target sleep.
      expect(find.text('Controle de Mídia'), findsNothing);
      expect(find.text('Energia do PC'), findsOneWidget);
      expect(find.text('Suspender PC (Sleep)'), findsOneWidget);
    });
  });
}
