import 'package:command/src/desktop_stream/desktop_live_stream_viewer.dart';
import 'package:command/src/dock/dock_dashboard_page.dart';
import 'package:command/src/home/actions_page.dart';
import 'package:command/src/home/local_quick_command_bar.dart';
import 'package:command/src/home/pc_dashboard_card.dart';
import 'package:command/src/home/pc_detail_page.dart';
import 'package:command/src/home/status_page.dart';
import 'package:command/src/power/power_control_card.dart';
import 'package:command/src/remote_input/remote_input_card.dart';
import 'package:command/src/security/security_center_card.dart';
import 'package:command/src/services/health_alert_service.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

class _SpyHealthAlertService extends HealthAlertService {
  final List<SystemStats> evaluated = [];

  @override
  void evaluate(SystemStats stats) {
    evaluated.add(stats);
    super.evaluate(stats);
  }
}

SystemStats _makeStats({
  required double cpu,
  required double ram,
  required double disk,
  required double gpu,
  required double netDown,
  required double netUp,
  required int uptimeSeconds,
  int batteryPercent = 85,
  bool isCharging = true,
  List<MetricSample> history = const [],
  List<DiskVolume> disks = const [],
}) {
  return SystemStats(
    cpuUsage: cpu,
    ramUsage: ram,
    ramTotal: 16384,
    ramAvailable: 16384 * (1 - ram / 100),
    diskUsage: disk,
    diskTotalGb: 500,
    diskAvailableGb: 500 * (1 - disk / 100),
    gpuUsage: gpu,
    netDown: netDown,
    netUp: netUp,
    uptimeSeconds: uptimeSeconds,
    hasBattery: true,
    batteryPercent: batteryPercent,
    isCharging: isCharging,
    history: history,
    disks: disks,
  );
}

