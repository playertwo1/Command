import 'dart:convert';

import 'package:command/core/core.dart';
import 'package:command/src/routines/routine_builder_page.dart';
import 'package:flutter/material.dart';
import '../services/signalr_service.dart';

class RoutinePcTarget {
  const RoutinePcTarget({
    required this.pcId,
    required this.pcName,
    required this.client,
    required this.connection,
  });

  final String pcId;
  final String pcName;
  final CommandClient client;
  final SignalRService connection;
}

/// Card interativo para Modos de Ambiente e Rotinas Encadeadas (Onda v0.5 - M1).
class WorkspaceRoutinesCard extends StatefulWidget {
  final CommandClient? client;
  final VoidCallback? onRoutineExecuted;
  final String? targetPcName;
  final String? deviceId;
  final List<RoutinePcTarget> dualTargets;

  const WorkspaceRoutinesCard({
    super.key,
    this.client,
    this.onRoutineExecuted,
    this.targetPcName,
    this.deviceId,
    this.dualTargets = const [],
  });

  @override
  State<WorkspaceRoutinesCard> createState() => _WorkspaceRoutinesCardState();
}

class _WorkspaceRoutinesCardState extends State<WorkspaceRoutinesCard> {
  List<RoutineDefinitionData> _routines = [];
  String? _routineLoadError;
  Map<String, List<RoutineDefinitionData>> _dualRoutinesByPc = {};
  bool _isLoading = false;
  bool _dualRoutinesLoading = false;
  bool _dualRoutinesFailed = false;
  String? _executingRoutineId;
  int _dualRoutineLoadGeneration = 0;

  @override
  void initState() {
    super.initState();
    _loadRoutines();
    _loadDualRoutines();
  }

