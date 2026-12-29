import 'package:command/core/core.dart';
import 'package:command/src/routines/routine_builder_catalogs.dart';
import 'package:command/src/routines/routine_builder_draft.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() {
    AppLanguage.choice.value = 'pt';
  });

  group('routine_builder_catalogs', () {
    test(
      'defaultRoutineTargetForAction resolves defaults for all action types',
      () {
        const apps = [
          AllowedApp(
            id: 'vscode',
            name: 'VS Code',
            description: 'Editor',
            icon: 'code',
            canKill: true,
            isRunning: false,
          ),
          AllowedApp(
            id: 'chrome',
            name: 'Chrome',
            description: 'Browser',
            icon: 'web',
            canKill: true,
            isRunning: false,
          ),
        ];

        expect(
          defaultRoutineTargetForAction('screenshot.capture'),
          equals('primary'),
        );
        expect(
          defaultRoutineTargetForAction('system.shortcut'),
          equals('Win+D'),
        );
        expect(
          defaultRoutineTargetForAction('media.control'),
          equals('play_pause'),
        );
        expect(defaultRoutineTargetForAction('power.action'), equals('lock'));
        expect(defaultRoutineTargetForAction('delay'), equals('delay'));
        expect(
          defaultRoutineTargetForAction('app.launch', availableApps: apps),
          equals('vscode'),
        );
        expect(
          defaultRoutineTargetForAction('app.kill', availableApps: const []),
          equals('obsidian'),
        );
      },
    );

    test(
      'resolveRoutineAppOptions merges fallback/available apps with custom target',
      () {
        final withFallback = resolveRoutineAppOptions(const [], 'custom_app');
        expect(withFallback.options, containsAll(kRoutineFallbackAppIds));
        expect(withFallback.options, contains('custom_app'));
        expect(withFallback.selected, equals('custom_app'));

        const available = [
          AllowedApp(
            id: 'spotify',
            name: 'Spotify',
            description: 'Music',
            icon: 'music',
            canKill: true,
            isRunning: false,
          ),
        ];
        final withAvailable = resolveRoutineAppOptions(available, 'unknown');
        expect(withAvailable.options, equals(['spotify', 'unknown']));
        expect(withAvailable.selected, equals('unknown'));

        final withEmptyTarget = resolveRoutineAppOptions(available, '   ');
        expect(withEmptyTarget.options, equals(['spotify']));
        expect(withEmptyTarget.selected, equals('spotify'));
      },
    );
  });

  group('RoutineBuilderDraft', () {
    test('normalizes duplicate and empty stepIds cleanly', () {
      const initial = RoutineDefinitionData(
        id: 'r1',
        name: 'Test',
        description: '',
        steps: [
          RoutineStepData(stepId: '', actionType: 'delay', targetId: 'delay'),
          RoutineStepData(stepId: 's1', actionType: 'delay', targetId: 'delay'),
          RoutineStepData(stepId: 's1', actionType: 'delay', targetId: 'delay'),
        ],
      );

      final draft = RoutineBuilderDraft(initialRoutine: initial);
      final ids = draft.steps.map((s) => s.stepId).toList();
      expect(ids.toSet().length, equals(3));
      expect(ids[0], isNotEmpty);
      expect(ids[1], equals('s1'));
      expect(ids[2], isNot(equals('s1')));
    });

    test('tracks dirty state across name, description, and step mutations', () {
      final draft = RoutineBuilderDraft(
        nowProvider: () => DateTime.fromMillisecondsSinceEpoch(1700000000000),
      );

      expect(draft.isDirty(name: '', description: ''), isFalse);
      expect(draft.isDirty(name: '  ', description: ''), isFalse);
      expect(draft.isDirty(name: 'Focus', description: ''), isTrue);

      draft.addStep();
      expect(draft.steps.length, 1);
      expect(draft.isDirty(name: '', description: ''), isTrue);

      draft.markClean(name: 'Focus', description: 'Desc');
      expect(draft.isDirty(name: 'Focus', description: 'Desc'), isFalse);

      draft.updateStepDelay(0, 1000);
      expect(draft.isDirty(name: 'Focus', description: 'Desc'), isTrue);
    });

    test('reorders, updates, and removes steps safely', () {
      final draft = RoutineBuilderDraft(
        nowProvider: () => DateTime.fromMillisecondsSinceEpoch(1700000000000),
      );
      final first = draft.addStep();
      final second = draft.addStep();

      expect(draft.moveStep(0, 0), isFalse);
      expect(draft.moveStep(-1, 1), isFalse);
      expect(draft.moveStep(0, 2), isFalse);
      expect(draft.moveStep(0, 1), isTrue);
      expect(draft.steps.map((s) => s.stepId).toList(), [
        second.stepId,
        first.stepId,
      ]);

      final updated = draft.updateStepAction(0, 'system.shortcut');
      expect(updated.actionType, 'system.shortcut');
      expect(updated.targetId, 'Win+D');

      draft.updateStepContinueOnError(0, true);
      expect(draft.steps[0].continueOnError, isTrue);

      final removed = draft.removeStep(0);
      expect(removed.stepId, second.stepId);
      expect(draft.steps.length, 1);
    });

    test('validates empty name and empty steps', () {
      final draft = RoutineBuilderDraft();

      expect(
        draft.validate(name: '   '),
        equals('O nome da rotina é obrigatório.'),
      );
      expect(
        draft.validate(name: 'Modo Foco'),
        equals('Adicione pelo menos um passo na rotina.'),
      );

      draft.addStep();
      expect(draft.validate(name: 'Modo Foco'), isNull);

      final built = draft.buildRoutineToSave(
        name: '  Modo Foco  ',
        description: '  Desc  ',
      );
      expect(built.name, 'Modo Foco');
      expect(built.description, 'Desc');
      expect(built.steps.length, 1);
    });
  });
}
