import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/home/home_controller.dart';
import 'package:command/src/home/home_page.dart';
import 'package:command/src/home/pc_overview_controller.dart';
import 'package:command/src/services/hardware_volume_service.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _TrackingSignalRService extends SignalRService {
  @override
  Future<void> updateUrl(
    String newBaseUrl, {
    String? apiKey,
    String? bearerToken,
    String? certificatePin,
  }) async {
    currentUrl.value = newBaseUrl;
    connectionStatus.value = 'Connected';
  }
}

class _RecordedOutputCall {
  _RecordedOutputCall(this.id, this.volume);

  final String id;
  final int? volume;
}

class _FakeVolumeClient extends CommandClient {
  _FakeVolumeClient() : super(baseUrl: 'http://127.0.0.1:4787');

  final Map<String, MixerMaster> _outputs = {};
  final List<_RecordedOutputCall> outputCalls = [];
  String? defaultOutputId;

  void seedOutput(MixerMaster master) {
    if (master.id != null) {
      _outputs[master.id!] = master;
    }
  }

  @override
  Future<List<MixerEntity>> getOutputs() async => _outputs.values
      .map(
        (m) => MixerEntity(
          device: m,
          config: MixerConfig(enabled: true),
          id: m.id,
          volume: m.volume,
          mute: m.mute,
        ),
      )
      .toList();

  @override
  Future<List<MixerEntity>> getInputs() async => const [];

  @override
  Future<Map<String, String?>> getDefaultDevices() async => {
    'defaultOutput': defaultOutputId,
    'defaultInput': null,
  };

  @override
  Future<List<MediaSession>> getMediaSessions({
    bool includeThumbnails = true,
  }) async => const [];

  @override
  Future<List<CommandJob>> getJobs({String? deviceId, int limit = 20}) async =>
      const [];

  @override
  Future<List<TransferItem>> listOutboundTransfers({String? deviceId}) async =>
      const [];

  @override
  Future<TopProcessesData> getTopProcesses({int count = 5}) async =>
      const TopProcessesData(byMemory: [], byCpu: []);

  @override
  Future<PingResult> ping() async => PingResult(
    status: 'ok',
    hostName: 'TEST-PC',
    latencyMs: 12,
    serverTimeUtc: DateTime.utc(2026, 12, 21),
  );

  @override
  Future<Map<String, int>> getLayout() async => const {'rows': 3, 'columns': 4};

  @override
  Future<void> saveLayout(int rows, int columns) async {}

  @override
  Future<List<DeckProfile>> getProfiles() async => const [];

  @override
  Future<MixerMaster> setOutput(String id, MixerData data) async {
    outputCalls.add(_RecordedOutputCall(id, data.volume));
    final current =
        _outputs[id] ?? MixerMaster(id: id, title: id, volume: 0, mute: false);
    final updated = MixerMaster(
      id: current.id,
      title: current.title,
      description: current.description,
      volume: data.volume ?? current.volume,
      icon: current.icon,
      mute: data.mute ?? current.mute,
      channels: current.channels,
    );
    _outputs[id] = updated;
    return updated;
  }
}

MixerEntity _outputEntity(String id, String title, {required int volume}) {
  return MixerEntity(
    device: MixerMaster(id: id, title: title, volume: volume, mute: false),
    config: MixerConfig(enabled: true),
    id: id,
    volume: volume,
    mute: false,
  );
}

