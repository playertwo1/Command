import 'package:command/core/core.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:command/src/stream_deck/actions/editors/action_editor.dart';
import 'package:command/src/stream_deck/actions/editors/tuya_action_editor.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:mocktail/mocktail.dart';

class _MockClient extends Mock implements CommandClient {}

/// Estado da fase vindo do PC e controle de brilho no editor. Sem conta Tuya nem aparelho.
void main() {
  group('SignalRService.applyTuyaButtonState', () {
    test('funde a fase por "deviceId/code" sem perder o resto do snapshot', () {
      final s = SignalRService();
      s.tuyaState.value = {'paired': true, 'devices': [], 'push': true};

      s.applyTuyaButtonState({
        'deviceId': 'd1',
        'code': 'switch_led',
        'phase': 'sending',
      });
      s.applyTuyaButtonState({
        'deviceId': 'd1',
        'code': 'bright_value_v2',
        'phase': 'failed',
      });
      s.applyTuyaButtonState({
        'deviceId': 'd1',
        'code': 'switch_led',
        'phase': 'available',
      });

      final buttons = s.tuyaState.value['buttons'] as Map;
      expect((buttons['d1/switch_led'] as Map)['phase'], 'available');
      expect((buttons['d1/bright_value_v2'] as Map)['phase'], 'failed');
      expect(s.tuyaState.value['paired'], true);
    });

    test('notifica o signal (novo mapa a cada fase)', () {
      final s = SignalRService();
      final before = s.tuyaState.value;
      s.applyTuyaButtonState({'deviceId': 'd1', 'code': 'c', 'phase': 'stale'});
      expect(identical(before, s.tuyaState.value), isFalse);
    });
  });

  group('TuyaActionEditor: brilho', () {
    late SignalRService signalR;
    late _MockClient client;

    setUp(() {
      GetIt.I.reset();
      signalR = SignalRService();
      client = _MockClient();
      when(() => client.getTuyaState()).thenAnswer((_) async => null);
      GetIt.I.registerSingleton<SignalRService>(signalR);
      GetIt.I.registerSingleton<CommandClient>(client);
      signalR.tuyaState.value = {
        'paired': true,
        'devices': [
          {
            'id': 'd1',
            'name': 'Luz',
            'category': 'dj',
            'online': true,
            'status': {'switch_led': true, 'bright_value_v2': 505},
            'functions': {
              'switch_led': {'type': 'Boolean', 'values': '{}'},
              'bright_value_v2': {
                'type': 'Integer',
                'values': '{"min":10,"max":1000,"step":1}',
              },
            },
          },
          {
            'id': 'd2',
            'name': 'Tomada',
            'category': 'cz',
            'online': true,
            'status': {'switch_1': false, 'countdown_1': 0},
            'functions': {
              'switch_1': {'type': 'Boolean', 'values': '{}'},
              'countdown_1': {
                'type': 'Integer',
                'values': '{"min":0,"max":86400}',
              },
            },
          },
        ],
      };
    });

    tearDown(() => GetIt.I.reset());

    Future<List<Map<String, String>>> pump(
      WidgetTester tester,
      Map<String, String> initial,
    ) async {
      final emitted = <Map<String, String>>[];
      await tester.binding.setSurfaceSize(const Size(500, 1200));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: TuyaActionEditor(
                args: ActionEditorArgs(
                  initial: initial,
                  onChanged: emitted.add,
                  suggestLabel: (_) {},
                  suggestIcon: (_) {},
                  remote: false,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return emitted;
    }

    testWidgets(
      'DP de brilho abre o controle em % e emite operation=brightness',
      (tester) async {
        final emitted = await pump(tester, {
          'operation': 'brightness',
          'deviceId': 'd1',
          'code': 'bright_value_v2',
          'value': '40',
        });

        expect(
          find.byKey(const ValueKey('tuya-brightness-slider')),
          findsOneWidget,
        );
        expect(find.text('Brilho: 40%'), findsOneWidget);
        expect(emitted.last['operation'], 'brightness');
        expect(emitted.last['value'], '40');
        // % não manda valueType nem valor cru.
        expect(emitted.last.containsKey('valueType'), isFalse);
      },
    );

    testWidgets('mexer no slider atualiza o valor em %', (tester) async {
      final emitted = await pump(tester, {
        'operation': 'brightness',
        'deviceId': 'd1',
        'code': 'bright_value_v2',
        'value': '0',
      });

      final slider = tester.widget<Slider>(
        find.byKey(const ValueKey('tuya-brightness-slider')),
      );
      slider.onChanged!(75);
      await tester.pumpAndSettle();

      expect(emitted.last['value'], '75');
      expect(emitted.last['operation'], 'brightness');
    });

    testWidgets(
      'inteiro que NÃO é brilho continua com valor bruto (sem opção de %)',
      (tester) async {
        final emitted = await pump(tester, {
          'operation': 'set',
          'deviceId': 'd2',
          'code': 'countdown_1',
          'value': '60',
        });

        expect(
          find.byKey(const ValueKey('tuya-brightness-slider')),
          findsNothing,
        );
        expect(find.text('Brilho em %'), findsNothing);
        expect(emitted.last['operation'], 'set');
        expect(emitted.last['valueType'], 'Integer');
      },
    );

    testWidgets('botão antigo "set" num DP de brilho segue como valor bruto', (
      tester,
    ) async {
      final emitted = await pump(tester, {
        'operation': 'set',
        'deviceId': 'd1',
        'code': 'bright_value_v2',
        'value': '300',
      });

      expect(
        find.byKey(const ValueKey('tuya-brightness-slider')),
        findsNothing,
      );
      expect(emitted.last['operation'], 'set');
      expect(emitted.last['value'], '300');
      expect(emitted.last['valueType'], 'Integer');
    });

    testWidgets(
      'brilho sem DP Integer bright* fica oculto e é recusado sem envio',
      (tester) async {
        await pump(tester, {
          'operation': 'brightness',
          'deviceId': 'd2',
          'code': 'switch_1',
          'value': '50',
        });

        expect(
          find.byKey(const ValueKey('tuya-brightness-slider')),
          findsNothing,
        );
        expect(find.text('Brilho em %'), findsNothing);
        // Não há botão "Testar agora" ou, se houver para DP válido, tocar nele não envia brilho.
        final testBtn = find.text('Testar agora');
        if (testBtn.evaluate().isNotEmpty) {
          await tester.tap(testBtn);
          await tester.pumpAndSettle();
        }
        verifyNever(() => client.sendTuyaCommand(any(), any(), any()));
      },
    );

    testWidgets('agrupa por cômodo e oculta câmera/fechadura/DP arbitrário', (
      tester,
    ) async {
      signalR.tuyaState.value = {
        'paired': true,
        'devices': [
          {
            'id': 'light_sala',
            'name': 'Luz Sala',
            'category': 'dj',
            'roomName': 'Sala',
            'online': true,
            'status': {'switch_led': false},
            'functions': {
              'switch_led': {'type': 'Boolean', 'values': '{}'},
              'child_lock': {'type': 'Boolean', 'values': '{}'},
            },
          },
          {
            'id': 'plug_esc',
            'name': 'Tomada PC',
            'category': 'cz',
            'roomName': 'Escritório',
            'online': true,
            'status': {'switch_1': true},
            'functions': {
              'switch_1': {'type': 'Boolean', 'values': '{}'},
            },
          },
          {
            'id': 'cam_sala',
            'name': 'Câmera Sala',
            'category': 'sp',
            'roomName': 'Sala',
            'online': true,
            'status': {},
            'functions': {
              'record_switch': {'type': 'Boolean', 'values': '{}'},
            },
          },
        ],
      };

      await pump(tester, {
        'operation': 'toggle',
        'deviceId': 'light_sala',
        'code': 'switch_led',
      });

      expect(find.byKey(const ValueKey('tuya-room-filter')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('tuya-device-dropdown')));
      await tester.pumpAndSettle();
      expect(find.text('Luz Sala'), findsWidgets);
      expect(find.text('Tomada PC'), findsWidgets);
      expect(find.text('Câmera Sala'), findsNothing);

      // Fecha dropdown de dispositivo e abre o de funções.
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('tuya-function-dropdown')));
      await tester.pumpAndSettle();
      expect(find.text('switch_led  -  Boolean'), findsWidgets);
      expect(find.text('child_lock  -  Boolean'), findsNothing);
    });

    testWidgets(
      'trocar cômodo ou dispositivo limpa os dropdowns filhos sem seleção obsoleta',
      (tester) async {
        signalR.tuyaState.value = {
          'paired': true,
          'devices': [
            {
              'id': 'light_sala',
              'name': 'Luz Sala',
              'category': 'dj',
              'roomName': 'Sala',
              'online': true,
              'status': {'switch_led': false},
              'functions': {
                'switch_led': {'type': 'Boolean', 'values': '{}'},
              },
            },
            {
              'id': 'plug_esc',
              'name': 'Tomada PC',
              'category': 'cz',
              'roomName': 'Escritório',
              'online': true,
              'status': {'switch_1': true},
              'functions': {
                'switch_1': {'type': 'Boolean', 'values': '{}'},
              },
            },
          ],
        };

        await pump(tester, {
          'operation': 'toggle',
          'deviceId': 'light_sala',
          'code': 'switch_led',
        });

        // Estado inicial mostra Luz Sala e switch_led selecionados.
        expect(find.text('Luz Sala'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('tuya-function-dropdown')),
          findsOneWidget,
        );
        expect(find.text('switch_led  -  Boolean'), findsOneWidget);

        // Trocar de dispositivo limpa a função selecionada do dispositivo anterior.
        await tester.tap(find.byKey(const ValueKey('tuya-device-dropdown')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Tomada PC').last);
        await tester.pumpAndSettle();

        expect(find.text('Tomada PC'), findsOneWidget);
        expect(find.text('switch_led  -  Boolean'), findsNothing);
        final fnFieldState = tester.state<FormFieldState<String>>(
          find.descendant(
            of: find.byKey(const ValueKey('tuya-function-dropdown')),
            matching: find.byType(DropdownButtonFormField<String>),
          ),
        );
        expect(fnFieldState.value, isNull);

        // Trocar o filtro de cômodo para "Sala" limpa "Tomada PC" (que é do Escritório).
        await tester.tap(find.byKey(const ValueKey('tuya-room-filter')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Sala (1)').last);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('tuya-function-dropdown')),
          findsNothing,
        );
        final devFieldState = tester.state<FormFieldState<String>>(
          find.descendant(
            of: find.byKey(const ValueKey('tuya-device-dropdown')),
            matching: find.byType(DropdownButtonFormField<String>),
          ),
        );
        expect(devFieldState.value, isNull);
      },
    );
  });
}
