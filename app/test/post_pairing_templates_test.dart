import 'package:command/core/core.dart';
import 'package:command/src/config/config_page.dart';
import 'package:command/src/config/control_pairing_credential.dart';
import 'package:command/src/config/pairing_flow.dart';
import 'package:command/src/stream_deck/widgets/starter_templates_sheet.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeOnboardingClient extends CommandClient {
  _FakeOnboardingClient({
    required this.profiles,
    required this.templates,
  }) : super(baseUrl: 'http://127.0.0.1:4787');

  List<DeckProfile> profiles;
  List<StarterTemplateSummary> templates;
  final List<String> appliedTemplateIds = [];

  @override
  Future<List<DeckProfile>> getProfiles() async => profiles;

  @override
  Future<List<StarterTemplateSummary>> getStarterTemplates() async => templates;

  @override
  Future<DeckProfile> applyStarterTemplate(String templateId) async {
    appliedTemplateIds.add(templateId);
    final match = templates.firstWhere((t) => t.id == templateId);
    final created = DeckProfile(
      id: 'profile-$templateId',
      name: match.name,
      rows: match.rows,
      columns: match.columns,
      autoSwitchApps: match.autoSwitchApps,
      buttons: [
        DeckButton(
          id: 'btn-$templateId',
          row: 0,
          column: 0,
          label: match.name,
        ),
      ],
    );
    profiles = [...profiles, created];
    return created;
  }
}

List<StarterTemplateSummary> _sampleAppTemplates() => const [
      StarterTemplateSummary(
        id: 'obs-studio',
        name: 'OBS Studio',
        description: 'Transmissão, gravação e câmera virtual do OBS.',
        category: 'Apps',
        icon: 'videocam',
        rows: 3,
        columns: 4,
        buttonCount: 12,
        autoSwitchApps: ['obs64', 'obs32'],
        requiredIntegration: 'obs',
        previewButtons: [
          StarterTemplateButtonPreview(
            label: 'Transmitir',
            iconName: 'videocam',
            backgroundColor: '#DC2626',
            actionType: 'obs',
          ),
        ],
      ),
      StarterTemplateSummary(
        id: 'discord',
        name: 'Discord',
        description: 'Microfone, ensurdecer e volume via Discord RPC.',
        category: 'Apps',
        icon: 'headset_mic',
        rows: 3,
        columns: 4,
        buttonCount: 11,
        autoSwitchApps: ['Discord'],
        requiredIntegration: 'discord',
        previewButtons: [
          StarterTemplateButtonPreview(
            label: 'Mutar Mic',
            iconName: 'mic_off',
            backgroundColor: '#5865F2',
            actionType: 'discord',
          ),
        ],
      ),
      StarterTemplateSummary(
        id: 'vs-code',
        name: 'VS Code',
        description: 'Paleta de comandos, depuração e Pomodoro.',
        category: 'Apps',
        icon: 'code',
        rows: 3,
        columns: 4,
        buttonCount: 12,
        autoSwitchApps: ['Code'],
        previewButtons: [
          StarterTemplateButtonPreview(
            label: 'Paleta',
            iconName: 'code',
            backgroundColor: '#007ACC',
            actionType: 'hotkey',
          ),
        ],
      ),
    ];