Future<void> _sendNativeVolumeKey(
  MethodChannel channel,
  String direction,
) async {
  const codec = StandardMethodCodec();
  final message = codec.encodeMethodCall(MethodCall('onVolumeKey', direction));
  await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .handlePlatformMessage(channel.name, message, (_) {});
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('HomeController.stepDefaultOutputVolume', () {
    late _FakeVolumeClient client;
    late SignalRService signalR;
    late HomeController controller;

    setUp(() async {
      if (GetIt.I.isRegistered<CommandClient>()) {
        await GetIt.I.unregister<CommandClient>();
      }
      if (GetIt.I.isRegistered<SignalRService>()) {
        await GetIt.I.unregister<SignalRService>();
      }
      client = _FakeVolumeClient();
      signalR = _TrackingSignalRService();
      GetIt.I.registerSingleton<CommandClient>(client);
      GetIt.I.registerSingleton<SignalRService>(signalR);
      controller = HomeController(client: client, signalR: signalR);
    });

    tearDown(() async {
      controller.dispose();
      await signalR.dispose();
      if (GetIt.I.isRegistered<CommandClient>()) {
        await GetIt.I.unregister<CommandClient>();
      }
      if (GetIt.I.isRegistered<SignalRService>()) {
        await GetIt.I.unregister<SignalRService>();
      }
    });

    test(
      'steps the default output by +5 and -5 using defaultOutputId',
      () async {
        final first = _outputEntity('out-1', 'Monitor', volume: 20);
        final second = _outputEntity('out-2', 'Headset', volume: 50);
        controller.outputs.value = [first, second];
        controller.defaultOutputId.value = 'out-2';
        client.seedOutput(first.device);
        client.seedOutput(second.device);

        await controller.stepDefaultOutputVolume(5);
        expect(client.outputCalls, hasLength(1));
        expect(client.outputCalls.last.id, 'out-2');
        expect(client.outputCalls.last.volume, 55);
        expect(controller.outputs.value[1].volume, 55);

        await controller.stepDefaultOutputVolume(-5);
        expect(client.outputCalls, hasLength(2));
        expect(client.outputCalls.last.id, 'out-2');
        expect(client.outputCalls.last.volume, 50);
        expect(controller.outputs.value[1].volume, 50);
      },
    );

    test(
      'falls back to first output when defaultOutputId is null or unknown',
      () async {
        final first = _outputEntity('out-1', 'Speakers', volume: 40);
        final second = _outputEntity('out-2', 'Headset', volume: 60);
        controller.outputs.value = [first, second];
        client.seedOutput(first.device);
        client.seedOutput(second.device);

        controller.defaultOutputId.value = null;
        await controller.stepDefaultOutputVolume(5);
        expect(client.outputCalls.last.id, 'out-1');
        expect(client.outputCalls.last.volume, 45);

        controller.defaultOutputId.value = 'missing-id';
        await controller.stepDefaultOutputVolume(-5);
        expect(client.outputCalls.last.id, 'out-1');
        expect(client.outputCalls.last.volume, 40);
      },
    );

    test(
      'clamps at 0 and 100 and skips network calls when already at bounds',
      () async {
        final speaker = _outputEntity('out-1', 'Speakers', volume: 98);
        controller.outputs.value = [speaker];
        controller.defaultOutputId.value = 'out-1';
        client.seedOutput(speaker.device);

        await controller.stepDefaultOutputVolume(5);
        expect(client.outputCalls, hasLength(1));
        expect(client.outputCalls.last.volume, 100);
        expect(controller.outputs.value.single.volume, 100);

        // Already at 100: no network call.
        await controller.stepDefaultOutputVolume(5);
        expect(client.outputCalls, hasLength(1));

        // Move near lower bound and clamp at 0.
        await controller.setVolume('out-1', 3);
        expect(client.outputCalls, hasLength(2));

        await controller.stepDefaultOutputVolume(-5);
        expect(client.outputCalls, hasLength(3));
        expect(client.outputCalls.last.volume, 0);
        expect(controller.outputs.value.single.volume, 0);

        // Already at 0: no network call.
        await controller.stepDefaultOutputVolume(-5);
        expect(client.outputCalls, hasLength(3));
      },
    );

    test('is a no-op when outputs list is empty', () async {
      controller.outputs.value = const [];
      controller.defaultOutputId.value = 'out-1';

      await controller.stepDefaultOutputVolume(5);
      await controller.stepDefaultOutputVolume(-5);

      expect(client.outputCalls, isEmpty);
    });
  });

  group('HardwareVolumeService', () {
    const channel = MethodChannel('command/hardware_volume_test');
    final recordedCalls = <MethodCall>[];

    setUp(() {
      recordedCalls.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            recordedCalls.add(call);
            return null;
          });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test(
      'toggles interception and dispatches up/down callbacks when supported',
      () async {
        final service = HardwareVolumeService(
          channel: channel,
          supportedPlatform: true,
        );
        final received = <String>[];
        service.setVolumeKeyHandler(received.add);

        await service.setInterceptEnabled(true);
        await _sendNativeVolumeKey(channel, 'up');
        await _sendNativeVolumeKey(channel, 'down');
        await _sendNativeVolumeKey(channel, 'ignored');
        await service.setInterceptEnabled(false);

        expect(received, ['up', 'down']);
        expect(recordedCalls, hasLength(2));
        expect(recordedCalls[0].method, 'setVolumeKeyIntercept');
        expect(recordedCalls[0].arguments, {'enabled': true});
        expect(recordedCalls[1].method, 'setVolumeKeyIntercept');
        expect(recordedCalls[1].arguments, {'enabled': false});

        service.setVolumeKeyHandler(null);
      },
    );

    test('no-ops on unsupported platforms', () async {
      final service = HardwareVolumeService(
        channel: channel,
        supportedPlatform: false,
      );
      final received = <String>[];
      service.setVolumeKeyHandler(received.add);

      await service.setInterceptEnabled(true);
      await _sendNativeVolumeKey(channel, 'up');

      expect(recordedCalls, isEmpty);
      expect(received, isEmpty);
    });

    test('swallows MissingPluginException and PlatformException', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            throw MissingPluginException();
          });
      final service = HardwareVolumeService(
        channel: channel,
        supportedPlatform: true,
      );
      await expectLater(service.setInterceptEnabled(true), completes);

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            throw PlatformException(code: 'ERR');
          });
      await expectLater(service.setInterceptEnabled(false), completes);
    });
  });

  group('HomePage hardware volume interception lifecycle', () {
    const channel = MethodChannel(HardwareVolumeService.channelName);
    final interceptToggles = <bool>[];

    setUp(() {
      interceptToggles.clear();
      SharedPreferences.setMockInitialValues({
        'pcs':
            '[{"id":"pc1","name":"Desktop Principal","ip":"192.168.1.42","port":"4787","apiKey":"k1"}]',
        'pc_current': 'pc1',
      });
      PcStore.currentId = 'pc1';
      ThemeController.instance.deckOnly.value = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'setVolumeKeyIntercept') {
              final args = call.arguments as Map<dynamic, dynamic>?;
              interceptToggles.add(args?['enabled'] == true);
            }
            return null;
          });
    });

    tearDown(() {
      ThemeController.instance.deckOnly.value = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    testWidgets(
      'enables interception only on Audio tab, routes keys, and disables on tab change, deckOnly, pause, and dispose',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2400);
        tester.view.devicePixelRatio = 2.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final signalR = _TrackingSignalRService()
          ..connectionStatus.value = 'Connected';
        final client = _FakeVolumeClient()..defaultOutputId = 'spk-1';
        client.seedOutput(
          MixerMaster(id: 'spk-1', title: 'Speakers', volume: 50, mute: false),
        );

        if (GetIt.I.isRegistered<CommandClient>()) {
          await GetIt.I.unregister<CommandClient>();
        }
        if (GetIt.I.isRegistered<SignalRService>()) {
          await GetIt.I.unregister<SignalRService>();
        }
        GetIt.I.registerSingleton<CommandClient>(client);
        GetIt.I.registerSingleton<SignalRService>(signalR);
        addTearDown(() async {
          await signalR.dispose();
          if (GetIt.I.isRegistered<CommandClient>()) {
            await GetIt.I.unregister<CommandClient>();
          }
          if (GetIt.I.isRegistered<SignalRService>()) {
            await GetIt.I.unregister<SignalRService>();
          }
        });

        final controller = HomeController(client: client, signalR: signalR);
        addTearDown(controller.dispose);
        await controller.fetchOutputs();
        final overview = PcOverviewController(
          signalRServiceOverride: signalR,
          clientOverride: client,
        );
        addTearDown(overview.dispose);
        final volumeService = HardwareVolumeService(
          channel: channel,
          supportedPlatform: true,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
            home: HomePage(
              controller: controller,
              overviewController: overview,
              signalRService: signalR,
              client: client,
              hardwareVolumeService: volumeService,
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        // Starts on tab 0 (Status): interception must not be enabled.
        expect(interceptToggles, isEmpty);

        // Switch to Audio tab (index 3).
        final navBar = find.byType(BottomNavigationBar);
        await tester.tap(
          find.descendant(of: navBar, matching: find.text('Áudio')),
        );
        await tester.pumpAndSettle();
        expect(interceptToggles, isNotEmpty);
        expect(interceptToggles.last, isTrue);

        // Press Volume Up and Volume Down: should step default PC output by +5 / -5.
        await _sendNativeVolumeKey(channel, 'up');
        await tester.pump();
        expect(client.outputCalls, hasLength(1));
        expect(client.outputCalls.last.id, 'spk-1');
        expect(client.outputCalls.last.volume, 55);

        await _sendNativeVolumeKey(channel, 'down');
        await tester.pump();
        expect(client.outputCalls, hasLength(2));
        expect(client.outputCalls.last.volume, 50);

        // Toggle deckOnly on -> disables interception; off -> re-enables.
        interceptToggles.clear();
        ThemeController.instance.deckOnly.value = true;
        await tester.pump();
        expect(interceptToggles, [false]);

        ThemeController.instance.deckOnly.value = false;
        await tester.pump();
        expect(interceptToggles, [false, true]);

        // App paused -> disables interception; resumed -> re-enables.
        interceptToggles.clear();
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await tester.pump();
        expect(interceptToggles, [false]);

        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump();
        expect(interceptToggles, [false, true]);

        // Push a nested route on top of HomePage -> disables interception; pop -> re-enables.
        interceptToggles.clear();
        final navigator = tester.state<NavigatorState>(find.byType(Navigator));
        navigator.push<void>(
          MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: Text('Nested')),
          ),
        );
        await tester.pumpAndSettle();
        expect(interceptToggles, [false]);

        navigator.pop();
        await tester.pumpAndSettle();
        expect(interceptToggles, [false, true]);

        // Leave Audio tab -> disables interception.
        interceptToggles.clear();
        await tester.tap(
          find.descendant(of: navBar, matching: find.text('Início')),
        );
        await tester.pumpAndSettle();
        expect(interceptToggles, [false]);

        // Return to Audio tab and dispose -> disables interception on dispose.
        interceptToggles.clear();
        await tester.tap(
          find.descendant(of: navBar, matching: find.text('Áudio')),
        );
        await tester.pumpAndSettle();
        expect(interceptToggles, isNotEmpty);
        expect(interceptToggles.last, isTrue);

        interceptToggles.clear();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        expect(interceptToggles, [false]);
        controller.stopPolling();
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );
  });
}
