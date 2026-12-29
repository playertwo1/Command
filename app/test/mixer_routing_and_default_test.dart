import 'dart:async';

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
    test(
      'routes input actions to setInput, updates inputs in place, and triggers 0 refetches',
      () async {
        final config = MixerConfig(enabled: true, customName: 'My Mic');
        controller.inputs.value = [
          _device(
            'mic-1',
            'Microfone USB',
            volume: 40,
            mute: false,
            description: 'USB Audio Device',
            icon: 'mic-icon-b64',
            config: config,
            channels: [
              MixerChannel(
                id: 42,
                volume: 80,
                mute: true,
                description: 'Discord',
                icon: 'discord-icon',
              ),
            ],
          ),
        ];
        client.seedDevice(controller.inputs.value.first.device);

        await controller.setVolume('mic-1', 75, isInput: true);
        expect(controller.inputs.value.single.volume, 75);
        expect(controller.inputs.value.single.device.volume, 75);
        expect(controller.inputs.value.single.config, same(config));

        await controller.toggleMute('mic-1', false, isInput: true);
        expect(controller.inputs.value.single.mute, true);
        expect(controller.inputs.value.single.device.mute, true);
        expect(controller.inputs.value.single.config, same(config));

        await controller.setChannelVolume('mic-1', 42, 60, isInput: true);
        expect(
          controller.inputs.value.single.device.channels!.single.volume,
          60,
        );

        await controller.toggleChannelMute('mic-1', 42, true, isInput: true);
        expect(
          controller.inputs.value.single.device.channels!.single.mute,
          false,
        );
        expect(controller.inputs.value.single.config, same(config));

        expect(client.outputCalls, isEmpty);
        expect(client.getOutputsCount, 0);
        expect(client.getInputsCount, 0);
        expect(client.inputCalls, hasLength(4));

        expect(client.inputCalls[0].id, 'mic-1');
        expect(client.inputCalls[0].data.volume, 75);
        expect(client.inputCalls[1].data.mute, true);
        expect(client.inputCalls[2].data.session, 42);
        expect(client.inputCalls[2].data.volume, 60);
        expect(client.inputCalls[3].data.session, 42);
        expect(client.inputCalls[3].data.mute, false);
      },
    );

    test(
      'routes output actions to setOutput, updates outputs in place, and triggers 0 refetches',
      () async {
        final config = MixerConfig(enabled: true, customName: 'My Speakers');
        controller.outputs.value = [
          _device(
            'spk-1',
            'Alto-falantes',
            volume: 90,
            mute: true,
            description: 'Realtek Audio',
            icon: 'spk-icon-b64',
            config: config,
            channels: [
              MixerChannel(
                id: 7,
                volume: 100,
                mute: false,
                description: 'Spotify',
                icon: 'spotify-icon',
              ),
            ],
          ),
        ];
        client.seedDevice(controller.outputs.value.first.device);

        await controller.setVolume('spk-1', 50);
        expect(controller.outputs.value.single.volume, 50);
        expect(controller.outputs.value.single.device.volume, 50);
        expect(controller.outputs.value.single.config, same(config));

        await controller.toggleMute('spk-1', true);
        expect(controller.outputs.value.single.mute, false);
        expect(controller.outputs.value.single.device.mute, false);
        expect(controller.outputs.value.single.config, same(config));

        await controller.setChannelVolume('spk-1', 7, 30);
        expect(
          controller.outputs.value.single.device.channels!.single.volume,
          30,
        );

        await controller.toggleChannelMute('spk-1', 7, false);
        expect(
          controller.outputs.value.single.device.channels!.single.mute,
          true,
        );
        expect(controller.outputs.value.single.config, same(config));

        expect(client.inputCalls, isEmpty);
        expect(client.getInputsCount, 0);
        expect(client.getOutputsCount, 0);
        expect(client.outputCalls, hasLength(4));

        expect(client.outputCalls[0].id, 'spk-1');
        expect(client.outputCalls[0].data.volume, 50);
        expect(client.outputCalls[1].data.mute, false);
        expect(client.outputCalls[2].data.session, 7);
        expect(client.outputCalls[2].data.volume, 30);
        expect(client.outputCalls[3].data.session, 7);
        expect(client.outputCalls[3].data.mute, true);
      },
    );

    test(
      'falls back to refreshing only the affected list when mutating an unknown device',
      () async {
        await controller.setVolume('missing-out', 45);
        expect(client.getOutputsCount, 1);
        expect(client.getInputsCount, 0);

        await controller.toggleMute('missing-in', false, isInput: true);
        expect(client.getOutputsCount, 1);
        expect(client.getInputsCount, 1);
      },
    );

    test(
      'applies full ReceiveVolumeChange MixerMaster payload in place with 0 GET refetches',
      () async {
        final outConfig = MixerConfig(enabled: true, customName: 'Desk Out');
        final inConfig = MixerConfig(enabled: true, customName: 'Desk In');
        controller.outputs.value = [
          _device(
            'spk-1',
            'Speakers',
            volume: 50,
            mute: false,
            config: outConfig,
            channels: [
              MixerChannel(
                id: 10,
                volume: 80,
                mute: false,
                description: 'Chrome',
              ),
            ],
          ),
        ];
        controller.inputs.value = [
          _device('mic-1', 'Mic', volume: 60, mute: false, config: inConfig),
        ];

        signalR.volumeUpdates.value = {
          'spk-1': {
            'type': 'output',
            'timestamp': 1000,
            'data': {
              'id': 'spk-1',
              'title': 'Speakers',
              'description': 'Realtek',
              'volume': 35,
              'mute': true,
              'icon': 'new-icon',
              'channels': [
                {
                  'id': 10,
                  'description': 'Chrome',
                  'volume': 25,
                  'mute': true,
                  'icon': 'chrome-icon',
                },
              ],
            },
          },
          'mic-1': {
            'type': 'input',
            'timestamp': 1001,
            'data': {
              'id': 'mic-1',
              'title': 'Mic',
              'volume': 85,
              'mute': true,
              'channels': <Map<String, dynamic>>[],
            },
          },
        };

        await Future<void>.delayed(const Duration(milliseconds: 50));

        expect(client.getOutputsCount, 0);
        expect(client.getInputsCount, 0);

        final updatedOut = controller.outputs.value.single;
        expect(updatedOut.volume, 35);
        expect(updatedOut.mute, true);
        expect(updatedOut.config, same(outConfig));
        expect(updatedOut.device.volume, 35);
        expect(updatedOut.device.mute, true);
        expect(updatedOut.device.channels, hasLength(1));
        expect(updatedOut.device.channels!.single.volume, 25);
        expect(updatedOut.device.channels!.single.mute, true);

        final updatedIn = controller.inputs.value.single;
        expect(updatedIn.volume, 85);
        expect(updatedIn.mute, true);
        expect(updatedIn.config, same(inConfig));
        expect(updatedIn.device.volume, 85);
        expect(updatedIn.device.mute, true);
      },
    );

    test(
      'patches partial DeviceAudioState payload without losing channels, description, or icon',
      () async {
        final config = MixerConfig(enabled: true, customName: 'Custom DAC');
        final existingChannel = MixerChannel(
          id: 99,
          volume: 70,
          mute: false,
          description: 'Spotify',
          icon: 'spotify-b64',
        );
        controller.outputs.value = [
          _device(
            'spk-1',
            'Old Title',
            volume: 50,
            mute: false,
            description: 'USB DAC',
            icon: 'dac-icon-b64',
            config: config,
            channels: [existingChannel],
          ),
        ];

        signalR.volumeUpdates.value = {
          'spk-1': {
            'type': 'output',
            'timestamp': 2000,
            'data': {
              'id': 'spk-1',
              'title': 'Updated DAC',
              'volume': 20,
              'mute': true,
            },
          },
        };

        await Future<void>.delayed(const Duration(milliseconds: 50));

        expect(client.getOutputsCount, 0);
        expect(client.getInputsCount, 0);

        final patched = controller.outputs.value.single;
        expect(patched.volume, 20);
        expect(patched.mute, true);
        expect(patched.config, same(config));
        expect(patched.device.title, 'Updated DAC');
        expect(patched.device.volume, 20);
        expect(patched.device.mute, true);
        expect(patched.device.description, 'USB DAC');
        expect(patched.device.icon, 'dac-icon-b64');
        expect(patched.device.channels, hasLength(1));
        expect(patched.device.channels!.single.id, 99);
        expect(patched.device.channels!.single.volume, 70);
      },
    );

    test(
      'does not re-apply stale volumeUpdates entries for other devices',
      () async {
        controller.outputs.value = [
          _device('spk-1', 'Speakers', volume: 50, mute: false),
          _device('spk-2', 'Headphones', volume: 50, mute: false),
        ];
        client.seedDevice(controller.outputs.value[0].device);
        client.seedDevice(controller.outputs.value[1].device);

        // First SignalR update sets spk-1 to 40 at timestamp 3000.
        signalR.volumeUpdates.value = {
          'spk-1': {
            'type': 'output',
            'timestamp': 3000,
            'data': {
              'id': 'spk-1',
              'title': 'Speakers',
              'volume': 40,
              'mute': false,
            },
          },
        };
        expect(controller.outputs.value[0].volume, 40);

        // Local mutation changes spk-1 to 80.
        await controller.setVolume('spk-1', 80);
        expect(controller.outputs.value[0].volume, 80);

        // Later SignalR update arrives for spk-2 while spk-1's stale entry (ts=3000) remains in map.
        signalR.volumeUpdates.value = {
          ...signalR.volumeUpdates.value,
          'spk-2': {
            'type': 'output',
            'timestamp': 3005,
            'data': {
              'id': 'spk-2',
              'title': 'Headphones',
              'volume': 65,
              'mute': true,
            },
          },
        };

        expect(controller.outputs.value[0].volume, 80);
        expect(controller.outputs.value[1].volume, 65);
        expect(controller.outputs.value[1].mute, true);
        expect(client.getOutputsCount, 0);
        expect(client.getInputsCount, 0);
      },
    );

    test(
      'ReceiveVolumeChange for unknown device refreshes only the affected list',
      () async {
        controller.outputs.value = [_device('spk-1', 'Speakers')];
        controller.inputs.value = [_device('mic-1', 'Mic')];

        signalR.volumeUpdates.value = {
          'spk-new': {
            'type': 'output',
            'timestamp': 4000,
            'data': {
              'id': 'spk-new',
              'title': 'HDMI Monitor',
              'volume': 70,
              'mute': false,
              'channels': <Map<String, dynamic>>[],
            },
          },
        };

        await Future<void>.delayed(Duration.zero);
        expect(client.getOutputsCount, 1);
        expect(client.getInputsCount, 0);

        signalR.volumeUpdates.value = {
          ...signalR.volumeUpdates.value,
          'mic-new': {
            'type': 'input',
            'timestamp': 4001,
            'data': {
              'id': 'mic-new',
              'title': 'Headset Mic',
              'volume': 55,
              'mute': false,
            },
          },
        };

        await Future<void>.delayed(Duration.zero);
        expect(client.getOutputsCount, 1);
        expect(client.getInputsCount, 1);
      },
    );

    test(
      'ReceiveVolumeChange with unparseable payload falls back to affected list only',
      () async {
        controller.outputs.value = [_device('spk-1', 'Speakers')];
        controller.inputs.value = [_device('mic-1', 'Mic')];

        // Invalid channels type in full payload -> triggers fallback for outputs only.
        signalR.volumeUpdates.value = {
          'spk-1': {
            'type': 'output',
            'timestamp': 5000,
            'data': {
              'id': 'spk-1',
              'volume': 50,
              'mute': false,
              'channels': 'not-a-list',
            },
          },
        };

        await Future<void>.delayed(Duration.zero);
        expect(client.getOutputsCount, 1);
        expect(client.getInputsCount, 0);

        // Invalid volume type in partial payload -> triggers fallback for inputs only.
        signalR.volumeUpdates.value = {
          ...signalR.volumeUpdates.value,
          'mic-1': {
            'type': 'input',
            'timestamp': 5001,
            'data': {'id': 'mic-1', 'volume': 'bad-volume'},
          },
        };

        await Future<void>.delayed(Duration.zero);
        expect(client.getOutputsCount, 1);
        expect(client.getInputsCount, 1);
      },
    );

    test(
      'loads default devices in startPolling, updates via setDefaultDevice, and syncs ReceiveWindowsState',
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
      },
    );
  });

  group('MixerDeviceCard routing and default device controls', () {
    testWidgets(
      'shows default badge for default device and switch button for non-default',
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
      },
    );

    testWidgets(
      'forwards isInput for input mute, slider, and channel controls and handles null defaults',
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
      },
    );

    testWidgets(
      'two-tier header displays long 2-line title at 360dp with device-specific semantics and pending guard',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final completer = Completer<Map<String, String?>>();
        client.pendingSetDefaultCompleter = completer;

        const longName =
            'Headset Wireless Surround Pro USB Audio Interface (Realtek)';
        final deviceA = _device('spk-1', 'Speakers');
        final deviceB = _device('spk-2', longName);
        controller.defaultOutputId.value = 'spk-1';

        final semantics = tester.ensureSemantics();
        try {
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: ListView(
                  children: [
                    MixerDeviceCard(
                      item: deviceA,
                      controller: controller,
                      isInput: false,
                    ),
                    MixerDeviceCard(
                      item: deviceB,
                      controller: controller,
                      isInput: false,
                    ),
                  ],
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          expect(find.text(longName), findsOneWidget);
          expect(
            find.bySemanticsLabel('Definir $longName como padrão'),
            findsOneWidget,
          );

          // Tap to start in-flight switch; button shows pending state and guards duplicate taps.
          await tester.tap(find.text('Definir padrão'));
          await tester.pump();
          expect(controller.pendingDefaultDeviceId.value, 'spk-2');
          expect(find.text('Definindo padrão...'), findsOneWidget);

          // Duplicate call while pending is ignored.
          final dupResult = await controller.setDefaultDevice('spk-2');
          expect(dupResult, isFalse);
          expect(client.setDefaultDeviceIds, ['spk-2']);

          completer.complete({'defaultOutput': 'spk-2', 'defaultInput': null});
          await tester.pumpAndSettle();

          expect(controller.pendingDefaultDeviceId.value, isNull);
          expect(controller.defaultOutputId.value, 'spk-2');
          expect(tester.takeException(), isNull);
        } finally {
          semantics.dispose();
        }
      },
    );

    test(
      'routes setDefaultDevice and setAppOutputDevice errors to commandError without blanking controller.error',
      () async {
        client.throwOnSetDefault = true;
        client.throwOnSetAppOutput = true;

        final okDefault = await controller.setDefaultDevice('spk-2');
        expect(okDefault, isFalse);
        expect(controller.error.value, isNull);
        expect(controller.commandError.value, isNotNull);
        expect(controller.pendingDefaultDeviceId.value, isNull);

        controller.clearCommandError();

        final okAppOutput = await controller.setAppOutputDevice(42, 'spk-2');
        expect(okAppOutput, isFalse);
        expect(controller.error.value, isNull);
        expect(controller.commandError.value, isNotNull);
      },
    );
  });
}

