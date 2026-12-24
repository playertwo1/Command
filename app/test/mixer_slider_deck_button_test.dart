import 'dart:convert';

import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:command/src/stream_deck/widgets/editor/info_section.dart';
import 'package:command/src/stream_deck/widgets/mixer_slider_deck_button.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final getIt = GetIt.I;
  late _SliderTestClient client;

  setUp(() async {
    SharedPreferences.setMockInitialValues({'pc_current': 'pc-1'});
    PcStore.currentId = null;
    if (getIt.isRegistered<CommandClient>()) {
      await getIt.unregister<CommandClient>();
    }
    if (getIt.isRegistered<SignalRService>()) {
      await getIt.unregister<SignalRService>();
    }
    client = _SliderTestClient();
    getIt.registerSingleton<CommandClient>(client);
  });

  tearDown(() async {
    PcStore.currentId = null;
    if (getIt.isRegistered<CommandClient>()) {
      await getIt.unregister<CommandClient>();
    }
    if (getIt.isRegistered<SignalRService>()) {
      await getIt.unregister<SignalRService>();
    }
  });

  testWidgets('settings pick target categories and entities from slider targets', (
    tester,
  ) async {
    final published = <Map<String, String>>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SliderSettings(
            dynamicType: 'slider',
            parameters: const {},
            onChanged: published.add,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final dropdowns = find.byType(DropdownButtonFormField<String>);
    expect(dropdowns, findsNWidgets(2));
    expect(client.listTargetsCalls, 1);

    await tester.tap(dropdowns.first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Audio Input').last);
    await tester.pumpAndSettle();
    await tester.tap(dropdowns.last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Microfone USB').last);
    await tester.pumpAndSettle();

    expect(published.last, {'target': 'audio_input', 'entityId': 'mic-usb'});

    await tester.tap(dropdowns.first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Monitor Brightness').last);
    await tester.pumpAndSettle();
    await tester.tap(dropdowns.last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Display 1').last);
    await tester.pumpAndSettle();

    expect(published.last, {
      'target': 'monitor_brightness',
      'entityId': 'ddc:0',
    });
  });

  testWidgets(
    'legacy mixer_slider output button maps to audio_output and writes bounded volume to selected PC',
    (tester) async {
      await tester.pumpWidget(
        _legacySliderApp(kind: 'output', deviceId: 'speaker-usb'),
      );
      await tester.pumpAndSettle();

      expect(client.reads, [
        const _SliderKey(target: 'audio_output', entityId: 'speaker-usb'),
      ]);
      final slider = tester.widget<Slider>(find.byType(Slider));
      expect(slider.min, 0);
      expect(slider.max, 100);
      expect(slider.divisions, 100);
      expect(slider.semanticFormatterCallback?.call(45), '45%');
      expect(slider.semanticFormatterCallback?.call(100), '100%');

      await tester.drag(find.byType(Slider), const Offset(1000, 0));
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pumpAndSettle();
      expect(client.writes, [
        const _SliderWrite(
          target: 'audio_output',
          entityId: 'speaker-usb',
          value: 100,
        ),
      ]);

      // A change of selected PC invalidates this widget's captured owner.
      PcStore.currentId = 'pc-2';
      await tester.drag(find.byType(Slider), const Offset(-1000, 0));
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pumpAndSettle();
      expect(client.writes, hasLength(1));
    },
  );

  testWidgets('legacy mixer_slider input button routes to audio_input', (
    tester,
  ) async {
    await tester.pumpWidget(
      _legacySliderApp(kind: 'input', deviceId: 'mic-usb'),
    );
    await tester.pumpAndSettle();

    expect(client.reads, [
      const _SliderKey(target: 'audio_input', entityId: 'mic-usb'),
    ]);
    expect(find.byType(Slider), findsOneWidget);

    await tester.drag(find.byType(Slider), const Offset(-1000, 0));
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pumpAndSettle();
    expect(client.writes, [
      const _SliderWrite(
        target: 'audio_input',
        entityId: 'mic-usb',
        value: 0,
      ),
    ]);
  });

  testWidgets(
    'unified slider button supports monitor brightness and live ReceiveSliderValue updates',
    (tester) async {
      final signalR = SignalRService();
      getIt.registerSingleton<SignalRService>(signalR);

      await tester.pumpWidget(
        _unifiedSliderApp(
          target: 'monitor_brightness',
          entityId: 'ddc:0',
          label: 'Brilho',
        ),
      );
      await tester.pumpAndSettle();

      expect(client.reads, [
        const _SliderKey(target: 'monitor_brightness', entityId: 'ddc:0'),
      ]);
      expect(find.text('70%'), findsOneWidget);

      signalR.handleReceiveSliderValue([
        {
          'target': 'monitor_brightness',
          'entityId': 'ddc:0',
          'value': 35,
          'min': 0,
          'max': 100,
          'step': 1,
          'unit': '%',
          'available': true,
        },
      ]);
      await tester.pumpAndSettle();

      expect(find.text('35%'), findsOneWidget);
      final slider = tester.widget<Slider>(find.byType(Slider));
      expect(slider.value, 35);
    },
  );

  testWidgets('unavailable slider target shows unavailable state', (
    tester,
  ) async {
    await tester.pumpWidget(
      _unifiedSliderApp(
        target: 'monitor_brightness',
        entityId: 'missing',
        label: 'Brilho',
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Controle indisponível'), findsOneWidget);
    final slider = tester.widget<Slider>(find.byType(Slider));
    expect(slider.onChanged, isNull);
  });

  testWidgets(
    'closes owned CommandClient on widget update, early unmount, and dispose, while keeping shared Injector client open',
    (tester) async {
      // 1. No PC saved -> uses shared Injector client and does NOT close it on dispose.
      await tester.pumpWidget(
        _legacySliderApp(kind: 'output', deviceId: 'speaker-usb'),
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

      final created = <_SliderTestClient>[];
      CommandClient factory(SavedPc _) {
        final c = _SliderTestClient();
        created.add(c);
        return c;
      }

      await tester.pumpWidget(
        _legacySliderApp(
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
        _legacySliderApp(
          kind: 'input',
          deviceId: 'mic-usb',
          clientFactory: factory,
        ),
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

      // Early unmount while _loadValue() is awaiting PcStore.current() -> newly created client is closed immediately.
      await tester.pumpWidget(
        _legacySliderApp(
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

Widget _legacySliderApp({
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

Widget _unifiedSliderApp({
  required String target,
  required String entityId,
  required String label,
  CommandClient Function(SavedPc pc)? clientFactory,
}) => MaterialApp(
  home: Scaffold(
    body: SizedBox(
      width: 320,
      height: 220,
      child: MixerSliderDeckButton(
        button: DeckButton(
          id: 'slider-button',
          row: 0,
          column: 0,
          dynamicType: 'slider',
          dynamicParameters: {'target': target, 'entityId': entityId},
          label: label,
        ),
        onTap: () {},
        onLongPress: () {},
        clientFactory: clientFactory,
      ),
    ),
  ),
);

class _SliderTestClient extends CommandClient {
  _SliderTestClient() : super(baseUrl: 'http://127.0.0.1');

  int listTargetsCalls = 0;
  int closeCalls = 0;
  final reads = <_SliderKey>[];
  final writes = <_SliderWrite>[];

  final _values = <String, SliderValue>{
    'audio_output|speaker-usb': const SliderValue(
      target: 'audio_output',
      entityId: 'speaker-usb',
      value: 45,
    ),
    'audio_input|mic-usb': const SliderValue(
      target: 'audio_input',
      entityId: 'mic-usb',
      value: 63,
    ),
    'monitor_brightness|ddc:0': const SliderValue(
      target: 'monitor_brightness',
      entityId: 'ddc:0',
      value: 70,
    ),
  };

  @override
  Future<List<SliderTargetCategory>> getSliderTargets() async {
    listTargetsCalls++;
    return const [
      SliderTargetCategory(
        target: 'audio_output',
        label: 'Audio Output',
        available: true,
        items: [
          SliderTargetItem(id: 'speaker-usb', label: 'Alto-falante USB'),
        ],
      ),
      SliderTargetCategory(
        target: 'audio_input',
        label: 'Audio Input',
        available: true,
        items: [SliderTargetItem(id: 'mic-usb', label: 'Microfone USB')],
      ),
      SliderTargetCategory(
        target: 'monitor_brightness',
        label: 'Monitor Brightness',
        available: true,
        items: [
          SliderTargetItem(
            id: 'ddc:0',
            label: 'Display 1',
          ),
        ],
      ),
    ];
  }

  @override
  Future<SliderValue> getSliderValue(String target, String entityId) async {
    reads.add(_SliderKey(target: target, entityId: entityId));
    final key = '$target|$entityId';
    return _values[key] ??
        SliderValue(
          target: target,
          entityId: entityId,
          value: 0,
          available: false,
        );
  }

  @override
  Future<SliderValue> setSliderValue(
    String target,
    String entityId,
    double value,
  ) async {
    writes.add(_SliderWrite(target: target, entityId: entityId, value: value));
    final updated = SliderValue(
      target: target,
      entityId: entityId,
      value: value,
    );
    _values['$target|$entityId'] = updated;
    return updated;
  }

  @override
  void close({bool force = false}) {
    closeCalls++;
    super.close(force: force);
  }
}

class _SliderKey {
  const _SliderKey({required this.target, required this.entityId});

  final String target;
  final String entityId;

  @override
  bool operator ==(Object other) =>
      other is _SliderKey &&
      other.target == target &&
      other.entityId == entityId;

  @override
  int get hashCode => Object.hash(target, entityId);

  @override
  String toString() => '_SliderKey($target, $entityId)';
}

class _SliderWrite {
  const _SliderWrite({
    required this.target,
    required this.entityId,
    required this.value,
  });

  final String target;
  final String entityId;
  final double value;

  @override
  bool operator ==(Object other) =>
      other is _SliderWrite &&
      other.target == target &&
      other.entityId == entityId &&
      other.value == value;

  @override
  int get hashCode => Object.hash(target, entityId, value);

  @override
  String toString() => '_SliderWrite($target, $entityId, $value)';
}
