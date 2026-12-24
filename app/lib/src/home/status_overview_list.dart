import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';

import '../connection/connection_troubleshooter_sheet.dart';
import '../connection/pc_reachability_widgets.dart';
import '../connection/pc_store.dart';
import '../services/signalr_service.dart';
import 'pc_dashboard_card.dart';
import 'pc_detail_page.dart';
import 'pc_overview_controller.dart';
import 'pc_switcher_modal.dart';
import 'status_disconnected_banner.dart';
import 'status_health_alerts_banner.dart';
import 'status_metrics_grid.dart';
import 'status_network_uptime_strip.dart';
import 'status_pc_details_card.dart';

/// Scrollable body of [StatusPage] composing the PC card, status banners,
/// 2x2 metrics grid, network/uptime strip, and PC details entry card.
class StatusOverviewList extends StatelessWidget {
  const StatusOverviewList({
    super.key,
    required this.controller,
    required this.signalR,
    required this.onSwitchPc,
    required this.onOpenSettings,
    required this.onRepairWithQr,
  });

  final PcOverviewController controller;
  final SignalRService signalR;
  final Future<void> Function(SavedPc pc) onSwitchPc;
  final Future<void> Function() onOpenSettings;
  final Future<void> Function() onRepairWithQr;

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: () async {
        await controller.refreshAll();
        await tryResolvePcReachabilityController()?.refresh(
          controller.savedPcs,
          force: true,
        );
      },
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        children: [
          PcDashboardCard(
            primaryPc: controller.currentPc,
            secondaryPc: controller.secondaryPc,
            primaryConnection: signalR,
            secondaryConnection: controller.secondaryConnection,
            targetPcId: controller.targetPc?.id,
            onTargetSelected: onSwitchPc,
            onConfigureWol: (pc) async {
              await configureAndOptionallyWakePc(
                context: context,
                pc: pc,
                onPcUpdated: (_) => controller.loadPc(),
              );
            },
            latencyMs: controller.latencyMs,
            jitterMs: controller.jitterMs,
            onMeasureLatency: controller.measureLatency,
            showInlineTelemetry: false,
            totalSavedPcs: controller.savedPcs.length,
            onOpenAllPcs: controller.savedPcs.length > 2
                ? () => showPcSwitcherModal(
                    context: context,
                    savedPcs: controller.savedPcs,
                    currentPc: controller.currentPc,
                    onSelectPc: onSwitchPc,
                    onPcUpdated: (_) => controller.loadPc(),
                    onManagePcs: () =>
                        Navigator.of(context).pushNamed('/config'),
                  )
                : null,
          ),
          Watch((context) {
            if (signalR.connectionStatus.value == 'Connected') {
              return const SizedBox.shrink();
            }
            return StatusDisconnectedBanner(
              onTroubleshoot: () => showConnectionTroubleshooterSheet(
                context: context,
                pc: controller.targetPc ?? controller.currentPc,
                onOpenSettings: onOpenSettings,
                onReconnect: controller.reconnect,
                onRepairWithQr: onRepairWithQr,
              ),
              onOpenSettings: onOpenSettings,
              onReconnect: controller.reconnect,
            );
          }),
          ListenableBuilder(
            listenable: controller.healthAlertService,
            builder: (context, _) {
              final alerts = controller.healthAlertService.activeAlerts;
              if (alerts.isEmpty) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.only(top: 12),
                child: StatusHealthAlertsBanner(
                  alerts: alerts,
                  onDismiss: controller.healthAlertService.dismissAlert,
                ),
              );
            },
          ),
          const SizedBox(height: 16),
          Watch(
            (context) => StatusMetricsGrid(
              stats: signalR.systemStats.value,
              isConnected: signalR.connectionStatus.value == 'Connected',
              lastUpdatedAt:
                  signalR.lastStatsAt.value ?? signalR.lastSeen.value,
            ),
          ),
          const SizedBox(height: 16),
          Watch(
            (context) =>
                StatusNetworkUptimeStrip(stats: signalR.systemStats.value),
          ),
          const SizedBox(height: 16),
          StatusPcDetailsCard(
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => PcDetailPage(controller: controller),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
