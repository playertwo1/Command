import 'package:command/core/core.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:command/src/stream_deck/backup/backup_buttons.dart';
import 'package:command/src/stream_deck/backup/backup_file.dart';
import 'package:command/src/stream_deck/backup/backup_import_flow.dart';
import 'package:command/src/stream_deck/layout/desktop_layout.dart';
import 'package:command/src/stream_deck/stream_deck_controller.dart';
import 'package:command/src/stream_deck/stream_deck_page.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeOnboardingClient extends CommandClient {
  _FakeOnboardingClient() : super(baseUrl: 'http://example.invalid');

  List<DeckProfile> profiles = [
    DeckProfile(id: 'default', name: 'Default', buttons: []),
  ];

  final List<StarterTemplateSummary> templates = const [
    StarterTemplateSummary(
      id: 'media-audio',
      name: 'Mídia e Áudio',
      description: 'Controles de reprodução e volume.',
      category: 'Mídia',
      icon: 'music_note',
      rows: 3,
      columns: 4,
      buttonCount: 2,
      previewButtons: [
        StarterTemplateButtonPreview(
          label: 'Play / Pause',
          iconName: 'play',
          backgroundColor: '#2563EB',
          actionType: 'media',
        ),
        StarterTemplateButtonPreview(
          label: 'Mudo Mic',
          iconName: 'mic_off',
          backgroundColor: '#B91C1C',
          actionType: 'mixer',
        ),
      ],
    ),
  ];

  String? appliedTemplateId;
  bool blockFirstImportWithPrivileged = false;
  bool sawStripPrivilegedTrue = false;

  @override
  Future<List<DeckProfile>> getProfiles() async => profiles;

  @override
  Future<List<Map<String, dynamic>>> getActionSchema() async => const [];

  @override
  Future<void> saveLayout(int rows, int columns) async {}

  @override
  Future<List<StarterTemplateSummary>> getStarterTemplates() async => templates;

  @override
  Future<DeckProfile> applyStarterTemplate(String templateId) async {
    appliedTemplateId = templateId;
    final created = DeckProfile(
      id: 'applied-$templateId',
      name: 'Mídia e Áudio',
      rows: 3,
      columns: 4,
      buttons: [
        DeckButton(
          id: 'btn-1',
          row: 0,
          column: 0,
          label: 'Play / Pause',
          iconName: 'play',
          action: DeckAction(
            type: 'media',
            parameters: {'command': 'playpause'},
          ),
        ),
      ],
    );
    profiles = [...profiles, created];
    return created;
  }

  @override
  Future<BackupImportResult> importBackupDetailed(
    List<int> bytes, {
    bool stripPrivileged = false,
  }) async {
    if (blockFirstImportWithPrivileged && !stripPrivileged) {
      throw const PrivilegedImportBlockedException(
        message: 'Backup possui ações privilegiadas.',
        canStripPrivileged: true,
        privilegedCount: 2,
        safeButtonCount: 5,
        privilegedButtons: ['Abrir OBS', 'Abrir Site'],
      );
    }
    if (stripPrivileged) {
      sawStripPrivilegedTrue = true;
    }
    return const BackupImportResult(
      imported: 1,
      format: 'elgato',
      convertedButtons: 5,
      strippedPrivileged: 2,
      skippedActions: [
        SkippedImportItem(
          profileName: 'Minha Live',
          buttonLabel: 'Plugin X',
          actionType: 'com.elgato.unknown.plugin',
          reason: 'unsupported_elgato_action',
        ),
      ],
    );
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() async {
    await GetIt.I.reset();
  });

  test('canPickBackup is enabled on IO platform', () {
    expect(canPickBackup, isTrue);
  });

  testWidgets('BackupButtons shows import button when canPickBackup is true', (
    tester,
  ) async {
    GetIt.I.registerSingleton<CommandClient>(_FakeOnboardingClient());
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: BackupButtons(dense: false))),
    );
    expect(find.text('Importar backup'), findsOneWidget);
  });

  testWidgets(
    'mobile empty-deck card offers template, import, and manual edit, and applying template populates deck',
    (tester) async {
      final client = _FakeOnboardingClient();
      GetIt.I.registerSingleton<CommandClient>(client);
      GetIt.I.registerSingleton<SignalRService>(SignalRService());

      await tester.pumpWidget(
        MaterialApp(
          home: StreamDeckPage(isFullscreen: false, onToggleFullscreen: () {}),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Seu deck está vazio'), findsOneWidget);
      expect(find.text('Escolher modelo'), findsOneWidget);
      expect(find.text('Importar perfil'), findsOneWidget);
      expect(find.text('Criar botão'), findsOneWidget);

      await tester.tap(find.text('Escolher modelo'));
      await tester.pumpAndSettle();

      expect(find.text('Modelos prontos'), findsOneWidget);
      expect(find.text('Mídia e Áudio'), findsOneWidget);
      expect(find.text('Play / Pause'), findsOneWidget);

      await tester.tap(find.text('Aplicar modelo'));
      await tester.pumpAndSettle();

      expect(client.appliedTemplateId, 'media-audio');
      expect(find.text('Seu deck está vazio'), findsNothing);
      expect(find.text('Play / Pause'), findsOneWidget);
    },
  );

  testWidgets(
    'desktop sidebar offers starter templates and applies selected template',
    (tester) async {
      tester.view.physicalSize = const Size(1600, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final client = _FakeOnboardingClient();
      GetIt.I.registerSingleton<CommandClient>(client);
      GetIt.I.registerSingleton<SignalRService>(SignalRService());
      final controller = StreamDeckController();
      await controller.loadProfiles();

      await tester.pumpWidget(
        MaterialApp(
          home: SteamDeckDesktopLayout(
            controller: controller,
            onToggleFullscreen: () {},
            isFullscreen: false,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Modelos prontos'), findsOneWidget);
      await tester.tap(find.text('Modelos prontos'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Aplicar modelo'));
      await tester.pumpAndSettle();

      expect(client.appliedTemplateId, 'media-audio');
      expect(controller.currentProfile.value?.id, 'applied-media-audio');
    },
  );

  testWidgets(
    'remote privileged import offers safe-only fallback and shows structured Elgato summary',
    (tester) async {
      final client = _FakeOnboardingClient()
        ..blockFirstImportWithPrivileged = true;
      GetIt.I.registerSingleton<CommandClient>(client);

      var importedCallbackCalled = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => runBackupImportFlow(
                  context,
                  pickFile: () async => [1, 2, 3, 4],
                  onImported: () => importedCallbackCalled = true,
                ),
                child: const Text('Start Import'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Start Import'));
      await tester.pumpAndSettle();

      // Confirm import dialog
      expect(find.text('Importar perfil ou backup?'), findsOneWidget);
      await tester.tap(find.text('Importar'));
      await tester.pumpAndSettle();

      // Privileged warning dialog appears
      expect(find.text('Botões que exigem o PC'), findsOneWidget);
      expect(find.text('Abrir OBS'), findsOneWidget);
      expect(find.text('Importar só os seguros'), findsOneWidget);

      await tester.tap(find.text('Importar só os seguros'));
      await tester.pumpAndSettle();

      expect(client.sawStripPrivilegedTrue, isTrue);
      expect(importedCallbackCalled, isTrue);

      // Structured summary dialog appears
      expect(find.text('Resumo da importação'), findsOneWidget);
      expect(find.textContaining('Perfis importados: 1'), findsOneWidget);
      expect(find.textContaining('Botões convertidos: 5'), findsOneWidget);
      expect(find.textContaining('com.elgato.unknown.plugin'), findsOneWidget);
    },
  );
}
