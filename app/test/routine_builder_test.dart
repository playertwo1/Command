import 'dart:async';

import 'package:command/core/core.dart';
import 'package:command/src/routines/routine_builder_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FakeRoutineBuilderClient extends CommandClient {
  _FakeRoutineBuilderClient({this.appsHandler})
    : super(baseUrl: 'http://127.0.0.1:4787');

  Future<List<AllowedApp>> Function()? appsHandler;
  Future<RoutineDefinitionData> Function(RoutineDefinitionData routine)?
  saveHandler;

  int getAppsCalls = 0;
  final List<RoutineDefinitionData> savedRoutines = [];

  @override
  Future<List<AllowedApp>> getApps() async {
    getAppsCalls++;
    if (appsHandler != null) {
      return appsHandler!();
    }
    return const [
      AllowedApp(
        id: 'obsidian',
        name: 'Obsidian',
        description: 'Notes',
        icon: 'notes',
        canKill: true,
        isRunning: false,
      ),
      AllowedApp(
        id: 'chrome',
        name: 'Chrome',
        description: 'Browser',
        icon: 'web',
        canKill: true,
        isRunning: true,
      ),
      AllowedApp(
        id: 'code',
        name: 'VS Code',
        description: 'Editor',
        icon: 'code',
        canKill: true,
        isRunning: false,
      ),
    ];
  }

  @override
  Future<RoutineDefinitionData> saveRoutine(
    RoutineDefinitionData routine,
  ) async {
    savedRoutines.add(routine);
    if (saveHandler != null) {
      return saveHandler!(routine);
    }
    return routine;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<RoutineDefinitionData?> pushBuilder(
    WidgetTester tester, {
    required _FakeRoutineBuilderClient client,
    RoutineDefinitionData? initialRoutine,
    void Function(RoutineDefinitionData?)? onPopped,
  }) async {
    RoutineDefinitionData? poppedResult;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async {
                  final res = await Navigator.of(context)
                      .push<RoutineDefinitionData>(
                        MaterialPageRoute(
                          builder: (_) => RoutineBuilderPage(
                            client: client,
                            initialRoutine: initialRoutine,
                          ),
                        ),
                      );
                  poppedResult = res;
                  onPopped?.call(res);
                },
                child: const Text('Open Builder'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open Builder'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    return poppedResult;
  }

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

    test(
      'RoutineDefinitionData: serialização e parsing com lista de passos',
      () {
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
      },
    );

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
          },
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

  group('RoutineBuilderPage widget behavior', () {
    testWidgets(
      'reorders steps with accessible move controls and drag callback, and normalizes duplicate/empty stepIds',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2400);
        tester.view.devicePixelRatio = 2.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final client = _FakeRoutineBuilderClient();
        const initial = RoutineDefinitionData(
          id: 'r_order',
          name: 'Reordenar',
          description: 'Teste ordem',
          steps: [
            RoutineStepData(
              stepId: '',
              actionType: 'app.launch',
              targetId: 'obsidian',
            ),
            RoutineStepData(
              stepId: 'dup',
              actionType: 'app.launch',
              targetId: 'chrome',
            ),
            RoutineStepData(
              stepId: 'dup',
              actionType: 'app.launch',
              targetId: 'code',
            ),
          ],
        );

        await pushBuilder(tester, client: client, initialRoutine: initial);
        await tester.pumpAndSettle();

        // ReorderableListView is used and renders 3 keyed step cards without duplicate key errors
        expect(find.byType(ReorderableListView), findsOneWidget);
        expect(find.byIcon(Icons.drag_handle), findsNWidgets(3));

        // First step cannot move up; last step cannot move down
        final firstUp = tester.widget<IconButton>(
          find.ancestor(
            of: find.byTooltip('Mover passo 1 para cima'),
            matching: find.byType(IconButton),
          ),
        );
        expect(firstUp.onPressed, isNull);

        final lastDown = tester.widget<IconButton>(
          find.ancestor(
            of: find.byTooltip('Mover passo 3 para baixo'),
            matching: find.byType(IconButton),
          ),
        );
        expect(lastDown.onPressed, isNull);

        // Move step 1 (obsidian) down -> [chrome, obsidian, code]
        await tester.tap(find.byTooltip('Mover passo 1 para baixo'));
        await tester.pumpAndSettle();

        // Move step 3 (code) up -> [chrome, code, obsidian]
        await tester.tap(find.byTooltip('Mover passo 3 para cima'));
        await tester.pumpAndSettle();

        // Trigger ReorderableListView onReorderItem: move index 2 (obsidian) to 0 -> [obsidian, chrome, code]
        final reorderable = tester.widget<ReorderableListView>(
          find.byType(ReorderableListView),
        );
        reorderable.onReorderItem!(2, 0);
        await tester.pumpAndSettle();

        // Move step 1 (obsidian) down -> [chrome, obsidian, code]
        await tester.tap(find.byTooltip('Mover passo 1 para baixo'));
        await tester.pumpAndSettle();

        await tester.tap(find.byIcon(Icons.check));
        await tester.pumpAndSettle();

        expect(client.savedRoutines, hasLength(1));
        final savedSteps = client.savedRoutines.single.steps;
        expect(savedSteps.map((s) => s.targetId).toList(), [
          'chrome',
          'obsidian',
          'code',
        ]);
        expect(savedSteps.map((s) => s.stepId).toSet().length, 3);
        expect(savedSteps.every((s) => s.stepId.trim().isNotEmpty), isTrue);
      },
    );

    testWidgets(
      'synchronizes shortcut preset dropdown and keyed text input across custom edits and deletion',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2400);
        tester.view.devicePixelRatio = 2.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final client = _FakeRoutineBuilderClient();
        const initial = RoutineDefinitionData(
          id: 'r_shortcuts',
          name: 'Atalhos',
          description: '',
          steps: [
            RoutineStepData(
              stepId: 'sc_1',
              actionType: 'system.shortcut',
              targetId: 'Win+D',
            ),
            RoutineStepData(
              stepId: 'sc_2',
              actionType: 'system.shortcut',
              targetId: 'Ctrl+Shift+Esc',
            ),
          ],
        );

        await pushBuilder(tester, client: client, initialRoutine: initial);
        await tester.pumpAndSettle();

        // Custom shortcut step displays "Personalizado" in dropdown instead of Win+D
        expect(find.text('Personalizado'), findsOneWidget);

        final step1InputFinder = find.byKey(
          const ValueKey('target_shortcut_input_sc_1'),
        );
        final step2InputFinder = find.byKey(
          const ValueKey('target_shortcut_input_sc_2'),
        );
        expect(step1InputFinder, findsOneWidget);
        expect(step2InputFinder, findsOneWidget);
        expect(
          tester.widget<TextFormField>(step1InputFinder).controller!.text,
          'Win+D',
        );
        expect(
          tester.widget<TextFormField>(step2InputFinder).controller!.text,
          'Ctrl+Shift+Esc',
        );

        // Selecting a preset on step 1 updates its text controller
        await tester.tap(
          find.byKey(const ValueKey('target_shortcut_sc_1_Win+D')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Alt+Tab').last);
        await tester.pumpAndSettle();
        expect(
          tester.widget<TextFormField>(step1InputFinder).controller!.text,
          'Alt+Tab',
        );

        // Typing a custom shortcut on step 1 switches its dropdown to Personalizado
        await tester.enterText(step1InputFinder, 'Ctrl+Alt+Del');
        await tester.pumpAndSettle();
        expect(find.text('Personalizado'), findsNWidgets(2));

        // Deleting step 1 preserves step 2's custom shortcut without state shifting
        await tester.tap(find.byTooltip('Remover passo 1'));
        await tester.pumpAndSettle();

        expect(step1InputFinder, findsNothing);
        expect(step2InputFinder, findsOneWidget);
        expect(
          tester.widget<TextFormField>(step2InputFinder).controller!.text,
          'Ctrl+Shift+Esc',
        );
        expect(find.text('Personalizado'), findsOneWidget);

        // Saving persists step 2's custom shortcut
        await tester.tap(find.byIcon(Icons.check));
        await tester.pumpAndSettle();
        expect(
          client.savedRoutines.single.steps.single.targetId,
          'Ctrl+Shift+Esc',
        );
      },
    );

    testWidgets(
      'guards unsaved edits with PopScope confirmation, blocks back while saving, and pops cleanly after save',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2400);
        tester.view.devicePixelRatio = 2.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final client = _FakeRoutineBuilderClient();
        RoutineDefinitionData? popped;

        // 1. Clean form pops immediately without confirmation dialog
        await pushBuilder(tester, client: client, onPopped: (r) => popped = r);
        await tester.pumpAndSettle();
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(find.byType(RoutineBuilderPage), findsNothing);
        expect(find.text('Descartar as alterações?'), findsNothing);
        expect(popped, isNull);

        // 2. Dirty form prompts confirmation; "Continuar editando" keeps page; "Descartar" pops
        await pushBuilder(tester, client: client, onPopped: (r) => popped = r);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextField, 'Nome da Rotina'),
          'Minha Rotina',
        );
        await tester.pumpAndSettle();

        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(find.text('Descartar as alterações?'), findsOneWidget);

        await tester.tap(find.text('Continuar editando'));
        await tester.pumpAndSettle();
        expect(find.byType(RoutineBuilderPage), findsOneWidget);

        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(find.text('Descartar as alterações?'), findsOneWidget);

        await tester.tap(find.text('Descartar'));
        await tester.pumpAndSettle();
        expect(find.byType(RoutineBuilderPage), findsNothing);

        // 3. While saving, back navigation is blocked; once save completes, page pops with saved routine and no discard dialog
        final saveCompleter = Completer<RoutineDefinitionData>();
        client.saveHandler = (_) => saveCompleter.future;

        await pushBuilder(tester, client: client, onPopped: (r) => popped = r);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextField, 'Nome da Rotina'),
          'Rotina Salva',
        );
        await tester.tap(find.text('Adicionar Passo'));
        await tester.pumpAndSettle();

        await tester.tap(find.byIcon(Icons.check));
        await tester.pump();

        // Attempting back navigation while saving does not pop or show discard dialog
        await tester.tap(find.byType(BackButton));
        await tester.pump();
        expect(find.byType(RoutineBuilderPage), findsOneWidget);
        expect(find.text('Descartar as alterações?'), findsNothing);

        final savedRoutine = client.savedRoutines.last;
        saveCompleter.complete(savedRoutine);
        await tester.pumpAndSettle();

        expect(find.byType(RoutineBuilderPage), findsNothing);
        expect(find.text('Descartar as alterações?'), findsNothing);
        expect(popped?.name, 'Rotina Salva');
      },
    );

    testWidgets(
      'shows inline app loading and retry recovery, excludes test_notepad, and preserves unknown initial targetId',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2400);
        tester.view.devicePixelRatio = 2.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final firstFetch = Completer<List<AllowedApp>>();
        var attempt = 0;
        final client = _FakeRoutineBuilderClient(
          appsHandler: () {
            attempt++;
            if (attempt == 1) {
              return firstFetch.future;
            }
            return Future.value(const [
              AllowedApp(
                id: 'firefox',
                name: 'Firefox',
                description: 'Browser',
                icon: 'web',
                canKill: true,
                isRunning: false,
              ),
            ]);
          },
        );

        const initial = RoutineDefinitionData(
          id: 'r_apps',
          name: 'Apps',
          description: '',
          steps: [
            RoutineStepData(
              stepId: 'a1',
              actionType: 'app.launch',
              targetId: 'legacy_custom_app',
            ),
          ],
        );

        await pushBuilder(tester, client: client, initialRoutine: initial);
        await tester.pump();

        // Inline loading indicator is visible while getApps is pending
        expect(find.text('Carregando aplicativos...'), findsOneWidget);
        // Existing targetId from initialRoutine is preserved in dropdown
        expect(find.text('legacy_custom_app'), findsOneWidget);

        // Fail first fetch -> shows inline error + retry button
        firstFetch.completeError(Exception('offline'));
        await tester.pumpAndSettle();

        expect(find.text('Carregando aplicativos...'), findsNothing);
        expect(
          find.text(
            'Não foi possível carregar os aplicativos do PC. Usando lista padrão.',
          ),
          findsOneWidget,
        );
        expect(find.text('Tentar novamente'), findsOneWidget);

        // Open dropdown and verify 'test_notepad' is NOT present, while 'legacy_custom_app' IS preserved
        await tester.tap(find.byType(DropdownButtonFormField<String>).last);
        await tester.pumpAndSettle();
        expect(find.text('test_notepad'), findsNothing);
        expect(find.text('obsidian'), findsOneWidget);
        expect(find.text('legacy_custom_app'), findsWidgets);

        // Close dropdown menu by tapping current item
        await tester.tap(find.text('legacy_custom_app').last);
        await tester.pumpAndSettle();

        // Tap retry -> fetches apps successfully and hides error banner
        await tester.tap(find.text('Tentar novamente'));
        await tester.pumpAndSettle();

        expect(client.getAppsCalls, 2);
        expect(find.text('Tentar novamente'), findsNothing);

        // Open dropdown -> shows fetched Firefox app and still preserves legacy_custom_app
        await tester.tap(find.byType(DropdownButtonFormField<String>).last);
        await tester.pumpAndSettle();
        expect(find.text('Firefox (firefox)'), findsOneWidget);
        expect(find.text('legacy_custom_app'), findsWidgets);
      },
    );
  });
}
