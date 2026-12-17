import 'dart:collection';

import 'package:command/src/services/signalr_service.dart';
import 'package:flutter_test/flutter_test.dart';

class _ToStringSpyMap extends MapBase<String, dynamic> {
  _ToStringSpyMap(this._inner);

  final Map<String, dynamic> _inner;
  int toStringCalls = 0;

  @override
  dynamic operator [](Object? key) => _inner[key];

  @override
  void operator []=(String key, dynamic value) => _inner[key] = value;

  @override
  void clear() => _inner.clear();

  @override
  Iterable<String> get keys => _inner.keys;

  @override
  dynamic remove(Object? key) => _inner.remove(key);

  @override
  String toString() {
    toStringCalls++;
    return _inner.toString();
  }
}

void main() {
  group('SignalRService lazy lastDebugData', () {
    test('returns "No Data" before any ReceiveSystemStats event', () {
      final service = SignalRService();
      expect(service.lastDebugData, 'No Data');
    });

    test(
      'does not call toString() on incoming payload until lastDebugData is read',
      () {
        final service = SignalRService();
        final payloads = <_ToStringSpyMap>[];

        for (int i = 1; i <= 5; i++) {
          final spy = _ToStringSpyMap({
            'cpuUsage': 10.0 * i,
            'ramUsage': 45.0,
            'ramTotal': 16384.0,
            'ramAvailable': 9011.2,
            'gpuUsage': 22.0,
            'diskUsage': 55.0,
            'uptimeSeconds': 3600 + i,
          });
          payloads.add(spy);
          service.handleReceiveSystemStats([spy]);
        }

        // SystemStats and lastSeen must still update normally on every tick.
        expect(service.systemStats.value.cpuUsage, 50.0);
        expect(service.lastSeen.value, isNotNull);

        // None of the incoming payloads should have been stringified.
        for (final spy in payloads) {
          expect(spy.toStringCalls, 0);
        }

        // Reading lastDebugData formats only the latest payload on demand.
        final formatted = service.lastDebugData;
        expect(formatted, startsWith('Data: '));
        expect(formatted, contains('cpuUsage: 50.0'));
        expect(payloads.last.toStringCalls, 1);
        for (int i = 0; i < payloads.length - 1; i++) {
          expect(payloads[i].toStringCalls, 0);
        }
      },
    );

    test('surfaces parse errors accurately when payload has invalid type', () {
      final service = SignalRService();
      service.handleReceiveSystemStats(['not-a-map']);
      expect(service.lastDebugData, startsWith('Parse Error: '));
    });

    test('surfaces "Empty Args" for null or empty arguments', () {
      final service = SignalRService();

      service.handleReceiveSystemStats(null);
      expect(service.lastDebugData, 'Empty Args');

      service.handleReceiveSystemStats(const []);
      expect(service.lastDebugData, 'Empty Args');
    });
  });
}
