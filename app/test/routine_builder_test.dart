import 'package:command/core/core.dart';
import 'package:flutter_test/flutter_test.dart';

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
}
