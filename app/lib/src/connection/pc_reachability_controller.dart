import 'dart:async';

import 'package:command/src/connection/pc_connections.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/connection/reconnection_fallback_service.dart';
import 'package:command/src/power/wake_on_lan_flow.dart';
import 'package:command/src/services/wake_on_lan_service.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:signals_flutter/signals_flutter.dart';

/// Reactive reachability state for any paired [SavedPc].
enum PcReachabilityStatus {
  online,
  offline,
  revoked,
  checking,
  waking,
}

class _ProbeCacheEntry {
  const _ProbeCacheEntry({
    required this.online,
    required this.checkedAt,
  });

  final bool online;
  final DateTime checkedAt;
}

/// Coordinates live reachability status and inline Wake-on-LAN across all
/// paired PCs without raising [PcConnections.maxConnections].
///
/// - Primary and secondary SignalR slots derive status directly from
///   [PcConnections.forPc] with zero extra HTTP probes.
/// - Additional paired PCs are probed in bounded parallel batches using
///   [ReconnectionFallbackService.probeAddress] and cached for [cacheTtl].
/// - Legacy profiles without pinned TLS are never probed over unpinned HTTP on
///   mobile (`!isWeb`).
/// - Suspending cancels in-flight probes and wake polling loops cleanly.
class PcReachabilityController {
  PcReachabilityController({
    required PcConnections connections,
    required ReconnectionFallbackService fallbackService,
    Duration cacheTtl = const Duration(seconds: 15),
    Duration probeTimeout = const Duration(milliseconds: 1200),
    int maxConcurrentProbes = 4,
    DateTime Function()? clock,
    bool? isWeb,
    WakePacketSender? wolSender,
    Future<bool> Function(SavedPc pc)? wakeProbeOverride,
    Future<String?> Function()? localIpProvider,
    int wolMaxAttempts = WakeOnLanService.defaultMaxAttempts,
    Duration wolPollInterval = WakeOnLanService.defaultPollInterval,
  }) : _connections = connections,
       _fallbackService = fallbackService,
       _cacheTtl = cacheTtl,
       _probeTimeout = probeTimeout,
       _maxConcurrentProbes = maxConcurrentProbes < 1 ? 1 : maxConcurrentProbes,
       _clock = clock ?? DateTime.now,
       _isWeb = isWeb ?? kIsWeb,
       _wolSender = wolSender,
       _wakeProbeOverride = wakeProbeOverride,
       _localIpProvider = localIpProvider,
       _wolMaxAttempts = wolMaxAttempts,
       _wolPollInterval = wolPollInterval,
       _suspended = connections.isSuspended;

  final PcConnections _connections;
  final ReconnectionFallbackService _fallbackService;
  final Duration _cacheTtl;
  final Duration _probeTimeout;
  final int _maxConcurrentProbes;
  final DateTime Function() _clock;
  final bool _isWeb;
  final WakePacketSender? _wolSender;
  final Future<bool> Function(SavedPc pc)? _wakeProbeOverride;
  final Future<String?> Function()? _localIpProvider;
  final int _wolMaxAttempts;
  final Duration _wolPollInterval;

  final _probeCache = signal<Map<String, _ProbeCacheEntry>>({});
  final _inFlightProbes = signal<Set<String>>({});
  final _wakeStates = signal<Map<String, WakeUiState>>({});

  final Map<String, int> _wakeGenerations = {};
  int _probeGeneration = 0;
  bool _suspended;

  bool get isSuspended => _suspended;

  /// Reactive reachability status for [pc].
  ///
  /// When called inside a `Watch` widget, subscribes automatically to both the
  /// active SignalR slot (if any) and probe/wake signals.
  PcReachabilityStatus statusFor(SavedPc pc) {
    final wakeState = _wakeStates.value[pc.id];
    if (wakeState != null && wakeState.isActive) {
      return PcReachabilityStatus.waking;
    }

    final service = _connections.forPc(pc.id);
    if (service != null) {
      if (service.isRevoked.value) return PcReachabilityStatus.revoked;
      if (service.connectionStatus.value == 'Connected') {
        return PcReachabilityStatus.online;
      }
      return PcReachabilityStatus.offline;
    }

    // Never probe legacy profiles without pinned TLS on mobile.
    if (!_isWeb && !pc.hasPinnedControl) {
      return PcReachabilityStatus.offline;
    }

    if (_inFlightProbes.value.contains(pc.id)) {
      return PcReachabilityStatus.checking;
    }

    final cached = _probeCache.value[pc.id];
    if (cached != null) {
      return cached.online
          ? PcReachabilityStatus.online
          : PcReachabilityStatus.offline;
    }

    return PcReachabilityStatus.offline;
  }

