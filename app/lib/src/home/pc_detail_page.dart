import 'package:command/core/core.dart';
import 'package:flutter/material.dart';

import '../connection/pc_store.dart';
import '../services/signalr_service.dart';
import 'export_health_report_sheet.dart';
import 'pc_overview_controller.dart';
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
  });

  final PcOverviewController? controller;
  final SignalRService? signalRService;
  final CommandClient? client;
  final CommandClient Function(SavedPc pc)? clientForPc;

  @override
  State<PcDetailPage> createState() => _PcDetailPageState();
}

class _PcDetailPageState extends State<PcDetailPage> {
  PcOverviewController? _ownedController;

  PcOverviewController get _controller =>
      widget.controller ?? _ownedController!;

  @override
  void initState() {
    super.initState();
    if (widget.controller == null) {
      _ownedController = PcOverviewController(
        signalRServiceOverride: widget.signalRService,
        clientOverride: widget.client,
        clientForPc: widget.clientForPc,
      );
      _ownedController!.initialize();
    } else if (widget.controller!.topProcesses == null &&
        !widget.controller!.loadingProcesses) {
      widget.controller!.fetchTopProcesses();
    }
  }

  @override
  void dispose() {
    _ownedController?.dispose();
    super.dispose();
  }

  Widget _buildDiskVolumesCard(SystemStats stats, ThemeData theme) {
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
                const Icon(
                  Icons.dns_outlined,
                  size: 20,
                  color: Color(0xFFA78BFA),
                ),
                const SizedBox(width: 8),
                Text(
                  tr('Volumes de Disco'),
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            for (final disk in stats.disks) ...[
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFFA78BFA).withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          disk.name,
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 11,
                            color: Color(0xFFA78BFA),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        disk.label.isNotEmpty ? disk.label : disk.name,
                        style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                  Text(
                    '${disk.usagePercent.toStringAsFixed(1)}% (${(disk.totalGb - disk.availableGb).toStringAsFixed(0)}/${disk.totalGb.toStringAsFixed(0)} GB)',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: (disk.usagePercent / 100.0).clamp(0.0, 1.0),
                  minHeight: 5,
                  backgroundColor: theme.colorScheme.surfaceContainerHighest,
                  valueColor: AlwaysStoppedAnimation<Color>(
                    disk.usagePercent >= 90
                        ? const Color(0xFFEF4444)
                        : (disk.usagePercent >= 75
                              ? const Color(0xFFF59E0B)
                              : const Color(0xFF10B981)),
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final signalR = _controller.signalR;

    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        final targetPc = _controller.targetPc;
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
                      color: const Color(0xFFA78BFA),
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
                  pc: _controller.targetPc ?? _controller.currentPc,
                  stats: signalR?.systemStats.value ?? SystemStats(),
                  topProcesses: _controller.topProcesses,
                  latencyMs: _controller.latencyMs,
                  jitterMs: _controller.jitterMs,
                ),
              ),
            ],
          ),
          body: RefreshIndicator(
            onRefresh: _controller.refreshAll,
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
                                  ? const Color(0xFF34D5A0)
                                  : const Color(0xFFF87171),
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
                                      ? const Color(0xFF34D5A0)
                                      : const Color(0xFFF87171),
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  isConnected ? tr('Online') : tr('Offline'),
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: isConnected
                                        ? const Color(0xFF34D5A0)
                                        : const Color(0xFFF87171),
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
                  final stats = signalR?.systemStats.value ?? SystemStats();
                  if (stats.history.isEmpty) return const SizedBox.shrink();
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
                  final stats = signalR?.systemStats.value ?? SystemStats();
                  if (stats.disks.isEmpty) return const SizedBox.shrink();
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: _buildDiskVolumesCard(stats, theme),
                  );
                }),
                StatusTopProcessesCard(
                  topProcesses: _controller.topProcesses,
                  loading: _controller.loadingProcesses,
                  error: _controller.processesError,
                  onRefresh: _controller.fetchTopProcesses,
                  sortIndex: _controller.processSortIndex,
                  onSortChanged: _controller.setProcessSortIndex,
                ),
                const SizedBox(height: 12),
                StatusDiagnosticsExportCard(
                  onExport: () => showExportHealthReportSheet(
                    context: context,
                    pc: _controller.targetPc ?? _controller.currentPc,
                    stats: signalR?.systemStats.value ?? SystemStats(),
                    topProcesses: _controller.topProcesses,
                    latencyMs: _controller.latencyMs,
                    jitterMs: _controller.jitterMs,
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
