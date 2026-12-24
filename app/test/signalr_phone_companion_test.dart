import 'dart:async';

import 'package:command/src/services/phone_companion_service.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakePhoneCompanionService extends PhoneCompanionService {
  _FakePhoneCompanionService({this.initialBattery});

  final StreamController<PhoneBatteryState> batteryController =
      StreamController<PhoneBatteryState>.broadcast();
  PhoneBatteryState? initialBattery;
  int startRingCalls = 0;
  int stopRingCalls = 0;

  @override
  Stream<PhoneBatteryState> get batteryStream => batteryController.stream;

  @override
  Future<PhoneBatteryState?> getBattery() async => initialBattery;

  @override
  Future<void> startRing() async {
    startRingCalls++;
  }

  @override
  Future<void> stopRing() async {
    stopRingCalls++;
  }

  void simulateNativeRingState(bool isRinging) {
    onRingStateChanged?.call(isRinging);
  }

  Future<void> close() => batteryController.close();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SignalRService phone companion (battery & ring alarm)', () {
    test(
      'RingDevice dispatches native alarm and stopPhoneRing / native stop clear ringing state',
      () async {
        final fakeCompanion = _FakePhoneCompanionService();
        final service = SignalRService(phoneCompanion: fakeCompanion);

        expect(service.isPhoneRinging.value, isFalse);

        await service.handleRingDevice(null);
        expect(service.isPhoneRinging.value, isTrue);
        expect(fakeCompanion.startRingCalls, 1);

        await service.stopPhoneRing();
        expect(service.isPhoneRinging.value, isFalse);
        expect(fakeCompanion.stopRingCalls, 1);

        // External stop from Android notification Stop Alarm button or 60s timeout
        await service.handleRingDevice(null);
        expect(service.isPhoneRinging.value, isTrue);
        fakeCompanion.simulateNativeRingState(false);
        expect(service.isPhoneRinging.value, isFalse);

        await service.dispose();
        await fakeCompanion.close();
      },
    );

    test(
      'ReportPhoneBattery is deduplicated on battery stream changes and forced on connect/reconnect',
      () async {
        final fakeCompanion = _FakePhoneCompanionService(
          initialBattery: const PhoneBatteryState(
            percent: 72,
            isCharging: false,
          ),
        );
        var connected = true;
        final invocations = <(String, List<Object>)>[];

        final service = SignalRService(
          phoneCompanion: fakeCompanion,
          isConnectedOverride: () => connected,
          invokeOverride: (method, args) async {
            invocations.add((method, List<Object>.from(args)));
            return null;
          },
        );

        // Initial connect syncs current battery
        await service.syncPhoneBattery(force: true);
        expect(invocations.length, 1);
        expect(invocations[0].$1, 'ReportPhoneBattery');
        expect(invocations[0].$2, [72, false]);

        // Emitting identical battery state via EventChannel is deduplicated
        fakeCompanion.batteryController.add(
          const PhoneBatteryState(percent: 72, isCharging: false),
        );
        await Future<void>.delayed(Duration.zero);
        expect(invocations.length, 1);

        // Emitting changed charging state sends update
        fakeCompanion.batteryController.add(
          const PhoneBatteryState(percent: 72, isCharging: true),
        );
        await Future<void>.delayed(Duration.zero);
        expect(invocations.length, 2);
        expect(invocations[1].$2, [72, true]);

        // Duplicate again is suppressed
        fakeCompanion.batteryController.add(
          const PhoneBatteryState(percent: 72, isCharging: true),
        );
        await Future<void>.delayed(Duration.zero);
        expect(invocations.length, 2);

        // Emitting changed percent sends update
        fakeCompanion.batteryController.add(
          const PhoneBatteryState(percent: 73, isCharging: true),
        );
        await Future<void>.delayed(Duration.zero);
        expect(invocations.length, 3);
        expect(invocations[2].$2, [73, true]);

        // While disconnected, battery state is cached locally without invoking hub
        connected = false;
        fakeCompanion.batteryController.add(
          const PhoneBatteryState(percent: 75, isCharging: true),
        );
        await Future<void>.delayed(Duration.zero);
        expect(invocations.length, 3);
        expect(
          service.phoneBattery.value,
          const PhoneBatteryState(percent: 75, isCharging: true),
        );

        // Reconnect forces reporting the latest battery snapshot
        connected = true;
        await service.syncPhoneBattery(force: true);
        expect(invocations.length, 4);
        expect(invocations[3].$2, [75, true]);

        // Reconnecting again with unchanged battery still force-reports to the server
        await service.syncPhoneBattery(force: true);
        expect(invocations.length, 5);
        expect(invocations[4].$2, [75, true]);

        await service.dispose();
        await fakeCompanion.close();
      },
    );
  });
}