MixerEntity _device(
  String id,
  String title, {
  int volume = 50,
  bool mute = false,
  String? description,
  String? icon,
  MixerConfig? config,
  List<MixerChannel>? channels,
}) {
  return MixerEntity(
    id: id,
    volume: volume,
    mute: mute,
    device: MixerMaster(
      id: id,
      title: title,
      description: description,
      volume: volume,
      icon: icon,
      mute: mute,
      channels: channels,
    ),
    config: config ?? MixerConfig(enabled: true),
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
  Completer<Map<String, String?>>? pendingSetDefaultCompleter;
  bool throwOnSetDefault = false;
  bool throwOnSetAppOutput = false;
  final Map<String, MixerMaster> _devices = {};

  void seedDevice(MixerMaster device) {
    if (device.id != null) {
      _devices[device.id!] = device;
    }
  }

  MixerMaster _applyToDevice(String id, MixerData data) {
    final existing = _devices[id];
    if (existing == null) {
      final created = MixerMaster(
        id: id,
        volume: data.volume ?? 50,
        mute: data.mute ?? false,
      );
      _devices[id] = created;
      return created;
    }

    if (data.session >= 0) {
      final updatedChannels = (existing.channels ?? const <MixerChannel>[])
          .map(
            (ch) => ch.id == data.session
                ? MixerChannel(
                    id: ch.id,
                    description: ch.description,
                    volume: data.volume ?? ch.volume,
                    icon: ch.icon,
                    mute: data.mute ?? ch.mute,
                  )
                : ch,
          )
          .toList();
      final updated = MixerMaster(
        id: existing.id,
        title: existing.title,
        description: existing.description,
        volume: existing.volume,
        icon: existing.icon,
        mute: existing.mute,
        channels: updatedChannels,
      );
      _devices[id] = updated;
      return updated;
    }

    final updated = MixerMaster(
      id: existing.id,
      title: existing.title,
      description: existing.description,
      volume: data.volume ?? existing.volume,
      icon: existing.icon,
      mute: data.mute ?? existing.mute,
      channels: existing.channels,
    );
    _devices[id] = updated;
    return updated;
  }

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
  Future<List<MediaSession>> getMediaSessions({
    bool includeThumbnails = true,
  }) async => const [];

  @override
  Future<MixerMaster> setOutput(String id, MixerData data) async {
    outputCalls.add(_MixerCall(id, data));
    return _applyToDevice(id, data);
  }

  @override
  Future<MixerMaster> setInput(String id, MixerData data) async {
    inputCalls.add(_MixerCall(id, data));
    return _applyToDevice(id, data);
  }

  @override
  Future<Map<String, String?>> getDefaultDevices() async {
    getDefaultDevicesCount++;
    return {'defaultOutput': defaultOutput, 'defaultInput': defaultInput};
  }

  @override
  Future<Map<String, String?>> setDefaultDevice(String id) async {
    setDefaultDeviceIds.add(id);
    if (throwOnSetDefault) {
      throw Exception('Failed to set default device');
    }
    if (pendingSetDefaultCompleter != null) {
      return pendingSetDefaultCompleter!.future;
    }
    if (id.startsWith('mic-')) {
      defaultInput = id;
    } else {
      defaultOutput = id;
    }
    return {'defaultOutput': defaultOutput, 'defaultInput': defaultInput};
  }

  @override
  Future<void> setAppOutputDevice(int pid, String? deviceId) async {
    if (throwOnSetAppOutput) {
      throw Exception('Failed to set app output device');
    }
  }
}