  /// Latest per-PC [WakeUiState], or null if no wake has been initiated.
  WakeUiState? wakeStateFor(String pcId) => _wakeStates.value[pcId];

  /// Whether a probe cache entry for [pcId] is still valid within [cacheTtl].
  bool hasFreshCache(String pcId) {
    final entry = _probeCache.value[pcId];
    if (entry == null) return false;
    return _clock().difference(entry.checkedAt) < _cacheTtl;
  }

  /// Triggers a cache-aware reachability refresh for [pcs].
  ///
  /// - Active SignalR slots (`_connections.forPc(pc.id) != null`) are skipped.
  /// - Legacy mobile profiles without pinned TLS are skipped.
  /// - Freshly cached PCs (within TTL) are skipped unless [force] is true.
  /// - Remaining PCs are probed in bounded parallel batches.
  Future<void> refresh(List<SavedPc> pcs, {bool force = false}) async {
    if (_suspended || pcs.isEmpty) return;

    final targets = <SavedPc>[];
    final currentInFlight = _inFlightProbes.value;
    final currentWake = _wakeStates.value;

    for (final pc in pcs) {
      if (_connections.forPc(pc.id) != null) continue;
      if (!_isWeb && !pc.hasPinnedControl) continue;
      if (currentWake[pc.id]?.isActive == true) continue;
      if (currentInFlight.contains(pc.id)) continue;
      if (!force && hasFreshCache(pc.id)) continue;
      targets.add(pc);
    }

    if (targets.isEmpty) return;

    final generation = _probeGeneration;
    _inFlightProbes.value = {
      ..._inFlightProbes.value,
      for (final pc in targets) pc.id,
    };

    try {
      for (var i = 0; i < targets.length; i += _maxConcurrentProbes) {
        if (_suspended || generation != _probeGeneration) return;
        final end = (i + _maxConcurrentProbes) < targets.length
            ? i + _maxConcurrentProbes
            : targets.length;
        final batch = targets.sublist(i, end);
        await Future.wait(
          batch.map((pc) => _probeSingleAndRecord(pc, generation)),
        );
      }
    } finally {
      final remaining = Set<String>.from(_inFlightProbes.value);
      for (final pc in targets) {
        remaining.remove(pc.id);
      }
      _inFlightProbes.value = remaining;
    }
  }

  Future<void> _probeSingleAndRecord(SavedPc pc, int generation) async {
    bool online = false;
    try {
      online = await _probePc(pc);
    } catch (_) {
      online = false;
    }

    if (_suspended || generation != _probeGeneration) return;

    final nextCache = Map<String, _ProbeCacheEntry>.from(_probeCache.value);
    nextCache[pc.id] = _ProbeCacheEntry(
      online: online,
      checkedAt: _clock(),
    );
    _probeCache.value = nextCache;

    final nextInFlight = Set<String>.from(_inFlightProbes.value)..remove(pc.id);
    _inFlightProbes.value = nextInFlight;
  }

  Future<bool> _probePc(SavedPc pc) async {
    if (pc.hasPinnedControl) {
      return _fallbackService.probeAddress(
        pc.ip,
        pc.effectiveControlPort,
        bearerToken: pc.controlCredential,
        certificatePin: pc.controlCertificatePin,
        timeout: _probeTimeout,
      );
    }
    if (!_isWeb) {
      return false;
    }
    return _fallbackService.probeAddress(
      pc.ip,
      pc.port,
      apiKey: pc.apiKey,
      timeout: _probeTimeout,
    );
  }

