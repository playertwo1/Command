import 'package:command/src/services/signalr_service.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _sampleJson(
  int secondOffset, {
  double? cpu,
  double ram = 50.0,
  double gpu = 12.0,
  double? cpuTempC = 58.0,
  double? gpuTempC = 52.0,
}) {
  final ts = DateTime.utc(2026, 10, 17, 19, 0, 0).add(
    Duration(seconds: secondOffset),
  );
  return {
    'timestampUtc': ts.toIso8601String(),
    'cpu': cpu ?? secondOffset.toDouble(),
    'ram': ram,
    'gpu': gpu,
    'cpuTempC': cpuTempC,
    'gpuTempC': gpuTempC,
  };
}

Map<String, dynamic> _statsPayload({
  double cpuUsage = 25.0,
  double ramUsage = 50.0,
  int uptimeSeconds = 3600,
  List<Map<String, dynamic>>? history,
}) {
  return {
    'cpuUsage': cpuUsage,
    'ramUsage': ramUsage,
    'ramTotal': 16384.0,
    'ramAvailable': 8192.0,
    'netUpKBps': 12.5,
    'netDownKBps': 140.0,
    'gpuUsage': 12.0,
    'diskUsage': 64.5,
    'diskTotalGB': 500.0,
    'diskAvailableGB': 177.5,
    'uptimeSeconds': uptimeSeconds,
    'cpuTempC': 58.0,
    'gpuTempC': 52.0,
    'hasBattery': false,
    'disks': [
      {
        'name': 'C:',
        'label': 'System',
        'totalGB': 500.0,
        'availableGB': 177.5,
        'usagePercent': 64.5,
      },
    ],
    if (history != null) 'history': history,
  };
}

void main() {
  group('SignalRService telemetry history buffer', () {
    test(
      'hydrates up to 60 samples from connect snapshot and appends 1 Hz deltas with 60-entry FIFO cap',
      () {
        final service = SignalRService();

        // Connect snapshot with 60 samples (t=1..60)
        final snapshot = [for (int i = 1; i <= 60; i++) _sampleJson(i)];
        service.handleReceiveSystemStatsHistory([snapshot]);

        expect(service.systemStats.value.history.length, 60);
        expect(service.systemStats.value.history.first.cpu, 1.0);
        expect(service.systemStats.value.history.last.cpu, 60.0);

        // Two 1 Hz single-sample delta ticks (t=61, t=62)
        service.handleReceiveSystemStats([
          _statsPayload(cpuUsage: 61.0, history: [_sampleJson(61)]),
        ]);
        expect(service.systemStats.value.cpuUsage, 61.0);
        expect(service.systemStats.value.history.length, 60);
        expect(service.systemStats.value.history.first.cpu, 2.0);
        expect(service.systemStats.value.history.last.cpu, 61.0);

        service.handleReceiveSystemStats([
          _statsPayload(cpuUsage: 62.0, history: [_sampleJson(62)]),
        ]);
        expect(service.systemStats.value.cpuUsage, 62.0);
        expect(service.systemStats.value.history.length, 60);
        expect(service.systemStats.value.history.first.cpu, 3.0);
        expect(service.systemStats.value.history.last.cpu, 62.0);
      },
    );

    test(
      'deduplicates racing timestamps between connect snapshot and 1 Hz ticks',
      () {
        final service = SignalRService();

        // Snapshot arrives with t=1..60
        final snapshot = [for (int i = 1; i <= 60; i++) _sampleJson(i)];
        service.handleReceiveSystemStatsHistory([snapshot]);

        // Tick races with same timestamp t=60
        service.handleReceiveSystemStats([
          _statsPayload(
            cpuUsage: 60.5,
            history: [_sampleJson(60, cpu: 60.5)],
          ),
        ]);

        expect(service.systemStats.value.history.length, 60);
        expect(service.systemStats.value.history.first.cpu, 1.0);
        expect(service.systemStats.value.history.last.cpu, 60.5);

        // Now test reverse race: tick t=60 arrives before snapshot t=1..60
        final service2 = SignalRService();
        service2.handleReceiveSystemStats([
          _statsPayload(cpuUsage: 60.0, history: [_sampleJson(60)]),
        ]);
        expect(service2.systemStats.value.history.length, 1);

        service2.handleReceiveSystemStatsHistory([snapshot]);
        expect(service2.systemStats.value.history.length, 60);
        expect(service2.systemStats.value.history.first.cpu, 1.0);
        expect(service2.systemStats.value.history.last.cpu, 60.0);
      },
    );

    test('replaces stale history buffer on reconnect snapshot', () {
      final service = SignalRService();

      // Old session samples t=1..10
      service.handleReceiveSystemStatsHistory([
        [for (int i = 1; i <= 10; i++) _sampleJson(i)],
      ]);
      expect(service.systemStats.value.history.length, 10);

      // Reconnect after gap: server sends fresh snapshot t=101..160
      service.handleReceiveSystemStatsHistory([
        [for (int i = 101; i <= 160; i++) _sampleJson(i)],
      ]);
      expect(service.systemStats.value.history.length, 60);
      expect(service.systemStats.value.history.first.cpu, 101.0);
      expect(service.systemStats.value.history.last.cpu, 160.0);
    });

    test('clears stale history buffer on updateUrl', () async {
      final service = SignalRService();
      service.handleReceiveSystemStatsHistory([
        [for (int i = 1; i <= 30; i++) _sampleJson(i)],
      ]);
      expect(service.systemStats.value.history.length, 30);

      // Switching PC / updating URL clears stale history immediately.
      await service.updateUrl('');
      expect(service.systemStats.value.history, isEmpty);

      // Next single-sample tick starts cleanly from 1 sample, not 31.
      service.handleReceiveSystemStats([
        _statsPayload(cpuUsage: 42.0, history: [_sampleJson(500, cpu: 42.0)]),
      ]);
      expect(service.systemStats.value.history.length, 1);
      expect(service.systemStats.value.history.single.cpu, 42.0);
    });

    test(
      'remains backward compatible with legacy server sending full 60-sample history array',
      () {
        final service = SignalRService();
        final fullLegacyHistory = [
          for (int i = 1; i <= 60; i++) _sampleJson(i),
        ];

        service.handleReceiveSystemStats([
          _statsPayload(cpuUsage: 60.0, history: fullLegacyHistory),
        ]);

        expect(service.systemStats.value.history.length, 60);
        expect(service.systemStats.value.history.first.cpu, 1.0);
        expect(service.systemStats.value.history.last.cpu, 60.0);

        // Next legacy tick shifts the window by 1
        final nextLegacyHistory = [
          for (int i = 2; i <= 61; i++) _sampleJson(i),
        ];
        service.handleReceiveSystemStats([
          _statsPayload(cpuUsage: 61.0, history: nextLegacyHistory),
        ]);

        expect(service.systemStats.value.history.length, 60);
        expect(service.systemStats.value.history.first.cpu, 2.0);
        expect(service.systemStats.value.history.last.cpu, 61.0);
      },
    );
  });
}
