import 'dart:async';

import 'package:command/core/core.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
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
  CommandClient? client,
  PcNetworkDiagnosticsReport? initialPcNetworkDiagnostics,
  PcServerLogsResponse? initialPcServerLogs,
  Duration fetchTimeout = const Duration(seconds: 3),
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
      client: client,
      initialPcNetworkDiagnostics: initialPcNetworkDiagnostics,
      initialPcServerLogs: initialPcServerLogs,
      fetchTimeout: fetchTimeout,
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
  final CommandClient? client;
  final PcNetworkDiagnosticsReport? initialPcNetworkDiagnostics;
  final PcServerLogsResponse? initialPcServerLogs;
  final Duration fetchTimeout;

  const ExportHealthReportSheet({
    super.key,
    required this.pc,
    required this.stats,
    required this.topProcesses,
    required this.latencyMs,
    required this.jitterMs,
    this.connectionChecks,
    this.connectionEvents,
    this.client,
    this.initialPcNetworkDiagnostics,
    this.initialPcServerLogs,
    this.fetchTimeout = const Duration(seconds: 3),
  });

  @override
  State<ExportHealthReportSheet> createState() =>
      _ExportHealthReportSheetState();
}

class _ExportHealthReportSheetState extends State<ExportHealthReportSheet> {
  bool _isMarkdown = true;
  bool _sanitize = true;
  bool _includePcServerLogs = true;
  bool _loadingPcDiagnostics = false;
  PcNetworkDiagnosticsReport? _pcNetworkDiagnostics;
  bool _pcNetworkFromCache = false;
  PcServerLogsResponse? _pcServerLogs;
  String? _pcDiagnosticsUnavailableReason;

  @override
  void initState() {
    super.initState();
    final cachedNetwork = ConnectionEventLog.instance.lastPcNetworkDiagnostics;
    if (widget.initialPcNetworkDiagnostics != null) {
      _pcNetworkDiagnostics = widget.initialPcNetworkDiagnostics;
      _pcNetworkFromCache = false;
    } else if (cachedNetwork != null) {
      _pcNetworkDiagnostics = cachedNetwork;
      _pcNetworkFromCache = true;
    }
    _pcServerLogs = widget.initialPcServerLogs;

    final resolvedClient = _resolveClient();
    if (resolvedClient != null &&
        (widget.initialPcNetworkDiagnostics == null ||
            widget.initialPcServerLogs == null)) {
      _loadPcDiagnostics(resolvedClient);
    }
  }

  CommandClient? _resolveClient() {
    if (widget.client != null) return widget.client;
    try {
      return Injector.get<CommandClient>();
    } catch (_) {
      return null;
    }
  }

  Future<void> _loadPcDiagnostics(CommandClient client) async {
    setState(() => _loadingPcDiagnostics = true);

    PcNetworkDiagnosticsReport? fetchedNetwork;
    PcServerLogsResponse? fetchedLogs;
    var networkFailed = false;
    var logsFailed = false;

    final timeout = widget.fetchTimeout;

    await Future.wait([
      if (widget.initialPcNetworkDiagnostics == null)
        client
            .getNetworkDiagnostics(timeout: timeout)
            .timeout(timeout)
            .then((value) {
          fetchedNetwork = value;
        }).catchError((Object _) {
          networkFailed = true;
        }),
      if (widget.initialPcServerLogs == null)
        client
            .getServerLogs(limit: 200, sanitize: true, timeout: timeout)
            .timeout(timeout)
            .then((value) {
          fetchedLogs = value;
        }).catchError((Object _) {
          logsFailed = true;
        }),
    ]);

    if (!mounted) return;

    setState(() {
      _loadingPcDiagnostics = false;
      if (fetchedNetwork != null) {
        _pcNetworkDiagnostics = fetchedNetwork;
        _pcNetworkFromCache = false;
        ConnectionEventLog.instance.recordPcNetworkDiagnostics(fetchedNetwork);
      }
      if (fetchedLogs != null) {
        _pcServerLogs = fetchedLogs;
      }
      if ((networkFailed || logsFailed) &&
          fetchedNetwork == null &&
          fetchedLogs == null) {
        _pcDiagnosticsUnavailableReason =
            tr('Bridge inacessível ou tempo esgotado');
      } else {
        _pcDiagnosticsUnavailableReason = null;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = CommandColors.of(context);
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
      pcNetworkDiagnostics: _pcNetworkDiagnostics,
      pcNetworkDiagnosticsFromCache: _pcNetworkFromCache,
      pcServerLogs: _pcServerLogs,
      includePcServerLogs: _includePcServerLogs,
      pcDiagnosticsUnavailableReason: _pcDiagnosticsUnavailableReason,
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
            color: theme.colorScheme.primary.withValues(alpha: 0.3),
            width: 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AccessibleSectionHeader.sheet(
              leading: Icon(
                Icons.health_and_safety_outlined,
                color: theme.colorScheme.primary,
                size: 24,
              ),
              title: tr('Diagnóstico do PC'),
              trailing: AccessibleIconButton(
                icon: const Icon(Icons.close, size: 20),
                tooltip: tr('Fechar'),
                onPressed: () => Navigator.of(context).pop(),
              ),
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
                  fontSize: 12,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              value: _sanitize,
              activeThumbColor: theme.colorScheme.primary,
              onChanged: (val) {
                setState(() => _sanitize = val);
              },
            ),
            SwitchListTile(
              key: const ValueKey('include_pc_server_logs_switch'),
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(
                tr('Incluir logs do servidor (PC)'),
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              subtitle: Text(
                tr('Anexa o tail sanitizado de Command.log ao relatório'),
                style: TextStyle(
                  fontSize: 12,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              value: _includePcServerLogs,
              activeThumbColor: theme.colorScheme.primary,
              onChanged: (val) {
                setState(() => _includePcServerLogs = val);
              },
            ),
            if (_loadingPcDiagnostics)
              AccessibleStatusRegion(
                announcement: tr('Coletando diagnóstico e logs do PC…'),
                assertiveness: Assertiveness.polite,
                child: Padding(
                  key: const ValueKey('pc_diagnostics_loading_indicator'),
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: theme.colorScheme.primary,
                          semanticsLabel: tr('Coletando diagnóstico e logs do PC…'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          tr('Coletando diagnóstico e logs do PC…'),
                          style: TextStyle(
                            fontSize: 12,
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 4),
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
                      fontSize: 12,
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
                            style: TextStyle(color: colors.onSuccess),
                          ),
                          backgroundColor: colors.success,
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
                      backgroundColor: theme.colorScheme.primary,
                      foregroundColor: theme.colorScheme.onPrimary,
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
