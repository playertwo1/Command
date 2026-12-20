import 'dart:async';

import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';

import '../config/pairing_flow.dart';
import '../config/qr_scan_page.dart';
import '../home/export_health_report_sheet.dart';
import 'connection_event_log.dart';
import 'connection_troubleshooter_service.dart';
import 'pc_store.dart';

/// Exibe o bottom sheet guiado de diagnóstico de conexão.
Future<void> showConnectionTroubleshooterSheet({
  required BuildContext context,
  SavedPc? pc,
  String? targetIp,
  String? targetPort,
  ConnectionTroubleshooterService? service,
  VoidCallback? onOpenSettings,
  VoidCallback? onReconnect,
  VoidCallback? onRepairWithQr,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => ConnectionTroubleshooterSheet(
      pc: pc,
      targetIp: targetIp,
      targetPort: targetPort,
      service: service,
      onOpenSettings: onOpenSettings,
      onReconnect: onReconnect,
      onRepairWithQr: onRepairWithQr,
    ),
  );
}

/// Bottom sheet interativo que executa sondagens sequenciais de rede e exibe
/// passos claros de recuperação para cada falha encontrada.
class ConnectionTroubleshooterSheet extends StatefulWidget {
  final SavedPc? pc;
  final String? targetIp;
  final String? targetPort;
  final ConnectionTroubleshooterService? service;
  final VoidCallback? onOpenSettings;
  final VoidCallback? onReconnect;
  final VoidCallback? onRepairWithQr;

  const ConnectionTroubleshooterSheet({
    super.key,
    this.pc,
    this.targetIp,
    this.targetPort,
    this.service,
    this.onOpenSettings,
    this.onReconnect,
    this.onRepairWithQr,
  });

  @override
  State<ConnectionTroubleshooterSheet> createState() =>
      _ConnectionTroubleshooterSheetState();
}

