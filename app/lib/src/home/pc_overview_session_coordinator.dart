import 'package:command/core/core.dart';
import 'package:flutter/foundation.dart';

import '../connection/pc_client_config.dart';
import '../connection/pc_connections.dart';
import '../connection/pc_store.dart';
import '../connection/reconnection_fallback_service.dart';
import '../services/signalr_service.dart';

/// Coordinates PC target selection, [CommandClient] caching, SignalR
/// reconnection, and the shared target generation token across overview
/// domain coordinators.
class PcOverviewSessionCoordinator {
  PcOverviewSessionCoordinator({
    required this.notifyChanged,
    this.signalRServiceOverride,
    this.clientOverride,
    this.clientForPc,
    this.fallbackServiceOverride,
  });

  final VoidCallback notifyChanged;
  final SignalRService? signalRServiceOverride;
  final CommandClient? clientOverride;
  final CommandClient Function(SavedPc pc)? clientForPc;
  final ReconnectionFallbackService? fallbackServiceOverride;

  final Map<String, CommandClient> _targetClients = {};
  final List<VoidCallback> _targetResetCallbacks = [];

  SavedPc? _currentPc;
  List<SavedPc> _savedPcs = [];
  String? _targetPcId;
  bool _switchingPc = false;
  int _targetGeneration = 0;
  bool _disposed = false;

  SavedPc? get currentPc => _currentPc;
  List<SavedPc> get savedPcs => _savedPcs;
  String? get targetPcId => _targetPcId;
  bool get switchingPc => _switchingPc;
  int get targetGeneration => _targetGeneration;
  bool get isDisposed => _disposed;

  void registerTargetResetCallback(VoidCallback callback) {
    _targetResetCallbacks.add(callback);
  }

  SignalRService? get signalR {
    if (signalRServiceOverride != null) return signalRServiceOverride;
    try {
      return Injector.get<SignalRService>();
    } catch (e) {
      debugPrint(
        '[PcOverviewController] SignalRService unavailable in Injector: $e',
      );
      return null;
    }
  }

  CommandClient? get client {
    if (clientOverride != null) return clientOverride;
    try {
      return Injector.get<CommandClient>();
    } catch (e) {
      debugPrint(
        '[PcOverviewController] CommandClient unavailable in Injector: $e',
      );
      return null;
    }
  }

  ReconnectionFallbackService get _fallbackService {
    if (fallbackServiceOverride != null) return fallbackServiceOverride!;
    try {
      return Injector.get<ReconnectionFallbackService>();
    } catch (e) {
      debugPrint(
        '[PcOverviewController] ReconnectionFallbackService unavailable in Injector: $e',
      );
      return ReconnectionFallbackService();
    }
  }

  SavedPc? get targetPc =>
      _savedPcs.where((pc) => pc.id == _targetPcId).firstOrNull ?? _currentPc;

  SavedPc? get secondaryPc {
    PcConnections? connections;
    try {
      connections = Injector.get<PcConnections>();
    } catch (e) {
      debugPrint(
        '[PcOverviewController] PcConnections unavailable in Injector: $e',
      );
    }
    return connections?.secondaryPc ??
        _savedPcs.where((pc) => pc.id != _currentPc?.id).firstOrNull;
  }

  SignalRService? get secondaryConnection {
    try {
      return Injector.get<PcConnections>().secondary;
    } catch (e) {
      debugPrint(
        '[PcOverviewController] PcConnections secondary unavailable: $e',
      );
      return null;
    }
  }

  List<SavedPc> get activityPcs {
    final pcs = <SavedPc>[];
    if (_currentPc != null) pcs.add(_currentPc!);
    SavedPc? secondary;
    try {
      secondary = Injector.get<PcConnections>().secondaryPc;
    } catch (e) {
      debugPrint(
        '[PcOverviewController] PcConnections secondaryPc unavailable: $e',
      );
    }
    secondary ??= _savedPcs.where((pc) => pc.id != _currentPc?.id).firstOrNull;
    if (secondary != null && !pcs.any((pc) => pc.id == secondary!.id)) {
      pcs.add(secondary);
    }
    if (pcs.isEmpty && client != null) {
      pcs.add(
        const SavedPc(id: 'current', name: 'PC atual', ip: '', port: '4787'),
      );
    }
    return pcs;
  }

  String activityPcLabel(SavedPc pc) {
    final duplicateName =
        activityPcs.where((item) => item.name == pc.name).length > 1;
    if (!duplicateName) return pc.name;
    final suffix = pc.id.length > 6 ? pc.id.substring(0, 6) : pc.id;
    return '${pc.name} · $suffix';
  }