void main() {
  setUp(() async {
    await GetIt.I.reset();
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  tearDown(() async {
    await GetIt.I.reset();
  });

  test('StarterTemplateSummary.fromJson parses autoSwitchApps and requiredIntegration', () {
    final summary = StarterTemplateSummary.fromJson({
      'id': 'obs-studio',
      'name': 'OBS Studio',
      'description': 'OBS controls',
      'category': 'Apps',
      'icon': 'videocam',
      'rows': 3,
      'columns': 4,
      'buttonCount': 12,
      'autoSwitchApps': ['obs64', 'obs32'],
      'requiredIntegration': 'obs',
      'previewButtons': [],
    });

    expect(summary.autoSwitchApps, ['obs64', 'obs32']);
    expect(summary.requiredIntegration, 'obs');
  });

  testWidgets(
    'pairing with empty PC deck opens starter template picker; Skip goes to /home without modifying profiles',
    (tester) async {
      final client = _FakeOnboardingClient(
        profiles: [DeckProfile(id: 'default', name: 'Padrão', buttons: [])],
        templates: _sampleAppTemplates(),
      );
      GetIt.I.registerSingleton<CommandClient>(client);

      final pin = List.filled(64, 'a').join();
      final unifiedQr =
          'command://control-pair?ip=192.168.10.30&httpPort=4787&port=4788&ticket=Ticket_EmptyDeck_123456&pin=$pin';

      await tester.pumpWidget(
        MaterialApp(
          routes: {
            '/': (_) => ConfigPage(
                  scanQr: (_, {hintOverride}) async => unifiedQr,
                  pairingFlow: PairingFlow(
                    exchangeTicket: (_) async => const ControlPairingCredential(
                      deviceId: '11111111-2222-3333-4444-555555555555',
                      credential: 'CREDENTIAL_EMPTY_DECK',
                      apiKey: 'api-key-empty',
                    ),
                    fetchName: (_) async {},
                    applyConnection: (_, __, {certificatePin}) async {},
                  ),
                ),
            '/home': (_) => const Scaffold(body: Text('home-route')),
          },
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Parear (QR)'));
      await tester.pumpAndSettle();

      // Picker should be open before /home with auto-switch badges and integration hints.
      expect(find.byType(StarterTemplatesDialog), findsOneWidget);
      expect(find.text('OBS Studio'), findsOneWidget);
      expect(find.text('Auto: obs64, obs32'), findsOneWidget);
      expect(find.text('Configurar: OBS WebSocket'), findsOneWidget);
      expect(find.text('home-route'), findsNothing);

      // Tapping Skip navigates to /home without applying any templates.
      await tester.tap(find.text('Pular'));
      await tester.pumpAndSettle();

      expect(find.text('home-route'), findsOneWidget);
      expect(client.appliedTemplateIds, isEmpty);
    },
  );

  testWidgets(
    'post-pairing picker supports multi-select and applies multiple templates before /home',
    (tester) async {
      final client = _FakeOnboardingClient(
        profiles: [DeckProfile(id: 'default', name: 'Padrão', buttons: [])],
        templates: _sampleAppTemplates(),
      );
      GetIt.I.registerSingleton<CommandClient>(client);

      const legacyQr = 'command://pair?ip=192.168.10.31&port=4787&key=legacy-key';

      await tester.pumpWidget(
        MaterialApp(
          routes: {
            '/': (_) => ConfigPage(
                  scanQr: (_, {hintOverride}) async => legacyQr,
                  pairingFlow: PairingFlow(
                    fetchName: (_) async {},
                    applyConnection: (_, __, {certificatePin}) async {},
                  ),
                ),
            '/home': (_) => const Scaffold(body: Text('home-route')),
          },
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Parear (QR)'));
      await tester.pumpAndSettle();

      expect(find.byType(StarterTemplatesDialog), findsOneWidget);

      // Select OBS Studio and VS Code in one pass.
      await tester.tap(find.text('OBS Studio'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('VS Code'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('VS Code'));
      await tester.pumpAndSettle();

      expect(find.text('Aplicar 2 modelos'), findsOneWidget);

      await tester.tap(find.text('Aplicar 2 modelos'));
      await tester.pumpAndSettle();

      expect(client.appliedTemplateIds, ['obs-studio', 'vs-code']);
      expect(find.text('home-route'), findsOneWidget);
    },
  );

  testWidgets(
    'pairing with a configured PC that already has buttons skips picker and goes directly to /home',
    (tester) async {
      final client = _FakeOnboardingClient(
        profiles: [
          DeckProfile(
            id: 'configured',
            name: 'Meu Deck',
            buttons: [
              DeckButton(id: 'b1', row: 0, column: 0, label: 'Play'),
            ],
          ),
        ],
        templates: _sampleAppTemplates(),
      );
      GetIt.I.registerSingleton<CommandClient>(client);

      final pin = List.filled(64, 'b').join();
      final unifiedQr =
          'command://control-pair?ip=192.168.10.32&httpPort=4787&port=4788&ticket=Ticket_Configured_1234&pin=$pin';

      await tester.pumpWidget(
        MaterialApp(
          routes: {
            '/': (_) => ConfigPage(
                  scanQr: (_, {hintOverride}) async => unifiedQr,
                  pairingFlow: PairingFlow(
                    exchangeTicket: (_) async => const ControlPairingCredential(
                      deviceId: '22222222-3333-4444-5555-666666666666',
                      credential: 'CREDENTIAL_CONFIGURED',
                      apiKey: 'api-key-configured',
                    ),
                    fetchName: (_) async {},
                    applyConnection: (_, __, {certificatePin}) async {},
                  ),
                ),
            '/home': (_) => const Scaffold(body: Text('home-route')),
          },
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Parear (QR)'));
      await tester.pumpAndSettle();

      expect(find.byType(StarterTemplatesDialog), findsNothing);
      expect(find.text('home-route'), findsOneWidget);
      expect(client.appliedTemplateIds, isEmpty);
    },
  );
}
