import 'dart:typed_data';

import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/home/export_health_report_sheet.dart';
import 'package:command/src/home/pc_switcher_modal.dart';
import 'package:command/src/home/status_activity_card.dart';
import 'package:command/src/home/status_activity_helper.dart';
import 'package:command/src/home/status_diagnostics_export_card.dart';
import 'package:command/src/home/status_health_alerts_banner.dart';
import 'package:command/src/home/status_history_sparkline_card.dart';
import 'package:command/src/home/status_latency_badge.dart';
import 'package:command/src/home/status_metric_card.dart';
import 'package:command/src/home/status_page.dart';
import 'package:command/src/home/status_screenshot_card.dart';
import 'package:command/src/home/status_temp_history_card.dart';
import 'package:command/src/home/status_top_processes_card.dart';
import 'package:command/src/home/status_transfer_card.dart';
import 'package:command/src/services/health_alert_service.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
    testWidgets('StatusLatencyBadge renders color tiers and handles taps', (
      tester,
    ) async {
      var tapped = false;
      await tester.pumpWidget(
        _wrap(
          StatusLatencyBadge(
            latencyMs: 35,
            jitterMs: 5,
            onTap: () => tapped = true,
          ),
        ),
      );

      expect(find.byKey(const ValueKey('latency_badge')), findsOneWidget);
      expect(find.text('35 ms (±5)'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('latency_badge')));
      expect(tapped, isTrue);
    });

    testWidgets('StatusHealthAlertsBanner renders alerts and triggers dismiss', (
      tester,
    ) async {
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
    });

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
        byMemory: [
          TopProcessItem(pid: 100, name: 'chrome', memoryMb: 1200.0),
        ],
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

    testWidgets('StatusActivityCard renders jobs and fires filter/clear', (
      tester,
    ) async {
      const pc = SavedPc(id: 'pc-1', name: 'Main', ip: '10.0.0.1', port: '4787');
      var cleared = false;
      final entry = ActivityEntry(
        pc: pc,
        job: CommandJob(
          id: 'j1',
          requestId: 'r1',
          actionType: 'app.launch',
          targetId: 'code',
          status: 'succeeded',
          createdAtUtc: DateTime.utc(2026, 5, 1, 14, 30, 0),
        ),
      );

      await tester.pumpWidget(
        _wrap(
          SingleChildScrollView(
            child: StatusActivityCard(
              activityPcs: const [pc],
              visibleJobs: [entry],
              unavailablePcIds: const {},
              selectedFilter: 'all',
              loading: false,
              onFilterChanged: (_) {},
              onRefresh: () {},
              onClear: () => cleared = true,
            ),
          ),
        ),
      );

      expect(find.byKey(const ValueKey('activity-pc-filter')), findsOneWidget);
      expect(find.text('app.launch (code)'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.delete_outline));
      expect(cleared, isTrue);
    });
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
}
