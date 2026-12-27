import 'dart:typed_data';

import 'package:command/core/core.dart';
import 'package:command/src/connection/connection_event_log.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/home/export_health_report_sheet.dart';
import 'package:command/src/home/pc_switcher_modal.dart';
import 'package:command/src/home/status_android_bridge_coordinator.dart';
import 'package:command/src/home/status_diagnostics_export_card.dart';
import 'package:command/src/home/status_disconnected_banner.dart';
import 'package:command/src/home/status_health_alerts_banner.dart';
import 'package:command/src/home/status_history_sparkline_card.dart';
import 'package:command/src/home/status_metric_card.dart';
import 'package:command/src/home/status_metrics_grid.dart';
import 'package:command/src/home/status_network_uptime_strip.dart';
import 'package:command/src/home/status_page.dart';
import 'package:command/src/home/status_pc_details_card.dart';
import 'package:command/src/home/pc_overview_controller.dart';
import 'package:command/src/services/android_shortcut_service.dart';
import 'package:command/src/home/status_screenshot_card.dart';
import 'package:command/src/home/status_temp_history_card.dart';
import 'package:command/src/home/status_top_processes_card.dart';
import 'package:command/src/home/status_transfer_card.dart';
import 'package:command/src/services/health_alert_service.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeDiagnosticsClient extends CommandClient {
  _FakeDiagnosticsClient({
    this.networkReport,
    this.serverLogs,
    this.shouldFail = false,
  }) : super(baseUrl: 'http://127.0.0.1:4787');

  final PcNetworkDiagnosticsReport? networkReport;
  final PcServerLogsResponse? serverLogs;
  final bool shouldFail;

  @override
  Future<PcNetworkDiagnosticsReport?> getNetworkDiagnostics({
    Duration? timeout,
  }) async {
    if (shouldFail) throw Exception('Connection timed out');
    return networkReport;
  }

  @override
  Future<PcServerLogsResponse?> getServerLogs({
    int limit = 200,
    String? minLevel,
    bool sanitize = true,
    Duration? timeout,
  }) async {
    if (shouldFail) throw Exception('Connection timed out');
    return serverLogs;
  }
}

class _TrackingHealthAlertService extends HealthAlertService {
  final List<SystemStats> evaluatedStats = [];

  @override
  void evaluate(SystemStats stats) {
    evaluatedStats.add(stats);
    super.evaluate(stats);
  }
}

