import 'package:command/core/core.dart';
import 'package:command/src/services/phone_companion_service.dart';
import 'package:command/src/services/phone_media_bridge_service.dart';
import 'package:command/src/services/signalr/signalr_phone_companion_bridge.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakePhoneMediaBridgeService extends PhoneMediaBridgeService {
  final List<String> sentCommands = [];

  @override
  bool get isSupported => true;

  @override
  Future<bool> sendMediaCommand(String command) async {
    sentCommands.add(command);
    return true;
  }

  @override
  Future<void> stop() async {}
}

void main() {
  group('SignalRPhoneCompanionBridge phone media bridge', () {
    test('updates phoneMediaState signal on ReceivePhoneMediaState', () {
      final mediaState = signal<PhoneMediaState?>(null);
      final bridge = SignalRPhoneCompanionBridge(
        phoneCompanion: PhoneCompanionService.instance,
        isPhoneRinging: signal<bool>(false),
        phoneBattery: signal<PhoneBatteryState?>(null),
        phoneMediaState: mediaState,
        phoneMediaBridge: _FakePhoneMediaBridgeService(),
        isHubConnected: () => true,
        invokeHub: (_, _) async {},
        isWeb: false,
      );

      bridge.handleReceivePhoneMediaState([
        {
          'deviceId': 'pixel-8',
          'appName': 'Spotify',
          'title': 'Midnight City',
          'artist': 'M83',
          'playing': true,
          'positionMs': 42000,
          'durationMs': 243000,
        },
      ]);

      expect(mediaState.value, isNotNull);
      expect(mediaState.value!.title, 'Midnight City');
      expect(mediaState.value!.artist, 'M83');
      expect(mediaState.value!.playing, isTrue);

      bridge.handleReceivePhoneMediaState([null]);
      expect(mediaState.value, isNull);
    });

    test('dispatches PhoneMediaCommand to native bridge', () async {
      final fakeNative = _FakePhoneMediaBridgeService();
      final bridge = SignalRPhoneCompanionBridge(
        phoneCompanion: PhoneCompanionService.instance,
        isPhoneRinging: signal<bool>(false),
        phoneBattery: signal<PhoneBatteryState?>(null),
        phoneMediaState: signal<PhoneMediaState?>(null),
        phoneMediaBridge: fakeNative,
        isHubConnected: () => true,
        invokeHub: (_, _) async {},
        isWeb: false,
      );

      await bridge.handlePhoneMediaCommand([
        {'command': 'play_pause'},
      ]);
      await bridge.handlePhoneMediaCommand([
        {'command': 'next'},
      ]);

      expect(fakeNative.sentCommands, ['play_pause', 'next']);
    });

    test(
      'reports phone media state to hub and deduplicates identical updates',
      () async {
        final calls = <(String, List<Object>)>[];
        final bridge = SignalRPhoneCompanionBridge(
          phoneCompanion: PhoneCompanionService.instance,
          isPhoneRinging: signal<bool>(false),
          phoneBattery: signal<PhoneBatteryState?>(null),
          phoneMediaState: signal<PhoneMediaState?>(null),
          phoneMediaBridge: _FakePhoneMediaBridgeService(),
          isHubConnected: () => true,
          invokeHub: (method, args) async => calls.add((method, args)),
          isWeb: false,
        );

        const snapshot = PhoneMediaState(
          appName: 'YouTube Music',
          title: 'Track 1',
          artist: 'Artist 1',
          playing: true,
        );

        await bridge.reportPhoneMediaState(snapshot);
        await bridge.reportPhoneMediaState(snapshot);

        expect(calls, hasLength(1));
        expect(calls.first.$1, 'ReportPhoneMediaState');
      },
    );
  });
}