class _ConnectionTroubleshooterSheetState
    extends State<ConnectionTroubleshooterSheet> {
  late final ConnectionTroubleshooterService _service;
  List<ConnectionCheckResult> _checks =
      ConnectionTroubleshooterService.initialChecks();
  bool _running = false;

  @override
  void initState() {
    super.initState();
    _service = widget.service ?? ConnectionTroubleshooterService();
    unawaited(_runChecks());
  }

  Future<void> _runChecks() async {
    if (_running) return;
    setState(() => _running = true);
    try {
      final result = await _service.run(
        pc: widget.pc,
        targetIp: widget.targetIp,
        targetPort: widget.targetPort,
        onUpdate: (updated) {
          if (mounted) {
            setState(() => _checks = updated);
          }
        },
      );
      if (mounted) {
        setState(() => _checks = result.checks);
      }
    } finally {
      if (mounted) {
        setState(() => _running = false);
      }
    }
  }

  Future<void> _handleRepairWithQr() async {
    if (widget.onRepairWithQr != null) {
      if (Navigator.of(context).canPop()) {
        Navigator.of(context).pop();
      }
      widget.onRepairWithQr!();
      return;
    }

    final rawQr = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => QrScanPage(
          hintOverride: tr(
            'Escaneie o novo QR no PC para atualizar o certificado e a credencial',
          ),
        ),
      ),
    );
    if (rawQr == null || !mounted) return;
    final paired = await const PairingFlow().handleScannedQr(context, rawQr);
    if (paired && mounted && Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
  }

  Color _statusColor(
    TroubleshootStatus status,
    ThemeData theme,
    StatusTheme statusTheme,
  ) {
    switch (status) {
      case TroubleshootStatus.pass:
        return statusTheme.success;
      case TroubleshootStatus.warning:
        return statusTheme.warning;
      case TroubleshootStatus.fail:
        return statusTheme.error;
      case TroubleshootStatus.running:
        return statusTheme.accent;
      case TroubleshootStatus.pending:
        return theme.colorScheme.onSurfaceVariant;
    }
  }

  Widget _statusIcon(
    TroubleshootStatus status,
    ThemeData theme,
    StatusTheme statusTheme,
  ) {
    final color = _statusColor(status, theme, statusTheme);
    switch (status) {
      case TroubleshootStatus.pass:
        return Icon(Icons.check_circle, color: color, size: 22);
      case TroubleshootStatus.warning:
        return Icon(Icons.warning_amber_rounded, color: color, size: 22);
      case TroubleshootStatus.fail:
        return Icon(Icons.error_outline, color: color, size: 22);
      case TroubleshootStatus.running:
        return SizedBox(
          width: 20,
          height: 20,
          child: CircularProgressIndicator(strokeWidth: 2.2, color: color),
        );
      case TroubleshootStatus.pending:
        return Icon(Icons.radio_button_unchecked, color: color, size: 20);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final statusTheme = StatusTheme.of(context);
    final hasFailures = _checks.any((c) => c.status == TroubleshootStatus.fail);
    final hasWarnings =
        _checks.any((c) => c.status == TroubleshootStatus.warning);
    final requiresRepair = _checks.any((c) => c.requiresRepair);

    return Material(
      color: theme.scaffoldBackgroundColor,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      clipBehavior: Clip.antiAlias,
      child: Container(
        height: MediaQuery.of(context).size.height * 0.85,
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          border: Border.all(
            color: statusTheme.accent.withValues(alpha: 0.3),
            width: 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Row(
                    children: [
                      Icon(
                        Icons.troubleshoot,
                        color: statusTheme.accent,
                        size: 24,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          tr('Diagnóstico de Conexão'),
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
                AccessibleIconButton(
                  icon: const Icon(Icons.close, size: 20),
                  tooltip: tr('Fechar'),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Builder(
              builder: (context) {
                final summaryText = _running
                    ? tr('Executando verificações de rede e da Bridge…')
                    : hasFailures
                        ? tr(
                            'Foram encontrados problemas que impedem a conexão. Siga as recomendações abaixo.',
                          )
                        : hasWarnings
                            ? tr(
                                'Verificação concluída com avisos. Revise os itens destacados.',
                              )
                            : tr(
                                'Todas as verificações passaram com sucesso.',
                              );
                return AccessibleStatusRegion(
                  announcement: summaryText,
                  assertiveness: (!_running && hasFailures)
                      ? Assertiveness.assertive
                      : Assertiveness.polite,
                  child: Text(
                    summaryText,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                );
              },
            ),
            const SizedBox(height: 14),
            Expanded(
              child: ListView.separated(
                itemCount: _checks.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (context, index) {
                  final check = _checks[index];
                  final color = _statusColor(check.status, theme, statusTheme);
                  return Container(
                    key: ValueKey('troubleshoot_check_${check.id}'),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.surfaceContainerHighest
                          .withValues(alpha: 0.35),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: color.withValues(alpha: 0.35),
                        width: 1,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            _statusIcon(check.status, theme, statusTheme),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                check.title,
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            if (check.durationMs != null &&
                                check.status != TroubleshootStatus.pending &&
                                check.status != TroubleshootStatus.running)
                              Text(
                                '${check.durationMs} ms',
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          check.summary,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurface,
                          ),
                        ),
                        if (check.remediation != null &&
                            check.remediation!.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: color.withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Icon(
                                  Icons.lightbulb_outline,
                                  size: 16,
                                  color: color,
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    check.remediation!,
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      fontSize: 11.5,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.end,
              children: [
                if (requiresRepair)
                  FilledButton.icon(
                    key: const ValueKey('troubleshooter_repair_qr_button'),
                    style: FilledButton.styleFrom(
                      backgroundColor: statusTheme.error,
                      foregroundColor: bestForegroundColor(statusTheme.error),
                    ),
                    onPressed: _running ? null : _handleRepairWithQr,
                    icon: const Icon(Icons.qr_code_scanner, size: 16),
                    label: Text(tr('Re-parear via QR')),
                  ),
                if (widget.onOpenSettings != null)
                  TextButton.icon(
                    key: const ValueKey('troubleshooter_settings_button'),
                    onPressed: _running
                        ? null
                        : () {
                            if (Navigator.of(context).canPop()) {
                              Navigator.of(context).pop();
                            }
                            widget.onOpenSettings!();
                          },
                    icon: const Icon(Icons.settings_outlined, size: 16),
                    label: Text(tr('Configurações')),
                  ),
                if (widget.onReconnect != null)
                  TextButton.icon(
                    onPressed: _running
                        ? null
                        : () {
                            if (Navigator.of(context).canPop()) {
                              Navigator.of(context).pop();
                            }
                            widget.onReconnect!();
                          },
                    icon: const Icon(Icons.refresh, size: 16),
                    label: Text(tr('Reconectar')),
                  ),
                OutlinedButton.icon(
                  key: const ValueKey('troubleshooter_rerun_button'),
                  onPressed: _running ? null : _runChecks,
                  icon: const Icon(Icons.replay, size: 16),
                  label: Text(tr('Executar novamente')),
                ),
                FilledButton.icon(
                  key: const ValueKey('troubleshooter_export_button'),
                  style: FilledButton.styleFrom(
                    backgroundColor: statusTheme.accent,
                    foregroundColor: bestForegroundColor(statusTheme.accent),
                  ),
                  onPressed: _running
                      ? null
                      : () {
                          showExportHealthReportSheet(
                            context: context,
                            pc: widget.pc,
                            stats: null,
                            topProcesses: null,
                            latencyMs: null,
                            jitterMs: null,
                            connectionChecks: _checks,
                            connectionEvents: ConnectionEventLog.instance.entries,
                          );
                        },
                  icon: const Icon(Icons.file_download_outlined, size: 16),
                  label: Text(tr('Exportar diagnóstico')),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
