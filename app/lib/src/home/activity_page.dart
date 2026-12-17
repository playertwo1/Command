import 'package:command/core/core.dart';
import 'package:flutter/material.dart';

import '../connection/pc_store.dart';
import '../services/signalr_service.dart';
import 'pc_overview_controller.dart';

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

class _ActivityPageState extends State<ActivityPage> {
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
    }
  }

  @override
  void dispose() {
    _ownedController?.dispose();
    super.dispose();
  }

  Future<void> _confirmAndClearJobs() async {
    final filter = _controller.activityPcFilter;
    final pcs = _controller.activityPcs
        .where((pc) => filter == 'all' || pc.id == filter)
        .toList();
    if (pcs.isEmpty) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Limpar histórico')),
        content: Text(
          tr('Remover a atividade dos PCs: {pcs}?', {
            'pcs': pcs.map(_controller.activityPcLabel).join(', '),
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

    final result = await _controller.clearVisibleJobs(pcs);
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

    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        final activityPcs = _controller.activityPcs;
        final filter = _controller.activityPcFilter;
        final visibleJobs = _controller.visibleJobs;
        final unavailableIds = _controller.unavailableActivityPcIds;
        final loadingJobs = _controller.loadingJobs;

        return Scaffold(
          floatingActionButton: FloatingActionButton(
            onPressed: widget.onToggleFullscreen,
            mini: true,
            backgroundColor: theme.colorScheme.surfaceContainerHighest
                .withValues(alpha: 0.7),
            foregroundColor: theme.colorScheme.onSurface,
            child: Icon(
              widget.isFullscreen ? Icons.fullscreen_exit : Icons.fullscreen,
            ),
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
                        await _controller.loadPc();
                      },
                    ),
                  ],
                ),
          body: RefreshIndicator(
            onRefresh: _controller.fetchJobs,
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
                                const Icon(
                                  Icons.history_rounded,
                                  size: 20,
                                  color: Color(0xFFA78BFA),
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
                                  onPressed:
                                      loadingJobs ? null : _controller.fetchJobs,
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
                                      _controller.activityPcLabel(pc),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                              ],
                              onChanged: (value) {
                                if (value != null) {
                                  _controller.setActivityPcFilter(value);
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
                                    .map(_controller.activityPcLabel)
                                    .join(', '),
                              }),
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: const Color(0xFFF0B65F),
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
                                  ? const Color(0xFF34D5A0)
                                  : isFailed
                                  ? const Color(0xFFF87171)
                                  : const Color(0xFFF0B65F);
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
                                      _controller.activityPcLabel(entry.pc),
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
                                            ? const Color(0xFFF87171)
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
                                          style: const TextStyle(
                                            color: Color(0xFFF0B65F),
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
                                          style: const TextStyle(
                                            color: Color(0xFFF87171),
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
                                      color: color,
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
