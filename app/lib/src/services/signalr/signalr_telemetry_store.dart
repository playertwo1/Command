import 'package:command/core/core.dart';
import 'package:command/src/services/signalr/telemetry_models.dart';
import 'package:logging/logging.dart';

enum _StatsDebugState { none, data, parseError, emptyArgs }

/// Manages telemetry history ring-buffer, UTC timestamp deduplication,
/// legacy full-history compatibility, and lazy [lastDebugData] formatting.
class SignalRTelemetryStore {
  static const int maxHistorySamples = 60;

  SignalRTelemetryStore({
    required Signal<SystemStats> systemStats,
    required Signal<DateTime?> lastStatsAt,
    required Signal<DateTime?> lastSeen,
    Logger? logger,
  }) : _systemStats = systemStats,
       _lastStatsAt = lastStatsAt,
       _lastSeen = lastSeen,
       _logger = logger ?? Logger('SignalRTelemetryStore');

  final Signal<SystemStats> _systemStats;
  final Signal<DateTime?> _lastStatsAt;
  final Signal<DateTime?> _lastSeen;
  final Logger _logger;

  final List<MetricSample> _historyBuffer = [];
  _StatsDebugState _statsDebugState = _StatsDebugState.none;
  Object? _lastStatsDebugPayload;

  /// Formata sob demanda o último payload ou erro de `ReceiveSystemStats`,
  /// evitando `toString()` a cada tick de 1 Hz quando o diálogo de debug está fechado.
  String get lastDebugData {
    switch (_statsDebugState) {
      case _StatsDebugState.none:
        return 'No Data';
      case _StatsDebugState.emptyArgs:
        return 'Empty Args';
      case _StatsDebugState.parseError:
        return 'Parse Error: $_lastStatsDebugPayload';
      case _StatsDebugState.data:
        return 'Data: $_lastStatsDebugPayload';
    }
  }

  /// Updates [systemStats] and records the client-side collection timestamp.
  void recordSystemStats(SystemStats stats, {DateTime? collectedAt}) {
    final timestamp = collectedAt ?? DateTime.now();
    _systemStats.value = stats;
    _lastStatsAt.value = timestamp;
    _lastSeen.value = timestamp;
  }

  /// Clears buffered history samples and strips history from the current snapshot.
  void clearHistory() {
    _historyBuffer.clear();
    if (_systemStats.value.history.isNotEmpty) {
      _systemStats.value = _systemStats.value.withHistory(const []);
    }
  }

  void _replaceHistoryBuffer(List<MetricSample> samples) {
    _historyBuffer.clear();
    for (final sample in samples) {
      _appendHistorySample(sample);
    }
  }

  void _appendHistorySample(MetricSample sample) {
    final sampleUtc = sample.timestampUtc.toUtc();
    final existingIndex = _historyBuffer.indexWhere(
      (s) => s.timestampUtc.toUtc() == sampleUtc,
    );
    if (existingIndex >= 0) {
      _historyBuffer[existingIndex] = sample;
    } else {
      _historyBuffer.add(sample);
      if (_historyBuffer.length > maxHistorySamples) {
        _historyBuffer.removeRange(
          0,
          _historyBuffer.length - maxHistorySamples,
        );
      }
    }
  }

  List<MetricSample> _mergeIncomingHistory(List<MetricSample> incoming) {
    if (incoming.length > 1) {
      // Compatibilidade com servidores CommandPC antigos que enviam o histórico completo.
      _replaceHistoryBuffer(incoming);
    } else if (incoming.length == 1) {
      _appendHistorySample(incoming.first);
    }
    return List<MetricSample>.unmodifiable(_historyBuffer);
  }

  void handleReceiveSystemStatsHistory(List<Object?>? arguments) {
    if (arguments == null || arguments.isEmpty) return;
    try {
      final raw = arguments[0];
      if (raw is! List) return;
      final incoming = raw
          .whereType<Map>()
          .map(
            (item) => MetricSample.fromJson(
              item is Map<String, dynamic>
                  ? item
                  : Map<String, dynamic>.from(item),
            ),
          )
          .toList();
      _replaceHistoryBuffer(incoming);
      _systemStats.value = _systemStats.value.withHistory(
        List<MetricSample>.unmodifiable(_historyBuffer),
      );
    } catch (e) {
      _logger.warning('Error parsing system stats history: $e');
    }
  }

  void handleReceiveSystemStats(List<Object?>? arguments) {
    if (arguments != null && arguments.isNotEmpty) {
      try {
        final raw = arguments[0];
        // SignalR parses JSON for us roughly, but we check type
        final data = raw as Map<String, dynamic>;
        final parsed = SystemStats.fromJson(data);
        final mergedHistory = _mergeIncomingHistory(parsed.history);
        recordSystemStats(parsed.withHistory(mergedHistory));
        _statsDebugState = _StatsDebugState.data;
        _lastStatsDebugPayload = raw;
      } catch (e) {
        _logger.warning('Error parsing stats: $e');
        _statsDebugState = _StatsDebugState.parseError;
        _lastStatsDebugPayload = e;
      }
    } else {
      _statsDebugState = _StatsDebugState.emptyArgs;
      _lastStatsDebugPayload = null;
    }
  }
}
