import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../connection/connection_event_log.dart';
import '../connection/pc_store.dart';
import '../services/health_report_generator.dart';
import '../services/signalr_service.dart';

/// Displays the modal bottom sheet for previewing, copying, and sharing a
/// diagnostic health report in Markdown or JSON format.
Future<void> showExportHealthReportSheet({
  required BuildContext context,
  required SavedPc? pc,
  required SystemStats? stats,
  required TopProcessesData? topProcesses,
  required int? latencyMs,
  required int? jitterMs,
  List<ConnectionCheckResult>? connectionChecks,
  List<ConnectionEventEntry>? connectionEvents,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => ExportHealthReportSheet(
      pc: pc,
      stats: stats,
      topProcesses: topProcesses,
      latencyMs: latencyMs,
      jitterMs: jitterMs,
      connectionChecks: connectionChecks,
      connectionEvents: connectionEvents,
    ),
  );
}

/// Modal bottom sheet content for exporting PC health diagnostics.
class ExportHealthReportSheet extends StatefulWidget {
  final SavedPc? pc;
  final SystemStats? stats;
  final TopProcessesData? topProcesses;
  final int? latencyMs;
  final int? jitterMs;
  final List<ConnectionCheckResult>? connectionChecks;
  final List<ConnectionEventEntry>? connectionEvents;

  const ExportHealthReportSheet({
    super.key,
    required this.pc,
    required this.stats,
    required this.topProcesses,
    required this.latencyMs,
    required this.jitterMs,
    this.connectionChecks,
    this.connectionEvents,
  });

  @override
  State<ExportHealthReportSheet> createState() =>
      _ExportHealthReportSheetState();
}

class _ExportHealthReportSheetState extends State<ExportHealthReportSheet> {
  bool _isMarkdown = true;
  bool _sanitize = true;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = StatusTheme.of(context);
    final shareBtnFg =
        contrastRatio(Colors.white, status.accent) >=
            contrastRatio(Colors.black, status.accent)
        ? Colors.white
        : Colors.black;
    final copySnackFg =
        contrastRatio(Colors.white, status.success) >=
            contrastRatio(Colors.black, status.success)
        ? Colors.white
        : Colors.black;
    final input = HealthReportInput(
      pc: widget.pc,
      stats: widget.stats,
      topProcesses: widget.topProcesses,
      latencyMs: widget.latencyMs,
      jitterMs: widget.jitterMs,
      sanitize: _sanitize,
      connectionChecks:
          widget.connectionChecks ?? ConnectionEventLog.instance.lastChecks,
      connectionEvents:
          widget.connectionEvents ?? ConnectionEventLog.instance.entries,
    );
    final reportText = _isMarkdown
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
            color: status.accent.withValues(alpha: 0.3),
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
                    Icon(
                      Icons.health_and_safety_outlined,
                      color: status.accent,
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
                  onPressed: () => Navigator.of(context).pop(),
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
                    selected: {_isMarkdown},
                    onSelectionChanged: (val) {
                      setState(() => _isMarkdown = val.first);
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
              value: _sanitize,
              activeThumbColor: status.accent,
              onChanged: (val) {
                setState(() => _sanitize = val);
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
                            style: TextStyle(color: copySnackFg),
                          ),
                          backgroundColor: status.success,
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
                      backgroundColor: status.accent,
                      foregroundColor: shareBtnFg,
                    ),
                    icon: const Icon(Icons.share, size: 16),
                    label: Text(tr('Compartilhar')),
                    onPressed: () async {
                      final ext = _isMarkdown ? 'md' : 'json';
                      await SharePlus.instance.share(
                        ShareParams(
                          text: reportText,
                          subject: tr(
                            'Command Diagnostico - {name} ({ext})',
                            {'name': widget.pc?.name ?? 'PC', 'ext': ext},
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
  }
}
