import 'package:command/core/core.dart';
import 'package:flutter/material.dart';

import '../connection/pc_store.dart';
import 'status_activity_helper.dart';

/// Card displaying unified multi-PC command job activity with PC filter,
/// refresh, and clear actions.
class StatusActivityCard extends StatelessWidget {
  final List<SavedPc> activityPcs;
  final List<ActivityEntry> visibleJobs;
  final Set<String> unavailablePcIds;
  final String selectedFilter;
  final bool loading;
  final ValueChanged<String> onFilterChanged;
  final VoidCallback onRefresh;
  final VoidCallback onClear;

  const StatusActivityCard({
    super.key,
    required this.activityPcs,
    required this.visibleJobs,
    required this.unavailablePcIds,
    required this.selectedFilter,
    required this.loading,
    required this.onFilterChanged,
    required this.onRefresh,
    required this.onClear,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = StatusTheme.of(context);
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
                Expanded(
                  child: Row(
                    children: [
                      Icon(
                        Icons.history_rounded,
                        size: 20,
                        color: status.accent,
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          tr('Atividade Recente'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.refresh, size: 18),
                      tooltip: tr('Atualizar'),
                      onPressed: loading ? null : onRefresh,
                    ),
                    IconButton(
                      icon: const Icon(Icons.delete_outline, size: 18),
                      tooltip: tr('Limpar histórico'),
                      onPressed: visibleJobs.isEmpty ? null : onClear,
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 8),
            InputDecorator(
              decoration: InputDecoration(
                labelText: tr('Filtrar por PC'),
                prefixIcon: const Icon(Icons.filter_list, size: 18),
                border: const OutlineInputBorder(),
                isDense: true,
              ),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  key: const ValueKey('activity-pc-filter'),
                  value: selectedFilter,
                  isExpanded: true,
                  items: [
                    DropdownMenuItem(
                      value: 'all',
                      child: Text(tr('Todos os PCs')),
                    ),
                    for (final pc in activityPcs)
                      DropdownMenuItem(
                        value: pc.id,
                        key: ValueKey('activity-filter-${pc.id}'),
                        child: Text(
                          StatusActivityHelper.pcLabel(pc, activityPcs),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (value) {
                    if (value != null) {
                      onFilterChanged(value);
                    }
                  },
                ),
              ),
            ),
            const SizedBox(height: 8),
            if (unavailablePcIds.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  tr('Histórico indisponível: {pcs}', {
                    'pcs': activityPcs
                        .where((pc) => unavailablePcIds.contains(pc.id))
                        .map((pc) => StatusActivityHelper.pcLabel(pc, activityPcs))
                        .join(', '),
                  }),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: status.warning,
                    fontSize: 12,
                  ),
                ),
              ),
            if (loading && visibleJobs.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Center(
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              )
            else if (visibleJobs.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  unavailablePcIds.isNotEmpty
                      ? tr('Não foi possível carregar a atividade deste PC.')
                      : tr('Nenhuma atividade registrada.'),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              )
            else
              ListView.separated(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: visibleJobs.take(10).length,
                separatorBuilder: (_, __) =>
                    const Divider(height: 8, thickness: 0.3),
                itemBuilder: (context, index) {
                  final entry = visibleJobs[index];
                  final job = entry.job;
                  final isSuccess = job.status == 'succeeded';
                  final isFailed = job.status == 'failed';
                  final color = isSuccess
                      ? status.success
                      : isFailed
                      ? status.error
                      : status.warning;
                  final badgeFg = StatusTheme.onTintedSurface(
                    color,
                    theme.colorScheme.surface,
                    tintAlpha: 0.15,
                  );
                  final icon = isSuccess
                      ? Icons.check_circle_outline
                      : isFailed
                      ? Icons.error_outline
                      : Icons.hourglass_top_rounded;

                  return ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(icon, color: color, size: 18),
                    title: Text(
                      '${job.actionType} (${job.targetId})',
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                      ),
                    ),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          StatusActivityHelper.pcLabel(entry.pc, activityPcs),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                            fontSize: 12,
                          ),
                        ),
                        Text(
                          job.errorMessage != null
                              ? job.errorMessage!
                              : 'Estado: ${job.status} · ${job.createdAtUtc.toLocal().toString().length >= 19 ? job.createdAtUtc.toLocal().toString().substring(11, 19) : ""}',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: isFailed
                                ? status.error
                                : theme.colorScheme.onSurfaceVariant,
                            fontSize: 11,
                            fontFamily: 'monospace',
                          ),
                        ),
                        if (job.status == 'unknown')
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text(
                              tr(
                                'Estado indeterminado: verifique o PC antes de reenviar (sem retry automático).',
                              ),
                              style: TextStyle(
                                color: status.warning,
                                fontSize: 10,
                              ),
                            ),
                          )
                        else if (isFailed)
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text(
                              tr(
                                'Falha: confira a conexão e o alvo antes de tentar novamente.',
                              ),
                              style: TextStyle(
                                color: status.error,
                                fontSize: 10,
                              ),
                            ),
                          ),
                      ],
                    ),
                    trailing: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: color.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        job.status,
                        style: TextStyle(
                          fontSize: 10,
                          color: badgeFg,
                          fontWeight: FontWeight.bold,
                          fontFamily: 'monospace',
                        ),
                      ),
                    ),
                  );
                },
              ),
          ],
        ),
      ),
    );
  }
}
