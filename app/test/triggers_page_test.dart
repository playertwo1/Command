import 'dart:convert';
import 'dart:typed_data';

import 'package:command/core/core.dart';
import 'package:command/src/config/config_settings_sections.dart';
import 'package:command/src/config/triggers_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FakeHttpAdapter implements HttpClientAdapter {
  final List<DeckTriggerData> triggers;
  final List<DeckProfile> profiles;
  final List<String> requests = [];
  TriggerTestResult nextTestResult = const TriggerTestResult(
    executed: true,
    success: true,
    status: 'executed',
  );

  _FakeHttpAdapter({
    List<DeckTriggerData>? triggers,
    List<DeckProfile>? profiles,
  })  : triggers = List<DeckTriggerData>.from(triggers ?? const []),
        profiles = List<DeckProfile>.from(profiles ?? const []);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add('${options.method} ${options.path}');

    if (options.method == 'GET' && options.path == '/api/triggers') {
      return _jsonResponse(triggers.map((t) => t.toJson()).toList());
    }

    if (options.method == 'GET' &&
        options.path.toLowerCase() == '/api/streamdeck/profiles') {
      return _jsonResponse(profiles.map((p) => p.toJson()).toList());
    }

    if (options.method == 'POST' && options.path == '/api/triggers') {
      final raw = Map<String, dynamic>.from(options.data as Map);
      final incoming = DeckTriggerData.fromJson(raw);
      final saved = incoming.id.isEmpty
          ? incoming.copyWith(id: 'trig-${triggers.length + 1}')
          : incoming;
      final idx = triggers.indexWhere((t) => t.id == saved.id);
      if (idx >= 0) {
        triggers[idx] = saved;
      } else {
        triggers.add(saved);
      }
      return _jsonResponse(saved.toJson());
    }

    if (options.method == 'DELETE' && options.path.startsWith('/api/triggers/')) {
      final id = options.path.substring('/api/triggers/'.length);
      triggers.removeWhere((t) => t.id == id);
      return ResponseBody.fromString('', 204);
    }

    if (options.method == 'POST' &&
        options.path.startsWith('/api/triggers/') &&
        options.path.endsWith('/test')) {
      return _jsonResponse({
        'executed': nextTestResult.executed,
        'success': nextTestResult.success,
        'status': nextTestResult.status,
        if (nextTestResult.errorCode != null)
          'errorCode': nextTestResult.errorCode,
        if (nextTestResult.errorMessage != null)
          'errorMessage': nextTestResult.errorMessage,
      });
    }

    return ResponseBody.fromString('{"error":"Not found"}', 404, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    });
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

Widget _wrapApp(Widget child) {
  return MaterialApp(
    theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
    home: child,
  );
}

void main() {
  test('TriggersClient serializes CRUD and test requests', () async {
    final adapter = _FakeHttpAdapter(profiles: _sampleProfiles());
    final client = _createClient(adapter);

    expect(await client.getTriggers(), isEmpty);

    final created = await client.saveTrigger(
      const DeckTriggerData(
        name: 'OBS Launch',
        event: 'app_start',
        parameters: {'process': 'obs64'},
        condition: TriggerConditionData(
          type: 'weekday',
          value: 'mon,tue,wed,thu,fri',
        ),
        cooldownSeconds: 30,
        profileId: 'prof-1',
        buttonId: 'btn-1',
      ),
    );
    expect(created.id, 'trig-1');
    expect(created.name, 'OBS Launch');
    expect(created.condition?.type, 'weekday');

    final list = await client.getTriggers();
    expect(list, hasLength(1));

    final testResult = await client.testTrigger(created.id);
    expect(testResult.success, isTrue);
    expect(testResult.executed, isTrue);

    await client.deleteTrigger(created.id);
    expect(await client.getTriggers(), isEmpty);
  });

  testWidgets('TriggersPage lists, toggles, creates, tests, and deletes triggers',
      (tester) async {
    final adapter = _FakeHttpAdapter(
      profiles: _sampleProfiles(),
      triggers: const [
        DeckTriggerData(
          id: 't1',
          name: 'Morning Deck',
          enabled: true,
          event: 'schedule',
          parameters: {'time': '08:30'},
          profileId: 'prof-1',
          buttonId: 'btn-1',
        ),
      ],
    );
    final client = _createClient(adapter);

    await tester.pumpWidget(_wrapApp(TriggersPage(client: client)));
    await tester.pumpAndSettle();

    expect(find.text('Morning Deck'), findsOneWidget);
    expect(find.textContaining('Stream / Intro Scene'), findsOneWidget);

    // Toggle enabled state
    await tester.tap(find.byKey(const Key('trigger_switch_t1')));
    await tester.pumpAndSettle();
    expect(adapter.triggers.first.enabled, isFalse);

    // Test trigger
    await tester.tap(find.byKey(const Key('trigger_test_t1')));
    await tester.pumpAndSettle();
    expect(adapter.requests, contains('POST /api/triggers/t1/test'));

    // Create a new trigger via dialog
    await tester.tap(find.byKey(const Key('btn_new_trigger')));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('trigger_field_name')),
      'OBS Auto',
    );
    await tester.enterText(
      find.byKey(const Key('trigger_field_process')),
      'obs64.exe',
    );
    await tester.tap(find.byKey(const Key('btn_save_trigger')));
    await tester.pumpAndSettle();

    expect(find.text('OBS Auto'), findsOneWidget);
    expect(adapter.triggers, hasLength(2));

    // Delete initial trigger
    await tester.tap(find.byKey(const Key('trigger_delete_t1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('btn_confirm_delete_trigger')));
    await tester.pumpAndSettle();

    expect(find.text('Morning Deck'), findsNothing);
    expect(adapter.triggers, hasLength(1));
  });

  testWidgets('ConfigSettingsSections navigates to TriggersPage',
      (tester) async {
    final adapter = _FakeHttpAdapter(profiles: _sampleProfiles());
    final client = _createClient(adapter);

    await tester.pumpWidget(
      _wrapApp(
        Scaffold(
          body: SingleChildScrollView(
            child: ConfigSettingsSections(
              onOpenEncryptedBackup: () {},
              onOpenLocalBackups: () {},
              autoOpenSharedUrls: false,
              onAutoOpenSharedUrlsChanged: (_) {},
              client: client,
              guardService: null,
              currentDeviceId: null,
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
  });
}
