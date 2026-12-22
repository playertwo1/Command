import 'package:command/core/core.dart';
import 'package:command/src/config/obs_settings_page.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:command/src/stream_deck/widgets/starter_templates_sheet.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:material_ui/material_ui.dart';

class _FakeIntegrationsClient extends IntegrationsClient {
  _FakeIntegrationsClient(super.transport);

  List<IntegrationSummary> integrationsResponse = const [];
  bool failGetIntegrations = false;
  int getIntegrationsCalls = 0;

  @override
  Future<List<IntegrationSummary>> getIntegrations() async {
    getIntegrationsCalls++;
    if (failGetIntegrations) {
      throw DioException(
        requestOptions: RequestOptions(path: '/api/integrations'),
      );
    }
    return integrationsResponse;
  }

  @override
  Future<ObsState?> getObsState({bool throwOnError = false}) async =>
      const ObsState(connected: false);
}

class _FakeStarterTemplatesClient extends CommandClient {
  _FakeStarterTemplatesClient({
    required this.templates,
    List<IntegrationSummary> integrations = const [],
    bool failGetIntegrations = false,
  }) : super(baseUrl: 'http://127.0.0.1:4787') {
    _fakeIntegrations = _FakeIntegrationsClient(transport)
      ..integrationsResponse = integrations
      ..failGetIntegrations = failGetIntegrations;
  }

  late final _FakeIntegrationsClient _fakeIntegrations;
  final List<StarterTemplateSummary> templates;
  final List<String> appliedTemplateIds = [];
  final Set<String> failOnceTemplateIds = {};

  @override
  IntegrationsClient get integrations => _fakeIntegrations;

  @override
  Future<List<StarterTemplateSummary>> getStarterTemplates() async => templates;

  @override
  Future<DeckProfile> applyStarterTemplate(String templateId) async {
    appliedTemplateIds.add(templateId);
    if (failOnceTemplateIds.remove(templateId)) {
      throw DioException(
        requestOptions: RequestOptions(
          path: '/api/streamdeck/templates/$templateId/apply',
        ),
      );
    }
    final match = templates.firstWhere((t) => t.id == templateId);
    return DeckProfile(
      id: 'profile-$templateId-${appliedTemplateIds.length}',
      name: match.name,
      rows: match.rows,
      columns: match.columns,
      buttons: [
        DeckButton(
          id: 'btn-$templateId',
          row: 0,
          column: 0,
          label: match.name,
        ),
      ],
    );
  }
}

List<StarterTemplateSummary> _allEightTemplatesLegacyOrder() => const [
      StarterTemplateSummary(
        id: 'obs-studio',
        name: 'OBS Studio',
        description:
            'Transmissão, gravação, câmera virtual, replay buffer e captura de cena nativos do OBS.',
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
          ),
          StarterTemplateButtonPreview(
            label: 'Gravar',
            iconName: 'movie',
            backgroundColor: '#B91C1C',
          ),
          StarterTemplateButtonPreview(
            label: 'Câmera Virtual',
            iconName: 'camera',
            backgroundColor: '#2563EB',
          ),
          StarterTemplateButtonPreview(
            label: 'Replay Buffer',
            iconName: 'bolt',
            backgroundColor: '#7C3AED',
          ),
          StarterTemplateButtonPreview(
            label: 'Capturar Cena',
            iconName: 'screenshot',
            backgroundColor: '#0F766E',
          ),
          StarterTemplateButtonPreview(
            label: 'Mudo Mic',
            iconName: 'mic_off',
            backgroundColor: '#991B1B',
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
          ),
        ],
      ),
      StarterTemplateSummary(
        id: 'spotify',
        name: 'Spotify',
        description: 'Reprodução, curtir, aleatório e volume pelo Spotify.',
        category: 'Apps',
        icon: 'music_note',
        rows: 3,
        columns: 4,
        buttonCount: 10,
        autoSwitchApps: ['Spotify'],
        requiredIntegration: 'spotify',
        previewButtons: [
          StarterTemplateButtonPreview(
            label: 'Curtir',
            iconName: 'favorite',
            backgroundColor: '#15803D',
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
          ),
        ],
      ),
      StarterTemplateSummary(
        id: 'media-audio',
        name: 'Mídia e Áudio',
        description: 'Controles de reprodução, volume, microfone e faixa atual.',
        category: 'Mídia',
        icon: 'music_note',
        rows: 3,
        columns: 4,
        buttonCount: 10,
        previewButtons: [
          StarterTemplateButtonPreview(
            label: 'Play / Pause',
            iconName: 'play',
            backgroundColor: '#2563EB',
          ),
          StarterTemplateButtonPreview(
            label: 'Vol +',
            iconName: 'volume_up',
            backgroundColor: '#0D9488',
          ),
        ],
      ),
      StarterTemplateSummary(
        id: 'productivity',
        name: 'Atalhos de Produtividade',
        description:
            'Atalhos seguros de teclado, Pomodoro, cronômetro e relógio.',
        category: 'Utilidades',
        icon: 'keyboard',
        rows: 3,
        columns: 4,
        buttonCount: 12,
        previewButtons: [
          StarterTemplateButtonPreview(
            label: 'Pomodoro',
            iconName: 'timer',
            backgroundColor: '#9333EA',
          ),
        ],
      ),
      StarterTemplateSummary(
        id: 'streaming',
        name: 'Controles de Live',
        description: 'Mudo, transmissão e gravação no OBS, mídia e contador.',
        category: 'Streaming',
        icon: 'videocam',
        rows: 3,
        columns: 4,
        buttonCount: 11,
        requiredIntegration: 'obs',
        previewButtons: [
          StarterTemplateButtonPreview(
            label: 'Contador',
            iconName: 'flag',
            backgroundColor: '#9333EA',
          ),
        ],
      ),
      StarterTemplateSummary(
        id: 'system-monitor',
        name: 'Monitor do Sistema',
        description: 'CPU, memória, GPU, rede, temperatura e áudio.',
        category: 'Sistema',
        icon: 'memory',
        rows: 3,
        columns: 4,
        buttonCount: 11,
        previewButtons: [
          StarterTemplateButtonPreview(
            label: 'CPU',
            iconName: 'memory',
            backgroundColor: '#1E293B',
          ),
        ],
      ),
    ];

