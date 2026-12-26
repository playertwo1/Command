import 'dart:convert';
import 'dart:typed_data';

import 'package:command/core/core.dart';
import 'package:command/src/config/config_settings_sections.dart';
import 'package:command/src/stream_deck/triggers/triggers_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FakeHttpAdapter implements HttpClientAdapter {
  final List<DeckTrigger> triggers;
  final List<DeckProfile> profiles;
  final List<String> requests = [];
  TriggerExecutionResult nextTestResult = const TriggerExecutionResult(
    success: true,
    code: 'OK',
    message: 'Executado com sucesso.',
  );

  _FakeHttpAdapter({List<DeckTrigger>? triggers, List<DeckProfile>? profiles})
    : triggers = List<DeckTrigger>.from(triggers ?? const []),
      profiles = List<DeckProfile>.from(profiles ?? const []);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add('${options.method} ${options.path}');

    if (options.method == 'GET' && options.path == '/api/triggers') {
      return _jsonResponse({
        'triggers': triggers.map((t) => t.toJson()).toList(),
      });
    }

    if (options.method == 'GET' &&
        options.path.toLowerCase() == '/api/streamdeck/profiles') {
      return _jsonResponse(profiles.map((p) => p.toJson()).toList());
    }

    if (options.method == 'POST' && options.path == '/api/triggers') {
      final raw = Map<String, dynamic>.from(options.data as Map);
      final incoming = DeckTrigger.fromJson(raw);
      final saved = incoming.copyWith(id: 'trig-${triggers.length + 1}');
      triggers.add(saved);
      return _jsonResponse(saved.toJson(), statusCode: 201);
    }

    if (options.method == 'PUT' && options.path.startsWith('/api/triggers/')) {
      final id = options.path.substring('/api/triggers/'.length);
      final raw = Map<String, dynamic>.from(options.data as Map);
      final updated = DeckTrigger.fromJson(raw).copyWith(id: id);
      final idx = triggers.indexWhere((t) => t.id == id);
      if (idx >= 0) {
        triggers[idx] = updated;
      } else {
        triggers.add(updated);
      }
      return _jsonResponse(updated.toJson());
    }

    if (options.method == 'PATCH' &&
        options.path.startsWith('/api/triggers/') &&
        options.path.endsWith('/enabled')) {
      final id = options.path.substring(
        '/api/triggers/'.length,
        options.path.length - '/enabled'.length,
      );
      final raw = Map<String, dynamic>.from(options.data as Map);
      final idx = triggers.indexWhere((t) => t.id == id);
      if (idx < 0) {
        return _jsonResponse({'error': 'Not found'}, statusCode: 404);
      }
      final updated = triggers[idx].copyWith(enabled: raw['enabled'] == true);
      triggers[idx] = updated;
      return _jsonResponse(updated.toJson());
    }

    if (options.method == 'DELETE' &&
        options.path.startsWith('/api/triggers/')) {
      final id = options.path.substring('/api/triggers/'.length);
      triggers.removeWhere((t) => t.id == id);
      return ResponseBody.fromString('', 204);
    }

    if (options.method == 'POST' &&
        options.path.startsWith('/api/triggers/') &&
        options.path.endsWith('/test')) {
      return _jsonResponse({
        'success': nextTestResult.success,
        'code': nextTestResult.code,
        'message': nextTestResult.message,
      });
    }

    return _jsonResponse({'error': 'Not found'}, statusCode: 404);
  }

  ResponseBody _jsonResponse(Object payload, {int statusCode = 200}) {
    return ResponseBody.fromString(
      jsonEncode(payload),
      statusCode,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

CommandClient _createClient(_FakeHttpAdapter adapter) {
  final dio = Dio(BaseOptions(baseUrl: 'http://localhost:4787'));
  dio.httpClientAdapter = adapter;
  return CommandClient(baseUrl: 'http://localhost:4787', dio: dio);
}

List<DeckProfile> _sampleProfiles() => [
  DeckProfile(
    id: 'prof-1',
    name: 'Stream',
    buttons: [
      DeckButton(
        id: 'btn-1',
        row: 0,
        column: 0,
        label: 'Intro Scene',
        action: DeckAction(type: 'obs', parameters: {'operation': 'scene'}),
      ),
      DeckButton(
        id: 'btn-2',
        row: 0,
        column: 1,
        label: 'Mute Mic',
        action: DeckAction(type: 'mixer', parameters: {'target': 'mic'}),
      ),
    ],
  ),
];

void main() {
  group('TriggersClient', () {
    test('lists, creates, toggles, tests, and deletes triggers', () async {
      final adapter = _FakeHttpAdapter(profiles: _sampleProfiles());
      final client = _createClient(adapter);

      expect(await client.triggers.list(), isEmpty);

      final saved = await client.triggers.create(
        const DeckTrigger(
          id: '',
          name: 'OBS Start',
          enabled: true,
          eventType: 'app_start',
          buttonId: 'btn-1',
          profileId: 'prof-1',
          targetApp: 'obs64',
          cooldownSeconds: 30,
        ),
      );
      expect(saved.id, 'trig-1');
      expect(saved.targetApp, 'obs64');

      final disabled = await client.triggers.setEnabled('trig-1', false);
      expect(disabled.enabled, isFalse);

      final testResult = await client.triggers.test('trig-1');
      expect(testResult.success, isTrue);
      expect(testResult.code, 'OK');

      await client.triggers.delete('trig-1');
      expect(await client.triggers.list(), isEmpty);
    });
  });

  group('TriggersPage', () {
    testWidgets('renders triggers, toggles enabled, tests, and creates', (
      tester,
    ) async {
      final adapter = _FakeHttpAdapter(
        profiles: _sampleProfiles(),
        triggers: const [
          DeckTrigger(
            id: 'trig-1',
            name: 'Morning Lights',
            enabled: true,
            eventType: 'schedule',
            buttonId: 'btn-1',
            profileId: 'prof-1',
            scheduleTime: '08:30',
          ),
        ],
      );
      final client = _createClient(adapter);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: TriggersPage(client: client),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Morning Lights'), findsOneWidget);
      expect(find.textContaining('08:30'), findsOneWidget);
      expect(find.textContaining('Intro Scene'), findsOneWidget);

      // Toggle enabled switch.
      await tester.tap(find.byType(Switch).first);
      await tester.pumpAndSettle();
      expect(adapter.triggers.first.enabled, isFalse);

      // Test trigger.
      await tester.tap(find.byIcon(Icons.play_arrow));
      await tester.pumpAndSettle();
      expect(adapter.requests, contains('POST /api/triggers/trig-1/test'));

      // Create new trigger via dialog.
      await tester.tap(find.byIcon(Icons.add));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'On Startup');
      await tester.tap(find.byType(FilledButton).last);
      await tester.pumpAndSettle();

      expect(adapter.triggers.length, 2);
      expect(adapter.triggers.last.name, 'On Startup');
      expect(adapter.triggers.last.buttonId, 'btn-1');
    });

    testWidgets(
      'ConfigSettingsSections opens TriggersPage from settings tile',
      (tester) async {
        final adapter = _FakeHttpAdapter(profiles: _sampleProfiles());
        final client = _createClient(adapter);

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(),
            home: Scaffold(
              body: SingleChildScrollView(
                child: ConfigSettingsSections(
                  onOpenEncryptedBackup: () {},
                  onOpenLocalBackups: () {},
                  autoOpenSharedUrls: false,
                  onAutoOpenSharedUrlsChanged: (_) {},
                  client: client,
                  guardService: null,
                  currentDeviceId: 'dev-1',
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final tile = find.byKey(const Key('config_triggers_tile'));
        expect(tile, findsOneWidget);
        await tester.ensureVisible(tile);
        await tester.tap(tile);
        await tester.pumpAndSettle();

        expect(find.byType(TriggersPage), findsOneWidget);
      },
    );

    testWidgets(
      'TriggersPage card actions expose item-scoped semantic labels while keeping concise visible text',
      (tester) async {
        final handle = tester.ensureSemantics();
        try {
          final adapter = _FakeHttpAdapter(
            profiles: _sampleProfiles(),
            triggers: [
              const DeckTrigger(
                id: 'trig-named',
                name: 'Morning Lights',
                eventType: 'schedule',
                scheduleTime: '08:00',
                buttonId: 'btn-1',
                enabled: true,
              ),
              const DeckTrigger(
                id: 'trig-unnamed',
                name: '',
                eventType: 'startup',
                buttonId: 'btn-1',
                enabled: true,
              ),
            ],
          );
          final client = _createClient(adapter);

          await tester.pumpWidget(
            MaterialApp(
              theme: ThemeData.dark(),
              home: TriggersPage(client: client),
            ),
          );
          await tester.pumpAndSettle();

          // Visible labels stay concise
          expect(find.text(tr('Testar')), findsNWidgets(2));
          expect(find.text(tr('Editar')), findsNWidgets(2));
          expect(find.text(tr('Excluir')), findsNWidgets(2));

          // Semantic labels include the trigger name (or event fallback)
          expect(
            find.bySemanticsLabel(
              tr('Testar gatilho {name}', {'name': 'Morning Lights'}),
            ),
            findsOneWidget,
          );
          expect(
            find.bySemanticsLabel(
              tr('Editar gatilho {name}', {'name': 'Morning Lights'}),
            ),
            findsOneWidget,
          );
          expect(
            find.bySemanticsLabel(
              tr('Excluir gatilho {name}', {'name': 'Morning Lights'}),
            ),
            findsOneWidget,
          );
          expect(
            find.bySemanticsLabel(
              tr('Testar gatilho {name}', {'name': tr('Ao iniciar o PC')}),
            ),
            findsOneWidget,
          );
        } finally {
          handle.dispose();
        }
      },
    );
  });
}
