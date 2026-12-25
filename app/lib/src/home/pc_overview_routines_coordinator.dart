import 'package:command/core/core.dart';
import 'package:flutter/foundation.dart';

import 'friendly_pc_error.dart';
import 'pc_overview_session_coordinator.dart';

/// Coordinates routine loading and execution for the active target PC.
class PcOverviewRoutinesCoordinator {
  PcOverviewRoutinesCoordinator({
    required this.session,
    required this.notifyChanged,
  });

  final PcOverviewSessionCoordinator session;
  final VoidCallback notifyChanged;

  List<RoutineDefinitionData> _routines = [];
  bool _loadingRoutines = false;
  String? _routinesError;
  String? _runningRoutineId;
  int _routinesGeneration = -1;
  int _routinesLoadedGeneration = -1;
  bool _disposed = false;

  List<RoutineDefinitionData> get routines => _routines;
  bool get loadingRoutines => _loadingRoutines;
  String? get routinesError => _routinesError;
  String? get runningRoutineId => _runningRoutineId;

  void resetForTargetSwitch() {
    _routines = [];
    _routinesError = null;
    _runningRoutineId = null;
    _routinesLoadedGeneration = -1;
  }

  Future<void> ensureRoutinesLoaded() async {
    if (_routinesLoadedGeneration == session.targetGeneration) return;
    await fetchRoutines();
  }

  Future<void> fetchRoutines() async {
    final c = session.targetClient;
    if (c == null) {
      if (_routines.isNotEmpty || _routinesError != null || _loadingRoutines) {
        _routines = [];
        _routinesError = null;
        _loadingRoutines = false;
        notifyChanged();
      }
      return;
    }
    final generation = session.targetGeneration;
    if (_loadingRoutines && _routinesGeneration == generation) return;
    _routinesGeneration = generation;
    _loadingRoutines = true;
    _routinesError = null;
    notifyChanged();
    try {
      final list = await c.getRoutines();
      if (!_disposed && generation == session.targetGeneration) {
        _routines = list;
        _routinesError = null;
        _routinesLoadedGeneration = generation;
      }
    } catch (e) {
      if (!_disposed && generation == session.targetGeneration) {
        _routinesError = friendlyPcError(e);
        _routinesLoadedGeneration = generation;
      }
    } finally {
      if (!_disposed && generation == session.targetGeneration) {
        _loadingRoutines = false;
        notifyChanged();
      }
    }
  }

  Future<RoutineExecutionResult> executeRoutine(
    RoutineDefinitionData routine, {
    VoidCallback? onExecuted,
  }) async {
    final c = session.targetClient;
    if (c == null) {
      throw StateError(tr('Nenhum PC conectado está selecionado.'));
    }
    if (_runningRoutineId != null) {
      throw StateError(tr('Já existe uma rotina em execução.'));
    }
    _runningRoutineId = routine.id;
    notifyChanged();
    try {
      final result = await c.executeRoutine(
        routine.id,
        confirmed: true,
        deviceId: session.targetPc?.id,
      );
      if (!_disposed) {
        onExecuted?.call();
      }
      return result;
    } finally {
      if (!_disposed) {
        _runningRoutineId = null;
        notifyChanged();
      }
    }
  }

  void dispose() {
    _disposed = true;
  }
}