void main() {
  testWidgets(
    'StatusPage updates telemetry displays on systemStats ticks without rebuilding unrelated cards',
    (tester) async {
      // Tall viewport so every section in the ListView is mounted and laid out.
      tester.view.physicalSize = const Size(1080, 6000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final signalR = SignalRService();
      signalR.connectionStatus.value = 'Connected';
      signalR.systemStats.value = _makeStats(
        cpu: 20.0,
        ram: 50.0,
        disk: 40.0,
        gpu: 15.0,
        netDown: 100.0,
        netUp: 50.0,
        uptimeSeconds: 3600,
        batteryPercent: 85,
        disks: [
          DiskVolume(
            name: 'C:',
            label: 'System',
            totalGb: 500,
            availableGb: 300,
            usagePercent: 40.0,
          ),
        ],
        history: [
          MetricSample(
            timestampUtc: DateTime.utc(2026, 1, 1, 0, 0, 1),
            cpu: 20,
            ram: 50,
            gpu: 15,
            cpuTempC: 55,
            gpuTempC: 48,
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: StatusPage(
            isFullscreen: false,
            onToggleFullscreen: () {},
            signalRService: signalR,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Confirm telemetry-independent cards are actually mounted on screen.
      expect(find.byType(PcDashboardCard), findsOneWidget);
      expect(
        find.byKey(const ValueKey('pc_details_entry_card')),
        findsOneWidget,
      );

      final rebuiltTypes = <Type, int>{};
      final rebuiltKeys = <Key, int>{};
      final previousHook = debugOnRebuildDirtyWidget;
      debugOnRebuildDirtyWidget = (Element e, bool builtOnce) {
        final type = e.widget.runtimeType;
        rebuiltTypes[type] = (rebuiltTypes[type] ?? 0) + 1;
        final key = e.widget.key;
        if (key != null) {
          rebuiltKeys[key] = (rebuiltKeys[key] ?? 0) + 1;
        }
        previousHook?.call(e, builtOnce);
      };
      addTearDown(() {
        debugOnRebuildDirtyWidget = previousHook;
      });

      // Push multiple 1 Hz telemetry ticks.
      for (int i = 1; i <= 3; i++) {
        signalR.systemStats.value = _makeStats(
          cpu: 20.0 + i * 10,
          ram: 50.0 + i * 5,
          disk: 40.0 + i * 2,
          gpu: 15.0 + i * 8,
          netDown: 100.0 + i * 50,
          netUp: 50.0 + i * 25,
          uptimeSeconds: 3600 + i * 60,
          batteryPercent: 85 - i,
          disks: [
            DiskVolume(
              name: 'C:',
              label: 'System',
              totalGb: 500,
              availableGb: 300.0 - i * 10,
              usagePercent: 40.0 + i * 2,
            ),
          ],
          history: [
            MetricSample(
              timestampUtc: DateTime.utc(2026, 1, 1, 0, 0, i + 1),
              cpu: 20.0 + i * 10,
              ram: 50.0 + i * 5,
              gpu: 15.0 + i * 8,
              cpuTempC: 55.0 + i,
              gpuTempC: 48.0 + i,
            ),
          ],
        );
        await tester.pump();
      }

      // Telemetry displays must reflect the latest tick (i = 3).
      expect(find.text('50.0%'), findsOneWidget); // CPU
      expect(find.text('65.0%'), findsOneWidget); // RAM
      expect(find.text('46.0%'), findsOneWidget); // Disk
      expect(find.text('39.0%'), findsOneWidget); // GPU
      expect(find.text('250.0 KB/s'), findsOneWidget); // Net Down
      expect(find.text('125.0 KB/s'), findsOneWidget); // Net Up
      expect(find.text('1h 3m'), findsOneWidget); // Uptime
      expect(find.text('82%'), findsOneWidget); // Battery

      // Telemetry-independent sections must have ZERO rebuilds.
      expect(rebuiltTypes[RefreshIndicator], isNull);
      expect(rebuiltTypes[ListView], isNull);
      expect(rebuiltTypes[PcDashboardCard], isNull);
      expect(
        rebuiltKeys[const ValueKey('pc_details_entry_card')],
        isNull,
      );
    },
  );

  testWidgets(
    'ActionsPage does not rebuild action cards on systemStats ticks',
    (tester) async {
      tester.view.physicalSize = const Size(1080, 6000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final signalR = SignalRService();
      signalR.connectionStatus.value = 'Connected';
      signalR.systemStats.value = _makeStats(
        cpu: 20.0,
        ram: 50.0,
        disk: 40.0,
        gpu: 15.0,
        netDown: 100.0,
        netUp: 50.0,
        uptimeSeconds: 3600,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: ActionsPage(
            isFullscreen: false,
            onToggleFullscreen: () {},
            signalRService: signalR,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(LocalQuickCommandBar), findsOneWidget);
      expect(find.byType(DesktopLiveStreamViewer), findsOneWidget);
      expect(find.byType(PowerControlCard), findsOneWidget);
      expect(find.byType(RemoteInputCard), findsOneWidget);
      expect(find.byType(SecurityCenterCard), findsOneWidget);

      final rebuiltTypes = <Type, int>{};
      final previousHook = debugOnRebuildDirtyWidget;
      debugOnRebuildDirtyWidget = (Element e, bool builtOnce) {
        final type = e.widget.runtimeType;
        rebuiltTypes[type] = (rebuiltTypes[type] ?? 0) + 1;
        previousHook?.call(e, builtOnce);
      };
      addTearDown(() {
        debugOnRebuildDirtyWidget = previousHook;
      });

      for (int i = 1; i <= 3; i++) {
        signalR.systemStats.value = _makeStats(
          cpu: 20.0 + i * 10,
          ram: 50.0 + i * 5,
          disk: 40.0 + i * 2,
          gpu: 15.0 + i * 8,
          netDown: 100.0 + i * 50,
          netUp: 50.0 + i * 25,
          uptimeSeconds: 3600 + i * 60,
        );
        await tester.pump();
      }

      expect(rebuiltTypes[RefreshIndicator], isNull);
      expect(rebuiltTypes[ListView], isNull);
      expect(rebuiltTypes[LocalQuickCommandBar], isNull);
      expect(rebuiltTypes[DesktopLiveStreamViewer], isNull);
      expect(rebuiltTypes[PowerControlCard], isNull);
      expect(rebuiltTypes[RemoteInputCard], isNull);
      expect(rebuiltTypes[SecurityCenterCard], isNull);
    },
  );

  testWidgets(
    'HealthAlertService.evaluate runs via effect when connected, skips when disconnected, and stops on dispose',
    (tester) async {
      final signalR = SignalRService();
      signalR.connectionStatus.value = 'Disconnected';
      signalR.systemStats.value = _makeStats(
        cpu: 10,
        ram: 20,
        disk: 30,
        gpu: 10,
        netDown: 0,
        netUp: 0,
        uptimeSeconds: 60,
      );

      final alertService = _SpyHealthAlertService();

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
      await tester.pump();

      // Disconnected initially -> evaluate must not have run.
      expect(alertService.evaluated, isEmpty);

      // Update stats while disconnected -> still skipped.
      signalR.systemStats.value = _makeStats(
        cpu: 95,
        ram: 20,
        disk: 30,
        gpu: 10,
        netDown: 0,
        netUp: 0,
        uptimeSeconds: 120,
      );
      await tester.pump();
      expect(alertService.evaluated, isEmpty);

      // Connect -> effect runs and evaluates current stats.
      signalR.connectionStatus.value = 'Connected';
      await tester.pump();
      expect(alertService.evaluated.length, 1);
      expect(alertService.evaluated.last.cpuUsage, 95);

      // Subsequent stats update while connected -> evaluates again.
      signalR.systemStats.value = _makeStats(
        cpu: 42,
        ram: 20,
        disk: 30,
        gpu: 10,
        netDown: 0,
        netUp: 0,
        uptimeSeconds: 180,
      );
      await tester.pump();
      expect(alertService.evaluated.length, 2);
      expect(alertService.evaluated.last.cpuUsage, 42);

      // Disconnect again -> skips evaluation on stats update.
      signalR.connectionStatus.value = 'Disconnected';
      await tester.pump();
      signalR.systemStats.value = _makeStats(
        cpu: 99,
        ram: 20,
        disk: 30,
        gpu: 10,
        netDown: 0,
        netUp: 0,
        uptimeSeconds: 240,
      );
      await tester.pump();
      expect(alertService.evaluated.length, 2);

      // Reconnect then dispose StatusPage.
      signalR.connectionStatus.value = 'Connected';
      await tester.pump();
      expect(alertService.evaluated.length, 3);

      await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
      await tester.pump();

      // Updates after dispose must NOT invoke evaluate.
      signalR.systemStats.value = _makeStats(
        cpu: 88,
        ram: 20,
        disk: 30,
        gpu: 10,
        netDown: 0,
        netUp: 0,
        uptimeSeconds: 300,
      );
      await tester.pump();
      expect(alertService.evaluated.length, 3);
    },
  );

  testWidgets(
    'Diagnostics export card and Dock mode read latest systemStats lazily on tap',
    (tester) async {
      tester.view.physicalSize = const Size(1080, 6000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final signalR = SignalRService();
      signalR.connectionStatus.value = 'Connected';
      signalR.systemStats.value = _makeStats(
        cpu: 12.0,
        ram: 30.0,
        disk: 40.0,
        gpu: 10.0,
        netDown: 10.0,
        netUp: 5.0,
        uptimeSeconds: 600,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: PcDetailPage(
            signalRService: signalR,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final rebuiltKeys = <Key, int>{};
      final previousHook = debugOnRebuildDirtyWidget;
      debugOnRebuildDirtyWidget = (Element e, bool builtOnce) {
        final key = e.widget.key;
        if (key != null) {
          rebuiltKeys[key] = (rebuiltKeys[key] ?? 0) + 1;
        }
        previousHook?.call(e, builtOnce);
      };
      addTearDown(() {
        debugOnRebuildDirtyWidget = previousHook;
      });

      // Update stats AFTER initial build (unrelated cards will not rebuild).
      signalR.systemStats.value = _makeStats(
        cpu: 77.7,
        ram: 64.0,
        disk: 55.0,
        gpu: 44.0,
        netDown: 200.0,
        netUp: 80.0,
        uptimeSeconds: 7200,
      );
      await tester.pump();
      expect(
        rebuiltKeys[const ValueKey('export_diagnostics_card_button')],
        isNull,
      );

      // Tap Diagnostics Export card button -> preview must contain 77.7%.
      await tester.tap(
        find.byKey(const ValueKey('export_diagnostics_card_button')),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('77.7%'), findsWidgets);

      // Close export dialog.
      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();

      // Open Dock mode via PowerControlCard on ActionsPage -> DockDashboardPage receives latest stats.
      await tester.pumpWidget(
        MaterialApp(
          home: ActionsPage(
            isFullscreen: false,
            onToggleFullscreen: () {},
            signalRService: signalR,
          ),
        ),
      );
      await tester.pumpAndSettle();

      signalR.systemStats.value = _makeStats(
        cpu: 88.8,
        ram: 64.0,
        disk: 55.0,
        gpu: 44.0,
        netDown: 200.0,
        netUp: 80.0,
        uptimeSeconds: 7260,
      );
      await tester.pump();

      final powerCard = tester.widget<PowerControlCard>(
        find.byType(PowerControlCard),
      );
      powerCard.onOpenDockMode?.call();
      await tester.pumpAndSettle();

      final dockPage = tester.widget<DockDashboardPage>(
        find.byType(DockDashboardPage),
      );
      expect(dockPage.stats.cpuUsage, 88.8);
    },
  );

  testWidgets(
    'Benchmark: widget rebuild count per systemStats tick stays drastically reduced',
    (tester) async {
      tester.view.physicalSize = const Size(1080, 6000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final signalR = SignalRService();
      signalR.connectionStatus.value = 'Connected';
      signalR.systemStats.value = _makeStats(
        cpu: 20.0,
        ram: 50.0,
        disk: 40.0,
        gpu: 15.0,
        netDown: 100.0,
        netUp: 50.0,
        uptimeSeconds: 3600,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: StatusPage(
            isFullscreen: false,
            onToggleFullscreen: () {},
            signalRService: signalR,
          ),
        ),
      );
      await tester.pumpAndSettle();

      int totalRebuilds = 0;
      final previousHook = debugOnRebuildDirtyWidget;
      debugOnRebuildDirtyWidget = (Element e, bool builtOnce) {
        totalRebuilds++;
        previousHook?.call(e, builtOnce);
      };
      addTearDown(() {
        debugOnRebuildDirtyWidget = previousHook;
      });

      const ticks = 5;
      for (int i = 1; i <= ticks; i++) {
        signalR.systemStats.value = _makeStats(
          cpu: 20.0 + i,
          ram: 50.0 + i,
          disk: 40.0 + i * 0.5,
          gpu: 15.0 + i,
          netDown: 100.0 + i * 10,
          netUp: 50.0 + i * 5,
          uptimeSeconds: 3600 + i,
          batteryPercent: 85 - i,
        );
        await tester.pump();
      }

      final perTick = totalRebuilds / ticks;
      // Baseline before scoping Watch builders was 1232 rebuilds/tick.
      // Scoped Watch builders reduce this by >90% (~116 rebuilds/tick).
      expect(perTick, lessThan(250));
    },
  );
}