  CommandClient? get targetClient {
    final pc = targetPc;
    if (pc == null || pc.id == _currentPc?.id) return client;
    final existing = _targetClients.putIfAbsent(
      pc.id,
      () => clientForPc?.call(pc) ?? createCommandClientForPc(pc),
    );
    configureCommandClientForPc(existing, pc);
    return existing;
  }

  CommandClient? activityClientFor(SavedPc pc) {
    if (pc.id == _currentPc?.id || pc.id == 'current') return client;
    return _targetClients.putIfAbsent(
      pc.id,
      () => clientForPc?.call(pc) ?? createCommandClientForPc(pc),
    );
  }

  Future<void> loadPc({bool resetTarget = false}) async {
    try {
      final pcs = await PcStore.load();
      if (_disposed) return;
      _savedPcs = pcs;
      _currentPc =
          pcs.where((p) => p.id == PcStore.currentId).firstOrNull ??
          (pcs.isNotEmpty ? pcs.first : null);
      if (resetTarget ||
          _targetPcId == null ||
          !pcs.any((pc) => pc.id == _targetPcId)) {
        _targetPcId = _currentPc?.id;
      }
      final validIds = pcs.map((pc) => pc.id).toSet();
      final staleIds = _targetClients.keys
          .where((id) => !validIds.contains(id))
          .toList();
      for (final id in staleIds) {
        _targetClients.remove(id)?.close();
      }
      notifyChanged();
    } catch (e) {
      debugPrint('[PcOverviewController] Failed to load saved PCs: $e');
    }
  }

  Future<void> reconnectSignalRIfDisconnected() async {
    final sr = signalR;
    final activePc = _currentPc;
    if (sr != null &&
        sr.connectionStatus.value != 'Connected' &&
        activePc != null) {
      if (activePc.hasPinnedControl) {
        await sr.updateUrl(
          activePc.baseUrl,
          bearerToken: activePc.controlCredential,
          certificatePin: activePc.controlCertificatePin,
        );
      } else {
        await sr.updateUrl(activePc.baseUrl, apiKey: activePc.apiKey);
      }
    }
  }

  Future<void> reconnect() async {
    final sr = signalR;
    final activePc = _currentPc;
    if (sr != null && activePc != null) {
      var targetIp = activePc.ip;
      if (!kIsWeb && !sr.isRevoked.value && !sr.isCertMismatch.value) {
        try {
          final resolvedIp = await _fallbackService.resolveWorkingAddress(
            activePc,
          );
          if (resolvedIp != null && resolvedIp.isNotEmpty) {
            targetIp = resolvedIp;
          }
        } catch (e) {
          // Mantém o IP salvo se a resolução falhar.
          debugPrint(
            '[PcOverviewController] Reconnection address resolution failed: $e',
          );
        }
      }
      final updatedPc = activePc.copyWith(ip: targetIp);
      final c = client;
      if (c != null) {
        configureCommandClientForPc(c, updatedPc);
      }
      if (updatedPc.hasPinnedControl) {
        await sr.updateUrl(
          updatedPc.baseUrl,
          bearerToken: updatedPc.controlCredential,
          certificatePin: updatedPc.controlCertificatePin,
        );
      } else {
        await sr.updateUrl(updatedPc.baseUrl, apiKey: updatedPc.apiKey);
      }
      await loadPc();
    }
  }

  /// Advances the target generation and notifies all registered domain
  /// coordinators to reset their per-PC state.
  void invalidateTargetGeneration() {
    _targetGeneration++;
    for (final callback in _targetResetCallbacks) {
      callback();
    }
  }

  Future<bool> switchPc(
    SavedPc pc, {
    required Future<void> Function() onReloadData,
  }) async {
    if (_switchingPc || pc.id == _currentPc?.id) return false;
    _switchingPc = true;
    invalidateTargetGeneration();
    notifyChanged();
    try {
      final previous = await PcStore.current();
      await PcStore.select(pc);
      final c = client;
      if (c != null) {
        configureCommandClientForPc(c, pc);
      }
      final sr = signalR;
      if (sr != null) {
        if (pc.hasPinnedControl) {
          await sr.updateUrl(
            pc.baseUrl,
            bearerToken: pc.controlCredential,
            certificatePin: pc.controlCertificatePin,
          );
        } else {
          await sr.updateUrl(pc.baseUrl, apiKey: pc.apiKey);
        }
      }
      await loadPc(resetTarget: true);
      try {
        await Injector.get<PcConnections>().onFocusChanged(previous);
      } catch (e) {
        // Widget tests may run without PcConnections binding.
        debugPrint(
          '[PcOverviewController] PcConnections.onFocusChanged skipped: $e',
        );
      }
      await onReloadData();
      return true;
    } finally {
      _switchingPc = false;
      notifyChanged();
    }
  }

  void dispose() {
    _disposed = true;
    for (final target in _targetClients.values) {
      target.close();
    }
    _targetClients.clear();
  }
}