Future<void> _pumpDialog(
  WidgetTester tester, {
  bool onboardingMode = true,
  Size size = const Size(390, 844),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData.dark(useMaterial3: true),
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: ElevatedButton(
              onPressed: () => StarterTemplatesDialog.show(
                context,
                onboardingMode: onboardingMode,
              ),
              child: const Text('Abrir modelos'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Abrir modelos'));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() async {
    await GetIt.I.reset();
    GetIt.I.registerSingleton<SignalRService>(SignalRService());
  });

  tearDown(() async {
    await GetIt.I.reset();
  });

  testWidgets(
    'groups zero-setup templates above integration templates and keeps docked preview visible on 390x844',
    (tester) async {
      final client = _FakeStarterTemplatesClient(
        templates: _allEightTemplatesLegacyOrder(),
      );
      GetIt.I.registerSingleton<CommandClient>(client);

      await _pumpDialog(tester);

      expect(find.text('Prontos para usar'), findsOneWidget);
      expect(find.text('Requer integração'), findsOneWidget);

      final readyHeaderY = tester.getTopLeft(find.text('Prontos para usar')).dy;
      final integrationHeaderY =
          tester.getTopLeft(find.text('Requer integração')).dy;
      expect(readyHeaderY, lessThan(integrationHeaderY));

      // All zero-setup templates appear above integration-dependent templates.
      final vsCodeY = tester.getTopLeft(find.text('VS Code')).dy;
      final mediaY = tester.getTopLeft(find.text('Mídia e Áudio')).dy;
      final prodY = tester.getTopLeft(find.text('Atalhos de Produtividade')).dy;
      final sysMonY = tester.getTopLeft(find.text('Monitor do Sistema')).dy;
      final obsY = tester.getTopLeft(find.text('OBS Studio')).dy;

      expect(vsCodeY, lessThan(integrationHeaderY));
      expect(mediaY, lessThan(integrationHeaderY));
      expect(prodY, lessThan(integrationHeaderY));
      expect(sysMonY, lessThan(integrationHeaderY));
      expect(obsY, greaterThan(integrationHeaderY));

      // Docked preview panel is visible on 390x844 without scrolling.
      final dockedPreview =
          find.byKey(const Key('starter-templates-docked-preview'));
      expect(dockedPreview, findsOneWidget);
      final previewRect = tester.getRect(dockedPreview);
      expect(previewRect.bottom, lessThanOrEqualTo(844));
      expect(find.text('Prévia: VS Code (12 botões)'), findsOneWidget);

      // Tapping another ready card updates the docked preview immediately.
      await tester.tap(find.text('Mídia e Áudio'));
      await tester.pumpAndSettle();
      expect(find.text('Prévia: Mídia e Áudio (10 botões)'), findsOneWidget);
      expect(find.text('Play / Pause'), findsOneWidget);
    },
  );

  testWidgets(
    'hides unconfigured warning for connected integrations and opens setup screen with refresh on return',
    (tester) async {
      final client = _FakeStarterTemplatesClient(
        templates: _allEightTemplatesLegacyOrder(),
        integrations: const [
          IntegrationSummary(name: 'discord', connected: true),
          IntegrationSummary(name: 'obs', connected: false),
        ],
      );
      GetIt.I.registerSingleton<CommandClient>(client);

      await _pumpDialog(tester);

      // Connected integration (Discord) should not show unconfigured warning or CTA.
      await tester.ensureVisible(find.text('Discord'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Discord'));
      await tester.pumpAndSettle();

      expect(find.text('Prévia: Discord (11 botões)'), findsOneWidget);
      expect(find.text('Configurar Discord RPC'), findsNothing);
      expect(find.text('Configurar: Discord RPC'), findsNothing);

      // Unconfigured integration (OBS) shows direct Configure CTA.
      await tester.ensureVisible(find.text('OBS Studio'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OBS Studio'));
      await tester.pumpAndSettle();

      expect(find.text('Prévia: OBS Studio (12 botões)'), findsOneWidget);
      expect(find.text('Configurar OBS WebSocket'), findsOneWidget);

      // Simulate OBS getting connected while user is on ObsSettingsPage.
      client._fakeIntegrations.integrationsResponse = const [
        IntegrationSummary(name: 'discord', connected: true),
        IntegrationSummary(name: 'obs', connected: true),
      ];

      await tester.tap(find.text('Configurar OBS WebSocket'));
      await tester.pumpAndSettle();

      expect(find.byType(ObsSettingsPage), findsOneWidget);

      // Return to dialog -> connection status refreshes and warning disappears.
      await tester.pageBack();
      await tester.pumpAndSettle();

      expect(client._fakeIntegrations.getIntegrationsCalls, greaterThanOrEqualTo(2));
      expect(find.text('Configurar OBS WebSocket'), findsNothing);
      expect(find.text('Configurar: OBS WebSocket'), findsNothing);
    },
  );

  testWidgets(
    'degrades gracefully when getIntegrations fails on older PC server',
    (tester) async {
      final client = _FakeStarterTemplatesClient(
        templates: _allEightTemplatesLegacyOrder(),
        failGetIntegrations: true,
      );
      GetIt.I.registerSingleton<CommandClient>(client);

      await _pumpDialog(tester);

      await tester.ensureVisible(find.text('OBS Studio'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OBS Studio'));
      await tester.pumpAndSettle();

      expect(find.text('Configurar OBS WebSocket'), findsOneWidget);
    },
  );

  testWidgets(
    'partial batch failure keeps first template applied, shows friendlyPcError, and retries only failed template',
    (tester) async {
      final client = _FakeStarterTemplatesClient(
        templates: const [
          StarterTemplateSummary(
            id: 'media-audio',
            name: 'Mídia e Áudio',
            description: 'Controles de reprodução e volume.',
            category: 'Mídia',
            icon: 'music_note',
            rows: 3,
            columns: 4,
            buttonCount: 10,
            previewButtons: [
              StarterTemplateButtonPreview(
                label: 'Play / Pause',
                iconName: 'play',
                backgroundColor: '#2563EB',
              ),
            ],
          ),
          StarterTemplateSummary(
            id: 'productivity',
            name: 'Atalhos de Produtividade',
            description: 'Atalhos de teclado e Pomodoro.',
            category: 'Utilidades',
            icon: 'keyboard',
            rows: 3,
            columns: 4,
            buttonCount: 12,
            previewButtons: [
              StarterTemplateButtonPreview(
                label: 'Pomodoro',
                iconName: 'timer',
                backgroundColor: '#9333EA',
              ),
            ],
          ),
        ],
      )..failOnceTemplateIds.add('productivity');
      GetIt.I.registerSingleton<CommandClient>(client);

      await _pumpDialog(tester);

      await tester.tap(find.text('Mídia e Áudio'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Atalhos de Produtividade'));
      await tester.pumpAndSettle();

      expect(find.text('Aplicar 2 modelos'), findsOneWidget);

      // First attempt: media-audio succeeds, productivity fails.
      await tester.tap(find.text('Aplicar 2 modelos'));
      await tester.pumpAndSettle();

      expect(client.appliedTemplateIds, ['media-audio', 'productivity']);
      // Dialog stays open, first template marked applied, only second remains selected.
      expect(find.byType(StarterTemplatesDialog), findsOneWidget);
      expect(find.text('Aplicado'), findsOneWidget);
      expect(find.text('Aplicar modelo'), findsOneWidget);
      // Friendly error message is shown (never raw DioException text).
      expect(
        find.text(
          'O PC não respondeu. Confira se o Command está aberto nele e se os dois estão na mesma rede.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('DioException'), findsNothing);

      // Retry applies ONLY the failed template (no duplicate for media-audio).
      await tester.tap(find.text('Aplicar modelo'));
      await tester.pumpAndSettle();

      expect(
        client.appliedTemplateIds,
        ['media-audio', 'productivity', 'productivity'],
      );
      expect(find.byType(StarterTemplatesDialog), findsNothing);
    },
  );
}
