import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';

import '../connection/pc_store.dart';
import '../services/signalr_service.dart';
import 'pc_overview_controller.dart';
import 'pc_overview_controller_owner_mixin.dart';

/// Dedicated Atividade tab displaying multi-PC job history with PC filtering,
/// refresh, and clear history confirmation.
class ActivityPage extends StatefulWidget {
  const ActivityPage({
    super.key,
    required this.isFullscreen,
    required this.onToggleFullscreen,
    this.controller,
    this.signalRService,
    this.client,
    this.clientForPc,
  });

  final bool isFullscreen;
  final VoidCallback onToggleFullscreen;
  final PcOverviewController? controller;
  final SignalRService? signalRService;
  final CommandClient? client;
  final CommandClient Function(SavedPc pc)? clientForPc;

  @override
  State<ActivityPage> createState() => _ActivityPageState();
}

class _ActivityPageState extends State<ActivityPage>
    with PcOverviewControllerOwnerMixin<ActivityPage> {
  @override
  PcOverviewController? get externalOverviewController => widget.controller;

  @override
  SignalRService? get overviewSignalRService => widget.signalRService;

  @override
  CommandClient? get overviewClient => widget.client;

  @override
  CommandClient Function(SavedPc pc)? get overviewClientForPc =>
      widget.clientForPc;

  Future<void> _confirmAndClearJobs() async {
    final filter = overviewController.activityPcFilter;
    final pcs = overviewController.activityPcs
        .where((pc) => filter == 'all' || pc.id == filter)
        .toList();
    if (pcs.isEmpty) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Limpar histórico')),
        content: Text(
          tr('Remover a atividade dos PCs: {pcs}?', {
            'pcs': pcs.map(overviewController.activityPcLabel).join(', '),
          }),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr('Cancelar')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr('Limpar')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    final result = await overviewController.clearVisibleJobs(pcs);
    if (!mounted) return;

    final clearedNames = result.clearedLabels.join(', ');
    final failedNames = result.failedLabels.join(', ');
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          result.failedLabels.isEmpty
              ? tr('Histórico de {pcs} limpo.', {'pcs': clearedNames})
              : tr('Limpo em {ok}; falhou em {failed}.', {
                  'ok': clearedNames.isEmpty ? '—' : clearedNames,
                  'failed': failedNames,
                }),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = StatusTheme.of(context);

    return ListenableBuilder(
      listenable: overviewController,
      builder: (context, _) {
        final activityPcs = overviewController.activityPcs;
        final filter = overviewController.activityPcFilter;
        final visibleJobs = overviewController.visibleJobs;
        final unavailableIds = overviewController.unavailableActivityPcIds;
        final loadingJobs = overviewController.loadingJobs;

        return Scaffold(
          floatingActionButton: FullscreenFab(
            isFullscreen: widget.isFullscreen,
            onToggle: widget.onToggleFullscreen,
          ),
          appBar: widget.isFullscreen
              ? null
              : AppBar(
                  title: Text(tr('Atividade')),
                  actions: [
                    IconButton(
                      icon: const Icon(Icons.settings),
                      tooltip: tr('Configurações'),
                      onPressed: () async {
                        await Navigator.of(context).pushNamed('/config');
                        await overviewController.loadPc();
                      },
                    ),
                  ],
                ),
          body: RefreshIndicator(
            onRefresh: overviewController.fetchJobs,
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Card(
                  elevation: 0,
                  color: theme.colorScheme.surfaceContainerHighest.withValues(
                    alpha: 0.3,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: BorderSide(
                      color: theme.colorScheme.outlineVariant.withValues(
                        alpha: 0.35,
                      ),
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
                                Icon(
                                  Icons.history_rounded,
                                  size: 20,
                                  color: status.accent,
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  tr('Atividade Recente'),
                                  style: theme.textTheme.titleMedium?.copyWith(
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ],
                            ),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  icon: const Icon(Icons.refresh, size: 18),
                                  tooltip: tr('Atualizar'),
                                  onPressed: loadingJobs
                                      ? null
                                      : overviewController.fetchJobs,
                                ),
                                IconButton(
                                  icon: const Icon(
                                    Icons.delete_outline,
                                    size: 18,
                                  ),
                                  tooltip: tr('Limpar histórico'),
                                  onPressed: visibleJobs.isEmpty
                                      ? null
                                      : _confirmAndClearJobs,
                                ),
                              ],
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        InputDecorator(
                          decoration: InputDecoration(
                            labelText: tr('Filtrar por PC'),
                            prefixIcon:
                                const Icon(Icons.filter_list, size: 18),
                            border: const OutlineInputBorder(),
                            isDense: true,
                          ),
                          child: DropdownButtonHideUnderline(
                            child: DropdownButton<String>(
                              key: const ValueKey('activity-pc-filter'),
                              value: filter,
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
                                      overviewController.activityPcLabel(pc),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                              ],
                              onChanged: (value) {
                                if (value != null) {
                                  overviewController.setActivityPcFilter(value);
                                }
                              },
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        if (unavailableIds.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Text(
                              tr('Histórico indisponível: {pcs}', {
                                'pcs': activityPcs
                                    .where(
                                      (pc) => unavailableIds.contains(pc.id),
                                    )
                                    .map(overviewController.activityPcLabel)
                                    .join(', '),
                              }),
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: status.warning,
                                fontSize: 12,
                              ),
                            ),
                          ),
                        if (loadingJobs && visibleJobs.isEmpty)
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
                              unavailableIds.isNotEmpty
                                  ? tr(
                                      'Não foi possível carregar a atividade deste PC.',
                                    )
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
                                      overviewController.activityPcLabel(
                                        entry.pc,
                                      ),
                                      style:
                                          theme.textTheme.bodySmall?.copyWith(
                                        color:
                                            theme.colorScheme.onSurfaceVariant,
                                        fontSize: 12,
                                      ),
                                    ),
                                    Text(
                                      job.errorMessage != null
                                          ? job.errorMessage!
                                          : 'Estado: ${job.status} · ${job.createdAtUtc.toLocal().toString().length >= 19 ? job.createdAtUtc.toLocal().toString().substring(11, 19) : ""}',
                                      style:
                                          theme.textTheme.bodySmall?.copyWith(
                                        color: isFailed
                                            ? status.error
                                            : theme
                                                  .colorScheme.onSurfaceVariant,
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
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