  @override
  void didUpdateWidget(covariant WorkspaceRoutinesCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.client != widget.client) _loadRoutines();
    if (!_sameDualTargets(oldWidget.dualTargets, widget.dualTargets)) {
      _loadDualRoutines();
    }
  }

  bool _sameDualTargets(List<RoutinePcTarget> left, List<RoutinePcTarget> right) {
    if (left.length != right.length) return false;
    for (var i = 0; i < left.length; i++) {
      if (left[i].pcId != right[i].pcId ||
          left[i].pcName != right[i].pcName ||
          left[i].client != right[i].client ||
          left[i].connection != right[i].connection) {
        return false;
      }
    }
    return true;
  }

  Future<void> _loadDualRoutines() async {
    final generation = ++_dualRoutineLoadGeneration;
    final targets = List<RoutinePcTarget>.from(widget.dualTargets);
    if (targets.length != 2) {
      if (mounted) {
        setState(() {
          _dualRoutinesByPc = {};
          _dualRoutinesLoading = false;
          _dualRoutinesFailed = false;
        });
      }
      return;
    }
    if (mounted) {
      setState(() {
        _dualRoutinesByPc = {};
        _dualRoutinesLoading = true;
        _dualRoutinesFailed = false;
      });
    }
    final results = await Future.wait(targets.map((target) async {
      try {
        return MapEntry(target.pcId, await target.client.getRoutines());
      } catch (_) {
        return null;
      }
    }));
    if (!mounted || generation != _dualRoutineLoadGeneration) return;
    setState(() {
      _dualRoutinesByPc = {
        for (final result in results)
          if (result != null) result.key: result.value,
      };
      _dualRoutinesFailed = results.any((result) => result == null);
      _dualRoutinesLoading = false;
    });
  }

  String? _dualExecutionProblem(RoutineDefinitionData routine, {required bool connected}) {
    if (!connected) return tr('Os dois PCs precisam estar conectados.');
    if (_dualRoutinesLoading) return tr('Verificando as rotinas nos dois PCs…');
    if (_dualRoutinesFailed) return tr('Não foi possível ler as rotinas dos dois PCs.');
    final definitions = widget.dualTargets.map((target) =>
      _dualRoutinesByPc[target.pcId]?.where((item) => item.id == routine.id).firstOrNull,
    ).toList();
    for (var i = 0; i < definitions.length; i++) {
      if (definitions[i] == null) return tr('Rotina ausente em {pcName}.', {'pcName': widget.dualTargets[i].pcName});
    }
    if (jsonEncode(definitions.first!.toJson()) != jsonEncode(definitions.last!.toJson())) {
      return tr('As definições diferem entre {pcName} e {pcName2}.', {'pcName': widget.dualTargets[0].pcName, 'pcName2': widget.dualTargets[1].pcName});
    }
    return null;
  }

  Future<void> _loadRoutines() async {
    final client = widget.client;
    if (client == null) {
      if (mounted) {
        setState(() {
          _routines = [];
          _routineLoadError = tr('Nenhum PC conectado foi selecionado.');
          _isLoading = false;
        });
      }
      return;
    }
    if (mounted) {
      setState(() {
        _isLoading = true;
        _routineLoadError = null;
      });
    }
    try {
      final remote = await client.getRoutines();
      if (mounted) {
        setState(() {
          _routines = remote;
          _routineLoadError = null;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _routines = [];
          _routineLoadError = tr('Não foi possível carregar as rotinas do Bridge.');
        });
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _openBuilder([RoutineDefinitionData? routine]) async {
    final effectiveClient = widget.client ?? CommandClient(baseUrl: 'http://10.0.2.2:4787');
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (ctx) => RoutineBuilderPage(
          client: effectiveClient,
          initialRoutine: routine,
          onSaved: (saved) {
            _loadRoutines();
          },
        ),
      ),
    );
    _loadRoutines();
    _loadDualRoutines();
  }

  Future<void> _confirmAndDeleteRoutine(RoutineDefinitionData routine) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final colors = CommandColors.of(ctx);
        return AlertDialog(
          backgroundColor: colors.shell,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Text(
            tr('Excluir Rotina'),
            style: TextStyle(color: colors.foreground, fontWeight: FontWeight.bold),
          ),
          content: Text(
            tr('Tem certeza que deseja excluir a rotina "{name}"? Esta ação não pode ser desfeita.', {'name': routine.name}),
            style: TextStyle(color: colors.muted, fontSize: 13),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(tr('Cancelar'), style: TextStyle(color: colors.muted)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: colors.danger,
                foregroundColor: colors.onDanger,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              ),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(tr('Excluir'), style: const TextStyle(fontWeight: FontWeight.bold)),
            ),
          ],
        );
      },
    );

    if (confirmed == true) {
      try {
        final client = widget.client;
        if (client == null) throw StateError(tr('PC não conectado.'));
        await client.deleteRoutine(routine.id);
        setState(() {
          _routines.removeWhere((r) => r.id == routine.id);
        });
        if (mounted) {
          final colors = CommandColors.of(context);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(tr('Rotina "{name}" excluída com sucesso.', {'name': routine.name})),
              backgroundColor: colors.elevated,
            ),
          );
        }
        _loadRoutines();
        _loadDualRoutines();
      } catch (_) {
        if (mounted) {
          final colors = CommandColors.of(context);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(tr('Não foi possível excluir a rotina no Bridge.')),
              backgroundColor: colors.danger,
            ),
          );
        }
      }
    }
  }

  Future<void> _confirmAndExecuteRoutine(RoutineDefinitionData routine) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final theme = Theme.of(ctx);
        final colors = CommandColors.of(ctx);
        final accent = theme.colorScheme.primary;
        return AlertDialog(
          backgroundColor: colors.shell,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Text(
            tr('Confirmar Execução de Rotina'),
            style: TextStyle(color: colors.foreground, fontWeight: FontWeight.bold),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                routine.name,
                style: TextStyle(
                  color: accent,
                  fontWeight: FontWeight.bold,
                  fontSize: 16,
                ),
              ),
              if (widget.targetPcName != null) ...[
                const SizedBox(height: 4),
                Text(tr('PC-alvo: {name}', {'name': widget.targetPcName}), style: TextStyle(color: colors.muted, fontSize: 12)),
              ],
              const SizedBox(height: 6),
              Text(
                routine.description,
                style: TextStyle(color: colors.muted, fontSize: 13),
              ),
              const SizedBox(height: 12),
              Text(
                tr('Passos sequenciais que serão executados:'),
                style: TextStyle(color: colors.foreground, fontWeight: FontWeight.w600, fontSize: 12),
              ),
              const SizedBox(height: 8),
              Container(
                constraints: const BoxConstraints(maxHeight: 180),
                child: SingleChildScrollView(
                  child: Column(
                    children: routine.steps.map((step) {
                      return Container(
                        margin: const EdgeInsets.only(bottom: 6),
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: colors.elevated,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.arrow_right, color: accent, size: 18),
                            Expanded(
                              child: Text(
                                '${step.actionType} -> ${step.targetId}${step.delayMs > 0 ? " (delay ${step.delayMs}ms)" : ""}',
                                style: TextStyle(color: colors.muted, fontSize: 12),
                              ),
                            ),
                          ],
                        ),
                      );
                    }).toList(),
                  ),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(tr('Cancelar'), style: TextStyle(color: colors.muted)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: accent,
                foregroundColor: theme.colorScheme.onPrimary,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              ),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(tr('Executar Rotina'), style: const TextStyle(fontWeight: FontWeight.bold)),
            ),
          ],
        );
      },
    );

    if (confirmed == true) {
      setState(() => _executingRoutineId = routine.id);
      try {
        final effectiveClient = widget.client ?? CommandClient(baseUrl: 'http://10.0.2.2:4787');
        final result = await effectiveClient.executeRoutine(
          routine.id,
          confirmed: true,
          deviceId: widget.deviceId,
        );
        if (mounted) {
          _showExecutionResultSheet(result);
          widget.onRoutineExecuted?.call();
        }
      } catch (_) {
        if (mounted) {
          final colors = CommandColors.of(context);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(tr('Falha de comunicação com o PC-alvo. Confira a conexão e o pareamento.')),
              backgroundColor: colors.danger,
            ),
          );
        }
      } finally {
        if (mounted) {
          setState(() => _executingRoutineId = null);
        }
      }
    }
  }

  Future<void> _confirmAndExecuteBoth(RoutineDefinitionData routine) async {
    final targets = List<RoutinePcTarget>.from(widget.dualTargets);
    final connected = targets.length == 2 && targets.every(
      (target) => target.connection.connectionStatus.value == 'Connected',
    );
    final problem = _dualExecutionProblem(routine, connected: connected);
    if (problem != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(problem)));
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final theme = Theme.of(ctx);
        final colors = CommandColors.of(ctx);
        return AlertDialog(
          backgroundColor: colors.shell,
          title: Text(tr('Confirmar nos dois PCs')),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(routine.name, style: TextStyle(color: theme.colorScheme.primary, fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                for (final target in targets)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(target.pcName, style: TextStyle(color: colors.foreground)),
                  ),
                const SizedBox(height: 8),
                Text(routine.description, style: TextStyle(color: colors.muted)),
                const SizedBox(height: 10),
                for (final step in routine.steps)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(
                      '${step.actionType} -> ${step.targetId}${step.delayMs > 0 ? ' (delay ${step.delayMs}ms)' : ''}',
                      style: TextStyle(color: colors.muted, fontSize: 12),
                    ),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: Text(tr('Cancelar'))),
            ElevatedButton(onPressed: () => Navigator.of(ctx).pop(true), child: Text(tr('Confirmar nos dois'))),
          ],
        );
      },
    );
    if (confirmed != true || !mounted) return;
    if (targets.any((target) => target.connection.connectionStatus.value != 'Connected')) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('A conexão de um dos PCs caiu. Nenhuma execução pareada foi iniciada.'))),
      );
      return;
    }

    setState(() => _executingRoutineId = routine.id);
    try {
      final results = await Future.wait<(RoutinePcTarget, RoutineExecutionResult?)>(
        targets.map((target) async {
          try {
            return (
              target,
              await target.client.executeRoutine(routine.id, confirmed: true, deviceId: target.pcId),
            );
          } catch (_) {
            return (target, null);
          }
        }),
      );
      if (mounted) {
        _showDualExecutionResults(routine, results);
        widget.onRoutineExecuted?.call();
      }
    } finally {
      if (mounted) setState(() => _executingRoutineId = null);
    }
  }

  void _showDualExecutionResults(
    RoutineDefinitionData routine,
    List<(RoutinePcTarget, RoutineExecutionResult?)> results,
  ) {
    final colors = CommandColors.of(context);
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: colors.surface,
      builder: (ctx) {
        final sheetColors = CommandColors.of(ctx);
        return SafeArea(
          child: SingleChildScrollView(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(routine.name, style: TextStyle(color: sheetColors.foreground, fontWeight: FontWeight.bold, fontSize: 16)),
                  const SizedBox(height: 12),
                  for (final (target, result) in results)
                    Card(
                      color: sheetColors.elevated,
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(target.pcName, style: TextStyle(color: sheetColors.foreground, fontWeight: FontWeight.bold)),
                            const SizedBox(height: 4),
                            Text(
                              result == null ? tr('Falha de comunicação. Confira o PC e o pareamento.') : 'Status: ${result.overallStatus}',
                              style: TextStyle(color: result == null ? sheetColors.danger : sheetColors.muted),
                            ),
                            if (result != null)
                              for (final step in result.stepResults)
                                Text('${step.actionType} (${step.targetId}): ${step.status}', style: TextStyle(color: sheetColors.muted, fontSize: 12)),
                          ],
                        ),
                      ),
                    ),
                  TextButton(onPressed: () => Navigator.of(ctx).pop(), child: Text(tr('Fechar'))),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  void _showExecutionResultSheet(RoutineExecutionResult result) {
    final colors = CommandColors.of(context);
    showModalBottomSheet(
      context: context,
      backgroundColor: colors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        final sheetTheme = Theme.of(ctx);
        final sheetColors = CommandColors.of(ctx);
        return Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(
                    result.overallStatus == 'succeeded'
                        ? Icons.check_circle_outline
                        : Icons.info_outline,
                    color: result.overallStatus == 'succeeded'
                        ? sheetColors.success
                        : sheetColors.warning,
                    size: 24,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Resultado: ${result.routineName}',
                      style: TextStyle(
                        color: sheetColors.foreground,
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                tr('Status Geral: {status}', {'status': result.overallStatus}),
                style: TextStyle(color: sheetColors.muted, fontSize: 13),
              ),
              const SizedBox(height: 14),
              Divider(color: sheetColors.border),
              const SizedBox(height: 6),
              ...result.stepResults.map((stepRes) {
                final isOk = stepRes.status == 'succeeded';
                final isSkip = stepRes.status == 'skipped';
                return Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: sheetColors.elevated,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        isOk
                            ? Icons.check
                            : isSkip
                                ? Icons.redo
                                : Icons.close,
                        color: isOk
                            ? sheetColors.success
                            : isSkip
                                ? sheetColors.warning
                                : sheetColors.danger,
                        size: 18,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          '${stepRes.actionType} (${stepRes.targetId}): ${stepRes.status}',
                          style: TextStyle(color: sheetColors.foreground, fontSize: 13),
                        ),
                      ),
                      if (stepRes.durationMs > 0)
                        Text(
                          '${stepRes.durationMs}ms',
                          style: TextStyle(color: sheetColors.muted, fontSize: 11),
                        ),
                    ],
                  ),
                );
              }),
              const SizedBox(height: 10),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: sheetTheme.colorScheme.primary,
                  foregroundColor: sheetTheme.colorScheme.onPrimary,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
                onPressed: () => Navigator.of(ctx).pop(),
                child: Text(tr('Fechar'), style: const TextStyle(fontWeight: FontWeight.bold)),
              ),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = CommandColors.of(context);
    final accent = theme.colorScheme.primary;
    return Watch((context) {
      final dualStatuses = widget.dualTargets
          .map((target) => target.connection.connectionStatus.watch(context))
          .toList();
      final dualConnected =
          dualStatuses.length == 2 &&
          dualStatuses.every((status) => status == 'Connected');
      return Card(
        elevation: 0,
        color: colors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: accent.withValues(alpha: 0.2)),
        ),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Cabeçalho do Card
              Row(
                children: [
                  Icon(
                    Icons.workspaces_outline,
                    color: accent,
                    size: 24,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          tr('Modos de Ambiente & Rotinas'),
                          style: TextStyle(
                            color: colors.foreground,
                            fontWeight: FontWeight.bold,
                            fontSize: 15,
                          ),
                        ),
                        Text(
                          tr('Automações encadeadas seguras (Regra 3)'),
                          style: TextStyle(color: colors.muted, fontSize: 11),
                        ),
                      ],
                    ),
                  ),
                  OutlinedButton.icon(
                    icon: Icon(
                      Icons.add,
                      size: 16,
                      color: accent,
                    ),
                    label: Text(
                      tr('Nova Rotina'),
                      style: TextStyle(color: accent, fontSize: 12),
                    ),
                    style: OutlinedButton.styleFrom(
                      side: BorderSide(color: accent),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                    ),
                    onPressed: _routineLoadError == null ? () => _openBuilder() : null,
                  ),
                ],
              ),
              const SizedBox(height: 14),

              if (_routineLoadError != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Column(
                    children: [
                      Text(
                        _routineLoadError!,
                        style: TextStyle(color: colors.muted, fontSize: 12),
                        textAlign: TextAlign.center,
                      ),
                      TextButton(
                        onPressed: _loadRoutines,
                        child: Text(tr('Tentar novamente')),
                      ),
                    ],
                  ),
                )
              else if (_isLoading && _routines.isEmpty)
                Center(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: CircularProgressIndicator(color: accent),
                  ),
                )
              else if (_routines.isEmpty)
                Text(
                  tr('Nenhuma rotina salva neste PC.'),
                  style: TextStyle(color: colors.muted, fontSize: 12),
                  textAlign: TextAlign.center,
                )
              else
                ...List.generate(_routines.length, (index) {
                  final routine = _routines[index];
                  final isRunning = _executingRoutineId != null;
                  final routineIsRunning = _executingRoutineId == routine.id;
                  final dualProblem = widget.dualTargets.length == 2
                      ? _dualExecutionProblem(routine, connected: dualConnected)
                      : null;

                  return Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: colors.elevated,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: colors.border,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(
                                color: accent.withValues(alpha: 0.15),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Icon(
                                Icons.playlist_play_rounded,
                                color: accent,
                                size: 20,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    routine.name,
                                    style: TextStyle(
                                      color: colors.foreground,
                                      fontWeight: FontWeight.bold,
                                      fontSize: 13,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    routine.description,
                                    style: TextStyle(
                                      color: colors.muted,
                                      fontSize: 11,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    tr('{n} passos configurados', {'n': routine.steps.length}),
                                    style: TextStyle(
                                      color: accent,
                                      fontSize: 10,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            ElevatedButton(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: accent,
                                foregroundColor: theme.colorScheme.onPrimary,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 8,
                                ),
                                textStyle: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 12,
                                ),
                              ),
                              onPressed: isRunning
                                  ? null
                                  : () => _confirmAndExecuteRoutine(routine),
                              child: routineIsRunning
                                  ? SizedBox(
                                      width: 14,
                                      height: 14,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: theme.colorScheme.onPrimary,
                                      ),
                                    )
                                  : Text(tr('Executar')),
                            ),
                            PopupMenuButton<String>(
                              icon: Icon(Icons.more_vert, color: colors.muted, size: 20),
                              color: colors.elevated,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                                side: BorderSide(color: colors.border),
                              ),
                              onSelected: (val) {
                                if (val == 'edit') {
                                  _openBuilder(routine);
                                } else if (val == 'duplicate') {
                                  _openBuilder(
                                    routine.copyWith(
                                      id: 'routine_${DateTime.now().millisecondsSinceEpoch}',
                                      name: tr('{name} (Cópia)', {'name': routine.name}),
                                      isPreset: false,
                                    ),
                                  );
                                } else if (val == 'delete') {
                                  _confirmAndDeleteRoutine(routine);
                                }
                              },
                              itemBuilder: (ctx) => [
                                PopupMenuItem(
                                  value: 'edit',
                                  child: Row(
                                    children: [
                                      Icon(Icons.edit_outlined, color: accent, size: 18),
                                      const SizedBox(width: 8),
                                      Text(tr('Editar'), style: TextStyle(color: colors.foreground, fontSize: 13)),
                                    ],
                                  ),
                                ),
                                PopupMenuItem(
                                  value: 'duplicate',
                                  child: Row(
                                    children: [
                                      Icon(Icons.copy_outlined, color: accent, size: 18),
                                      const SizedBox(width: 8),
                                      Text(tr('Duplicar'), style: TextStyle(color: colors.foreground, fontSize: 13)),
                                    ],
                                  ),
                                ),
                                PopupMenuItem(
                                  value: 'delete',
                                  child: Row(
                                    children: [
                                      Icon(Icons.delete_outline, color: colors.danger, size: 18),
                                      const SizedBox(width: 8),
                                      Text(tr('Excluir'), style: TextStyle(color: colors.danger, fontSize: 13)),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                        if (widget.dualTargets.length == 2) ...[
                          const SizedBox(height: 8),
                          OutlinedButton.icon(
                            icon: const Icon(Icons.devices, size: 16),
                            label: Text(tr('Executar nos dois PCs')),
                            onPressed: isRunning || dualProblem != null
                                ? null
                                : () => _confirmAndExecuteBoth(routine),
                          ),
                          if (dualProblem != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Text(
                                dualProblem,
                                style: TextStyle(
                                  color: colors.muted,
                                  fontSize: 11,
                                ),
                              ),
                            ),
                        ],
                      ],
                    ),
                  );
                }),
            ],
          ),
        ),
      );
    });
  }
}
