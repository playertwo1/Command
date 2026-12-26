import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';

import '../connection/pc_store.dart';
import '../services/biometric_guard_service.dart';
import '../services/signalr_service.dart';
import 'export_health_report_sheet.dart';
import 'pc_overview_controller.dart';
import 'pc_overview_controller_owner_mixin.dart';
import 'status_diagnostics_export_card.dart';
import 'status_history_sparkline_card.dart';
import 'status_temp_history_card.dart';
import 'status_top_processes_card.dart';

/// Dedicated PC Detail sub-page opened from Início.
/// Contains 60s load & temperature sparklines, multi-volume disk bars,
/// top processes, and sanitized diagnostics export.
class PcDetailPage extends StatefulWidget {
  const PcDetailPage({
    super.key,
    this.controller,
    this.signalRService,
    this.client,
    this.clientForPc,
    this.guardService,
  });

  final PcOverviewController? controller;
  final SignalRService? signalRService;
  final CommandClient? client;
  final CommandClient Function(SavedPc pc)? clientForPc;
  final BiometricGuardService? guardService;

  @override
  State<PcDetailPage> createState() => _PcDetailPageState();
}

class _PcDetailPageState extends State<PcDetailPage>
    with PcOverviewControllerOwnerMixin<PcDetailPage> {
  @override
  PcOverviewController? get externalOverviewController => widget.controller;

  @override
  SignalRService? get overviewSignalRService => widget.signalRService;

  @override
  CommandClient? get overviewClient => widget.client;

  @override
  CommandClient Function(SavedPc pc)? get overviewClientForPc =>
      widget.clientForPc;

  BiometricGuardService get _guard =>
      widget.guardService ?? BiometricGuardService.instance;

  Future<void> _handleTerminateProcess(TopProcessItem process) async {
    final mode = await confirmTerminateProcessAction(
      context: context,
      guard: _guard,
      process: process,
    );
    if (mode == null || !mounted) return;

    final result = await overviewController.terminateProcess(
      process,
      mode: mode,
    );
    if (!mounted) return;

    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;

    if (result.success) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            tr('Processo "{name}" (PID {pid}) encerrado.', {
              'name': process.name,
              'pid': '${process.pid}',
            }),
          ),
        ),
      );
      return;
    }

    final message =
        result.errorMessage ??
        tr('Não foi possível encerrar o processo "{name}".', {
          'name': process.name,
        });
    messenger.showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  void onExternalOverviewControllerAttached(PcOverviewController controller) {
    if (controller.topProcesses == null && !controller.loadingProcesses) {
      controller.fetchTopProcesses();
    }
  }

  Widget _buildDiskVolumesCard(
    SystemStats stats,
    ThemeData theme,
    CommandColors colors,
  ) {
    return Card(
      elevation: 0,
      color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.35),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.4),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.dns_outlined,
                  size: 20,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    tr('Volumes de Disco'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            for (final disk in stats.disks) ...[
              LayoutBuilder(
                builder: (context, constraints) {
                  final textScale = MediaQuery.textScalerOf(context).scale(1.0);
                  final stackDiskMeta =
                      constraints.maxWidth < 280 || textScale >= 1.3;
                  final diskIdentity = Row(
                    mainAxisSize: stackDiskMeta
                        ? MainAxisSize.max
                        : MainAxisSize.min,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.primary.withValues(
                            alpha: 0.15,
                          ),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          disk.name,
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 12,
                            color: theme.colorScheme.primary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          disk.label.isNotEmpty ? disk.label : disk.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    ],
                  );
                  final usageText = Text(
                    '${disk.usagePercent.toStringAsFixed(1)}% (${(disk.totalGb - disk.availableGb).toStringAsFixed(0)}/${disk.totalGb.toStringAsFixed(0)} GB)',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                      fontSize: 12,
                    ),
                  );
                  if (stackDiskMeta) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        diskIdentity,
                        const SizedBox(height: 2),
                        usageText,
                      ],
                    );
                  }
                  return Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(child: diskIdentity),
                      const SizedBox(width: 8),
                      usageText,
                    ],
                  );
                },
              ),
              const SizedBox(height: 6),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: (disk.usagePercent / 100.0).clamp(0.0, 1.0),
                  minHeight: 5,
                  semanticsLabel: '${tr('Disco')} ${disk.name}',
                  semanticsValue: '${disk.usagePercent.toStringAsFixed(0)}%',
                  backgroundColor: theme.colorScheme.surfaceContainerHighest,
                  valueColor: AlwaysStoppedAnimation<Color>(
                    disk.usagePercent >= 90
                        ? colors.danger
                        : (disk.usagePercent >= 75
                              ? colors.warning
                              : colors.success),
                  ),
                ),
              ),
              if (disk != stats.disks.last) const SizedBox(height: 12),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildTelemetryPlaceholderCard({
    required ThemeData theme,
    required Key cardKey,
    required IconData headerIcon,
    required String headerTitle,
    required bool isConnected,
    required String offlineMessage,
    required String awaitingMessage,
    bool announce = true,
  }) {
    return Card(
      key: cardKey,
      elevation: 0,
      color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.35),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.4),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(headerIcon, size: 20, color: theme.colorScheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    headerTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            SectionStateView(
              kind: isConnected
                  ? SectionStateKind.loading
                  : SectionStateKind.offline,
              showSpinner: false,
              title: isConnected
                  ? tr('Aguardando telemetria')
                  : tr('PC offline'),
              message: isConnected ? awaitingMessage : offlineMessage,
              padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
              announce: announce,
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = CommandColors.of(context);
    final signalR = overviewController.signalR;

    return ListenableBuilder(
      listenable: overviewController,
      builder: (context, _) {
        final targetPc = overviewController.targetPc;
        return Scaffold(
          appBar: AppBar(
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tr('Detalhe do PC')),
                if (targetPc != null)
                  Text(
                    targetPc.name,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.primary,
                    ),
                  ),
              ],
            ),
            actions: [
              IconButton(
                key: const ValueKey('export_health_report_button'),
                icon: const Icon(Icons.share_outlined),
                tooltip: tr('Exportar Diagnóstico'),
                onPressed: () => showExportHealthReportSheet(
                  context: context,
                  pc:
                      overviewController.targetPc ??
                      overviewController.currentPc,
                  stats: signalR?.systemStats.value ?? SystemStats(),
                  topProcesses: overviewController.topProcesses,
                  latencyMs: overviewController.latencyMs,
                  jitterMs: overviewController.jitterMs,
                  client: overviewController.client,
                ),
              ),
            ],
          ),
          body: RefreshIndicator(
            onRefresh: overviewController.refreshAll,
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (targetPc != null) ...[
                  Watch((context) {
                    final isConnected =
                        signalR?.connectionStatus.value == 'Connected';
                    return Card(
                      elevation: 0,
                      color: theme.colorScheme.surfaceContainerHighest
                          .withValues(alpha: 0.35),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                        side: BorderSide(
                          color: theme.colorScheme.outlineVariant.withValues(
                            alpha: 0.4,
                          ),
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.computer,
                              size: 20,
                              color: isConnected
                                  ? colors.success
                                  : colors.danger,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    targetPc.name,
                                    style: theme.textTheme.titleSmall?.copyWith(
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  Text(
                                    '${targetPc.ip}:${targetPc.port}',
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: theme.colorScheme.onSurfaceVariant,
                                      fontFamily: 'monospace',
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  isConnected
                                      ? Icons.check_circle
                                      : Icons.cancel_outlined,
                                  size: 14,
                                  color: isConnected
                                      ? colors.success
                                      : colors.danger,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  isConnected ? tr('Online') : tr('Offline'),
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: isConnected
                                        ? colors.success
                                        : colors.danger,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  }),
                  const SizedBox(height: 12),
                ],
                Watch((context) {
                  final isConnected =
                      signalR?.connectionStatus.value == 'Connected';
                  final stats = signalR?.systemStats.value ?? SystemStats();
                  if (stats.history.isEmpty) {
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: _buildTelemetryPlaceholderCard(
                        theme: theme,
                        cardKey: const ValueKey(
                          'pc_detail_history_placeholder_card',
                        ),
                        headerIcon: Icons.show_chart,
                        headerTitle: tr('Histórico (60s)'),
                        isConnected: isConnected,
                        offlineMessage: tr(
                          'Conecte-se ao PC para ver os gráficos de carga e temperatura dos últimos 60s.',
                        ),
                        awaitingMessage: tr(
                          'Coletando as primeiras amostras de CPU, RAM e temperatura (60s).',
                        ),
                      ),
                    );
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      StatusHistorySparklineCard(stats: stats),
                      const SizedBox(height: 12),
                      StatusTempHistoryCard(stats: stats),
                      const SizedBox(height: 12),
                    ],
                  );
                }),
                Watch((context) {
                  final isConnected =
                      signalR?.connectionStatus.value == 'Connected';
                  final stats = signalR?.systemStats.value ?? SystemStats();
                  if (stats.disks.isEmpty) {
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: _buildTelemetryPlaceholderCard(
                        theme: theme,
                        cardKey: const ValueKey(
                          'pc_detail_disks_placeholder_card',
                        ),
                        headerIcon: Icons.dns_outlined,
                        headerTitle: tr('Volumes de Disco'),
                        isConnected: isConnected,
                        offlineMessage: tr(
                          'Conecte-se ao PC para consultar o uso dos volumes de disco.',
                        ),
                        awaitingMessage: tr(
                          'Aguardando o PC enviar a lista de volumes de disco.',
                        ),
                        announce: false,
                      ),
                    );
                  }
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: _buildDiskVolumesCard(stats, theme, colors),
                  );
                }),
                StatusTopProcessesCard(
                  topProcesses: overviewController.topProcesses,
                  loading: overviewController.loadingProcesses,
                  error: overviewController.processesError,
                  onRefresh: overviewController.fetchTopProcesses,
                  sortIndex: overviewController.processSortIndex,
                  onSortChanged: overviewController.setProcessSortIndex,
                  onTerminateProcess: _handleTerminateProcess,
                  terminatingPids: overviewController.terminatingPids,
                ),
                const SizedBox(height: 12),
                StatusDiagnosticsExportCard(
                  onExport: () => showExportHealthReportSheet(
                    context: context,
                    pc:
                        overviewController.targetPc ??
                        overviewController.currentPc,
                    stats: signalR?.systemStats.value ?? SystemStats(),
                    topProcesses: overviewController.topProcesses,
                    latencyMs: overviewController.latencyMs,
                    jitterMs: overviewController.jitterMs,
                    client: overviewController.client,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
