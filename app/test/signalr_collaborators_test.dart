import 'dart:async';

import 'package:command/core/core.dart';
import 'package:command/src/services/mobile_notification_service.dart';
import 'package:command/src/services/phone_companion_service.dart';
import 'package:command/src/services/signalr/signalr_hub_event_binder.dart';
import 'package:command/src/services/signalr/signalr_phone_companion_bridge.dart';
import 'package:command/src/services/signalr/signalr_provider_state_registry.dart';
import 'package:command/src/services/signalr/signalr_share_push_bridge.dart';
import 'package:command/src/services/signalr/signalr_telemetry_store.dart';
import 'package:command/src/services/signalr/signalr_tuya_state_merger.dart';
import 'package:command/src/services/signalr/telemetry_models.dart';
import 'package:flutter_test/flutter_test.dart';

class _RecordingNotificationAdapter implements NotificationPlatformAdapter {
  final List<Map<String, dynamic>> shown = [];

  @override
  Future<void> initialize({
    required void Function(String? payload) onNotificationTap,
    required void Function(String actionId, String? payload)
    onNotificationAction,
  }) async {}

  @override
  Future<bool> requestPermission() async => true;

  @override
  Future<void> show({
    required int id,
    required String channelId,
    required String channelName,
    required String channelDescription,
    required String title,
    required String body,
    bool highImportance = false,
    String? payload,
    bool ongoing = false,
    bool silent = false,
    List<NotificationActionItem> actions = const [],
  }) async {
    shown.add({'id': id, 'title': title, 'body': body, 'payload': payload});
  }

  @override
  Future<void> cancel(int id) async {}
}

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
  Future<void> startRing() async => startRingCalls++;

  @override
  Future<void> stopRing() async => stopRingCalls++;

  Future<void> close() => batteryController.close();
}

Map<String, dynamic> _sampleJson(int secondOffset, {double? cpu}) {
  final ts = DateTime.utc(
    2026,
    10,
    17,
    19,
    0,
    0,
  ).add(Duration(seconds: secondOffset));
  return {
    'timestampUtc': ts.toIso8601String(),
    'cpu': cpu ?? secondOffset.toDouble(),
    'ram': 40.0,
    'gpu': 15.0,
    'cpuTempC': 60.0,
    'gpuTempC': 55.0,
  };
}

