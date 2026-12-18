import 'package:command/core/core.dart';
import 'package:command/src/home/home_controller.dart';
import 'package:command/src/home/mixer_page.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';

void main() {
  final getIt = GetIt.I;
  late _FakeMixerClient client;
  late SignalRService signalR;
  late HomeController controller;

  setUp(() async {
    if (getIt.isRegistered<CommandClient>()) {
      await getIt.unregister<CommandClient>();
    }
    if (getIt.isRegistered<SignalRService>()) {
      await getIt.unregister<SignalRService>();
    }
    client = _FakeMixerClient();
    signalR = SignalRService();
    getIt.registerSingleton<CommandClient>(client);
    getIt.registerSingleton<SignalRService>(signalR);
    controller = HomeController();
  });

  tearDown(() async {
    controller.dispose();
    await signalR.dispose();
    if (getIt.isRegistered<CommandClient>()) {
      await getIt.unregister<CommandClient>();
    }
    if (getIt.isRegistered<SignalRService>()) {
      await getIt.unregister<SignalRService>();
    }
  });

  group('HomeController input/output routing', () {
    test('routes input actions to setInput and refreshes inputs only',
        () async {
      await controller.setVolume('mic-1', 75, isInput: true);
      await controller.toggleMute('mic-1', false, isInput: true);
      await controller.setChannelVolume('mic-1', 42, 60, isInput: true);
      await controller.toggleChannelMute('mic-1', 42, true, isInput: true);

      expect(client.outputCalls, isEmpty);
      expect(client.getOutputsCount, 0);
      expect(client.getInputsCount, 4);
      expect(client.inputCalls, hasLength(4));

      expect(client.inputCalls[0].id, 'mic-1');
      expect(client.inputCalls[0].data.volume, 75);
      expect(client.inputCalls[1].data.mute, true);
      expect(client.inputCalls[2].data.session, 42);
      expect(client.inputCalls[2].data.volume, 60);
      expect(client.inputCalls[3].data.session, 42);
      expect(client.inputCalls[3].data.mute, false);
    });

    test('routes output actions to setOutput and refreshes outputs only',
        () async {
      await controller.setVolume('spk-1', 50);
      await controller.toggleMute('spk-1', true);
      await controller.setChannelVolume('spk-1', 7, 30);
      await controller.toggleChannelMute('spk-1', 7, false);

      expect(client.inputCalls, isEmpty);
      expect(client.getInputsCount, 0);
      expect(client.getOutputsCount, 4);
      expect(client.outputCalls, hasLength(4));

      expect(client.outputCalls[0].id, 'spk-1');
      expect(client.outputCalls[0].data.volume, 50);
      expect(client.outputCalls[1].data.mute, false);
      expect(client.outputCalls[2].data.session, 7);
      expect(client.outputCalls[2].data.volume, 30);
      expect(client.outputCalls[3].data.session, 7);
      expect(client.outputCalls[3].data.mute, true);
    });

    test('loads default devices in startPolling, updates via setDefaultDevice, and syncs ReceiveWindowsState',
        () async {
      client.defaultOutput = 'spk-1';
      client.defaultInput = 'mic-1';

      controller.startPolling();
      await Future<void>.delayed(Duration.zero);

      expect(client.getDefaultDevicesCount, 1);
      expect(controller.defaultOutputId.value, 'spk-1');
      expect(controller.defaultInputId.value, 'mic-1');

      await controller.setDefaultDevice('spk-2');
      expect(client.setDefaultDeviceIds, ['spk-2']);
      expect(controller.defaultOutputId.value, 'spk-2');

      signalR.seedState('ReceiveWindowsState', {
        'defaultOutput': null,
        'defaultInput': 'mic-2',
      });
      expect(controller.defaultOutputId.value, isNull);
      expect(controller.defaultInputId.value, 'mic-2');

      controller.stopPolling();
    });
  });

  group('MixerDeviceCard routing and default device controls', () {
    testWidgets('shows default badge for default device and switch button for non-default',
        (tester) async {
      controller.defaultOutputId.value = 'spk-1';
      controller.defaultInputId.value = 'mic-1';

      final defaultSpeaker = _device('spk-1', 'Alto-falantes');
      final headphones = _device('spk-2', 'Fones USB');

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListView(
              children: [
                MixerDeviceCard(
                  item: defaultSpeaker,
                  controller: controller,
                  isInput: false,
                ),
                MixerDeviceCard(
                  item: headphones,
                  controller: controller,
                  isInput: false,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Padrão'), findsOneWidget);
      expect(find.text('Definir padrão'), findsOneWidget);

      await tester.tap(find.text('Definir padrão'));
      await tester.pumpAndSettle();

      expect(client.setDefaultDeviceIds, ['spk-2']);
      expect(controller.defaultOutputId.value, 'spk-2');
      // Now headphones is default and speakers shows the switch button.
      expect(find.text('Padrão'), findsOneWidget);
      expect(find.text('Definir padrão'), findsOneWidget);
    });

    testWidgets('forwards isInput for input mute, slider, and channel controls and handles null defaults',
        (tester) async {
      controller.defaultOutputId.value = null;
      controller.defaultInputId.value = null;

      final mic = _device(
        'mic-1',
        'Microfone USB',
        channels: [
          MixerChannel(
            id: 9,
            volume: 60,
            mute: false,
            description: 'Discord',
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MixerDeviceCard(
              item: mic,
              controller: controller,
              isInput: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Null default IDs render cleanly with switch button and no default badge.
      expect(find.text('Padrão'), findsNothing);
      expect(find.text('Definir padrão'), findsOneWidget);

      // Tap device mute button -> routes to setInput.
      await tester.tap(find.byIcon(Icons.mic).last);
      await tester.pumpAndSettle();

      expect(client.outputCalls, isEmpty);
      expect(client.inputCalls, hasLength(1));
      expect(client.inputCalls.last.id, 'mic-1');
      expect(client.inputCalls.last.data.mute, true);

      // Expand card to reveal channel VolumeControl and toggle channel mute.
      await tester.tap(find.text('Microfone USB'));
      await tester.pumpAndSettle();

      expect(find.text('Discord'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.volume_up));
      await tester.pumpAndSettle();

      expect(client.outputCalls, isEmpty);
      expect(client.inputCalls, hasLength(2));
      expect(client.inputCalls.last.id, 'mic-1');
      expect(client.inputCalls.last.data.session, 9);
      expect(client.inputCalls.last.data.mute, true);
    });
  });
}

MixerEntity _device(
  String id,
  String title, {
  int volume = 50,
  bool mute = false,
  List<MixerChannel>? channels,
}) {
  return MixerEntity(
    id: id,
    volume: volume,
    mute: mute,
    device: MixerMaster(
      id: id,
      title: title,
      volume: volume,
      mute: mute,
      channels: channels,
    ),
    config: MixerConfig(enabled: true),
  );
}

class _MixerCall {
  const _MixerCall(this.id, this.data);
  final String id;
  final MixerData data;
}

class _FakeMixerClient extends CommandClient {
  _FakeMixerClient() : super(baseUrl: 'http://127.0.0.1');

  int getOutputsCount = 0;
  int getInputsCount = 0;
  int getDefaultDevicesCount = 0;
  final outputCalls = <_MixerCall>[];
  final inputCalls = <_MixerCall>[];
  final setDefaultDeviceIds = <String>[];

  String? defaultOutput;
  String? defaultInput;

  @override
  Future<List<MixerEntity>> getOutputs() async {
    getOutputsCount++;
    return const [];
  }

  @override
  Future<List<MixerEntity>> getInputs() async {
    getInputsCount++;
    return const [];
  }

  @override
  Future<List<MediaSession>> getMediaSessions() async => const [];

  @override
  Future<MixerMaster> setOutput(String id, MixerData data) async {
    outputCalls.add(_MixerCall(id, data));
    return MixerMaster(id: id, volume: data.volume ?? 50, mute: data.mute ?? false);
  }

  @override
  Future<MixerMaster> setInput(String id, MixerData data) async {
    inputCalls.add(_MixerCall(id, data));
    return MixerMaster(id: id, volume: data.volume ?? 50, mute: data.mute ?? false);
  }

  @override
  Future<Map<String, String?>> getDefaultDevices() async {
    getDefaultDevicesCount++;
    return {
      'defaultOutput': defaultOutput,
      'defaultInput': defaultInput,
    };
  }

  @override
  Future<Map<String, String?>> setDefaultDevice(String id) async {
    setDefaultDeviceIds.add(id);
    if (id.startsWith('mic-')) {
      defaultInput = id;
    } else {
      defaultOutput = id;
    }
    return {
      'defaultOutput': defaultOutput,
      'defaultInput': defaultInput,
    };
  }
}
