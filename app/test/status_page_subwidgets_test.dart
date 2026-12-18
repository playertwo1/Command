import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/home/pc_switcher_modal.dart';
import 'package:command/src/home/status_health_alerts_banner.dart';
import 'package:command/src/home/status_metric_card.dart';
import 'package:command/src/home/status_page.dart';
import 'package:command/src/services/health_alert_service.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:material_ui/material_ui.dart';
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