void main() {
  group('telemetry_models', () {
    test(
      'parses camelCase and PascalCase payloads and computes derived getters',
      () {
        final stats = SystemStats.fromJson({
          'CpuUsage': 37.5,
          'RamUsage': 0,
          'RamTotal': 16384,
          'RamAvailable': 4096,
          'NetUpKBps': 12.5,
          'NetDownKBps': 250.0,
          'GpuUsage': 22.0,
          'DiskUsage': 70.0,
          'DiskTotalGB': 1000.0,
          'DiskAvailableGB': 300.0,
          'UptimeSeconds': 90060, // 1d 1h 1m
          'CpuTempC': 62.5,
          'GpuTempC': 51.0,
          'BatteryPercent': '85',
          'IsCharging': 'true',
          'HasBattery': true,
          'History': [_sampleJson(1, cpu: 33.0)],
          'Disks': [
            {
              'Name': 'C:',
              'Label': 'Windows',
              'TotalGB': 1000.0,
              'AvailableGB': 300.0,
              'UsagePercent': 70.0,
            },
          ],
        });

        expect(stats.cpuUsage, 37.5);
        expect(stats.ramUsedPercent, 75.0);
        expect(stats.ramUsedGb, 12.0);
        expect(stats.ramTotalGb, 16.0);
        expect(stats.formattedUptime, '1d 1h 1m');
        expect(stats.batteryPercent, 85);
        expect(stats.isCharging, isTrue);
        expect(stats.hasBattery, isTrue);
        expect(stats.history.single.cpu, 33.0);
        expect(stats.disks.single.name, 'C:');
        expect(stats.disks.single.label, 'Windows');

        final cleared = stats.withHistory(const []);
        expect(cleared.history, isEmpty);
        expect(cleared.cpuUsage, 37.5);
        expect(cleared.disks.length, 1);
      },
    );

    test('formats uptime for zero, minutes, and hours', () {
      expect(SystemStats(uptimeSeconds: 0).formattedUptime, '0m');
      expect(SystemStats(uptimeSeconds: 180).formattedUptime, '3m');
      expect(SystemStats(uptimeSeconds: 7320).formattedUptime, '2h 2m');
    });
  });

  group('SignalRTelemetryStore', () {
    test('updates systemStats, lastStatsAt, then lastSeen in exact order', () {
      final systemStats = signal<SystemStats>(SystemStats());
      final lastStatsAt = signal<DateTime?>(null);
      final lastSeen = signal<DateTime?>(null);
      final store = SignalRTelemetryStore(
        systemStats: systemStats,
        lastStatsAt: lastStatsAt,
        lastSeen: lastSeen,
      );

      final order = <String>[];
      final d1 = effect(() {
        if (systemStats.value.cpuUsage > 0) order.add('systemStats');
      });
      final d2 = effect(() {
        if (lastStatsAt.value != null) order.add('lastStatsAt');
      });
      final d3 = effect(() {
        if (lastSeen.value != null) order.add('lastSeen');
      });
      addTearDown(() {
        d1();
        d2();
        d3();
      });

      final ts = DateTime.utc(2026, 12, 22, 12, 0, 0);
      store.recordSystemStats(SystemStats(cpuUsage: 42.0), collectedAt: ts);

      expect(order, ['systemStats', 'lastStatsAt', 'lastSeen']);
      expect(lastStatsAt.value, ts);
      expect(lastSeen.value, ts);
    });

    test(
      'caps ring buffer at 60, deduplicates UTC timestamps, and clears history',
      () {
        final systemStats = signal<SystemStats>(SystemStats());
        final store = SignalRTelemetryStore(
          systemStats: systemStats,
          lastStatsAt: signal<DateTime?>(null),
          lastSeen: signal<DateTime?>(null),
        );

        store.handleReceiveSystemStatsHistory([
          [for (int i = 1; i <= 65; i++) _sampleJson(i)],
        ]);
        expect(systemStats.value.history.length, 60);
        expect(systemStats.value.history.first.cpu, 6.0);
        expect(systemStats.value.history.last.cpu, 65.0);

        // Deduplicate same UTC timestamp represented in local offset
        store.handleReceiveSystemStats([
          {
            'cpuUsage': 99.0,
            'history': [_sampleJson(65, cpu: 99.0)],
          },
        ]);
        expect(systemStats.value.history.length, 60);
        expect(systemStats.value.history.last.cpu, 99.0);
        expect(store.lastDebugData, startsWith('Data: '));

        store.clearHistory();
        expect(systemStats.value.history, isEmpty);
      },
    );

    test('reports No Data, Empty Args, and Parse Error states', () {
      final store = SignalRTelemetryStore(
        systemStats: signal<SystemStats>(SystemStats()),
        lastStatsAt: signal<DateTime?>(null),
        lastSeen: signal<DateTime?>(null),
      );
      expect(store.lastDebugData, 'No Data');
      store.handleReceiveSystemStats(const []);
      expect(store.lastDebugData, 'Empty Args');
      store.handleReceiveSystemStats(['bad']);
      expect(store.lastDebugData, startsWith('Parse Error: '));
    });
  });

  group('SignalRSharePushBridge', () {
    test(
      'validates payloads, emits stream, notifies, acknowledges, and evicts after 200 ids',
      () async {
        final latest = signal<SharePushPayload?>(null);
        final acked = <String>[];
        final adapter = _RecordingNotificationAdapter();
        final notifications = MobileNotificationService(adapter: adapter);

        final bridge = SignalRSharePushBridge(
          latestSharePush: latest,
          acknowledgePush: (pushId) async {
            acked.add(pushId);
            if (pushId == 'push-fail-ack') {
              throw StateError('transient hub error');
            }
            return null;
          },
          isWeb: false,
        )..notificationService = notifications;

        final streamed = <SharePushPayload>[];
        final sub = bridge.stream.listen(streamed.add);
        addTearDown(sub.cancel);

        // Rejects invalid payloads
        bridge.handleReceiveSharePush(null);
        bridge.handleReceiveSharePush(['not-a-map']);
        bridge.handleReceiveSharePush([
          {'pushId': '', 'kind': 'url', 'url': 'https://a.com'},
        ]);
        bridge.handleReceiveSharePush([
          {'pushId': 'bad-url', 'kind': 'url', 'url': 'ftp://a.com'},
        ]);
        bridge.handleReceiveSharePush([
          {
            'pushId': 'bad-file',
            'kind': 'file',
            'fileName': 'a.txt',
            'token': '',
          },
        ]);
        bridge.handleReceiveSharePush([
          {'pushId': 'bad-kind', 'kind': 'unknown'},
        ]);
        expect(latest.value, isNull);
        expect(acked, isEmpty);

        // Accepts valid URL push and swallows ack errors cleanly
        bridge.handleReceiveSharePush([
          {
            'pushId': 'push-fail-ack',
            'kind': 'url',
            'url': 'https://example.com',
            'senderHost': 'PC',
          },
        ]);
        await Future<void>.delayed(Duration.zero);
        expect(latest.value?.pushId, 'push-fail-ack');
        expect(streamed.length, 1);
        expect(acked, ['push-fail-ack']);
        expect(notifications.dispatchedNotifications.length, 1);

        // Fill 200 more unique IDs so 'push-fail-ack' is evicted from the 200-entry FIFO set
        for (int i = 0; i < 200; i++) {
          bridge.handleReceiveSharePush([
            {
              'pushId': 'p-$i',
              'kind': 'url',
              'url': 'https://example.com/$i',
              'senderHost': 'PC',
            },
          ]);
        }
        await Future<void>.delayed(Duration.zero);
        expect(streamed.length, 201);

        // Re-sending 'push-fail-ack' after eviction is accepted again
        bridge.handleReceiveSharePush([
          {
            'pushId': 'push-fail-ack',
            'kind': 'url',
            'url': 'https://example.com',
            'senderHost': 'PC',
          },
        ]);
        await Future<void>.delayed(Duration.zero);
        expect(streamed.length, 202);
      },
    );

    test('skips native notification and hub ack on web', () async {
      final latest = signal<SharePushPayload?>(null);
      final acked = <String>[];
      final adapter = _RecordingNotificationAdapter();
      final notifications = MobileNotificationService(adapter: adapter);

      final bridge = SignalRSharePushBridge(
        latestSharePush: latest,
        acknowledgePush: (pushId) async {
          acked.add(pushId);
          return null;
        },
        isWeb: true,
      )..notificationService = notifications;

      bridge.handleReceiveSharePush([
        {
          'pushId': 'web-1',
          'kind': 'url',
          'url': 'https://example.com',
          'senderHost': 'PC',
        },
      ]);
      await Future<void>.delayed(Duration.zero);

      expect(latest.value?.pushId, 'web-1');
      expect(notifications.dispatchedNotifications, isEmpty);
      expect(acked, isEmpty);
    });
  });

  group('SignalRPhoneCompanionBridge', () {
    test(
      'handles ring lifecycle, deduplicated battery sync, and dispose cleanup',
      () async {
        final fakeCompanion = _FakePhoneCompanionService(
          initialBattery: const PhoneBatteryState(
            percent: 50,
            isCharging: false,
          ),
        );
        final isRinging = signal<bool>(false);
        final battery = signal<PhoneBatteryState?>(null);
        var connected = true;
        final calls = <(String, List<Object>)>[];

        final bridge = SignalRPhoneCompanionBridge(
          phoneCompanion: fakeCompanion,
          isPhoneRinging: isRinging,
          phoneBattery: battery,
          isHubConnected: () => connected,
          invokeHub: (m, a) async => calls.add((m, List<Object>.from(a))),
          isWeb: false,
        );

        await bridge.handleRingDevice(null);
        expect(isRinging.value, isTrue);
        expect(fakeCompanion.startRingCalls, 1);

        fakeCompanion.onRingStateChanged?.call(false);
        expect(isRinging.value, isFalse);

        await bridge.syncPhoneBattery(force: true);
        expect(calls.length, 1);
        expect(calls.last.$2, [50, false]);

        // Duplicate suppressed
        await bridge.handlePhoneBatteryUpdate(
          const PhoneBatteryState(percent: 50, isCharging: false),
        );
        expect(calls.length, 1);

        // Dispose cancels stream subscription and resets last-reported cache
        await bridge.dispose();
        fakeCompanion.batteryController.add(
          const PhoneBatteryState(percent: 90, isCharging: true),
        );
        await Future<void>.delayed(Duration.zero);
        expect(calls.length, 1);

        // Same battery state after dispose is no longer deduplicated
        await bridge.handlePhoneBatteryUpdate(
          const PhoneBatteryState(percent: 50, isCharging: false),
        );
        expect(calls.length, 2);

        // Disconnected caches locally without invoking hub
        connected = false;
        await bridge.handlePhoneBatteryUpdate(
          const PhoneBatteryState(percent: 45, isCharging: false),
        );
        expect(calls.length, 2);
        expect(battery.value?.percent, 45);

        await fakeCompanion.close();
      },
    );
  });

  group('SignalRTuyaStateMerger', () {
    test(
      'merges snapshot, button phases, and MQTT device status deltas immutably',
      () {
        final tuyaState = signal<Map<String, dynamic>>({
          'paired': false,
          'devices': [],
        });
        final merger = SignalRTuyaStateMerger(tuyaState: tuyaState);

        merger.handleReceiveTuyaState([
          {
            'paired': true,
            'devices': [
              {
                'id': 'd1',
                'status': {'switch_led': false, 'bright_value_v2': 100},
              },
            ],
          },
        ]);
        expect(tuyaState.value['paired'], isTrue);

        final beforeDevice = tuyaState.value;
        merger.handleReceiveTuyaDeviceState([
          {
            'deviceId': 'd1',
            'status': {'switch_led': true},
          },
        ]);
        expect(identical(beforeDevice, tuyaState.value), isFalse);
        final devices = tuyaState.value['devices'] as List;
        final status = (devices.first as Map)['status'] as Map;
        expect(status['switch_led'], isTrue);
        expect(status['bright_value_v2'], 100);

        // Unknown device is ignored without replacing snapshot
        final beforeUnknown = tuyaState.value;
        merger.applyDeviceState({
          'deviceId': 'unknown',
          'status': {'switch_led': false},
        });
        expect(identical(beforeUnknown, tuyaState.value), isTrue);

        // Button phase merge
        merger.handleReceiveTuyaButtonState([
          {'deviceId': 'd1', 'code': 'switch_led', 'phase': 'confirmed'},
        ]);
        final buttons = tuyaState.value['buttons'] as Map;
        expect((buttons['d1/switch_led'] as Map)['phase'], 'confirmed');
      },
    );
  });

  group('SignalRProviderStateRegistry', () {
    test(
      'tracks default events, skips dedicated events, seeds _receivedAt, and routes stateOf',
      () {
        final actionStates = signal<Map<String, Map<String, dynamic>>>({});
        final obsState = signal<Map<String, dynamic>>({'connected': true});
        final discordState = signal<Map<String, dynamic>>({'mute': true});
        final tuyaState = signal<Map<String, dynamic>>({'paired': true});
        final registered = <String, void Function(List<Object?>?)>{};

        final registry = SignalRProviderStateRegistry(
          actionStates: actionStates,
          obsState: obsState,
          discordState: discordState,
          tuyaState: tuyaState,
          registerEvent: (event, handler) => registered[event] = handler,
          nowMs: () => 1700000000000,
        );

        registry.bindAll((event, handler) => registered[event] = handler);
        expect(
          registered.keys,
          containsAll([
            'ReceiveButtonToggles',
            'ReceiveInfoState',
            'ReceiveNowPlaying',
          ]),
        );

        // Dedicated events are never registered on the generic loop
        registry.listenState('ReceiveObsState');
        registry.listenState('ReceiveDiscordState');
        registry.listenState('ReceiveTuyaState');
        expect(registered.containsKey('ReceiveObsState'), isFalse);

        // Custom event is registered once (idempotent)
        var customCount = 0;
        final registry2 = SignalRProviderStateRegistry(
          actionStates: actionStates,
          obsState: obsState,
          discordState: discordState,
          tuyaState: tuyaState,
          registerEvent: (event, handler) {
            if (event == 'ReceiveTimerState') customCount++;
            registered[event] = handler;
          },
          nowMs: () => 1700000000000,
        );
        registry2.listenState('ReceiveTimerState');
        registry2.listenState('ReceiveTimerState');
        expect(customCount, 1);

        // Handler populates actionStates with _receivedAt
        registered['ReceiveTimerState']!([
          {'running': true, 'seconds': 30},
        ]);
        expect(registry2.stateOf('ReceiveTimerState'), {
          'running': true,
          'seconds': 30,
          '_receivedAt': 1700000000000,
        });

        // stateOf routes dedicated events and defaults missing events to {}
        expect(registry2.stateOf('ReceiveObsState'), {'connected': true});
        expect(registry2.stateOf('ReceiveDiscordState'), {'mute': true});
        expect(registry2.stateOf('ReceiveTuyaState'), {'paired': true});
        expect(registry2.stateOf('NonExistentEvent'), isEmpty);
      },
    );
  });

  group('SignalRHubEventBinder', () {
    test(
      'registers all 18 explicit hub events plus default state events and dispatches updates',
      () async {
        final volumeUpdates = signal<Map<String, dynamic>>({});
        final mediaStateUpdates = signal<Map<String, dynamic>?>(null);
        final callAudioState = signal<CallAudioPolicyState?>(null);
        final deckUpdated = signal<int>(0);
        final muteStates = signal<Map<String, bool>>({});
        final discordState = signal<Map<String, dynamic>>({});
        final deckLayout = signal<Map<String, int>>({'rows': 3, 'columns': 5});
        final mediaPlaying = signal<bool>(false);
        final obsState = signal<Map<String, dynamic>>({});
        final tuyaState = signal<Map<String, dynamic>>({
          'paired': false,
          'devices': [],
        });
        final autoProfile = signal<Map<String, dynamic>>({});
        final actionStates = signal<Map<String, Map<String, dynamic>>>({});

        final tuyaMerger = SignalRTuyaStateMerger(tuyaState: tuyaState);
        final handlers = <String, void Function(List<Object?>?)>{};
        final registry = SignalRProviderStateRegistry(
          actionStates: actionStates,
          obsState: obsState,
          discordState: discordState,
          tuyaState: tuyaState,
          registerEvent: (e, h) => handlers[e] = h,
        );

        var statsCalls = 0;
        var historyCalls = 0;
        var ringCalls = 0;
        var sharePushCalls = 0;
        var clipboardUpdateCalls = 0;

        final binder = SignalRHubEventBinder(
          onReceiveSystemStats: (_) => statsCalls++,
          onReceiveSystemStatsHistory: (_) => historyCalls++,
          volumeUpdates: volumeUpdates,
          mediaStateUpdates: mediaStateUpdates,
          callAudioState: callAudioState,
          deckUpdated: deckUpdated,
          muteStates: muteStates,
          discordState: discordState,
          deckLayout: deckLayout,
          mediaPlaying: mediaPlaying,
          obsState: obsState,
          tuyaStateMerger: tuyaMerger,
          providerStateRegistry: registry,
          autoProfile: autoProfile,
          onRingDevice: (_) async => ringCalls++,
          onReceiveSharePush: (_) => sharePushCalls++,
          onReceiveClipboardUpdate: (_) async {
            clipboardUpdateCalls++;
            return true;
          },
          nowMs: () => 1000,
        );

        binder.bind((event, handler) => handlers[event] = handler);

        const expectedExplicitEvents = [
          'ReceiveSystemStats',
          'ReceiveSystemStatsHistory',
          'ReceiveVolumeChange',
          'ReceiveMediaState',
          'ReceiveCallAudioState',
          'ReceiveDeckUpdate',
          'ReceiveMuteState',
          'ReceiveDiscordState',
          'ReceiveLayoutUpdate',
          'ReceiveMediaStatus',
          'ReceiveObsState',
          'ReceiveTuyaState',
          'ReceiveTuyaButtonState',
          'ReceiveTuyaDeviceState',
          'ReceiveAutoProfile',
          'RingDevice',
          'ReceiveSharePush',
          'ReceiveClipboardUpdate',
        ];
        for (final event in expectedExplicitEvents) {
          expect(
            handlers.containsKey(event),
            isTrue,
            reason: 'Missing handler for $event',
          );
        }
        expect(handlers.containsKey('ReceiveButtonToggles'), isTrue);
        expect(handlers.containsKey('ReceiveInfoState'), isTrue);
        expect(handlers.containsKey('ReceiveNowPlaying'), isTrue);

        // Verify monotonic timestamp on rapid ReceiveVolumeChange updates
        handlers['ReceiveVolumeChange']!([
          {
            'deviceId': 'spk-1',
            'type': 'volume',
            'data': {'level': 50},
          },
        ]);
        handlers['ReceiveVolumeChange']!([
          {
            'deviceId': 'spk-1',
            'type': 'volume',
            'data': {'level': 55},
          },
        ]);
        expect(volumeUpdates.value['spk-1']['timestamp'], 1001);
        expect(volumeUpdates.value['spk-1']['data']['level'], 55);

        handlers['ReceiveMediaState']!([
          {'sessionId': 'spotify', 'title': 'Song'},
        ]);
        expect(mediaStateUpdates.value?['sessionId'], 'spotify');

        handlers['ReceiveCallAudioState']!([
          {'active': true, 'mode': 'mute'},
        ]);
        expect(callAudioState.value, isNotNull);

        handlers['ReceiveDeckUpdate']!(null);
        expect(deckUpdated.value, 1);

        handlers['ReceiveMuteState']!([
          {'processName': 'chrome.exe', 'muted': true},
        ]);
        expect(muteStates.value['chrome.exe'], isTrue);

        handlers['ReceiveDiscordState']!([
          {'connected': true, 'mute': true, 'deaf': false},
        ]);
        expect(discordState.value['mute'], isTrue);

        handlers['ReceiveLayoutUpdate']!([
          {'rows': 4, 'columns': 6},
        ]);
        expect(deckLayout.value, {'rows': 4, 'columns': 6});

        handlers['ReceiveMediaStatus']!([
          {'playing': true},
        ]);
        expect(mediaPlaying.value, isTrue);

        handlers['ReceiveObsState']!([
          {'connected': true, 'recording': true},
        ]);
        expect(obsState.value['recording'], isTrue);

        handlers['ReceiveAutoProfile']!([
          {'profileId': 'p1', 'app': 'code.exe'},
        ]);
        expect(autoProfile.value['profileId'], 'p1');

        handlers['ReceiveSystemStats']!(const []);
        handlers['ReceiveSystemStatsHistory']!(const []);
        handlers['RingDevice']!(null);
        handlers['ReceiveSharePush']!(const []);
        handlers['ReceiveClipboardUpdate']!(const []);
        await Future<void>.delayed(Duration.zero);

        expect(statsCalls, 1);
        expect(historyCalls, 1);
        expect(ringCalls, 1);
        expect(sharePushCalls, 1);
        expect(clipboardUpdateCalls, 1);
      },
    );
  });
}
