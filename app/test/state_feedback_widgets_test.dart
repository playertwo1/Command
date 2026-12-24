import 'dart:async';

import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/home/activity_page.dart';
import 'package:command/src/home/pc_detail_page.dart';
import 'package:command/src/home/pc_overview_controller.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:command/src/stream_deck/backup/backup_buttons.dart';
import 'package:command/src/stream_deck/backup/backup_import_flow.dart';
import 'package:command/src/stream_deck/widgets/starter_templates_sheet.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeSignalRService extends SignalRService {
  @override
  Future<void> updateUrl(
    String newBaseUrl, {
    String? apiKey,
    String? bearerToken,
    String? certificatePin,
  }) async {
    currentUrl.value = newBaseUrl;
  }
}

class _ControllableClient extends CommandClient {
  _ControllableClient() : super(baseUrl: 'http://127.0.0.1:4787');

  Completer<BackupImportResult>? firstImportCompleter;
  Completer<BackupImportResult>? retryImportCompleter;
  bool blockFirstImportWithPrivileged = false;
  int importCalls = 0;

  List<List<StarterTemplateSummary>> templateResponses = const [];
  int getStarterTemplatesCalls = 0;

  List<CommandJob> jobs = const [];
  int getJobsCalls = 0;

  @override
  Future<List<int>> exportBackup() async => [1, 2, 3, 4];

  @override
  Future<BackupImportResult> importBackupDetailed(
    List<int> bytes, {
    bool stripPrivileged = false,
  }) async {
    importCalls++;
    if (!stripPrivileged) {
      final completer = firstImportCompleter;
      if (completer != null) {
        final result = await completer.future;
        if (blockFirstImportWithPrivileged) {
          throw const PrivilegedImportBlockedException(
            message: 'Backup possui ações privilegiadas.',
            canStripPrivileged: true,
            privilegedCount: 1,
            safeButtonCount: 2,
            privilegedButtons: ['Abrir OBS'],
          );
        }
        return result;
      }
      if (blockFirstImportWithPrivileged) {
        throw const PrivilegedImportBlockedException(
          message: 'Backup possui ações privilegiadas.',
          canStripPrivileged: true,
          privilegedCount: 1,
          safeButtonCount: 2,
          privilegedButtons: ['Abrir OBS'],
        );
      }
      return const BackupImportResult(imported: 1, convertedButtons: 3);
    }

    final retry = retryImportCompleter;
    if (retry != null) {
      return retry.future;
    }
    return const BackupImportResult(
      imported: 1,
      convertedButtons: 2,
      strippedPrivileged: 1,
    );
  }

  @override
  Future<List<StarterTemplateSummary>> getStarterTemplates() async {
    final index = getStarterTemplatesCalls;
    getStarterTemplatesCalls++;
    if (index < templateResponses.length) {
      return templateResponses[index];
    }
    return const [];
  }

  @override
  Future<List<CommandJob>> getJobs({String? deviceId, int limit = 20}) async {
    getJobsCalls++;
    return jobs;
  }

  @override
  Future<TopProcessesData> getTopProcesses({int count = 5}) async =>
      const TopProcessesData(byMemory: [], byCpu: []);

  @override
  Future<List<TransferItem>> listOutboundTransfers({String? deviceId}) async =>
      const [];

  @override
  Future<PingResult> ping() async => PingResult(
    status: 'ok',
    hostName: 'TEST-PC',
    latencyMs: 12,
    serverTimeUtc: DateTime.utc(2026, 12, 18),
  );
}

