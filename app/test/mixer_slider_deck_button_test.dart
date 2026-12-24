import 'dart:convert';

import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/stream_deck/widgets/editor/info_section.dart';
import 'package:command/src/stream_deck/widgets/mixer_slider_deck_button.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final getIt = GetIt.I;
  late _MixerClient client;

  setUp(() async {
    SharedPreferences.setMockInitialValues({'pc_current': 'pc-1'});
    PcStore.currentId = null;
    if (getIt.isRegistered<CommandClient>()) {
      await getIt.unregister<CommandClient>();
    }
    client = _MixerClient();
    getIt.registerSingleton<CommandClient>(client);
  });

  tearDown(() async {
    PcStore.currentId = null;
    if (getIt.isRegistered<CommandClient>()) {
      await getIt.unregister<CommandClient>();
    }
  });

  testWidgets('settings select input and output devices explicitly', (
    tester,
  ) async {
    final published = <Map<String, String>>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MixerSliderSettings(
            parameters: const {},
            onChanged: published.add,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final dropdowns = find.byType(DropdownButtonFormField<String>);
    expect(dropdowns, findsNWidgets(2));

    await tester.tap(dropdowns.first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Entrada (microfone)').last);
    await tester.pumpAndSettle();
    await tester.tap(dropdowns.last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Microfone USB').last);
    await tester.pumpAndSettle();

    expect(published.last, {'deviceKind': 'input', 'deviceId': 'mic-usb'});
    expect(client.listOutputsCalls, 1);
    expect(client.listInputsCalls, 1);

    await tester.tap(dropdowns.first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Saída (alto-falante/fone)').last);
    await tester.pumpAndSettle();
    await tester.tap(dropdowns.last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Alto-falante USB').last);
    await tester.pumpAndSettle();

    expect(published.last, {'deviceKind': 'output', 'deviceId': 'speaker-usb'});
  });

  testWidgets(
    'output slider exposes percentage and writes bounded volume to selected PC',
    (tester) async {
      await tester.pumpWidget(
        _sliderApp(kind: 'output', deviceId: 'speaker-usb'),
      );
      await tester.pumpAndSettle();

      expect(client.getOutputIds, ['speaker-usb']);
      expect(client.getInputIds, isEmpty);
      final slider = tester.widget<Slider>(find.byType(Slider));
      expect(slider.min, 0);
      expect(slider.max, 100);
      expect(slider.divisions, 100);
      expect(slider.semanticFormatterCallback?.call(45), '45%');
      expect(slider.semanticFormatterCallback?.call(100), '100%');

      await tester.drag(find.byType(Slider), const Offset(1000, 0));
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pumpAndSettle();
      expect(client.outputWrites, [
        const _MixerWrite(deviceId: 'speaker-usb', volume: 100),
      ]);

      // A change of selected PC invalidates this widget's captured owner.
      PcStore.currentId = 'pc-2';
      await tester.drag(find.byType(Slider), const Offset(-1000, 0));
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pumpAndSettle();
      expect(client.outputWrites, hasLength(1));
    },
  );

  testWidgets('input slider routes its value to the selected microphone', (
    tester,
  ) async {
    await tester.pumpWidget(_sliderApp(kind: 'input', deviceId: 'mic-usb'));
    await tester.pumpAndSettle();

    expect(client.getInputIds, ['mic-usb']);
    expect(client.getOutputIds, isEmpty);
    expect(find.byType(Slider), findsOneWidget);

    await tester.drag(find.byType(Slider), const Offset(-1000, 0));
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pumpAndSettle();
    expect(client.inputWrites, [
      const _MixerWrite(deviceId: 'mic-usb', volume: 0),
    ]);
  });

  testWidgets(
    'closes owned CommandClient on widget update, early unmount, and dispose, while keeping shared Injector client open',
    (tester) async {
      // 1. No PC saved -> uses shared Injector client and does NOT close it on dispose.
      await tester.pumpWidget(
        _sliderApp(kind: 'output', deviceId: 'speaker-usb'),
      );
      await tester.pumpAndSettle();
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SizedBox())),
      );
      await tester.pumpAndSettle();
      expect(client.closeCalls, 0);

      // 2. Saved PC present -> creates owned clients via factory and closes them on update & dispose.
      const savedPc = SavedPc(
        id: 'pc-1',
        name: 'Desktop',
        ip: '192.168.1.10',
        port: '4787',
      );
      SharedPreferences.setMockInitialValues({
        'pcs': jsonEncode([savedPc.toJson()]),
        'pc_current': 'pc-1',
      });
      PcStore.currentId = 'pc-1';

      final created = <_MixerClient>[];
      CommandClient factory(SavedPc _) {
        final c = _MixerClient();
        created.add(c);
        return c;
      }

      await tester.pumpWidget(
        _sliderApp(
          kind: 'output',
          deviceId: 'speaker-usb',
          clientFactory: factory,
        ),
      );
      await tester.pumpAndSettle();
      expect(created, hasLength(1));
      expect(created[0].closeCalls, 0);

      // Update deviceId -> previous owned client must be closed.
      await tester.pumpWidget(
        _sliderApp(kind: 'input', deviceId: 'mic-usb', clientFactory: factory),
      );
      await tester.pumpAndSettle();
      expect(created, hasLength(2));
      expect(created[0].closeCalls, 1);
      expect(created[1].closeCalls, 0);

      // Unmount -> second owned client must be closed.
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SizedBox())),
      );
      await tester.pumpAndSettle();
      expect(created[1].closeCalls, 1);

      // Early unmount while _loadDevice() is awaiting PcStore.current() -> newly created client is closed immediately.
      await tester.pumpWidget(
        _sliderApp(
          kind: 'output',
          deviceId: 'speaker-usb',
          clientFactory: factory,
        ),
      );
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SizedBox())),
      );
      await tester.pumpAndSettle();
      expect(created, hasLength(3));
      expect(created[2].closeCalls, 1);
      expect(client.closeCalls, 0);
    },
  );
}

