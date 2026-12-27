import 'package:command/core/core.dart';
import 'package:command/src/security/pin_guard_prompts.dart';
import 'package:command/src/services/biometric_guard_service.dart';
import 'package:material_ui/material_ui.dart';

import 'status_card_shell.dart';

/// Opens a confirmation dialog for terminating a process (graceful close or
/// force kill) and authorizes via [guard] before returning the selected mode.
/// Returns `'graceful'`, `'force'`, or `null` if cancelled/unauthorized.
Future<String?> confirmTerminateProcessAction({
  required BuildContext context,
  required BiometricGuardService guard,
  required TopProcessItem process,
}) async {
  final mode = await showDialog<String>(
    context: context,
    builder: (ctx) {
      final cmd = CommandTheme.of(ctx);
      final scheme = Theme.of(ctx).colorScheme;
      return AlertDialog(
        backgroundColor: cmd.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: cmd.border),
        ),
        title: Text(
          tr('Encerrar processo'),
          style: TextStyle(
            color: scheme.onSurface,
            fontWeight: FontWeight.bold,
          ),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${process.name} (PID ${process.pid})',
              style: TextStyle(
                color: scheme.primary,
                fontWeight: FontWeight.bold,
                fontSize: 14,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              tr(
                'Escolha "Fechar normalmente" para solicitar o fechamento seguro da janela ou "Forçar encerramento" para interromper o processo imediatamente.',
              ),
              style: TextStyle(color: cmd.muted, fontSize: 13, height: 1.3),
            ),
            const SizedBox(height: 8),
            Text(
              tr('Alterações não salvas neste aplicativo podem ser perdidas.'),
              style: TextStyle(color: cmd.warning, fontSize: 12, height: 1.3),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(tr('Cancelar'), style: TextStyle(color: cmd.muted)),
          ),
          OutlinedButton(
            onPressed: () => Navigator.of(ctx).pop('graceful'),
            child: Text(tr('Fechar normalmente')),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: scheme.error,
              foregroundColor: scheme.onError,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            onPressed: () => Navigator.of(ctx).pop('force'),
            child: Text(
              tr('Forçar encerramento'),
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
        ],
      );
    },
  );

  if (mode == null || !context.mounted) return null;

  final authorized = await guard.confirmCriticalAction(
    context,
    actionTitle: tr('Encerrar processo'),
  );
  if (!authorized || !context.mounted) return null;
  return mode;
}

/// Card listing top PC processes sortable by Memory (RAM) or CPU usage.
class StatusTopProcessesCard extends StatefulWidget {
  final TopProcessesData? topProcesses;
  final bool loading;
  final String? error;
  final VoidCallback onRefresh;
  final int? sortIndex;
  final ValueChanged<int>? onSortChanged;
  final Future<void> Function(TopProcessItem process)? onTerminateProcess;
  final Set<int> terminatingPids;

  const StatusTopProcessesCard({
    super.key,
    required this.topProcesses,
    required this.loading,
    required this.error,
    required this.onRefresh,
    this.sortIndex,
    this.onSortChanged,
    this.onTerminateProcess,
    this.terminatingPids = const <int>{},
  });

  @override
  State<StatusTopProcessesCard> createState() => _StatusTopProcessesCardState();
}

class _StatusTopProcessesCardState extends State<StatusTopProcessesCard> {
  int _sortIndex = 0;

  int get _effectiveSortIndex => widget.sortIndex ?? _sortIndex;

  void _selectSortIndex(int index) {
    widget.onSortChanged?.call(index);
    if (widget.sortIndex == null) {
      setState(() => _sortIndex = index);
    }
  }