void main() {
  List<Map<String, dynamic>> captureAnnouncements(WidgetTester tester) {
    final announcements = <Map<String, dynamic>>[];
    tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler<dynamic>(
      SystemChannels.accessibility,
      (dynamic message) async {
        if (message is Map && message['type'] == 'announce') {
          announcements.add(Map<String, dynamic>.from(message['data'] as Map));
        }
        return null;
      },
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger
          .setMockDecodedMessageHandler<dynamic>(
            SystemChannels.accessibility,
            null,
          );
    });
    return announcements;
  }

  setUp(() {
    AppLanguage.choice.value = 'pt';
    SharedPreferences.setMockInitialValues({
      'pcs':
          '[{"id":"pc1","name":"Desktop Principal","ip":"192.168.1.42","port":"4787","apiKey":"k1"},{"id":"pc2","name":"Notebook Trabalho","ip":"192.168.1.55","port":"4787","apiKey":"k2"}]',
      'pc_current': 'pc1',
    });
    PcStore.currentId = 'pc1';
  });

  tearDown(() async {
    await GetIt.I.reset();
  });

  group('SectionStateView', () {
    testWidgets(
      'renders distinct icons, text, and actions for all four kinds',
      (tester) async {
        var retried = false;

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
            home: Scaffold(
              body: SingleChildScrollView(
                child: Column(
                  children: [
                    const SectionStateView(
                      kind: SectionStateKind.loading,
                      title: 'Carregando dados',
                      message: 'Aguarde um instante.',
                    ),
                    const SectionStateView(
                      kind: SectionStateKind.offline,
                      title: 'PC offline',
                      message: 'Conecte o PC para continuar.',
                    ),
                    const SectionStateView(
                      kind: SectionStateKind.empty,
                      title: 'Nada por aqui',
                      message: 'Nenhum item encontrado.',
                    ),
                    SectionStateView(
                      kind: SectionStateKind.error,
                      title: 'Falha ao carregar',
                      message: 'Erro de conexão.',
                      actionLabel: 'Tentar novamente',
                      onAction: () => retried = true,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );

        expect(find.byIcon(Icons.hourglass_top_rounded), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsOneWidget);
        expect(find.text('Carregando dados'), findsOneWidget);

        expect(find.byIcon(Icons.cloud_off_rounded), findsOneWidget);
        expect(find.text('PC offline'), findsOneWidget);

        expect(find.byIcon(Icons.inbox_outlined), findsOneWidget);
        expect(find.text('Nada por aqui'), findsOneWidget);

        expect(find.byIcon(Icons.error_outline_rounded), findsOneWidget);
        expect(find.text('Falha ao carregar'), findsOneWidget);

        await tester.tap(find.text('Tentar novamente'));
        await tester.pump();
        expect(retried, isTrue);
      },
    );

    testWidgets(
      'exposes isLiveRegion semantics, maps assertiveness by kind, supports overrides, and preserves focus',
      (tester) async {
        final handle = tester.ensureSemantics();
        final announcements = captureAnnouncements(tester);
        final focusNode = FocusNode();
        addTearDown(focusNode.dispose);

        var kind = SectionStateKind.loading;
        var title = 'Carregando dados';
        String? message = 'Aguarde um instante.';
        var announce = true;
        Assertiveness? assertivenessOverride;
        late StateSetter updateState;

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
            home: StatefulBuilder(
              builder: (context, setState) {
                updateState = setState;
                return Scaffold(
                  body: Column(
                    children: [
                      ElevatedButton(
                        focusNode: focusNode,
                        onPressed: () {},
                        child: const Text('Keep Focus'),
                      ),
                      SectionStateView(
                        kind: kind,
                        title: title,
                        message: message,
                        announce: announce,
                        assertiveness: assertivenessOverride,
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        );

        focusNode.requestFocus();
        await tester.pump();
        expect(focusNode.hasFocus, isTrue);

        // Loading -> polite live region with combined title + message.
        expect(
          tester.getSemantics(find.byType(SectionStateView)),
          matchesSemantics(isLiveRegion: true),
        );
        expect(announcements, hasLength(1));
        expect(
          announcements.last['message'],
          'Carregando dados. Aguarde um instante.',
        );
        expect(announcements.last['assertiveness'], isNull);

        // Error -> assertive, focus retained.
        updateState(() {
          kind = SectionStateKind.error;
          title = 'Falha ao carregar';
          message = 'Sem resposta do PC.';
        });
        await tester.pump();
        expect(focusNode.hasFocus, isTrue);
        expect(announcements, hasLength(2));
        expect(
          announcements.last['message'],
          'Falha ao carregar. Sem resposta do PC.',
        );
        expect(
          announcements.last['assertiveness'],
          Assertiveness.assertive.index,
        );

        // Offline without message -> assertive, title only.
        updateState(() {
          kind = SectionStateKind.offline;
          title = 'PC offline';
          message = null;
        });
        await tester.pump();
        expect(focusNode.hasFocus, isTrue);
        expect(announcements, hasLength(3));
        expect(announcements.last['message'], 'PC offline');
        expect(
          announcements.last['assertiveness'],
          Assertiveness.assertive.index,
        );

        // Empty -> polite.
        updateState(() {
          kind = SectionStateKind.empty;
          title = 'Nada por aqui';
          message = '';
        });
        await tester.pump();
        expect(focusNode.hasFocus, isTrue);
        expect(announcements, hasLength(4));
        expect(announcements.last['message'], 'Nada por aqui');
        expect(announcements.last['assertiveness'], isNull);

        // Explicit assertiveness override works.
        updateState(() {
          kind = SectionStateKind.loading;
          title = 'Sincronizando';
          assertivenessOverride = Assertiveness.assertive;
        });
        await tester.pump();
        expect(announcements, hasLength(5));
        expect(announcements.last['message'], 'Sincronizando');
        expect(
          announcements.last['assertiveness'],
          Assertiveness.assertive.index,
        );

        // announce: false suppresses speech while keeping liveRegion semantics.
        updateState(() {
          title = 'Estado silencioso';
          announce = false;
        });
        await tester.pump();
        expect(announcements, hasLength(5));
        expect(
          tester.getSemantics(find.byType(SectionStateView)),
          matchesSemantics(isLiveRegion: true),
        );
        handle.dispose();
      },
    );
  });

  group('runWithBlockingProgress', () {
    testWidgets(
      'shows modal progress dialog and closes safely on success and error',
      (tester) async {
        final completer = Completer<String>();
        String? resolved;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => Column(
                  children: [
                    ElevatedButton(
                      onPressed: () async {
                        resolved = await runWithBlockingProgress<String>(
                          context,
                          message: 'Processando operação...',
                          action: () => completer.future,
                        );
                      },
                      child: const Text('Run Success'),
                    ),
                    ElevatedButton(
                      onPressed: () async {
                        try {
                          await runWithBlockingProgress<void>(
                            context,
                            message: 'Falhando operação...',
                            action: () async => throw StateError('boom'),
                          );
                        } on StateError {
                          resolved = 'caught';
                        }
                      },
                      child: const Text('Run Error'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Run Success'));
        await tester.pump();
        expect(find.text('Processando operação...'), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsOneWidget);

        // Barrier tap should not dismiss the dialog.
        await tester.tapAt(const Offset(5, 5));
        await tester.pump();
        expect(find.text('Processando operação...'), findsOneWidget);

        completer.complete('ok');
        await tester.pumpAndSettle();
        expect(find.text('Processando operação...'), findsNothing);
        expect(resolved, 'ok');

        // Error path closes dialog and rethrows.
        await tester.tap(find.text('Run Error'));
        await tester.pumpAndSettle();
        expect(find.text('Falhando operação...'), findsNothing);
        expect(resolved, 'caught');
      },
    );

    testWidgets('does not throw when parent widget unmounts mid-request', (
      tester,
    ) async {
      final completer = Completer<void>();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () {
                  runWithBlockingProgress<void>(
                    context,
                    message: 'Aguardando...',
                    action: () => completer.future,
                  );
                },
                child: const Text('Start'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Start'));
      await tester.pump();
      expect(find.text('Aguardando...'), findsOneWidget);

      // Unmount the entire tree before the future completes.
      await tester.pumpWidget(const SizedBox.shrink());
      completer.complete();
      await tester.pump();

      expect(tester.takeException(), isNull);
    });
  });

  group('PcDetailPage telemetry placeholders', () {
    testWidgets(
      'shows distinct offline and awaiting-data placeholder cards and transitions when telemetry arrives',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final signalR = _FakeSignalRService();
        signalR.connectionStatus.value = 'Disconnected';
        final client = _ControllableClient();
        final controller = PcOverviewController(
          signalRServiceOverride: signalR,
          clientOverride: client,
          clientForPc: (_) => client,
        );
        addTearDown(controller.dispose);
        await controller.initialize();

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
            home: PcDetailPage(
              controller: controller,
              signalRService: signalR,
              client: client,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Offline state: both placeholder cards are visible with offline icons & text.
        expect(
          find.byKey(const ValueKey('pc_detail_history_placeholder_card')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('pc_detail_disks_placeholder_card')),
          findsOneWidget,
        );
        expect(find.byIcon(Icons.cloud_off_rounded), findsNWidgets(2));
        expect(find.text('PC offline'), findsNWidgets(2));

        // Connected with empty telemetry: switches to awaiting-first-sample placeholders.
        signalR.connectionStatus.value = 'Connected';
        await tester.pump();

        expect(find.byIcon(Icons.hourglass_top_rounded), findsNWidgets(2));
        expect(find.text('Aguardando telemetria'), findsNWidgets(2));

        // Telemetry arrives: placeholders disappear and real cards render.
        signalR.systemStats.value = SystemStats(
          cpuUsage: 35,
          ramUsage: 52,
          history: [
            MetricSample(
              timestampUtc: DateTime.utc(2026, 12, 18, 10, 0, 0),
              cpu: 30,
              ram: 50,
            ),
            MetricSample(
              timestampUtc: DateTime.utc(2026, 12, 18, 10, 0, 1),
              cpu: 35,
              ram: 52,
            ),
          ],
          disks: [
            DiskVolume(
              name: 'C:',
              label: 'Sistema',
              totalGb: 500,
              availableGb: 200,
              usagePercent: 60,
            ),
          ],
        );
        await tester.pump();

        expect(
          find.byKey(const ValueKey('pc_detail_history_placeholder_card')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('pc_detail_disks_placeholder_card')),
          findsNothing,
        );
        expect(find.text('Histórico de Carga (60s)'), findsOneWidget);
        expect(find.text('Sistema'), findsOneWidget);
      },
    );
  });

  group('Backup import progress and busy spinners', () {
    testWidgets(
      'runBackupImportFlow shows progress dialog during initial upload and stripPrivileged retry',
      (tester) async {
        final firstCompleter = Completer<BackupImportResult>();
        final retryCompleter = Completer<BackupImportResult>();
        final client = _ControllableClient()
          ..blockFirstImportWithPrivileged = true
          ..firstImportCompleter = firstCompleter
          ..retryImportCompleter = retryCompleter;
        GetIt.I.registerSingleton<CommandClient>(client);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () => runBackupImportFlow(
                    context,
                    pickFile: () async => [1, 2, 3],
                  ),
                  child: const Text('Start Import'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Start Import'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Importar'));
        await tester.pump();

        // Progress dialog visible during initial upload.
        expect(find.text('Importando backup para o PC...'), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsOneWidget);

        firstCompleter.complete(
          const BackupImportResult(imported: 0, convertedButtons: 0),
        );
        await tester.pumpAndSettle();

        // Privileged warning dialog appears after initial upload fails with PrivilegedImportBlockedException.
        expect(find.text('Botões que exigem o PC'), findsOneWidget);
        await tester.tap(find.text('Importar só os seguros'));
        await tester.pump();

        // Progress dialog visible during stripPrivileged retry.
        expect(
          find.text('Importando botões seguros para o PC...'),
          findsOneWidget,
        );
        expect(find.byType(CircularProgressIndicator), findsOneWidget);

        retryCompleter.complete(
          const BackupImportResult(
            imported: 1,
            convertedButtons: 2,
            strippedPrivileged: 1,
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.text('Importando botões seguros para o PC...'),
          findsNothing,
        );
        expect(find.text('Resumo da importação'), findsOneWidget);
      },
    );

    testWidgets(
      'BackupButtons shows busy spinner on import in both dense and non-dense modes',
      (tester) async {
        for (final dense in [true, false]) {
          final pickCompleter = Completer<List<int>?>();
          final client = _ControllableClient();
          if (GetIt.I.isRegistered<CommandClient>()) {
            await GetIt.I.unregister<CommandClient>();
          }
          GetIt.I.registerSingleton<CommandClient>(client);

          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: BackupButtons(
                  dense: dense,
                  pickFile: () => pickCompleter.future,
                ),
              ),
            ),
          );

          expect(find.byType(CircularProgressIndicator), findsNothing);
          await tester.tap(find.text('Importar backup'));
          await tester.pump();

          expect(find.byType(CircularProgressIndicator), findsOneWidget);

          pickCompleter.complete(null);
          await tester.pumpAndSettle();
          expect(find.byType(CircularProgressIndicator), findsNothing);
        }
      },
    );

    testWidgets(
      'BackupButtons shows confirmation SnackBar after unencrypted export',
      (tester) async {
        final client = _ControllableClient();
        if (GetIt.I.isRegistered<CommandClient>()) {
          await GetIt.I.unregister<CommandClient>();
        }
        GetIt.I.registerSingleton<CommandClient>(client);

        String? savedFileName;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BackupButtons(
                dense: false,
                saveFile: (bytes, name) async {
                  savedFileName = name;
                },
              ),
            ),
          ),
        );

        await tester.tap(find.text('Exportar backup do deck'));
        await tester.pumpAndSettle();

        expect(savedFileName, isNotNull);
        expect(savedFileName, endsWith('.command'));
        expect(find.text('Backup salvo: $savedFileName'), findsOneWidget);
      },
    );
  });

  group('StarterTemplatesDialog empty state', () {
    testWidgets('shows empty state with retry button that reloads templates', (
      tester,
    ) async {
      final client = _ControllableClient()
        ..templateResponses = [
          const [],
          const [
            StarterTemplateSummary(
              id: 'media-audio',
              name: 'Mídia e Áudio',
              description: 'Controles de mídia.',
              category: 'Mídia',
              icon: 'music_note',
              rows: 3,
              columns: 4,
              buttonCount: 2,
              previewButtons: [],
            ),
          ],
        ];
      GetIt.I.registerSingleton<CommandClient>(client);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => StarterTemplatesDialog.show(context),
                child: const Text('Open Templates'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Templates'));
      await tester.pumpAndSettle();

      expect(find.text('Nenhum modelo disponível'), findsOneWidget);
      expect(
        find.text('O PC não retornou modelos prontos no momento.'),
        findsOneWidget,
      );
      expect(find.text('Tentar novamente'), findsOneWidget);
      expect(client.getStarterTemplatesCalls, 1);

      await tester.tap(find.text('Tentar novamente'));
      await tester.pumpAndSettle();

      expect(client.getStarterTemplatesCalls, 2);
      expect(find.text('Mídia e Áudio'), findsOneWidget);
      expect(find.text('Nenhum modelo disponível'), findsNothing);
    });

    testWidgets(
      'SectionStateView consumers expose isLiveRegion semantics and PcDetailPage suppresses duplicate placeholder announcements',
      (tester) async {
        final handle = tester.ensureSemantics();
        final announcements = captureAnnouncements(tester);

        tester.view.physicalSize = const Size(1080, 2400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final signalR = _FakeSignalRService();
        signalR.connectionStatus.value = 'Disconnected';
        final client = _ControllableClient();
        final controller = PcOverviewController(
          signalRServiceOverride: signalR,
          clientOverride: client,
          clientForPc: (_) => client,
        );
        addTearDown(controller.dispose);
        await controller.initialize();

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
            home: PcDetailPage(
              controller: controller,
              signalRService: signalR,
              client: client,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Both placeholder cards expose isLiveRegion semantics.
        final stateViews = find.byType(SectionStateView);
        expect(stateViews, findsNWidgets(2));
        expect(
          tester.getSemantics(stateViews.first),
          matchesSemantics(isLiveRegion: true),
        );
        expect(
          tester.getSemantics(stateViews.last),
          matchesSemantics(isLiveRegion: true),
        );
        // Only the primary card announces so simultaneous cards do not double-speak.
        final offlineAnnouncements = announcements
            .where((a) => (a['message'] as String).startsWith('PC offline'))
            .toList();
        expect(offlineAnnouncements, hasLength(1));
        expect(
          offlineAnnouncements.single['assertiveness'],
          Assertiveness.assertive.index,
        );

        // ActivityPage empty state exposes isLiveRegion semantics.
        announcements.clear();
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
            home: ActivityPage(
              isFullscreen: false,
              onToggleFullscreen: () {},
              controller: controller,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(SectionStateView), findsOneWidget);
        expect(
          tester.getSemantics(find.byType(SectionStateView)),
          matchesSemantics(isLiveRegion: true),
        );
        expect(
          announcements.any(
            (a) => a['message'] == 'Nenhuma atividade registrada.',
          ),
          isTrue,
        );
        handle.dispose();
      },
    );
  });

  group('ActivityPage pagination and count', () {
    List<CommandJob> makeJobs(int count, {String prefix = 'job'}) {
      final base = DateTime.utc(2026, 12, 18, 12, 0, 0);
      return List.generate(
        count,
        (i) => CommandJob(
          id: '$prefix-$i',
          requestId: 'req-$prefix-$i',
          actionType: 'volume.set',
          targetId: 'target-$i',
          status: 'succeeded',
          createdAtUtc: base.subtract(Duration(seconds: i)),
        ),
      );
    }

    testWidgets(
      'displays visible vs total count, loads more in batches of 10, and resets on filter change or refresh',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final pc1Client = _ControllableClient()
          ..jobs = makeJobs(15, prefix: 'pc1');
        final pc2Client = _ControllableClient()
          ..jobs = makeJobs(12, prefix: 'pc2');

        final controller = PcOverviewController(
          signalRServiceOverride: _FakeSignalRService(),
          clientOverride: pc1Client,
          clientForPc: (pc) => pc.id == 'pc1' ? pc1Client : pc2Client,
        );
        addTearDown(controller.dispose);
        await controller.initialize();

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
            home: ActivityPage(
              isFullscreen: false,
              onToggleFullscreen: () {},
              controller: controller,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Total across both PCs: 15 + 12 = 27. Initially showing 10 of 27.
        expect(find.text('Mostrando 10 de 27'), findsOneWidget);
        expect(find.text('Carregar mais (17 restantes)'), findsOneWidget);

        // Tap load more -> 20 of 27.
        await tester.ensureVisible(
          find.byKey(const ValueKey('activity-load-more')),
        );
        await tester.tap(find.byKey(const ValueKey('activity-load-more')));
        await tester.pumpAndSettle();
        expect(find.text('Mostrando 20 de 27'), findsOneWidget);
        expect(find.text('Carregar mais (7 restantes)'), findsOneWidget);

        // Tap load more again -> 27 of 27, load-more disappears.
        await tester.ensureVisible(
          find.byKey(const ValueKey('activity-load-more')),
        );
        await tester.tap(find.byKey(const ValueKey('activity-load-more')));
        await tester.pumpAndSettle();
        expect(find.text('Mostrando 27 de 27'), findsOneWidget);
        expect(find.byKey(const ValueKey('activity-load-more')), findsNothing);

        // Refresh resets visible batch limit back to 10.
        await tester.ensureVisible(find.byTooltip('Atualizar'));
        await tester.tap(find.byTooltip('Atualizar'));
        await tester.pumpAndSettle();
        expect(find.text('Mostrando 10 de 27'), findsOneWidget);
        expect(find.text('Carregar mais (17 restantes)'), findsOneWidget);

        // Expand to 20, then switch PC filter -> resets back to 10 of 15.
        await tester.ensureVisible(
          find.byKey(const ValueKey('activity-load-more')),
        );
        await tester.tap(find.byKey(const ValueKey('activity-load-more')));
        await tester.pumpAndSettle();
        expect(find.text('Mostrando 20 de 27'), findsOneWidget);

        await tester.ensureVisible(
          find.byKey(const ValueKey('activity-pc-filter')),
        );
        await tester.tap(find.byKey(const ValueKey('activity-pc-filter')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('activity-filter-pc1')).last,
        );
        await tester.pumpAndSettle();

        expect(find.text('Mostrando 10 de 15'), findsOneWidget);
        expect(find.text('Carregar mais (5 restantes)'), findsOneWidget);
      },
    );
  });
}