Widget _sliderApp({
  required String kind,
  required String deviceId,
  CommandClient Function(SavedPc pc)? clientFactory,
}) => MaterialApp(
  home: Scaffold(
    body: SizedBox(
      width: 320,
      height: 220,
      child: MixerSliderDeckButton(
        button: DeckButton(
          id: 'mixer-button',
          row: 0,
          column: 0,
          dynamicType: 'mixer_slider',
          dynamicParameters: {'deviceKind': kind, 'deviceId': deviceId},
          label: 'Volume',
        ),
        onTap: () {},
        onLongPress: () {},
        clientFactory: clientFactory,
      ),
    ),
  ),
);

class _MixerClient extends CommandClient {
  _MixerClient() : super(baseUrl: 'http://127.0.0.1');

  int listOutputsCalls = 0;
  int listInputsCalls = 0;
  int closeCalls = 0;
  final getOutputIds = <String>[];
  final getInputIds = <String>[];
  final outputWrites = <_MixerWrite>[];
  final inputWrites = <_MixerWrite>[];

  static final _speaker = _entity('speaker-usb', 'Alto-falante USB', 45);
  static final _microphone = _entity('mic-usb', 'Microfone USB', 63);

  @override
  Future<List<MixerEntity>> getOutputs() async {
    listOutputsCalls++;
    return [_speaker];
  }

  @override
  Future<List<MixerEntity>> getInputs() async {
    listInputsCalls++;
    return [_microphone];
  }

  @override
  Future<MixerEntity> getOutput(String id) async {
    getOutputIds.add(id);
    return _speaker;
  }

  @override
  Future<MixerEntity> getInput(String id) async {
    getInputIds.add(id);
    return _microphone;
  }

  @override
  Future<MixerMaster> setOutput(String id, MixerData data) async {
    outputWrites.add(_MixerWrite(deviceId: id, volume: data.volume!));
    return MixerMaster(volume: data.volume!, mute: false);
  }

  @override
  Future<MixerMaster> setInput(String id, MixerData data) async {
    inputWrites.add(_MixerWrite(deviceId: id, volume: data.volume!));
    return MixerMaster(volume: data.volume!, mute: false);
  }

  @override
  void close({bool force = false}) {
    closeCalls++;
    super.close(force: force);
  }
}

MixerEntity _entity(String id, String title, int volume) => MixerEntity(
  device: MixerMaster(id: id, title: title, volume: volume, mute: false),
  config: MixerConfig(enabled: true),
  id: id,
  volume: volume,
  mute: false,
);

class _MixerWrite {
  const _MixerWrite({required this.deviceId, required this.volume});

  final String deviceId;
  final int volume;

  @override
  bool operator ==(Object other) =>
      other is _MixerWrite &&
      other.deviceId == deviceId &&
      other.volume == volume;

  @override
  int get hashCode => Object.hash(deviceId, volume);

  @override
  String toString() => '_MixerWrite($deviceId, $volume)';
}