  Widget _buildTopProcessRow(
    TopProcessItem proc,
    ThemeData theme,
    CommandColors colors, {
    required bool isMemory,
  }) {
    final valStr = isMemory
        ? '${proc.memoryMb.toStringAsFixed(1)} MB'
        : (proc.cpuPercent != null
              ? '${proc.cpuPercent!.toStringAsFixed(1)}%'
              : 'N/D');
    final isTerminating = widget.terminatingPids.contains(proc.pid);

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
                      fontSize: 12,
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
              color: isMemory ? colors.info : theme.colorScheme.primary,
            ),
          ),
          if (widget.onTerminateProcess != null) ...[
            const SizedBox(width: 4),
            if (proc.isProtected)
              IconButton(
                key: ValueKey('process_stop_${proc.pid}'),
                icon: Icon(
                  Icons.lock_outline,
                  size: 16,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                tooltip: tr('Processo protegido do sistema'),
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                onPressed: null,
              )
            else if (isTerminating)
              SizedBox(
                width: 36,
                height: 36,
                child: Center(
                  child: AccessibleProgressIndicator(
                    size: 16,
                    strokeWidth: 2,
                    semanticsLabel: tr('Carregando...'),
                  ),
                ),
              )
            else
              IconButton(
                key: ValueKey('process_stop_${proc.pid}'),
                icon: Icon(
                  Icons.stop_circle_outlined,
                  size: 18,
                  color: theme.colorScheme.error,
                ),
                tooltip: tr('Encerrar {name}', {'name': proc.name}),
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                onPressed: () => widget.onTerminateProcess!(proc),
              ),
          ],
        ],
      ),
    );
  }

  Widget _buildSortTab({
    required ThemeData theme,
    required int index,
    required int activeIndex,
    required String label,
  }) {
    final isSelected = activeIndex == index;
    final selectedForeground = CommandColors.onTintedPrimary(
      theme.colorScheme,
      surfaceColor: theme.colorScheme.surfaceContainerHighest,
      tintAlpha: 0.25,
    );
    return Expanded(
      child: AccessibleSurface(
        onTap: () => _selectSortIndex(index),
        selected: isSelected,
        borderRadius: BorderRadius.circular(8),
        enableInkSplash: true,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: isSelected
                ? theme.colorScheme.primary.withValues(alpha: 0.25)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
            border: isSelected
                ? Border.all(
                    color: theme.colorScheme.primary.withValues(alpha: 0.6),
                  )
                : null,
          ),
          child: Center(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                color: isSelected
                    ? selectedForeground
                    : theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = CommandColors.of(context);
    final sortIndex = _effectiveSortIndex;
    final procs = sortIndex == 0
        ? (widget.topProcesses?.byMemory ?? const <TopProcessItem>[])
        : (widget.topProcesses?.byCpu ?? const <TopProcessItem>[]);

    return StatusCardShell(
      icon: Icons.analytics_outlined,
      title: tr('Top Processos'),
      actions: [
        IconButton(
          icon: const Icon(Icons.refresh, size: 18),
          tooltip: tr('Atualizar processos'),
          onPressed: widget.loading ? null : widget.onRefresh,
        ),
      ],
      children: [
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
              _buildSortTab(
                theme: theme,
                index: 0,
                activeIndex: sortIndex,
                label: tr('Por Memória (RAM)'),
              ),
              _buildSortTab(
                theme: theme,
                index: 1,
                activeIndex: sortIndex,
                label: tr('Por CPU'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (widget.loading && widget.topProcesses == null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Center(
              child: AccessibleProgressIndicator(
                strokeWidth: 2,
                semanticsLabel: tr('Carregando...'),
              ),
            ),
          )
        else if (widget.topProcesses == null || procs.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(
              widget.error != null
                  ? '${tr('Erro ao carregar processos:')} ${widget.error}'
                  : tr('Nenhum processo retornado pelo PC.'),
              style: TextStyle(
                fontSize: 12,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          )
        else ...[
          for (final proc in procs) ...[
            _buildTopProcessRow(proc, theme, colors, isMemory: sortIndex == 0),
            if (proc != procs.last)
              Divider(
                height: 1,
                thickness: 0.5,
                color: theme.colorScheme.outlineVariant.withValues(alpha: 0.2),
              ),
          ],
        ],
      ],
    );
  }
}