  /// Sends a Wake-on-LAN packet for [pc] and polls [pc]'s address directly
  /// without mutating the global `CommandClient` target.
  Future<WakeUiState?> wakePc(SavedPc pc) async {
    if (_suspended) return null;
    final config = pc.wolConfig;
    if (config == null || !config.isConfigured) return null;

    if (_wakeStates.value[pc.id]?.isActive == true) {
      return _wakeStates.value[pc.id];
    }

    final generation = (_wakeGenerations[pc.id] ?? 0) + 1;
    _wakeGenerations[pc.id] = generation;

    bool isCancelled() =>
        _suspended || _wakeGenerations[pc.id] != generation;

    Future<bool> probeTarget() async {
      if (isCancelled()) return false;
      if (_wakeProbeOverride != null) {
        return _wakeProbeOverride(pc);
      }
      final activeService = _connections.forPc(pc.id);
      if (activeService != null &&
          activeService.connectionStatus.value == 'Connected') {
        return true;
      }
      return _probePc(pc);
    }

    try {
      final result = await runWakeAndVerify(
        pcName: pc.name,
        config: config,
        client: null,
        targetPc: pc,
        wolSender: _wolSender,
        wolProbe: probeTarget,
        localIpProvider: _localIpProvider,
        wolMaxAttempts: _wolMaxAttempts,
        wolPollInterval: _wolPollInterval,
        isCancelled: isCancelled,
        onStateUpdate: (state) {
          if (isCancelled()) return;
          final next = Map<String, WakeUiState>.from(_wakeStates.value);
          next[pc.id] = state;
          _wakeStates.value = next;
        },
      );

      if (isCancelled() || result == null) {
        _clearActiveWakeState(pc.id);
        return null;
      }

      final nextWake = Map<String, WakeUiState>.from(_wakeStates.value);
      nextWake[pc.id] = result;
      _wakeStates.value = nextWake;

      if (result.status == WakeVerificationStatus.confirmed) {
        final nextCache = Map<String, _ProbeCacheEntry>.from(_probeCache.value);
        nextCache[pc.id] = _ProbeCacheEntry(
          online: true,
          checkedAt: _clock(),
        );
        _probeCache.value = nextCache;
      }

      return result;
    } catch (_) {
      _clearActiveWakeState(pc.id);
      return null;
    }
  }

  void _clearActiveWakeState(String pcId) {
    final current = _wakeStates.value[pcId];
    if (current != null && current.isActive) {
      final next = Map<String, WakeUiState>.from(_wakeStates.value)
        ..remove(pcId);
      _wakeStates.value = next;
    }
  }

  /// Cancels any active wake loop and clears cached state for a removed PC.
  void onPcRemoved(String pcId) {
    _wakeGenerations[pcId] = (_wakeGenerations[pcId] ?? 0) + 1;
    if (_wakeStates.value.containsKey(pcId)) {
      _wakeStates.value = Map<String, WakeUiState>.from(_wakeStates.value)
        ..remove(pcId);
    }
    if (_probeCache.value.containsKey(pcId)) {
      _probeCache.value = Map<String, _ProbeCacheEntry>.from(_probeCache.value)
        ..remove(pcId);
    }
    if (_inFlightProbes.value.contains(pcId)) {
      _inFlightProbes.value = Set<String>.from(_inFlightProbes.value)
        ..remove(pcId);
    }
  }

  /// Cancels all in-flight probes and active wake polling loops when the app
  /// enters the background.
  void suspend() {
    if (_suspended) return;
    _suspended = true;
    _probeGeneration++;
    for (final pcId in _wakeGenerations.keys.toList()) {
      _wakeGenerations[pcId] = (_wakeGenerations[pcId] ?? 0) + 1;
    }
    if (_inFlightProbes.value.isNotEmpty) {
      _inFlightProbes.value = {};
    }
    if (_wakeStates.value.values.any((s) => s.isActive)) {
      final next = Map<String, WakeUiState>.from(_wakeStates.value)
        ..removeWhere((_, state) => state.isActive);
      _wakeStates.value = next;
    }
  }

  /// Re-enables probing and wake verification when the app returns to the
  /// foreground.
  void resume() {
    if (!_suspended) return;
    _suspended = false;
  }
}
