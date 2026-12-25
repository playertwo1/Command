import 'dart:convert';

import 'package:command/core/core.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:command/src/stream_deck/actions/action_catalog.dart';
import 'package:command/src/stream_deck/actions/action_picker.dart';
import 'package:command/src/stream_deck/actions/action_schema.dart';
import 'package:command/src/stream_deck/actions/action_type_picker_dialog.dart';
import 'package:command/src/stream_deck/actions/editors/action_editor.dart';
import 'package:command/src/stream_deck/actions/editors/multi_action_editor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:material_ui/material_ui.dart';

class _FakeCommandClient extends CommandClient {
  _FakeCommandClient() : super(baseUrl: 'http://example.invalid');

  final List<DeckAction> executed = [];
  Exception? executeError;

  @override
  Future<void> executeAction(
    DeckAction action, {
    bool confirmed = false,
  }) async {
    executed.add(action);
    if (executeError != null) throw executeError!;
  }

  @override
  Future<List<FieldOption>> getActionOptions(String optionsSource) async =>
      const [];

  @override
  Future<List<Map<String, String>>> getDiscordGuilds() async => const [];
}

Widget _wrap(Widget child) => MaterialApp(
  home: Scaffold(
    body: SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: child,
    ),
  ),
);

void main() {
  final savedSchemas = List<ActionSchema>.from(
    ActionCatalog.instance.schemas.value,
  );

  setUp(() async {
    await GetIt.I.reset();
    GetIt.I.registerSingleton<SignalRService>(SignalRService());
  });

  tearDown(() async {
    ActionCatalog.instance.schemas.value = List<ActionSchema>.from(
      savedSchemas,
    );
    await GetIt.I.reset();
  });

  group('ActionPicker multi-action & privilege parity', () {
    test(
      'ActionPicker.isPrivileged matches ActionPolicy.IsPrivileged for hotkeys and multi',
      () {
        // Allowlisted hotkeys are NOT privileged
        expect(
          ActionPicker.isPrivileged(
            DeckAction(type: 'hotkey', parameters: const {'keys': 'Ctrl+C'}),
          ),
          isFalse,
        );
        expect(
          ActionPicker.isPrivileged(
            DeckAction(type: 'hotkey', parameters: const {'keys': 'Win+D'}),
          ),
          isFalse,
        );
        // Non-allowlisted SendKeys / shell strings ARE privileged
        expect(
          ActionPicker.isPrivileged(
            DeckAction(type: 'hotkey', parameters: const {'keys': '^c'}),
          ),
          isTrue,
        );
        expect(
          ActionPicker.isPrivileged(
            DeckAction(
              type: 'hotkey',
              parameters: const {'keys': 'powershell'},
            ),
          ),
          isTrue,
        );

        // Multi with non-privileged steps + allowlisted hotkey is NOT privileged
        expect(
          ActionPicker.isPrivileged(
            DeckAction(
              type: 'multi',
              parameters: {
                'steps': jsonEncode([
                  {
                    'type': 'obs',
                    'parameters': {'operation': 'setScene', 'scene': 'Live'},
                    'delayMs': 0,
                  },
                  {
                    'type': 'hotkey',
                    'parameters': {'keys': 'Ctrl+C'},
                    'delayMs': 100,
                  },
                ]),
              },
            ),
          ),
          isFalse,
        );

        // Multi with non-allowlisted hotkey, launch_app, or installed catalog_app IS privileged
        expect(
          ActionPicker.isPrivileged(
            DeckAction(
              type: 'multi',
              parameters: {
                'steps': jsonEncode([
                  {
                    'type': 'hotkey',
                    'parameters': {'keys': '^c'},
                  },
                ]),
              },
            ),
          ),
          isTrue,
        );
        expect(
          ActionPicker.isPrivileged(
            DeckAction(
              type: 'multi',
              parameters: {
                'steps': jsonEncode([
                  {
                    'type': 'launch_app',
                    'parameters': {'path': 'cmd.exe'},
                  },
                ]),
              },
            ),
          ),
          isTrue,
        );
        expect(
          ActionPicker.isPrivileged(
            DeckAction(
              type: 'multi',
              parameters: {
                'steps': jsonEncode([
                  {
                    'type': 'catalog_app',
                    'parameters': {'appId': 'installed:abc'},
                  },
                ]),
              },
            ),
          ),
          isTrue,
        );
      },
    );

    testWidgets(
      'ActionPicker exposes Multi-ação on desktop and mobile, and excludeTypes hides it',
      (tester) async {
        for (final isRemote in [false, true]) {
          await tester.pumpWidget(
            _wrap(
              ActionPicker(
                initial: null,
                onChanged: (_) {},
                remote: isRemote,
                suggestLabel: (_) {},
                suggestIcon: (_) {},
              ),
            ),
          );
          await tester.pumpAndSettle();

          await tester.tap(find.byKey(ActionPicker.typePickerKey).first);
          await tester.pumpAndSettle();
          await tester.enterText(
            find.byKey(ActionTypePickerDialog.searchFieldKey),
            'Multi',
          );
          await tester.pumpAndSettle();
          expect(find.text('Multi-ação'), findsWidgets);

          // Close picker
          await tester.tap(find.text(tr('Fechar')));
          await tester.pumpAndSettle();
        }

        // With excludeTypes: {'multi'}, Multi-ação is hidden
        await tester.pumpWidget(
          _wrap(
            ActionPicker(
              initial: null,
              onChanged: (_) {},
              remote: false,
              excludeTypes: const {'multi'},
              suggestLabel: (_) {},
              suggestIcon: (_) {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(ActionPicker.typePickerKey).first);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(ActionTypePickerDialog.searchFieldKey),
          'Multi',
        );
        await tester.pumpAndSettle();
        expect(find.text('Multi-ação'), findsNothing);
      },
    );

    testWidgets(
      'mobile ActionPicker unlocks multi-action containing allowlisted hotkey',
      (tester) async {
        await tester.pumpWidget(
          _wrap(
            ActionPicker(
              initial: DeckAction(
                type: 'multi',
                parameters: {
                  'steps': jsonEncode([
                    {
                      'type': 'hotkey',
                      'parameters': {'keys': 'Ctrl+C'},
                      'delayMs': 0,
                    },
                  ]),
                },
              ),
              onChanged: (_) {},
              remote: true,
              suggestLabel: (_) {},
              suggestIcon: (_) {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byIcon(Icons.lock_outline), findsNothing);
        expect(find.byType(MultiActionEditor), findsOneWidget);
        // Record from keyboard is desktop-only
        expect(find.byKey(const Key('multi_record_button')), findsNothing);
      },
    );
  });

  group('MultiActionEditor', () {
    testWidgets(
      'supports 3 distinct providers, reordering, delay clamping, and continueOnError',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 2400);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final client = _FakeCommandClient();
        GetIt.I.registerSingleton<CommandClient>(client);

        ActionCatalog.instance.schemas.value = [
          ...fallbackActionCatalog,
          const ActionSchema(
            type: 'spotify',
            title: 'Spotify',
            icon: 'music_note',
            category: 'Mídia',
            fields: [
              ActionField(
                key: 'operation',
                label: 'Ação',
                kind: 'select',
                defaultValue: 'playPause',
                options: [
                  FieldOption('playPause', 'Play / Pause'),
                  FieldOption('next', 'Próxima'),
                ],
              ),
            ],
          ),
        ];

        Map<String, String> latest = {};

        final initialSteps = jsonEncode([
          {
            'type': 'obs',
            'parameters': {'operation': 'toggleStream'},
            'delayMs': 0,
            'continueOnError': false,
          },
          {
            'type': 'discord',
            'parameters': {'operation': 'toggleMute'},
            'delayMs': 250,
            'continueOnError': false,
          },
          {
            'type': 'spotify',
            'parameters': {'operation': 'playPause'},
            'delayMs': 500,
            'continueOnError': false,
          },
        ]);

        await tester.pumpWidget(
          _wrap(
            MultiActionEditor(
              args: ActionEditorArgs(
                initial: {'steps': initialSteps},
                onChanged: (p) => latest = p,
                suggestLabel: (_) {},
                suggestIcon: (_) {},
                remote: false,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('OBS Studio'), findsOneWidget);
        expect(find.text('Discord'), findsOneWidget);
        expect(find.text('Spotify'), findsOneWidget);

        // Enable continueOnError on step 2 (Discord, id = 1)
        await tester.ensureVisible(
          find.byKey(const ValueKey('multi_step_continue_1')),
        );
        await tester.tap(find.byKey(const ValueKey('multi_step_continue_1')));
        await tester.pumpAndSettle();

        // Enter out-of-range delay on step 2 (Discord, id = 1) -> clamped to 60000
        await tester.ensureVisible(find.byKey(const ValueKey('d1')));
        await tester.enterText(find.byKey(const ValueKey('d1')), '999999');
        await tester.pumpAndSettle();

        // Move step 2 (Discord, id = 1) UP to position 0
        await tester.ensureVisible(
          find.byKey(const ValueKey('multi_step_up_1')),
        );
        await tester.tap(find.byKey(const ValueKey('multi_step_up_1')));
        await tester.pumpAndSettle();

        final decoded = jsonDecode(latest['steps']!) as List;
        expect(decoded, hasLength(3));
        expect(decoded[0]['type'], 'discord');
        expect(decoded[0]['continueOnError'], isTrue);
        expect(decoded[0]['delayMs'], 60000);
        expect(decoded[1]['type'], 'obs');
        expect(decoded[1]['continueOnError'], isFalse);
        expect(decoded[2]['type'], 'spotify');
      },
    );

    testWidgets(
      'Elgato-imported multi-action round-trips preserving unknown step types and params',
      (tester) async {
        Map<String, String> latest = {};

        final importedSteps = jsonEncode([
          {
            'type': 'obs',
            'parameters': {'operation': 'setScene', 'scene': 'Intro'},
            'delayMs': 150,
          },
          {
            'type': 'custom_elgato_plugin',
            'parameters': {'channel': 'main', 'mode': 'live'},
            'delayMs': 300,
            'continueOnError': true,
          },
        ]);

        await tester.pumpWidget(
          _wrap(
            MultiActionEditor(
              args: ActionEditorArgs(
                initial: {'steps': importedSteps},
                onChanged: (p) => latest = p,
                suggestLabel: (_) {},
                suggestIcon: (_) {},
                remote: false,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.text('custom_elgato_plugin (desconhecido)'),
          findsOneWidget,
        );

        final decoded = jsonDecode(latest['steps']!) as List;
        expect(decoded, hasLength(2));
        expect(decoded[0]['type'], 'obs');
        expect(decoded[0]['parameters']['operation'], 'setScene');
        expect(decoded[0]['delayMs'], 150);
        expect(decoded[0]['continueOnError'], isFalse);

        expect(decoded[1]['type'], 'custom_elgato_plugin');
        expect(decoded[1]['parameters'], {'channel': 'main', 'mode': 'live'});
        expect(decoded[1]['delayMs'], 300);
        expect(decoded[1]['continueOnError'], isTrue);
      },
    );

    testWidgets(
      'inline Test button executes draft multi-action and shows success or error snackbar',
      (tester) async {
        final client = _FakeCommandClient();
        GetIt.I.registerSingleton<CommandClient>(client);

        final initialSteps = jsonEncode([
          {
            'type': 'media',
            'parameters': {'command': 'playpause'},
            'delayMs': 0,
          },
        ]);

        await tester.pumpWidget(
          _wrap(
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

        // 1) Success path
        await tester.ensureVisible(find.byKey(const Key('multi_test_button')));
        await tester.tap(find.byKey(const Key('multi_test_button')));
        await tester.pumpAndSettle();

        expect(client.executed, hasLength(1));
        expect(client.executed.single.type, 'multi');
        final sentSteps =
            jsonDecode(client.executed.single.parameters['steps']!) as List;
        expect(sentSteps.single['type'], 'media');
        expect(find.text('Multi-ação executada com sucesso.'), findsOneWidget);

        // Dismiss snackbar
        ScaffoldMessenger.of(
          tester.element(find.byType(MultiActionEditor)),
        ).clearSnackBars();
        await tester.pumpAndSettle();

        // 2) Error path
        client.executeError = DioException(
          requestOptions: RequestOptions(path: '/api/StreamDeck/execute'),
          response: Response(
            requestOptions: RequestOptions(path: '/api/StreamDeck/execute'),
            statusCode: 500,
            data: {
              'error':
                  'Passo 1 (media) falhou: Não foi possível executar a ação.',
            },
          ),
          type: DioExceptionType.badResponse,
        );

        await tester.tap(find.byKey(const Key('multi_test_button')));
        await tester.pumpAndSettle();

        expect(
          find.text(
            'Falha ao testar multi-ação: Passo 1 (media) falhou: Não foi possível executar a ação.',
          ),
          findsOneWidget,
        );
      },
    );
  });
}
