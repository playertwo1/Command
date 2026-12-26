import 'dart:async';
import 'dart:convert';

import 'package:command/core/core.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:command/src/stream_deck/actions/editors/action_editor.dart';
import 'package:command/src/stream_deck/actions/editors/multi_action_editor.dart';
import 'package:command/src/stream_deck/buttons/label_template.dart';
import 'package:command/src/stream_deck/widgets/deck_grid_button.dart';
import 'package:command/src/stream_deck/widgets/variable_manager_sheet.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:material_ui/material_ui.dart';

class _FakeVariablesClient extends CommandClient {
  final List<UserVariableModel> store;
  Exception? getError;
  Exception? upsertError;
  Completer<void>? upsertCompleter;
  Completer<void>? deleteCompleter;
  int upsertCalls = 0;

  _FakeVariablesClient(this.store) : super(baseUrl: 'http://127.0.0.1:4787');

  @override
  Future<List<UserVariableModel>> getVariables() async {
    if (getError != null) throw getError!;
    return List<UserVariableModel>.from(store);
  }

  @override
  Future<UserVariableModel> upsertVariable({
    required String name,
    required String type,
    required String value,
    String? initialValue,
  }) async {
    upsertCalls += 1;
    if (upsertCompleter != null) {
      await upsertCompleter!.future;
    }
    if (upsertError != null) throw upsertError!;
    final model = UserVariableModel(
      name: name,
      type: type,
      value: value,
      initialValue: initialValue ?? value,
    );
    store.removeWhere((v) => v.name.toLowerCase() == name.toLowerCase());
    store.add(model);
    return model;
  }

  @override
  Future<void> deleteVariable(String name) async {
    if (deleteCompleter != null) {
      await deleteCompleter!.future;
    }
    store.removeWhere((v) => v.name == name);
  }
}

