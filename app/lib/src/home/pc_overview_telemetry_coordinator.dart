import 'package:command/core/core.dart';
import 'package:flutter/foundation.dart';

import '../connection/pc_store.dart';
import 'friendly_pc_error.dart';
import 'pc_overview_session_coordinator.dart';

/// Coordinates top-process polling and latency/jitter ping measurement.
class PcOverviewTelemetryCoordinator {
  PcOverviewTelemetryCoordinator({
    required this.session,
    required this.notifyChanged,
  });

  final PcOverviewSessionCoordinator session;
  final VoidCallback notifyChanged;

  final Set<int> _terminatingPids = <int>{};
  TopProcessesData? _topProcesses;
  bool _loadingProcesses = false;
  String? _processesError;
  int _processSortIndex = 0;

  int? _latencyMs;
  int? _jitterMs;
  int? _previousLatencyMs;
  bool _measuringLatency = false;
  bool _disposed = false;

  Set<int> get terminatingPids => Set.unmodifiable(_terminatingPids);
  TopProcessesData? get topProcesses => _topProcesses;
  bool get loadingProcesses => _loadingProcesses;
  String? get processesError => _processesError;
  int get processSortIndex => _processSortIndex;
  int? get latencyMs => _latencyMs;
  int? get jitterMs => _jitterMs;

  void resetForTargetSwitch() {
    _topProcesses = null;
    _processesError = null;
  }

  void setProcessSortIndex(int index) {
    if (_processSortIndex == index) return;
    _processSortIndex = index;
    notifyChanged();
  }

  Future<ProcessTerminateResult> terminateProcess(
    TopProcessItem process, {
    String mode = 'graceful',
  }) async {
    final c = session.targetClient;
    if (c == null) {
      return ProcessTerminateResult(
        success: false,
        errorCode: 'disconnected',
        errorMessage: tr('Conecte-se ao PC para encerrar processos.'),
      );
    }
    if (_terminatingPids.contains(process.pid)) {
      return const ProcessTerminateResult(
        success: false,
        errorCode: 'already_in_progress',
      );
    }
    _terminatingPids.add(process.pid);
    notifyChanged();
    try {
      final requestId =
          'proc-term-${process.pid}-${DateTime.now().microsecondsSinceEpoch}';
      final result = await c.terminateProcess(
        pid: process.pid,
        requestId: requestId,
        mode: mode,
        expectedStartTimeUtc: process.startTimeUtc,
      );
      if (result.success && !_disposed) {
        await fetchTopProcesses();
      }
      return result;
    } catch (e) {
      return ProcessTerminateResult(
        success: false,
        errorMessage: friendlyPcError(e),
      );
    } finally {
      _terminatingPids.remove(process.pid);
      if (!_disposed) {
        notifyChanged();
      }
    }
  }

  Future<void> fetchTopProcesses() async {
    final c = session.targetClient;
    if (c == null || _loadingProcesses) return;
    _loadingProcesses = true;
    notifyChanged();
    try {
      final procs = await c.getTopProcesses();
      if (!_disposed) {
        _topProcesses = procs;
        _processesError = null;
      }
    } catch (e) {
      if (!_disposed) _processesError = friendlyPcError(e);
    } finally {
      if (!_disposed) {
        _loadingProcesses = false;
        notifyChanged();
      }
    }
  }

  Future<void> measureLatency({
    void Function(SavedPc pc)? onMissingWakeInfo,
  }) async {
    final c = session.client;
    if (c == null || _measuringLatency) return;
    _measuringLatency = true;
    try {
      final res = await c.ping();
      if (!_disposed) {
        final currentLatency = res.latencyMs;
        int? jitter;
        if (_previousLatencyMs != null) {
          jitter = (currentLatency - _previousLatencyMs!).abs();
        }
        _latencyMs = currentLatency;
        _jitterMs = jitter;
        _previousLatencyMs = currentLatency;
        notifyChanged();
        final activePc = session.currentPc;
        if (activePc != null && !activePc.hasWakeOnLan) {
          onMissingWakeInfo?.call(activePc);
        }
      }
    } catch (e) {
      // Silent latency measurement failure when offline.
      debugPrint('[PcOverviewController] Latency ping failed: $e');
    } finally {
      if (!_disposed) {
        _measuringLatency = false;
      }
    }
  }

  void dispose() {
    _disposed = true;
  }
}
