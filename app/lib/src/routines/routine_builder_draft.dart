import 'dart:convert';

import 'package:command/core/core.dart';

import 'routine_builder_catalogs.dart';

/// Pure draft state, normalization, dirty tracking, and validation controller
/// for [RoutineBuilderPage].
class RoutineBuilderDraft {
  RoutineBuilderDraft({
    RoutineDefinitionData? initialRoutine,
    DateTime Function()? nowProvider,
  }) : _nowProvider = nowProvider ?? DateTime.now {
    _steps = initialRoutine != null
        ? normalizeSteps(initialRoutine.steps)
        : <RoutineStepData>[];
    _initialDraftJson = serializeDraft(
      name: initialRoutine?.name ?? '',
      description: initialRoutine?.description ?? '',
    );
  }

  final DateTime Function() _nowProvider;
  late List<RoutineStepData> _steps;
  late String _initialDraftJson;
  int _nextStepCounter = 0;

  List<RoutineStepData> get steps => List.unmodifiable(_steps);

  List<RoutineStepData> normalizeSteps(List<RoutineStepData> source) {
    final seenIds = <String>{};
    final normalized = <RoutineStepData>[];
    for (final step in source) {
      var stepId = step.stepId.trim();
      if (stepId.isEmpty || seenIds.contains(stepId)) {
        do {
          _nextStepCounter += 1;
          stepId = 'step_init_$_nextStepCounter';
        } while (seenIds.contains(stepId));
        normalized.add(step.copyWith(stepId: stepId));
      } else {
        normalized.add(step);
      }
      seenIds.add(stepId);
    }
    return normalized;
  }

  String generateStepId() {
    String candidate;
    do {
      _nextStepCounter += 1;
      candidate =
          'step_${_nowProvider().millisecondsSinceEpoch}_$_nextStepCounter';
    } while (_steps.any((s) => s.stepId == candidate));
    return candidate;
  }

  String serializeDraft({required String name, required String description}) =>
      jsonEncode({
        'name': name.trim(),
        'description': description.trim(),
        'steps': _steps.map((s) => s.toJson()).toList(),
      });

  bool isDirty({required String name, required String description}) =>
      serializeDraft(name: name, description: description) != _initialDraftJson;

  void markClean({required String name, required String description}) {
    _initialDraftJson = serializeDraft(name: name, description: description);
  }

  RoutineStepData addStep({List<AllowedApp> availableApps = const []}) {
    final step = RoutineStepData(
      stepId: generateStepId(),
      actionType: 'app.launch',
      targetId: defaultRoutineTargetForAction(
        'app.launch',
        availableApps: availableApps,
      ),
      delayMs: 0,
      continueOnError: false,
    );
    _steps.add(step);
    return step;
  }

  RoutineStepData removeStep(int index) => _steps.removeAt(index);

  bool moveStep(int fromIndex, int toIndex) {
    if (fromIndex < 0 ||
        fromIndex >= _steps.length ||
        toIndex < 0 ||
        toIndex >= _steps.length ||
        fromIndex == toIndex) {
      return false;
    }
    final moved = _steps.removeAt(fromIndex);
    _steps.insert(toIndex, moved);
    return true;
  }

  RoutineStepData updateStepAction(
    int index,
    String actionType, {
    List<AllowedApp> availableApps = const [],
  }) {
    final step = _steps[index];
    final newTarget = defaultRoutineTargetForAction(
      actionType,
      availableApps: availableApps,
      fallbackTarget: step.targetId,
    );
    final updated = step.copyWith(actionType: actionType, targetId: newTarget);
    _steps[index] = updated;
    return updated;
  }

  RoutineStepData updateStepTarget(int index, String targetId) {
    final updated = _steps[index].copyWith(targetId: targetId);
    _steps[index] = updated;
    return updated;
  }

  RoutineStepData updateStepDelay(int index, int delayMs) {
    final updated = _steps[index].copyWith(delayMs: delayMs);
    _steps[index] = updated;
    return updated;
  }

  RoutineStepData updateStepContinueOnError(int index, bool continueOnError) {
    final updated = _steps[index].copyWith(continueOnError: continueOnError);
    _steps[index] = updated;
    return updated;
  }

  /// Validates the routine before save. Returns a localized error message or `null`.
  String? validate({required String name}) {
    if (name.trim().isEmpty) {
      return tr('O nome da rotina é obrigatório.');
    }
    if (_steps.isEmpty) {
      return tr('Adicione pelo menos um passo na rotina.');
    }
    return null;
  }

  RoutineDefinitionData buildRoutineToSave({
    RoutineDefinitionData? initialRoutine,
    required String name,
    required String description,
  }) {
    return RoutineDefinitionData(
      id:
          initialRoutine?.id ??
          'routine_${_nowProvider().millisecondsSinceEpoch}',
      name: name.trim(),
      description: description.trim(),
      icon: initialRoutine?.icon ?? 'auto_mode',
      isPreset: initialRoutine?.isPreset ?? false,
      requiresConfirmation: true,
      steps: List<RoutineStepData>.from(_steps),
    );
  }
}
