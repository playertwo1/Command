import 'dart:async';

import 'package:command/core/core.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:command/src/stream_deck/stream_deck_page.dart';
import 'package:command/src/stream_deck/triggers/triggers_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockCommandClient extends Mock implements CommandClient {}

class _MockTriggersClient extends Mock implements TriggersClient {}

void main() {
  late _MockCommandClient client;
  late _MockTriggersClient triggersClient;
  late SignalRService signalR;

  final sampleProfile = DeckProfile(
    id: 'p1',
    name: 'Perfil Principal Muito Longo Para Testar Truncamento',
    revision: 'rev-1',
    buttons: [
      DeckButton(
        id: 'b1',
        label: 'Alternar Cena Principal do OBS Studio em Alta Qualidade',
        row: 0,
        column: 0,
        action: DeckAction(type: 'hotkey'),
      ),
    ],
  );

  const sampleTrigger = DeckTrigger(
    id: 't1',
    name: 'Abrir OBS',
    enabled: true,
    eventType: 'app_start',
    buttonId: 'b1',
    profileId: 'p1',
    targetApp: 'obs64',
  );

  setUpAll(() {
    registerFallbackValue(sampleTrigger);
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await GetIt.I.reset();
    client = _MockCommandClient();
    triggersClient = _MockTriggersClient();
    signalR = SignalRService();
    when(() => client.triggers).thenReturn(triggersClient);
    when(() => client.getProfiles()).thenAnswer((_) async => [sampleProfile]);
    when(() => client.saveLayout(any(), any())).thenAnswer((_) async {});
    when(() => triggersClient.list()).thenAnswer((_) async => [sampleTrigger]);
    GetIt.I.registerSingleton<CommandClient>(client);
    GetIt.I.registerSingleton<SignalRService>(signalR);
  });

  tearDown(() async {
    await GetIt.I.reset();
  });

  testWidgets('Compact DeckAppBar overflow menu opens TriggersPage', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: StreamDeckPage(onToggleFullscreen: () {}, isFullscreen: false),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('deck_app_bar_more_actions')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('deck_menu_triggers')));
    await tester.pumpAndSettle();

    expect(find.byType(TriggersPage), findsOneWidget);
    expect(find.text('Abrir OBS'), findsOneWidget);
  });

  testWidgets(
    'TriggersPage renders at 320dp width with zero overflow and per-card test spinner',
    (tester) async {
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final testCompleter = Completer<TriggerExecutionResult>();
      when(
        () => triggersClient.test('t1'),
      ).thenAnswer((_) => testCompleter.future);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: TriggersPage(client: client, initialProfiles: [sampleProfile]),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tester.tap(find.byKey(const ValueKey('trigger_test_t1')));
      await tester.pump();

      // Full-page loading view must NOT appear; only the card test button is disabled.
      expect(find.byType(ListView), findsOneWidget);
      final btn = tester.widget<TextButton>(
        find.byKey(const ValueKey('trigger_test_t1')),
      );
      expect(btn.onPressed, isNull);

      testCompleter.complete(
        const TriggerExecutionResult(success: true, code: 'ok', message: 'OK'),
      );
      await tester.pumpAndSettle();
      expect(find.text('Gatilho executado com sucesso.'), findsOneWidget);
    },
  );

  testWidgets(
    'TriggerEditorSheet validates inputs and retains state on HTTP 400 error',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      when(() => triggersClient.create(any())).thenThrow(
        DioException(
          requestOptions: RequestOptions(path: '/api/triggers'),
          response: Response(
            requestOptions: RequestOptions(path: '/api/triggers'),
            statusCode: 400,
            data: {
              'error': 'Ações destrutivas não são permitidas em gatilhos.',
            },
          ),
          type: DioExceptionType.badResponse,
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: TriggersPage(client: client, initialProfiles: [sampleProfile]),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('triggers_add_button')));
      await tester.pumpAndSettle();

      // Switch to schedule, enter malformed time -> validation error keeps sheet open
      await tester.enterText(
        find.byKey(const ValueKey('trigger_name_field')),
        'Meu Gatilho',
      );
      await tester.tap(find.byKey(const ValueKey('trigger_event_dropdown')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Horário agendado').last);
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const ValueKey('trigger_schedule_time_field')),
        '99:99',
      );
      await tester.tap(
        find.byKey(const ValueKey('trigger_editor_save_button')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Informe um horário válido (HH:mm).'), findsOneWidget);

      // Fix time, toggle weekday chip, submit -> HTTP 400 keeps sheet open with error & inputs
      await tester.enterText(
        find.byKey(const ValueKey('trigger_schedule_time_field')),
        '09:30',
      );
      await tester.tap(find.byKey(const ValueKey('trigger_weekday_mon')));
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const ValueKey('trigger_editor_save_button')),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('trigger_editor_error_banner')),
        findsOneWidget,
      );
      expect(
        find.text('Ações destrutivas não são permitidas em gatilhos.'),
        findsOneWidget,
      );
      expect(find.text('Meu Gatilho'), findsOneWidget);
    },
  );
}