void main() {
  group('interpolateLabelTemplate', () {
    test('resolves basic tokens and default filters', () {
      const vars = <String, dynamic>{
        'deaths': '4',
        'stream.mode': 'Live',
        'empty': '',
        '_receivedAt': 123456789,
      };

      expect(
        interpolateLabelTemplate('Deaths: {{ vars.deaths }}', vars),
        'Deaths: 4',
      );
      expect(
        interpolateLabelTemplate('Mode: {{ vars.stream.mode }}', vars),
        'Mode: Live',
      );
      expect(
        interpolateLabelTemplate(
          'Deaths: {{ vars.deaths | default:0 }} / {{ vars.missing | default:N/A }}',
          vars,
        ),
        'Deaths: 4 / N/A',
      );
      expect(
        interpolateLabelTemplate('Missing: [{{ vars.missing }}]', vars),
        'Missing: []',
      );
      expect(
        interpolateLabelTemplate(
          'Empty fallback: {{ vars.empty | default:Idle }}',
          vars,
        ),
        'Empty fallback: Idle',
      );
      expect(
        interpolateLabelTemplate('Internal: [{{ vars._receivedAt }}]', vars),
        'Internal: []',
      );
    });

    test('renders malformed templates as literal text without throwing', () {
      const vars = <String, dynamic>{'deaths': '2'};

      expect(
        interpolateLabelTemplate('Unclosed {{ vars.deaths', vars),
        'Unclosed {{ vars.deaths',
      );
      expect(
        interpolateLabelTemplate('Empty {{ }} token', vars),
        'Empty {{ }} token',
      );
      expect(
        interpolateLabelTemplate('Wrong ns {{ other.deaths }}', vars),
        'Wrong ns {{ other.deaths }}',
      );
      expect(
        interpolateLabelTemplate('Bad filter {{ vars.deaths | upper }}', vars),
        'Bad filter {{ vars.deaths | upper }}',
      );
      expect(
        interpolateLabelTemplate('Bad name {{ vars.bad\$name }}', vars),
        'Bad name {{ vars.bad\$name }}',
      );
    });
  });

  group('Reactive DeckGridButton template interpolation', () {
    late SignalRService signalR;

    setUp(() async {
      await GetIt.I.reset();
      signalR = SignalRService();
      GetIt.I.registerSingleton<SignalRService>(signalR);
    });

    tearDown(() async {
      await GetIt.I.reset();
    });

    testWidgets(
      'updates button label and activeLabel immediately on ReceiveVariables',
      (tester) async {
        final button = DeckButton(
          id: 'btn-deaths',
          row: 0,
          column: 0,
          label: 'Deaths: {{ vars.deaths | default:0 }}',
          activeLabel: 'Mode: {{ vars.stream_mode }}',
          toggle: true,
          action: DeckAction(
            type: 'variable',
            parameters: const {
              'name': 'deaths',
              'operation': 'increment',
              'step': '1',
            },
          ),
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(),
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 140,
                  height: 140,
                  child: DeckGridButton(
                    button: button,
                    onTap: () {},
                    onLongPress: () {},
                  ),
                ),
              ),
            ),
          ),
        );

        expect(find.text('Deaths: 0'), findsOneWidget);

        // Update variable via SignalR state without reloading profile
        signalR.seedState('ReceiveVariablesUpdate', {
          'deaths': '7',
          'stream_mode': 'Gaming',
        });
        await tester.pump();
        expect(find.text('Deaths: 7'), findsOneWidget);

        // Toggle button active -> activeLabel is interpolated too
        signalR.seedState('ReceiveButtonToggles', {'btn-deaths': true});
        await tester.pump();
        expect(find.text('Mode: Gaming'), findsOneWidget);

        // Update variable again while active
        signalR.seedState('ReceiveVariablesUpdate', {
          'deaths': '8',
          'stream_mode': 'BRB',
        });
        await tester.pump();
        expect(find.text('Mode: BRB'), findsOneWidget);
      },
    );

    testWidgets('malformed template renders literally without exception', (
      tester,
    ) async {
      final button = DeckButton(
        id: 'btn-malformed',
        row: 0,
        column: 0,
        label: 'Bad {{ vars.broken',
        action: DeckAction(type: 'none'),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 140,
                height: 140,
                child: DeckGridButton(
                  button: button,
                  onTap: () {},
                  onLongPress: () {},
                ),
              ),
            ),
          ),
        ),
      );

      expect(find.text('Bad {{ vars.broken'), findsOneWidget);
    });
  });

  group('MultiActionEditor variable conditions', () {
    testWidgets(
      'shows target and value fields for var_equals and encodes JSON',
      (tester) async {
        Map<String, String> latest = {};
        final initialSteps = jsonEncode([
          {
            'type': 'variable',
            'parameters': {
              'name': 'deaths',
              'operation': 'increment',
              'step': '1',
            },
            'delayMs': 0,
            'continueOnError': false,
            'if': {
              'type': 'var_equals',
              'target': 'stream_mode',
              'value': 'live',
              'negate': false,
            },
          },
        ]);

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(),
            home: Scaffold(
              body: SingleChildScrollView(
                child: MultiActionEditor(
                  args: ActionEditorArgs(
                    initial: {'steps': initialSteps},
                    onChanged: (params) => latest = params,
                    remote: true,
                    profiles: const [],
                    activeProfileId: null,
                    suggestLabel: (_) {},
                    suggestIcon: (_) {},
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('multi_step_cond_target_0_var_equals')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('multi_step_cond_value_0_var_equals')),
          findsOneWidget,
        );

        await tester.enterText(
          find.byKey(const ValueKey('multi_step_cond_value_0_var_equals')),
          'brb',
        );
        await tester.pump();

        final decoded = jsonDecode(latest['steps']!) as List;
        expect(decoded.length, 1);
        final cond = (decoded[0] as Map)['if'] as Map;
        expect(cond['type'], 'var_equals');
        expect(cond['target'], 'stream_mode');
        expect(cond['value'], 'brb');
      },
    );
  });

  group('VariableManagerSheet', () {
    testWidgets('lists, creates, and deletes variables', (tester) async {
      final fakeClient = _FakeVariablesClient([
        const UserVariableModel(
          name: 'deaths',
          type: 'number',
          value: '3',
          initialValue: '0',
        ),
      ]);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(body: VariableManagerSheet(client: fakeClient)),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('variable_row_deaths')), findsOneWidget);
      expect(find.textContaining('{{ vars.deaths }}'), findsOneWidget);

      // Create new variable
      await tester.tap(find.byKey(const Key('variable_manager_add')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('variable_form_name')),
        'stream_mode',
      );
      await tester.enterText(
        find.byKey(const Key('variable_form_value')),
        'live',
      );
      await tester.tap(find.byKey(const Key('variable_form_save')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('variable_row_stream_mode')),
        findsOneWidget,
      );

      // Delete deaths
      await tester.tap(find.byKey(const ValueKey('variable_delete_deaths')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(tr('Excluir')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('variable_row_deaths')), findsNothing);
    });

    testWidgets(
      'edits hyphenated variable, rejects invalid/duplicate names, preserves form on save error, and guards concurrent mutations',
      (tester) async {
        final fakeClient = _FakeVariablesClient([
          const UserVariableModel(
            name: 'obs-scene',
            type: 'string',
            value: 'Intro',
            initialValue: 'Intro',
          ),
          const UserVariableModel(
            name: 'deaths',
            type: 'number',
            value: '3',
            initialValue: '0',
          ),
        ]);

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(),
            home: Scaffold(body: VariableManagerSheet(client: fakeClient)),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Edit hyphenated variable succeeds without validation dead-end
        await tester.tap(find.byKey(const ValueKey('variable_edit_obs-scene')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('variable_form_value')),
          'Gameplay',
        );
        await tester.tap(find.byKey(const Key('variable_form_save')));
        await tester.pumpAndSettle();

        expect(find.textContaining('Gameplay'), findsOneWidget);
        expect(fakeClient.upsertCalls, 1);

        // 2. Rejects leading-digit, case-insensitive _RECEIVEDAT, and case-insensitive duplicate before API call
        await tester.tap(find.byKey(const Key('variable_manager_add')));
        await tester.pumpAndSettle();

        for (final invalid in ['1st_goal', '_RECEIVEDAT']) {
          await tester.enterText(
            find.byKey(const Key('variable_form_name')),
            invalid,
          );
          await tester.tap(find.byKey(const Key('variable_form_save')));
          await tester.pumpAndSettle();
          expect(find.byType(StatusBanner), findsOneWidget);
          expect(fakeClient.upsertCalls, 1);
        }

        // Case-insensitive duplicate naming existing 'deaths'
        await tester.enterText(
          find.byKey(const Key('variable_form_name')),
          'Deaths',
        );
        await tester.tap(find.byKey(const Key('variable_form_save')));
        await tester.pumpAndSettle();
        expect(find.byType(StatusBanner), findsOneWidget);
        expect(find.textContaining('deaths'), findsWidgets);
        expect(fakeClient.upsertCalls, 1);

        // 3. Save error keeps dialog open with entered values intact
        fakeClient.upsertError = Exception('Limit reached');
        await tester.enterText(
          find.byKey(const Key('variable_form_name')),
          'stream-mode',
        );
        await tester.enterText(
          find.byKey(const Key('variable_form_value')),
          'brb',
        );
        await tester.tap(find.byKey(const Key('variable_form_save')));
        await tester.pumpAndSettle();

        expect(find.byType(AlertDialog), findsOneWidget);
        expect(find.byType(StatusBanner), findsOneWidget);
        expect(find.text('stream-mode'), findsOneWidget);
        expect(find.text('brb'), findsOneWidget);

        // Retry succeeds once error clears
        fakeClient.upsertError = null;
        await tester.tap(find.byKey(const Key('variable_form_save')));
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);
        expect(
          find.byKey(const ValueKey('variable_row_stream-mode')),
          findsOneWidget,
        );

        // 4. Busy guard during in-flight delete disables add/refresh/other row actions
        final deleteGate = Completer<void>();
        fakeClient.deleteCompleter = deleteGate;
        await tester.tap(find.byKey(const ValueKey('variable_delete_deaths')));
        await tester.pumpAndSettle();
        await tester.tap(find.text(tr('Excluir')));
        await tester.pump();

        expect(
          tester
              .widget<FilledButton>(
                find.byKey(const Key('variable_manager_add')),
              )
              .onPressed,
          isNull,
        );
        expect(
          tester
              .widget<AccessibleIconButton>(
                find.byKey(const Key('variable_manager_refresh')),
              )
              .onPressed,
          isNull,
        );
        expect(find.byType(CircularProgressIndicator), findsOneWidget);

        deleteGate.complete();
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('variable_row_deaths')), findsNothing);
      },
    );

    testWidgets(
      'exposes level-2 heading, SectionStateView error live region, and item-scoped tooltips',
      (tester) async {
        final handle = tester.ensureSemantics();
        try {
          final fakeClient = _FakeVariablesClient([
            const UserVariableModel(
              name: 'deaths',
              type: 'number',
              value: '3',
              initialValue: '0',
            ),
          ]);

          await tester.pumpWidget(
            MaterialApp(
              theme: ThemeData.dark(),
              home: Scaffold(body: VariableManagerSheet(client: fakeClient)),
            ),
          );
          await tester.pumpAndSettle();

          // Heading semantics on sheet title
          final headerSemantics = tester
              .getSemantics(find.text(tr('Variáveis personalizadas')))
              .getSemanticsData();
          expect(headerSemantics.flagsCollection.isHeader, isTrue);
          expect(headerSemantics.headingLevel, 2);

          // Item-scoped tooltips on row actions
          final editBtn = tester.widget<AccessibleIconButton>(
            find.byKey(const ValueKey('variable_edit_deaths')),
          );
          final deleteBtn = tester.widget<AccessibleIconButton>(
            find.byKey(const ValueKey('variable_delete_deaths')),
          );
          expect(editBtn.tooltip, contains('deaths'));
          expect(deleteBtn.tooltip, contains('deaths'));

          // Load failure uses SectionStateView with error kind and live region
          fakeClient.getError = Exception('offline');
          await tester.tap(find.byKey(const Key('variable_manager_refresh')));
          await tester.pumpAndSettle();

          final stateView = find.byType(SectionStateView);
          expect(stateView, findsOneWidget);
          expect(
            tester.widget<SectionStateView>(stateView).kind,
            SectionStateKind.error,
          );
          expect(
            tester
                .getSemantics(find.byType(AccessibleStatusRegion))
                .getSemanticsData()
                .flagsCollection
                .isLiveRegion,
            isTrue,
          );
        } finally {
          handle.dispose();
        }
      },
    );
  });
}
