import 'dart:convert';

import 'package:command/core/core.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:command/src/stream_deck/actions/editors/action_editor.dart';
import 'package:command/src/stream_deck/actions/editors/discord_action_editor.dart';
import 'package:command/src/stream_deck/actions/editors/mixer_action_editor.dart';
import 'package:command/src/stream_deck/actions/editors/multi_action_editor.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:mocktail/mocktail.dart';

class _MockCommandClient extends Mock implements CommandClient {}

void main() {
  late _MockCommandClient client;
  late SignalRService signalR;

  setUp(() async {
    await GetIt.I.reset();
    client = _MockCommandClient();
    signalR = SignalRService();
    GetIt.I.registerSingleton<CommandClient>(client);
    GetIt.I.registerSingleton<SignalRService>(signalR);
  });

  tearDown(() async => GetIt.I.reset());

  Widget wrapEditor(Widget child) => MaterialApp(
    home: Scaffold(
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: child,
      ),
    ),
  );

  group('MixerActionEditor dropdown resets', () {
    testWidgets(
      'trocar tipo de dispositivo reseta dispositivo e trocar alvo reseta operação',
      (tester) async {
        when(() => client.getOutputs()).thenAnswer(
          (_) async => [
            MixerEntity(
              id: 'out_1',
              device: MixerMaster(
                id: 'out_1',
                title: 'Fone USB',
                volume: 80,
                mute: false,
              ),
              config: MixerConfig(),
              volume: 80,
              mute: false,
            ),
          ],
        );
        when(() => client.getInputs()).thenAnswer(
          (_) async => [
            MixerEntity(
              id: 'in_1',
              device: MixerMaster(
                id: 'in_1',
                title: 'Mic Condensador',
                volume: 90,
                mute: false,
              ),
              config: MixerConfig(),
              volume: 90,
              mute: false,
            ),
          ],
        );

        final emitted = <Map<String, String>>[];
        await tester.pumpWidget(
          wrapEditor(
            MixerActionEditor(
              args: ActionEditorArgs(
                initial: const {
                  'deviceId': 'out_1',
                  'deviceKind': 'output',
                  'operation': 'setVolume',
                  'volume': '60',
                },
                onChanged: emitted.add,
                suggestLabel: (_) {},
                suggestIcon: (_) {},
                remote: false,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Estado inicial carregou o dispositivo de saída e a operação Definir volume.
        expect(find.text('Fone USB'), findsOneWidget);
        expect(find.text('Definir volume'), findsOneWidget);

        // Troca o tipo para Entrada -> dispositivo deve voltar para Padrão do Windows.
        await tester.tap(find.text('Saída (alto-falante/fone)'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Entrada (microfone)').last);
        await tester.pumpAndSettle();

        expect(find.text('Fone USB'), findsNothing);
        expect(find.text('Padrão do Windows'), findsOneWidget);
        expect(emitted.last['deviceId'], 'default');

        // Troca o alvo para Aplicativo (processo) -> operação setVolume reseta para Alternar mudo.
        await tester.tap(find.text('Dispositivo do Windows'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Aplicativo (processo)').last);
        await tester.pumpAndSettle();

        expect(find.text('Definir volume'), findsNothing);
        expect(find.text('Alternar mudo'), findsOneWidget);
        expect(emitted.last['operation'], 'toggleMute');
      },
    );
  });

  group('DiscordActionEditor dropdown resets', () {
    testWidgets(
      'trocar servidor reseta o canal de voz sem manter seleção anterior',
      (tester) async {
        signalR.discordState.value = {'configured': true, 'connected': true};
        when(() => client.getDiscordState()).thenAnswer((_) async => null);
        when(() => client.getDiscordGuilds()).thenAnswer(
          (_) async => [
            {'id': 'g1', 'name': 'Servidor A'},
            {'id': 'g2', 'name': 'Servidor B'},
          ],
        );
        when(() => client.getDiscordChannels('g1')).thenAnswer(
          (_) async => [
            {'id': 'c1', 'name': 'Geral A'},
          ],
        );
        when(() => client.getDiscordChannels('g2')).thenAnswer(
          (_) async => [
            {'id': 'c2', 'name': 'Geral B'},
          ],
        );

        await tester.pumpWidget(
          wrapEditor(
            DiscordActionEditor(
              args: ActionEditorArgs(
                initial: const {'operation': 'joinChannel'},
                onChanged: (_) {},
                suggestLabel: (_) {},
                suggestIcon: (_) {},
                remote: false,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Seleciona Servidor A e Canal Geral A.
        await tester.tap(find.text('Servidor'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Servidor A').last);
        await tester.pumpAndSettle();

        await tester.tap(find.text('Canal de voz'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Geral A').last);
        await tester.pumpAndSettle();
        expect(find.text('Geral A'), findsOneWidget);

        // Troca para Servidor B -> o dropdown de canal deve limpar "Geral A".
        await tester.tap(find.text('Servidor A'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Servidor B').last);
        await tester.pumpAndSettle();

        expect(find.text('Geral A'), findsNothing);
        final channelField = tester.state<FormFieldState<String>>(
          find.byType(DropdownButtonFormField<String>).at(2),
        );
        expect(channelField.value, isNull);
      },
    );
  });

  group('MultiActionEditor step deletion', () {
    testWidgets(
      'remover primeiro passo mantém o tipo correto no passo restante',
      (tester) async {
        final initialSteps = jsonEncode([
          {
            'type': 'hotkey',
            'parameters': {'keys': 'Ctrl+C'},
            'delayMs': 100,
          },
          {
            'type': 'obs',
            'parameters': {'operation': 'toggleStream'},
            'delayMs': 200,
          },
        ]);

        await tester.pumpWidget(
          wrapEditor(
            MultiActionEditor(
              args: ActionEditorArgs(
                initial: {'steps': initialSteps},
                onChanged: (_) {},
                suggestLabel: (_) {},
                suggestIcon: (_) {},
                remote: false,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Atalho de teclado'), findsOneWidget);
        expect(find.text('OBS Studio'), findsOneWidget);

        // Remove o primeiro passo (hotkey).
        await tester.tap(find.byIcon(Icons.delete_outline).first);
        await tester.pumpAndSettle();

        // O passo restante deve manter o tipo "OBS Studio".
        expect(find.text('Atalho de teclado'), findsNothing);
        expect(find.text('OBS Studio'), findsOneWidget);
      },
    );
  });
}
