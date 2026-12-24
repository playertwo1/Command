import 'package:command/core/command_client/models/diagnostics_models.dart';
import 'package:command/core/command_client/models/json_parse_helpers.dart';
import 'package:command/core/command_client/models/power_models.dart';
import 'package:command/core/command_client/models/routine_models.dart';
import 'package:command/core/command_client/models/security_update_models.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('parseJsonDouble', () {
    test('parses int, double, and numeric strings', () {
      expect(parseJsonDouble(42), 42.0);
      expect(parseJsonDouble(-7), -7.0);
      expect(parseJsonDouble(3.14), 3.14);
      expect(parseJsonDouble(0), 0.0);
      expect(parseJsonDouble('12.5'), 12.5);
      expect(parseJsonDouble('-0.75'), -0.75);
      expect(parseJsonDouble('100'), 100.0);
    });

    test(
      'returns default fallback 0 for null, invalid strings, and unsupported types',
      () {
        expect(parseJsonDouble(null), 0.0);
        expect(parseJsonDouble(''), 0.0);
        expect(parseJsonDouble('not-a-number'), 0.0);
        expect(parseJsonDouble(true), 0.0);
        expect(parseJsonDouble(false), 0.0);
        expect(parseJsonDouble({'a': 1}), 0.0);
        expect(parseJsonDouble([1, 2]), 0.0);
      },
    );

    test('respects custom fallback values', () {
      expect(parseJsonDouble(null, fallback: 0), 0.0);
      expect(parseJsonDouble(null, fallback: 1), 1.0);
      expect(parseJsonDouble('invalid', fallback: 9), 9.0);
      expect(parseJsonDouble(true, fallback: 1.5), 1.5);
      expect(parseJsonDouble(2.5, fallback: 9), 2.5);
    });
  });

  group('parseJsonNullableDouble', () {
    test('parses int, double, and numeric strings', () {
      expect(parseJsonNullableDouble(42), 42.0);
      expect(parseJsonNullableDouble(65.4), 65.4);
      expect(parseJsonNullableDouble('72.8'), 72.8);
      expect(parseJsonNullableDouble('0'), 0.0);
    });

    test('returns null for null, invalid strings, and unsupported types', () {
      expect(parseJsonNullableDouble(null), isNull);
      expect(parseJsonNullableDouble(''), isNull);
      expect(parseJsonNullableDouble('abc'), isNull);
      expect(parseJsonNullableDouble(true), isNull);
      expect(parseJsonNullableDouble({'temp': 50}), isNull);
      expect(parseJsonNullableDouble([50]), isNull);
    });
  });

  group('parseJsonInt', () {
    test('parses int, double, and numeric strings', () {
      expect(parseJsonInt(42), 42);
      expect(parseJsonInt(-5), -5);
      expect(parseJsonInt(0), 0);
      expect(parseJsonInt(12.9), 12);
      expect(parseJsonInt(-3.7), -3);
      expect(parseJsonInt('99'), 99);
      expect(parseJsonInt('-14'), -14);
    });

    test(
      'returns default fallback 0 for null, invalid strings, and unsupported types',
      () {
        expect(parseJsonInt(null), 0);
        expect(parseJsonInt(''), 0);
        expect(parseJsonInt('12.5'), 0);
        expect(parseJsonInt('abc'), 0);
        expect(parseJsonInt(true), 0);
        expect(parseJsonInt(false), 0);
        expect(parseJsonInt({'port': 9}), 0);
        expect(parseJsonInt([9]), 0);
      },
    );

    test('respects custom fallback values 0, 1, and 9', () {
      expect(parseJsonInt(null, fallback: 0), 0);
      expect(parseJsonInt(null, fallback: 1), 1);
      expect(parseJsonInt('invalid', fallback: 1), 1);
      expect(parseJsonInt(false, fallback: 1), 1);
      expect(parseJsonInt(null, fallback: 9), 9);
      expect(parseJsonInt('invalid', fallback: 9), 9);
      expect(parseJsonInt({'wolPort': 7}, fallback: 9), 9);
      expect(parseJsonInt('7', fallback: 9), 7);
      expect(parseJsonInt(2, fallback: 1), 2);
    });
  });

  group('Model fromJson integration with shared numeric helpers', () {
    test(
      'preserves non-zero fallbacks for EncryptedBackupEnvelopeModel and NetworkWakeInfo',
      () {
        final envelope = EncryptedBackupEnvelopeModel.fromJson({
          'formatVersion': 'invalid',
          'createdAtUtc': '2026-01-01T00:00:00Z',
          'saltBase64': 'a',
          'nonceBase64': 'b',
          'tagBase64': 'c',
          'ciphertextBase64': 'd',
          'plaintextSha256': 'e',
        });
        expect(envelope.formatVersion, 1);

        final wakeInfo = NetworkWakeInfo.fromJson({
          'hostName': 'PC',
          'macAddress': 'AA:BB:CC:DD:EE:FF',
          'localIp': '192.168.1.10',
          'wolPort': null,
        });
        expect(wakeInfo.wolPort, 9);

        final wakeInfoCustomPort = NetworkWakeInfo.fromJson({
          'hostName': 'PC',
          'macAddress': 'AA:BB:CC:DD:EE:FF',
          'localIp': '192.168.1.10',
          'wolPort': '7',
        });
        expect(wakeInfoCustomPort.wolPort, 7);
      },
    );

    test('deserializes SignalR and REST numeric fields consistently', () {
      final stats = SystemStats.fromJson({
        'cpuUsage': '45.5',
        'ramUsage': 60,
        'uptimeSeconds': '3600',
        'cpuTempC': 'bad',
        'gpuTempC': 71,
        'history': [
          {'cpu': '10.5', 'ram': null, 'gpu': true, 'cpuTempC': '55.2'},
        ],
        'disks': [
          {
            'name': 'C:',
            'totalGB': '500.5',
            'availableGB': 120,
            'usagePercent': null,
          },
        ],
      });
      expect(stats.cpuUsage, 45.5);
      expect(stats.ramUsage, 60.0);
      expect(stats.uptimeSeconds, 3600);
      expect(stats.cpuTempC, isNull);
      expect(stats.gpuTempC, 71.0);
      expect(stats.history.single.cpu, 10.5);
      expect(stats.history.single.ram, 0.0);
      expect(stats.history.single.gpu, 0.0);
      expect(stats.history.single.cpuTempC, 55.2);
      expect(stats.disks.single.totalGb, 500.5);
      expect(stats.disks.single.availableGb, 120.0);
      expect(stats.disks.single.usagePercent, 0.0);

      final proc = TopProcessItem.fromJson({
        'pid': '1234',
        'name': 'chrome.exe',
        'memoryMB': '512.25',
        'cpuPercent': 'invalid',
      });
      expect(proc.pid, 1234);
      expect(proc.memoryMb, 512.25);
      expect(proc.cpuPercent, isNull);

      final stability = SystemStabilityModel.fromJson({
        'workingSetMb': '128.5',
        'handleCount': 250.9,
        'threadCount': 'bad',
        'bridgeUptimeSeconds': 90,
      });
      expect(stability.workingSetMb, 128.5);
      expect(stability.handleCount, 250);
      expect(stability.threadCount, 0);
      expect(stability.bridgeUptimeSeconds, 90.0);

      final restore = EncryptedBackupRestoreResultModel.fromJson({
        'success': true,
        'restoredRoutinesCount': '3',
        'restoredPermissionsCount': null,
      });
      expect(restore.restoredRoutinesCount, 3);
      expect(restore.restoredPermissionsCount, 0);

      final step = RoutineStepData.fromJson({
        'stepId': 's1',
        'actionType': 'app',
        'targetId': 't1',
        'delayMs': '250',
      });
      expect(step.delayMs, 250);

      final stepResult = RoutineStepResultData.fromJson({
        'stepId': 's1',
        'actionType': 'app',
        'targetId': 't1',
        'status': 'ok',
        'durationMs': 'bad',
      });
      expect(stepResult.durationMs, 0);
    });
  });
}
