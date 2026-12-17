import 'package:command/core/core.dart';
import 'package:flutter/foundation.dart';

/// Snapshot of a network latency measurement with optional jitter.
class LatencyMeasurement {
  const LatencyMeasurement({
    required this.latencyMs,
    this.jitterMs,
  });

  final int latencyMs;
  final int? jitterMs;
}

/// Measures round-trip ping latency and jitter against a [CommandClient].
class StatusLatencyTracker {
  int? _latencyMs;
  int? _jitterMs;
  int? _previousLatencyMs;
  bool _measuring = false;

  int? get latencyMs => _latencyMs;
  int? get jitterMs => _jitterMs;
  bool get isMeasuring => _measuring;

  /// Pings [client] and updates [latencyMs] and [jitterMs].
  ///
  /// Returns the new [LatencyMeasurement] on success, or `null` if [client] is
  /// null, a measurement is already in flight, or the ping fails.
  Future<LatencyMeasurement?> measure(CommandClient? client) async {
    if (client == null || _measuring) return null;
    _measuring = true;
    try {
      final res = await client.ping();
      final currentLatency = res.latencyMs;
      int? jitter;
      if (_previousLatencyMs != null) {
        jitter = (currentLatency - _previousLatencyMs!).abs();
      }
      _latencyMs = currentLatency;
      _jitterMs = jitter;
      _previousLatencyMs = currentLatency;
      return LatencyMeasurement(latencyMs: currentLatency, jitterMs: jitter);
    } catch (e) {
      // Falha silenciosa de medição quando offline
      debugPrint('[StatusLatencyTracker] Ping measurement failed: $e');
      return null;
    } finally {
      _measuring = false;
    }
  }
}