Widget _wrap(Widget child) => MaterialApp(home: Scaffold(body: child));

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    PcStore.currentId = null;
  });

  group('Extracted StatusPage Sub-Widgets', () {
    testWidgets(
      'StatusHealthAlertsBanner renders alerts and triggers dismiss',
      (tester) async {
        String? dismissedId;
        await tester.pumpWidget(
          _wrap(
            StatusHealthAlertsBanner(
              alerts: [
                HealthAlert(
                  id: 'cpu',
                  title: 'CPU Crítica',
                  message: '95%',
                  severity: AlertSeverity.critical,
                ),
              ],
              onDismiss: (id) => dismissedId = id,
            ),
          ),
        );

        expect(find.text('CPU Crítica'), findsOneWidget);
        expect(find.text('95%'), findsOneWidget);

        await tester.tap(find.byIcon(Icons.close));
        expect(dismissedId, 'cpu');
      },
    );

    testWidgets('StatusMetricCard renders value, subvalue, and temp badge', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrap(
          const SizedBox(
            width: 200,
            height: 150,
            child: StatusMetricCard(
              title: 'CPU',
              value: '42.5%',
              subvalue: 'Uso do processador',
              progress: 0.425,
              icon: Icons.memory,
              tempC: 68.0,
              showTempBadge: true,
            ),
          ),
        ),
      );

      expect(find.text('CPU'), findsOneWidget);
      expect(find.text('42.5%'), findsOneWidget);
      expect(find.text('68°C'), findsOneWidget);
    });

    testWidgets(
      'StatusMetricCard expands without overflow at 200% text scale in connected and offline states',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(textScaler: TextScaler.linear(2.0)),
              child: Scaffold(
                body: SingleChildScrollView(
                  child: Column(
                    children: [
                      const SizedBox(
                        width: 180,
                        child: StatusMetricCard(
                          title: 'CPU',
                          value: '99.4%',
                          subvalue: 'Uso do processador',
                          progress: 0.994,
                          icon: Icons.memory,
                          tempC: 84.0,
                          showTempBadge: true,
                          isConnected: true,
                        ),
                      ),
                      const SizedBox(height: 12),
                      SizedBox(
                        width: 180,
                        child: StatusMetricCard(
                          title: 'GPU',
                          value: '35.0%',
                          subvalue: 'Vídeo / 3D Engine',
                          progress: 0.35,
                          icon: Icons.videogame_asset_outlined,
                          tempC: 62.0,
                          showTempBadge: true,
                          isConnected: false,
                          lastUpdatedAt: DateTime(2026, 12, 16, 14, 32, 5),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('CPU'), findsOneWidget);
        expect(find.text('99.4%'), findsOneWidget);
        expect(find.text('84°C'), findsOneWidget);
        expect(find.text('Uso do processador'), findsOneWidget);
        expect(find.text('GPU'), findsOneWidget);
        expect(find.text('35.0%'), findsOneWidget);
        expect(find.text('62°C'), findsOneWidget);
        expect(find.text('Offline · 14:32:05'), findsOneWidget);
      },
    );

    testWidgets(
      'StatusHistorySparklineCard and StatusTempHistoryCard render telemetry',
      (tester) async {
        final stats = SystemStats(
          cpuUsage: 33.3,
          ramUsage: 55.0,
          ramTotal: 16384,
          ramAvailable: 7372.8,
          cpuTempC: 61.0,
          gpuTempC: 54.0,
          history: [
            MetricSample(
              timestampUtc: DateTime.utc(2026, 5, 1, 10, 0),
              cpu: 20,
              ram: 50,
              cpuTempC: 58,
              gpuTempC: 51,
            ),
            MetricSample(
              timestampUtc: DateTime.utc(2026, 5, 1, 10, 1),
              cpu: 33.3,
              ram: 55,
              cpuTempC: 61,
              gpuTempC: 54,
            ),
          ],
        );

        await tester.pumpWidget(
          _wrap(
            Column(
              children: [
                StatusHistorySparklineCard(stats: stats),
                StatusTempHistoryCard(stats: stats),
              ],
            ),
          ),
        );

        expect(find.text('33.3%'), findsOneWidget);
        expect(find.text('61°C'), findsOneWidget);
        expect(find.text('54°C'), findsOneWidget);
      },
    );

    testWidgets('StatusTopProcessesCard toggles between RAM and CPU sorting', (
      tester,
    ) async {
      var refreshed = false;
      const procs = TopProcessesData(
        byMemory: [TopProcessItem(pid: 100, name: 'chrome', memoryMb: 1200.0)],
        byCpu: [
          TopProcessItem(
            pid: 200,
            name: 'dotnet',
            memoryMb: 400.0,
            cpuPercent: 31.4,
          ),
        ],
      );

      await tester.pumpWidget(
        _wrap(
          StatusTopProcessesCard(
            topProcesses: procs,
            loading: false,
            error: null,
            onRefresh: () => refreshed = true,
          ),
        ),
      );

      expect(find.text('chrome'), findsOneWidget);
      expect(find.text('1200.0 MB'), findsOneWidget);

      await tester.tap(find.text('Por CPU'));
      await tester.pump();

      expect(find.text('dotnet'), findsOneWidget);
      expect(find.text('31.4%'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.refresh));
      expect(refreshed, isTrue);
    });

    testWidgets(
      'StatusTopProcessesCard supports controlled sortIndex and truncates long names',
      (tester) async {
        const longName =
            'extremely_long_process_name_that_should_truncate_with_ellipsis_without_overflow.exe';
        const procs = TopProcessesData(
          byMemory: [TopProcessItem(pid: 101, name: longName, memoryMb: 512.0)],
          byCpu: [
            TopProcessItem(
              pid: 202,
              name: 'worker_process',
              memoryMb: 128.0,
              cpuPercent: 45.2,
            ),
          ],
        );

        var currentSort = 0;
        await tester.pumpWidget(
          _wrap(
            SizedBox(
              width: 360,
              child: StatefulBuilder(
                builder: (context, setState) => StatusTopProcessesCard(
                  topProcesses: procs,
                  loading: false,
                  error: null,
                  onRefresh: () {},
                  sortIndex: currentSort,
                  onSortChanged: (idx) => setState(() => currentSort = idx),
                ),
              ),
            ),
          ),
        );

        expect(tester.takeException(), isNull);
        final nameText = tester.widget<Text>(find.text(longName));
        expect(nameText.overflow, TextOverflow.ellipsis);

        await tester.tap(find.text('Por CPU'));
        await tester.pump();
        expect(currentSort, 1);
        expect(find.text('worker_process'), findsOneWidget);
        expect(find.text('45.2%'), findsOneWidget);
      },
    );

    testWidgets('StatusDiagnosticsExportCard triggers export callback', (
      tester,
    ) async {
      var exported = false;
      await tester.pumpWidget(
        _wrap(StatusDiagnosticsExportCard(onExport: () => exported = true)),
      );

      await tester.tap(
        find.byKey(const ValueKey('export_diagnostics_card_button')),
      );
      expect(exported, isTrue);
    });

    testWidgets('ExportHealthReportSheet toggles Markdown/JSON and sanitize', (
      tester,
    ) async {
      const pc = SavedPc(
        id: 'pc-1',
        name: 'Office',
        ip: '192.168.1.42',
        port: '4787',
      );
      await tester.pumpWidget(
        _wrap(
          ExportHealthReportSheet(
            pc: pc,
            stats: SystemStats(cpuUsage: 12.0),
            topProcesses: null,
            latencyMs: 18,
            jitterMs: 2,
          ),
        ),
      );

      final previewFinder = find.byKey(const ValueKey('report_preview_text'));
      expect(previewFinder, findsOneWidget);
      expect(
        tester.widget<SelectableText>(previewFinder).data,
        contains('192.168.*.***'),
      );

      await tester.tap(find.text('JSON (.json)'));
      await tester.pump();
      expect(
        tester.widget<SelectableText>(previewFinder).data,
        contains('"version"'),
      );
    });

    testWidgets(
      'ExportHealthReportSheet fetches PC diagnostics/logs asynchronously and toggles log inclusion',
      (tester) async {
        const pc = SavedPc(
          id: 'pc-live',
          name: 'Office',
          ip: '192.168.1.42',
          port: '4787',
        );
        final client = _FakeDiagnosticsClient(
          networkReport: PcNetworkDiagnosticsReport(
            generatedAtUtc: DateTime.utc(2026, 12, 22, 10, 0),
            hostName: 'OFFICE-PC',
            overallStatus: 'pass',
            listeners: const [
              PcListenerDiagnostic(
                id: 'https',
                protocol: 'TCP',
                port: 4788,
                listening: true,
                detail: 'Listening',
              ),
            ],
            firewall: const PcFirewallDiagnostic(
              allRulesPresent: true,
              rules: [
                PcFirewallRuleDiagnostic(
                  name: 'Command HTTPS',
                  protocol: 'TCP',
                  port: 4788,
                  present: true,
                ),
              ],
            ),
          ),
          serverLogs: PcServerLogsResponse(
            generatedAtUtc: DateTime.utc(2026, 12, 22, 10, 1),
            source: 'Command.log',
            sanitized: true,
            truncated: false,
            totalMatched: 1,
            entries: const [
              PcServerLogEntry(
                timestamp: '2026-12-22 10:00:50.0000',
                level: 'Warn',
                message: 'High latency warning on bridge',
              ),
            ],
          ),
        );

        await tester.pumpWidget(
          _wrap(
            ExportHealthReportSheet(
              pc: pc,
              stats: SystemStats(cpuUsage: 12.0),
              topProcesses: null,
              latencyMs: 18,
              jitterMs: 2,
              client: client,
            ),
          ),
        );

        await tester.pumpAndSettle();

        final previewFinder = find.byKey(const ValueKey('report_preview_text'));
        final initialText = tester.widget<SelectableText>(previewFinder).data!;
        expect(initialText, contains('OFFICE-PC'));
        expect(initialText, contains('Command HTTPS'));
        expect(initialText, contains('High latency warning on bridge'));

        // Toggle off PC server logs inclusion
        await tester.tap(
          find.byKey(const ValueKey('include_pc_server_logs_switch')),
        );
        await tester.pump();

        final omittedText = tester.widget<SelectableText>(previewFinder).data!;
        expect(omittedText, isNot(contains('High latency warning on bridge')));
        expect(
          omittedText,
          contains('Logs do servidor omitidos pelo usuário.'),
        );
      },
    );

    testWidgets(
      'ExportHealthReportSheet keeps cached PC network diagnostics when Bridge is unreachable',
      (tester) async {
        const pc = SavedPc(
          id: 'pc-offline',
          name: 'Offline-PC',
          ip: '192.168.1.90',
          port: '4787',
        );
        ConnectionEventLog.instance.recordPcNetworkDiagnostics(
          PcNetworkDiagnosticsReport(
            generatedAtUtc: DateTime.utc(2026, 12, 22, 9, 0),
            hostName: 'CACHED-HOST',
            overallStatus: 'warning',
          ),
        );
        addTearDown(ConnectionEventLog.instance.clear);

        final failingClient = _FakeDiagnosticsClient(shouldFail: true);

        await tester.pumpWidget(
          _wrap(
            ExportHealthReportSheet(
              pc: pc,
              stats: null,
              topProcesses: null,
              latencyMs: null,
              jitterMs: null,
              client: failingClient,
              fetchTimeout: const Duration(milliseconds: 50),
            ),
          ),
        );

        await tester.pumpAndSettle();

        final preview = tester
            .widget<SelectableText>(
              find.byKey(const ValueKey('report_preview_text')),
            )
            .data!;
        expect(preview, contains('CACHED-HOST'));
        expect(preview, contains('em cache da última verificação'));
        expect(preview, contains('Bridge inacessível ou tempo esgotado'));
      },
    );
    testWidgets('PcSwitcherModal lists PCs and triggers selection/manage', (
      tester,
    ) async {
      const pc1 = SavedPc(id: '1', name: 'PC A', ip: '10.0.0.1', port: '4787');
      const pc2 = SavedPc(id: '2', name: 'PC B', ip: '10.0.0.2', port: '4787');
      SavedPc? selected;
      var managed = false;

      await tester.pumpWidget(
        _wrap(
          PcSwitcherModal(
            savedPcs: const [pc1, pc2],
            currentPc: pc1,
            onClose: () {},
            onSelectPc: (pc) async => selected = pc,
            onManagePcs: () => managed = true,
          ),
        ),
      );

      expect(find.text('PC A'), findsOneWidget);
      expect(find.text('PC B'), findsOneWidget);

      await tester.tap(find.text('PC B'));
      await tester.pump();
      expect(selected, pc2);

      await tester.tap(find.byIcon(Icons.settings_outlined));
      expect(managed, isTrue);
    });

    testWidgets('StatusScreenshotCard shows error and triggers capture', (
      tester,
    ) async {
      var captured = false;
      await tester.pumpWidget(
        _wrap(
          StatusScreenshotCard(
            lastScreenshot: null,
            lastScreenshotBytes: Uint8List(0),
            capturing: false,
            error: 'Session locked',
            onCapture: () => captured = true,
          ),
        ),
      );

      expect(find.text('Session locked'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.camera_alt));
      expect(captured, isTrue);
    });

    testWidgets('StatusTransferCard renders outbound items and actions', (
      tester,
    ) async {
      TransferItem? downloaded;
      var sent = false;
      var openedManager = false;
      final item = TransferItem(
        name: 'notes.txt',
        sizeBytes: 2048,
        sha256: 'abcdef1234567890',
        modifiedAtUtc: DateTime.utc(2026, 1, 1),
      );

      await tester.pumpWidget(
        _wrap(
          SingleChildScrollView(
            child: StatusTransferCard(
              targetPcName: 'Workstation',
              outboundFiles: [item],
              loading: false,
              error: null,
              pendingDownloads: const {},
              uploadingInbound: false,
              onOpenRemoteFileManager: () => openedManager = true,
              onRefresh: () {},
              onDownloadFile: (file) => downloaded = file,
              onPickAndSendFile: () => sent = true,
            ),
          ),
        ),
      );

      expect(find.text('notes.txt'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.download));
      expect(downloaded, item);

      await tester.tap(find.byIcon(Icons.upload_file));
      expect(sent, isTrue);

      await tester.tap(find.byIcon(Icons.folder_open));
      expect(openedManager, isTrue);
    });

    testWidgets(
      'StatusTransferCard download button meets 48dp minimum height without clipping at 1.5x and 2.0x text scales',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final item = TransferItem(
          name: 'relatorio_mensal.pdf',
          sizeBytes: 4096,
          sha256: 'abcdef1234567890',
          modifiedAtUtc: DateTime.utc(2026, 12, 23),
        );

        for (final scale in [1.5, 2.0]) {
          for (final isDownloading in [false, true]) {
            await tester.pumpWidget(
              MaterialApp(
                home: MediaQuery(
                  data: MediaQueryData(textScaler: TextScaler.linear(scale)),
                  child: Scaffold(
                    body: SingleChildScrollView(
                      child: StatusTransferCard(
                        targetPcName: 'Workstation',
                        outboundFiles: [item],
                        loading: false,
                        error: null,
                        pendingDownloads: isDownloading
                            ? {item.fileName}
                            : const {},
                        uploadingInbound: false,
                        onOpenRemoteFileManager: () {},
                        onRefresh: () {},
                        onDownloadFile: (_) {},
                        onPickAndSendFile: () {},
                      ),
                    ),
                  ),
                ),
              ),
            );
            await tester.pump();

            expect(
              tester.takeException(),
              isNull,
              reason:
                  'Unexpected overflow at scale $scale (isDownloading=$isDownloading)',
            );

            final buttonFinder = find.byWidgetPredicate(
              (w) => w is OutlinedButton,
            );
            expect(buttonFinder, findsOneWidget);
            final buttonRect = tester.getRect(buttonFinder);
            expect(
              buttonRect.height,
              greaterThanOrEqualTo(48.0),
              reason:
                  'Download button height must be >= 48dp at scale $scale (isDownloading=$isDownloading)',
            );

            final labelFinder = find.descendant(
              of: buttonFinder,
              matching: find.text(isDownloading ? 'Baixando...' : 'Baixar'),
            );
            expect(labelFinder, findsOneWidget);
            final labelRect = tester.getRect(labelFinder);
            expect(
              labelRect.top,
              greaterThanOrEqualTo(buttonRect.top),
              reason: 'Button label top clipped at scale $scale',
            );
            expect(
              labelRect.bottom,
              lessThanOrEqualTo(buttonRect.bottom),
              reason: 'Button label bottom clipped at scale $scale',
            );
          }
        }
      },
    );

    testWidgets(
      'StatusDisconnectedBanner fires troubleshoot, settings, and reconnect',
      (tester) async {
        var troubleshoot = false;
        var settings = false;
        var reconnect = false;

        await tester.pumpWidget(
          _wrap(
            StatusDisconnectedBanner(
              onTroubleshoot: () => troubleshoot = true,
              onOpenSettings: () => settings = true,
              onReconnect: () => reconnect = true,
            ),
          ),
        );

        expect(find.text('Command Bridge Desconectado'), findsOneWidget);
        await tester.tap(
          find.byKey(const ValueKey('troubleshoot_bridge_button')),
        );
        await tester.tap(find.text('Configurações'));
        await tester.tap(find.byKey(const ValueKey('reconnect_bridge_button')));

        expect(troubleshoot, isTrue);
        expect(settings, isTrue);
        expect(reconnect, isTrue);
      },
    );

    testWidgets(
      'StatusMetricsGrid renders all four metric cards with telemetry',
      (tester) async {
        final stats = SystemStats(
          cpuUsage: 48.2,
          ramUsage: 62.5,
          ramTotal: 16384,
          ramAvailable: 6144,
          diskUsage: 71.0,
          diskTotalGb: 500,
          diskAvailableGb: 145,
          gpuUsage: 25.0,
          cpuTempC: 64.0,
          gpuTempC: 55.0,
        );

        await tester.pumpWidget(
          _wrap(
            SingleChildScrollView(
              child: StatusMetricsGrid(
                stats: stats,
                isConnected: true,
                lastUpdatedAt: DateTime(2026, 12, 20, 10, 0),
              ),
            ),
          ),
        );

        expect(find.text('CPU'), findsOneWidget);
        expect(find.text('48.2%'), findsOneWidget);
        expect(find.text('RAM'), findsOneWidget);
        expect(find.text('62.5%'), findsOneWidget);
        expect(find.text('Disco'), findsOneWidget);
        expect(find.text('71.0%'), findsOneWidget);
        expect(find.text('GPU'), findsOneWidget);
        expect(find.text('25.0%'), findsOneWidget);
      },
    );

    testWidgets(
      'StatusNetworkUptimeStrip renders network throughput and uptime',
      (tester) async {
        final stats = SystemStats(
          netUp: 512.0,
          netDown: 2048.0,
          uptimeSeconds: 3665,
        );

        await tester.pumpWidget(_wrap(StatusNetworkUptimeStrip(stats: stats)));

        expect(find.text('Rede'), findsOneWidget);
        expect(find.text('512.0 KB/s'), findsOneWidget);
        expect(find.text('2048.0 KB/s'), findsOneWidget);
        expect(find.textContaining('1h 1m'), findsOneWidget);
      },
    );

    testWidgets('StatusPcDetailsCard triggers onTap callback', (tester) async {
      var tapped = false;
      await tester.pumpWidget(
        _wrap(StatusPcDetailsCard(onTap: () => tapped = true)),
      );

      await tester.tap(find.byKey(const ValueKey('pc_details_entry_card')));
      expect(tapped, isTrue);
    });

    testWidgets(
      'StatusAndroidBridgeCoordinator defers shortcut dispatch until markReady and stops on detach',
      (tester) async {
        final signalR = SignalRService();
        final overview = PcOverviewController(
          signalRServiceOverride: signalR,
          clientOverride: CommandClient(baseUrl: 'http://127.0.0.1:4787'),
        );
        addTearDown(overview.dispose);

        final notifier = ValueNotifier<AndroidShortcutRequest?>(null);
        addTearDown(notifier.dispose);

        var actionsTabOpened = false;
        late BuildContext capturedContext;

        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (ctx) {
                capturedContext = ctx;
                return const Scaffold(body: SizedBox.shrink());
              },
            ),
          ),
        );

        final coordinator = StatusAndroidBridgeCoordinator(
          getOverviewController: () => overview,
          getContext: () => capturedContext,
          isMounted: () => true,
          shortcutRequestNotifier: notifier,
          onOpenActionsTab: ({bool promptRoutineBinding = false}) {
            actionsTabOpened = promptRoutineBinding;
          },
          isAndroidOverride: false,
        )..attach();

        // Shortcut arrives before markReady: deferred until ready.
        notifier.value = const AndroidShortcutRequest(
          action: AndroidShortcutAction.workMode,
          rawUri: 'command://shortcut/work_mode',
        );
        await tester.pumpAndSettle();
        expect(actionsTabOpened, isFalse);

        // markReady flushes the pending shortcut.
        coordinator.markReady();
        await tester.pumpAndSettle();
        expect(actionsTabOpened, isTrue);
        expect(notifier.value, isNull);

        // Detach stops listening to future shortcut requests.
        actionsTabOpened = false;
        coordinator.detach();
        notifier.value = const AndroidShortcutRequest(
          action: AndroidShortcutAction.workMode,
          rawUri: 'command://shortcut/work_mode',
        );
        await tester.pumpAndSettle();
        expect(actionsTabOpened, isFalse);
      },
    );
  });

  group('StatusPage Reactive Health Alert Evaluation', () {
    testWidgets(
      'evaluates health alerts via signals_flutter effect when Connected and stops on dispose',
      (tester) async {
        final signalR = SignalRService();
        final alertService = _TrackingHealthAlertService();
        signalR.connectionStatus.value = 'Disconnected';

        await tester.pumpWidget(
          MaterialApp(
            home: StatusPage(
              isFullscreen: false,
              onToggleFullscreen: () {},
              signalRService: signalR,
              healthAlertService: alertService,
            ),
          ),
        );

        // Disconnected: should not evaluate health alerts.
        expect(alertService.evaluatedStats, isEmpty);

        // Connect with normal stats: effect fires once.
        signalR.connectionStatus.value = 'Connected';
        await tester.pump();
        expect(alertService.evaluatedStats.length, 1);
        expect(alertService.activeAlerts, isEmpty);

        // Push high-CPU stats: effect fires and banner appears.
        signalR.systemStats.value = SystemStats(cpuUsage: 96.5);
        await tester.pump();
        expect(alertService.evaluatedStats.length, 2);
        expect(alertService.activeAlerts, isNotEmpty);
        expect(find.text('CPU Crítica'), findsOneWidget);

        // Dispose StatusPage: subsequent signal updates must not evaluate.
        await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
        final countBeforeUpdate = alertService.evaluatedStats.length;
        signalR.systemStats.value = SystemStats(cpuUsage: 99.0);
        await tester.pump();
        expect(alertService.evaluatedStats.length, countBeforeUpdate);
      },
    );
  });

  group('StatusCardShell & StatusCardErrorNotice WCAG 2.2 semantics', () {
    testWidgets(
      'StatusTransferCard, StatusScreenshotCard, and StatusTopProcessesCard expose level-3 headings and live-region error banners',
      (tester) async {
        await tester.pumpWidget(
          _wrap(
            SingleChildScrollView(
              child: Column(
                children: [
                  StatusTransferCard(
                    targetPcName: 'Workstation',
                    outboundFiles: const [],
                    loading: false,
                    error: 'Falha ao enviar arquivo',
                    pendingDownloads: const {},
                    uploadingInbound: false,
                    onOpenRemoteFileManager: () {},
                    onRefresh: () {},
                    onDownloadFile: (_) {},
                    onPickAndSendFile: () {},
                  ),
                  StatusScreenshotCard(
                    lastScreenshot: null,
                    lastScreenshotBytes: null,
                    capturing: false,
                    error: 'Falha ao capturar tela',
                    onCapture: () {},
                  ),
                  StatusTopProcessesCard(
                    topProcesses: const TopProcessesData(
                      byMemory: [],
                      byCpu: [],
                    ),
                    loading: false,
                    error: null,
                    onRefresh: () {},
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final headers = tester
            .widgetList<AccessibleSectionHeader>(
              find.byType(AccessibleSectionHeader),
            )
            .where((h) => h.headingLevel == 3)
            .map((h) => h.title)
            .toList();
        expect(
          headers,
          containsAll(<String>[
            'Transferência de Arquivos',
            'Captura de Tela',
            'Top Processos',
          ]),
        );

        final banners = tester
            .widgetList<StatusBanner>(find.byType(StatusBanner))
            .where((b) => b.liveRegion && b.tone == StatusBannerTone.error)
            .toList();
        expect(banners.length, greaterThanOrEqualTo(2));
        expect(
          banners.map((b) => b.announcement),
          containsAll(<String>[
            'Falha ao enviar arquivo',
            'Falha ao capturar tela',
          ]),
        );
      },
    );
  });
}
