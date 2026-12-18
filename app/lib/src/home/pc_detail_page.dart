import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../connection/pc_store.dart';
import '../services/health_report_generator.dart';
import '../services/signalr_service.dart';
import 'metric_sparkline.dart';
import 'pc_overview_controller.dart';
import 'pc_overview_controller_owner_mixin.dart';
import 'thermal_color.dart';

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

  @override
  void onExternalOverviewControllerAttached(PcOverviewController controller) {
    if (controller.topProcesses == null && !controller.loadingProcesses) {
      controller.fetchTopProcesses();
    }
  }

  void _showExportReportDialog(BuildContext context, SystemStats? stats) {
    bool isMarkdown = true;
    bool sanitize = true;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            final theme = Theme.of(context);
            final activePc =
                overviewController.targetPc ?? overviewController.currentPc;
            final input = HealthReportInput(
              pc: activePc,
              stats: stats,
              topProcesses: overviewController.topProcesses,
              latencyMs: overviewController.latencyMs,
              jitterMs: overviewController.jitterMs,
              sanitize: sanitize,
            );
            final reportText = isMarkdown
                ? HealthReportGenerator.generateMarkdown(input)
                : HealthReportGenerator.generateJson(input);

            return Material(
              color: theme.scaffoldBackgroundColor,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(20),
              ),
              clipBehavior: Clip.antiAlias,
              child: Container(
                height: MediaQuery.of(context).size.height * 0.85,
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(20),
                  ),
                  border: Border.all(
                    color: const Color(0xFFA78BFA).withValues(alpha: 0.3),
                    width: 1,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Row(
                          children: [
                            const Icon(
                              Icons.health_and_safety_outlined,
                              color: Color(0xFFA78BFA),
                              size: 24,
                            ),
                            const SizedBox(width: 8),
                            Text(
                              tr('Diagnóstico do PC'),
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                        AccessibleIconButton(
                          icon: const Icon(Icons.close, size: 20),
                          tooltip: tr('Fechar'),
                          onPressed: () => Navigator.of(ctx).pop(),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: SegmentedButton<bool>(
                            segments: const [
                              ButtonSegment(
                                value: true,
                                label: Text('Markdown (.md)'),
                                icon: Icon(
                                  Icons.description_outlined,
                                  size: 16,
                                ),
                              ),
                              ButtonSegment(
                                value: false,
                                label: Text('JSON (.json)'),
                                icon: Icon(Icons.code, size: 16),
                              ),
                            ],
                            selected: {isMarkdown},
                            onSelectionChanged: (val) {
                              setModalState(() => isMarkdown = val.first);
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    SwitchListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        tr('Sanitizar dados sensíveis'),
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      subtitle: Text(
                        tr(
                          'Mascara IP de rede local e omite identificadores privados',
                        ),
                        style: TextStyle(
                          fontSize: 11,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      value: sanitize,
                      activeThumbColor: const Color(0xFFA78BFA),
                      onChanged: (val) {
                        setModalState(() => sanitize = val);
                      },
                    ),
                    const SizedBox(height: 8),
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.surfaceContainerHighest
                              .withValues(alpha: 0.4),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: theme.colorScheme.outlineVariant.withValues(
                              alpha: 0.5,
                            ),
                          ),
                        ),
                        child: SingleChildScrollView(
                          child: SelectableText(
                            reportText,
                            key: const ValueKey('report_preview_text'),
                            style: const TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 11,
                              height: 1.4,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            key: const ValueKey('export_dialog_copy_button'),
                            icon: const Icon(Icons.copy, size: 16),
                            label: Text(tr('Copiar')),
                            onPressed: () {
                              Clipboard.setData(
                                ClipboardData(text: reportText),
                              );
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    tr(
                                      'Relatório copiado para a área de transferência!',
                                    ),
                                  ),
                                  backgroundColor: const Color(0xFF10B981),
                                  duration: const Duration(seconds: 2),
                                ),
                              );
                            },
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: FilledButton.icon(
                            key: const ValueKey('export_dialog_share_button'),
                            style: FilledButton.styleFrom(
                              backgroundColor: const Color(0xFFA78BFA),
                              foregroundColor: Colors.black,
                            ),
                            icon: const Icon(Icons.share, size: 16),
                            label: Text(tr('Compartilhar')),
                            onPressed: () async {
                              final ext = isMarkdown ? 'md' : 'json';
                              await SharePlus.instance.share(
                                ShareParams(
                                  text: reportText,
                                  subject: tr(
                                    'Command Diagnostico - {name} ({ext})',
                                    {
                                      'name': activePc?.name ?? 'PC',
                                      'ext': ext,
                                    },
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildHistorySparklineCard(SystemStats stats, ThemeData theme) {
    final cpuValues = stats.history.map((s) => s.cpu).toList();
    final ramValues = stats.history.map((s) => s.ram).toList();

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
                  Icons.show_chart,
                  size: 20,
                  color: Color(0xFFA78BFA),
                ),
                const SizedBox(width: 8),
                Text(
                  tr('Histórico de Carga (60s)'),
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Row(
                            children: [
                              const Icon(
                                Icons.memory,
                                size: 14,
                                color: Color(0xFFA78BFA),
                              ),
                              const SizedBox(width: 4),
                              Text(
                                'CPU',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 11,
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                          Text(
                            '${stats.cpuUsage.toStringAsFixed(1)}%',
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 12,
                              color: Color(0xFFA78BFA),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      MetricSparkline(
                        values: cpuValues,
                        lineColor: const Color(0xFFA78BFA),
                        height: 38,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Row(
                            children: [
                              const Icon(
                                Icons.storage,
                                size: 14,
                                color: Color(0xFF38BDF8),
                              ),
                              const SizedBox(width: 4),
                              Text(
                                'RAM',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 11,
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                          Text(
                            '${stats.ramUsedPercent.toStringAsFixed(1)}%',
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 12,
                              color: Color(0xFF38BDF8),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      MetricSparkline(
                        values: ramValues,
                        lineColor: const Color(0xFF38BDF8),
                        height: 38,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTempHistoryCard(SystemStats stats, ThemeData theme) {
    List<double> series(double? Function(MetricSample s) pick) =>
        stats.history.map(pick).whereType<double>().toList();

    Widget metric(String label, double? now, List<double> values) {
      final color = thermalColor(now);
      return Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    Icon(Icons.thermostat, size: 14, color: color),
                    const SizedBox(width: 4),
                    Text(
                      label,
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 11,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
                Text(
                  now == null ? 'N/D' : '${now.toStringAsFixed(0)}°C',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 12,
                    color: color,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            values.length < 2
                ? const SizedBox(height: 38)
                : MetricSparkline(
                    values: values,
                    lineColor: color,
                    minY: 20,
                    maxY: 100,
                    height: 38,
                  ),
          ],
        ),
      );
    }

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
                  Icons.device_thermostat,
                  size: 20,
                  color: Color(0xFFA78BFA),
                ),
                const SizedBox(width: 8),
                Text(
                  tr('Histórico de Temperatura (60s)'),
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                metric('CPU', stats.cpuTempC, series((s) => s.cpuTempC)),
                const SizedBox(width: 16),
                metric('GPU', stats.gpuTempC, series((s) => s.gpuTempC)),
              ],
            ),
          ],
        ),
      ),
    );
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

  Widget _buildTopProcessRow(
    TopProcessItem proc,
    ThemeData theme, {
    required bool isMemory,
  }) {
    final valStr = isMemory
        ? '${proc.memoryMb.toStringAsFixed(1)} MB'
        : (proc.cpuPercent != null
              ? '${proc.cpuPercent!.toStringAsFixed(1)}%'
              : 'N/D');

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 5,
                    vertical: 1,
                  ),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    'PID ${proc.pid}',
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 10,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    proc.name,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontWeight: FontWeight.bold,
                      fontSize: 12,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            valStr,
            style: TextStyle(
              fontFamily: 'monospace',
              fontWeight: FontWeight.w600,
              fontSize: 12,
              color: isMemory
                  ? const Color(0xFF38BDF8)
                  : const Color(0xFFA78BFA),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTopProcessesCard(ThemeData theme) {
    final sortIndex = overviewController.processSortIndex;
    final topProcesses = overviewController.topProcesses;
    final procs = sortIndex == 0
        ? (topProcesses?.byMemory ?? const <TopProcessItem>[])
        : (topProcesses?.byCpu ?? const <TopProcessItem>[]);

    return Card(
      elevation: 0,
      color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.35),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    const Icon(
                      Icons.analytics_outlined,
                      size: 20,
                      color: Color(0xFFA78BFA),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      tr('Top Processos'),
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
                IconButton(
                  icon: const Icon(Icons.refresh, size: 18),
                  tooltip: tr('Atualizar processos'),
                  onPressed: overviewController.loadingProcesses
                      ? null
                      : overviewController.fetchTopProcesses,
                ),
              ],
            ),
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest.withValues(
                  alpha: 0.5,
                ),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: InkWell(
                      onTap: () => overviewController.setProcessSortIndex(0),
                      borderRadius: BorderRadius.circular(8),
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        decoration: BoxDecoration(
                          color: sortIndex == 0
                              ? const Color(0xFFA78BFA).withValues(alpha: 0.25)
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(8),
                          border: sortIndex == 0
                              ? Border.all(
                                  color: const Color(
                                    0xFFA78BFA,
                                  ).withValues(alpha: 0.6),
                                )
                              : null,
                        ),
                        child: Center(
                          child: Text(
                            tr('Por Memória (RAM)'),
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: sortIndex == 0
                                  ? FontWeight.bold
                                  : FontWeight.normal,
                              color: sortIndex == 0
                                  ? const Color(0xFFA78BFA)
                                  : theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: InkWell(
                      onTap: () => overviewController.setProcessSortIndex(1),
                      borderRadius: BorderRadius.circular(8),
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        decoration: BoxDecoration(
                          color: sortIndex == 1
                              ? const Color(0xFFA78BFA).withValues(alpha: 0.25)
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(8),
                          border: sortIndex == 1
                              ? Border.all(
                                  color: const Color(
                                    0xFFA78BFA,
                                  ).withValues(alpha: 0.6),
                                )
                              : null,
                        ),
                        child: Center(
                          child: Text(
                            tr('Por CPU'),
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: sortIndex == 1
                                  ? FontWeight.bold
                                  : FontWeight.normal,
                              color: sortIndex == 1
                                  ? const Color(0xFFA78BFA)
                                  : theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            if (overviewController.loadingProcesses && topProcesses == null)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
              )
            else if (topProcesses == null || procs.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  overviewController.processesError != null
                      ? '${tr('Erro ao carregar processos:')} ${overviewController.processesError}'
                      : tr('Nenhum processo retornado pelo PC.'),
                  style: TextStyle(
                    fontSize: 12,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              )
            else ...[
              for (final proc in procs) ...[
                _buildTopProcessRow(proc, theme, isMemory: sortIndex == 0),
                if (proc != procs.last)
                  Divider(
                    height: 1,
                    thickness: 0.5,
                    color: theme.colorScheme.outlineVariant.withValues(
                      alpha: 0.2,
                    ),
                  ),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildDiagnosticsExportCard(
    BuildContext context,
    ThemeData theme,
    SystemStats Function() readStats,
  ) {
    return Card(
      elevation: 0,
      color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: const Color(0xFFA78BFA).withValues(alpha: 0.25),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: const Color(0xFFA78BFA).withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(
                    Icons.health_and_safety_outlined,
                    color: Color(0xFFA78BFA),
                    size: 20,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        tr('Diagnóstico do Sistema'),
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text(
                        tr(
                          'Exportação e compartilhamento de relatório completo e sanitizado',
                        ),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: FilledButton.tonalIcon(
                    key: const ValueKey('export_diagnostics_card_button'),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      backgroundColor: const Color(
                        0xFFA78BFA,
                      ).withValues(alpha: 0.15),
                      foregroundColor: const Color(0xFFA78BFA),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    icon: const Icon(Icons.file_download_outlined, size: 18),
                    label: Text(
                      tr('Exportar Relatório (Markdown / JSON)'),
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                      ),
                    ),
                    onPressed: () =>
                        _showExportReportDialog(context, readStats()),
                  ),
                ),
              ],
            ),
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
                Icon(headerIcon, size: 20, color: const Color(0xFFA78BFA)),
                const SizedBox(width: 8),
                Text(
                  headerTitle,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.bold,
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
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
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
                onPressed: () => _showExportReportDialog(
                  context,
                  signalR?.systemStats.value ?? SystemStats(),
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
                      _buildHistorySparklineCard(stats, theme),
                      const SizedBox(height: 12),
                      _buildTempHistoryCard(stats, theme),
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
                      ),
                    );
                  }
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: _buildDiskVolumesCard(stats, theme),
                  );
                }),
                _buildTopProcessesCard(theme),
                const SizedBox(height: 12),
                _buildDiagnosticsExportCard(
                  context,
                  theme,
                  () => signalR?.systemStats.value ?? SystemStats(),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
