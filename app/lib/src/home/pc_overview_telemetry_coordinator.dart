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

  TopProcessesData? _topProcesses;
  bool _loadingProcesses = false;
  String? _processesError;
  int _processSortIndex = 0;

  int? _latencyMs;
  int? _jitterMs;
  int? _previousLatencyMs;
  bool _measuringLatency = false;
  bool _disposed = false;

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
