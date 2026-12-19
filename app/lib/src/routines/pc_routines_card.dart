import 'dart:async';

import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/home/friendly_pc_error.dart';
import 'package:command/src/routines/routine_builder_page.dart';
import 'package:command/src/routines/routine_execution_sheet.dart';
import 'package:command/src/routines/routine_shortcut_store.dart';
import 'package:command/src/services/biometric_guard_service.dart';
import 'package:material_ui/material_ui.dart';

/// Card `Rotinas do PC` exibido na aba `Ações` para visualizar, criar, editar,
/// excluir, vincular ao Atalho Android e executar rotinas com confirmação e PIN.
class PcRoutinesCard extends StatefulWidget {
  const PcRoutinesCard({
    super.key,
    this.client,
    this.targetPc,
    this.guardService,
    this.onRoutineExecuted,
    this.refreshTick = 0,
    this.showBindingPrompt = false,
    this.onBindingPromptHandled,
  });

  final CommandClient? client;
  final SavedPc? targetPc;
  final BiometricGuardService? guardService;
  final VoidCallback? onRoutineExecuted;
  final int refreshTick;
  final bool showBindingPrompt;
  final VoidCallback? onBindingPromptHandled;

  @override
  State<PcRoutinesCard> createState() => _PcRoutinesCardState();
}

class _PcRoutinesCardState extends State<PcRoutinesCard> {
  static const Color _amethystContainer = Color(0xFFB99AFF);
  static const Color _onAmethystContainer = Color(0xFF24005B);
  static const Color _cardBg = Color(0xFF161424);
  static const Color _itemBg = Color(0xFF1E1B2E);
  static const Color _borderColor = Color(0xFF2E2A4A);

  Color _accentOn(Color bg) => ensureMinContrast(
    StatusTheme.of(context).accent,
    bg,
    minRatio: kWcagMinNormalTextContrast,
  );

  Color _errorOn(Color bg) => ensureMinContrast(
    StatusTheme.of(context).error,
    bg,
    minRatio: kWcagMinNormalTextContrast,
  );

  BiometricGuardService get _guard =>
      widget.guardService ?? BiometricGuardService.instance;

  List<RoutineDefinitionData> _routines = const [];
  String? _boundRoutineId;
  bool _loading = false;
  String? _error;
  String? _executingRoutineId;
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_loadAll());
  }

  @override
  void didUpdateWidget(covariant PcRoutinesCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    final pcChanged = oldWidget.targetPc?.id != widget.targetPc?.id;
    final clientChanged = oldWidget.client != widget.client;
    final refreshChanged = oldWidget.refreshTick != widget.refreshTick;
    if (pcChanged || clientChanged || refreshChanged) {
      unawaited(_loadAll());
    }
  }

  Future<void> _loadAll() async {
    final generation = ++_loadGeneration;
    final pcId = widget.targetPc?.id;
    final client = widget.client;

    if (mounted) {
      setState(() {
        _loading = client != null;
        _error = null;
      });
    }

    final boundId = await RoutineShortcutStore.getBoundRoutineId(pcId: pcId);
    if (!mounted || generation != _loadGeneration) return;

    if (client == null) {
      setState(() {
        _boundRoutineId = boundId;
        _routines = const [];
        _loading = false;
        _error = null;
      });
      return;
    }

    try {
      final fetched = await client.getRoutines();
      if (!mounted || generation != _loadGeneration) return;

      setState(() {
        _boundRoutineId = boundId;
        _routines = fetched;
        _loading = false;
        _error = null;
      });

      // Mantém o nome/flag da rotina vinculada sincronizado com o widget Android.
      if (boundId != null) {
        final match = fetched.where((r) => r.id == boundId).firstOrNull;
        if (match != null) {
          unawaited(
            RoutineShortcutStore.setBinding(
              pcId: pcId,
              routine: match,
              pinGuardEnabled: _guard.isGuardEnabled,
            ),
          );
        }
      }
    } catch (e) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _boundRoutineId = boundId;
        _loading = false;
        _error = friendlyPcError(e);
      });
    }
  }

  List<RoutineDefinitionData> get _orderedRoutines {
    if (_boundRoutineId == null || _routines.length <= 1) {
      return _routines;
    }
    final bound = <RoutineDefinitionData>[];
    final others = <RoutineDefinitionData>[];
    for (final routine in _routines) {
      if (routine.id == _boundRoutineId) {
        bound.add(routine);
      } else {
        others.add(routine);
      }
    }
    return [...bound, ...others];
  }

  Future<void> _openBuilder([RoutineDefinitionData? initialRoutine]) async {
    final client = widget.client;
    if (client == null) {
      _showSnack(tr('Conecte-se a um PC para gerenciar rotinas.'));
      return;
    }

    final saved = await Navigator.of(context).push<RoutineDefinitionData>(
      MaterialPageRoute(
        builder: (_) => RoutineBuilderPage(
          client: client,
          initialRoutine: initialRoutine,
        ),
      ),
    );

    if (saved != null && mounted) {
      await _loadAll();
      if (mounted) {
        _showSnack(
          tr('Rotina "{name}" salva.', {'name': saved.name}),
          isSuccess: true,
        );
      }
    }
  }

  Future<void> _bindRoutine(RoutineDefinitionData routine) async {
    final pcId = widget.targetPc?.id;
    await RoutineShortcutStore.setBinding(
      pcId: pcId,
      routine: routine,
      pinGuardEnabled: _guard.isGuardEnabled,
    );
    if (!mounted) return;
    setState(() {
      _boundRoutineId = routine.id;
    });
    widget.onBindingPromptHandled?.call();
    _showSnack(
      tr('"{name}" vinculada ao Atalho Android.', {'name': routine.name}),
      isSuccess: true,
    );
  }

  Future<void> _unbindRoutine(RoutineDefinitionData routine) async {
    final pcId = widget.targetPc?.id;
    await RoutineShortcutStore.clearBinding(
      pcId: pcId,
      pinGuardEnabled: _guard.isGuardEnabled,
    );
    if (!mounted) return;
    setState(() {
      _boundRoutineId = null;
    });
    _showSnack(
      tr('Vínculo do Atalho Android removido de "{name}".', {
        'name': routine.name,
      }),
    );
  }

  Future<void> _deleteRoutine(RoutineDefinitionData routine) async {
    final client = widget.client;
    if (client == null || routine.isPreset) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _cardBg,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: _borderColor),
        ),
        title: Text(
          tr('Excluir rotina?'),
          style: const TextStyle(color: Colors.white),
        ),
        content: Text(
          tr('Deseja excluir "{name}" do PC? Essa ação não pode ser desfeita.', {
            'name': routine.name,
          }),
          style: const TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(
              tr('Cancelar'),
              style: const TextStyle(color: Colors.white60),
            ),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: _errorOn(_cardBg),
              foregroundColor: bestForegroundColor(_errorOn(_cardBg)),
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(tr('Excluir')),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    try {
      await client.deleteRoutine(routine.id);
      if (_boundRoutineId == routine.id) {
        await RoutineShortcutStore.clearBinding(
          pcId: widget.targetPc?.id,
          pinGuardEnabled: _guard.isGuardEnabled,
        );
      }
      await _loadAll();
      if (mounted) {
        _showSnack(
          tr('Rotina "{name}" excluída.', {'name': routine.name}),
          isSuccess: true,
        );
      }
    } catch (e) {
      if (mounted) {
        _showSnack(
          tr('Falha ao excluir rotina: {error}', {'error': friendlyPcError(e)}),
          isError: true,
        );
      }
    }
  }

  Future<void> _executeRoutine(RoutineDefinitionData routine) async {
    final client = widget.client;
    if (client == null || _executingRoutineId != null) return;

    try {
      final result = await confirmAndExecuteRoutine(
        context: context,
        client: client,
        routine: routine,
        guardService: _guard,
        targetPcId: widget.targetPc?.id,
        targetPcName: widget.targetPc?.name,
        onBeforeExecute: () {
          if (mounted) {
            setState(() => _executingRoutineId = routine.id);
          }
        },
      );
      if (!mounted || result == null) return;

      final statusLower = result.overallStatus.toLowerCase();
      final isFailed = statusLower.contains('fail') ||
          statusLower.contains('error');
      _showSnack(
        isFailed
            ? tr('Rotina "{name}" falhou ({status}).', {
                'name': routine.name,
                'status': result.overallStatus,
              })
            : tr('Rotina "{name}" executada.', {'name': routine.name}),
        isSuccess: !isFailed,
        isError: isFailed,
      );
      widget.onRoutineExecuted?.call();
    } catch (e) {
      if (mounted) {
        _showSnack(
          tr('Falha ao executar rotina: {error}', {
            'error': friendlyPcError(e),
          }),
          isError: true,
        );
      }
    } finally {
      if (mounted) {
        setState(() => _executingRoutineId = null);
      }
    }
  }

  Future<void> _openRoutineDetails(RoutineDefinitionData routine) async {
    final isBound = routine.id == _boundRoutineId;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => _RoutineInspectSheet(
        routine: routine,
        isBound: isBound,
        pinGuardEnabled: _guard.isGuardEnabled,
        onToggleBind: () async {
          Navigator.of(sheetContext).pop();
          if (isBound) {
            await _unbindRoutine(routine);
          } else {
            await _bindRoutine(routine);
          }
        },
        onEdit: () async {
          Navigator.of(sheetContext).pop();
          await _openBuilder(routine);
        },
        onDelete: routine.isPreset
            ? null
            : () async {
                Navigator.of(sheetContext).pop();
                await _deleteRoutine(routine);
              },
        onExecute: () async {
          Navigator.of(sheetContext).pop();
          await _executeRoutine(routine);
        },
      ),
    );
  }

  void _showSnack(
    String message, {
    bool isSuccess = false,
    bool isError = false,
  }) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError
            ? Colors.redAccent
            : isSuccess
                ? const Color(0xFF2E7D32)
                : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = _accentOn(_cardBg);

    return AnimatedBuilder(
      animation: _guard,
      builder: (context, _) {
        final pinEnabled = _guard.isGuardEnabled;
        final routines = _orderedRoutines;

        return Container(
          key: const Key('pc_routines_card'),
          margin: EdgeInsets.zero,
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: _cardBg,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: _borderColor, width: 1.5),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.35),
                blurRadius: 10,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header
              Row(
                children: [
                  Icon(
                    Icons.auto_awesome,
                    color: accent,
                    size: 22,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      tr('Rotinas do PC'),
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                      ),
                    ),
                  ),
                  OutlinedButton.icon(
                    key: const Key('btn_new_routine'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: accent,
                      side: BorderSide(
                        color: accent.withValues(alpha: 0.6),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      minimumSize: const Size(0, 34),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                    onPressed: widget.client == null ? null : _openBuilder,
                    icon: const Icon(Icons.add, size: 16),
                    label: Text(
                      tr('Nova Rotina'),
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),

              if (widget.showBindingPrompt) ...[
                const SizedBox(height: 12),
                Container(
                  key: const Key('routines_binding_prompt_banner'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: accent.withValues(alpha: 0.4),
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.push_pin_outlined,
                        color: accent,
                        size: 18,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          tr(
                            'Escolha uma rotina tocando no ícone de alfinete para vincular ao Atalho Android.',
                          ),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],

              const SizedBox(height: 12),

              // Body states
              if (widget.client == null)
                AccessibleStatusRegion(
                  announcement: tr('Nenhum PC conectado para carregar rotinas.'),
                  assertiveness: Assertiveness.assertive,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      tr('Nenhum PC conectado para carregar rotinas.'),
                      style: const TextStyle(color: Colors.white60, fontSize: 13),
                    ),
                  ),
                )
              else if (_loading && routines.isEmpty)
                AccessibleStatusRegion(
                  announcement: tr('Carregando rotinas…'),
                  assertiveness: Assertiveness.polite,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    child: Row(
                      children: [
                        Icon(
                          Icons.sync,
                          size: 16,
                          color: accent,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          tr('Carregando rotinas…'),
                          style: const TextStyle(
                            color: Colors.white60,
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              else if (_error != null && routines.isEmpty)
                AccessibleStatusRegion(
                  announcement: _error!,
                  assertiveness: Assertiveness.assertive,
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: _itemBg,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: _borderColor),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.info_outline,
                          color: Color(0xFFFFB4AB),
                          size: 18,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            _error!,
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 12,
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: _loadAll,
                          child: Text(tr('Tentar novamente')),
                        ),
                      ],
                    ),
                  ),
                )
              else if (routines.isEmpty)
                AccessibleStatusRegion(
                  announcement: tr(
                    'Nenhuma rotina configurada no PC ainda. Crie a primeira com "Nova Rotina".',
                  ),
                  assertiveness: Assertiveness.polite,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      tr(
                        'Nenhuma rotina configurada no PC ainda. Crie a primeira com "Nova Rotina".',
                      ),
                      style: const TextStyle(color: Colors.white60, fontSize: 13),
                    ),
                  ),
                )
              else
                Column(
                  children: [
                    for (var i = 0; i < routines.length; i++) ...[
                      if (i > 0)
                        const Divider(
                          height: 1,
                          thickness: 1,
                          color: _borderColor,
                        ),
                      _buildRoutineRow(
                        routines[i],
                        isBound: routines[i].id == _boundRoutineId,
                        pinEnabled: pinEnabled,
                      ),
                    ],
                  ],
                ),

              // Helper Footer
              const SizedBox(height: 6),
              const Divider(height: 1, thickness: 1, color: _borderColor),
              const SizedBox(height: 10),
              Text(
                pinEnabled
                    ? tr('PIN de 4 dígitos exigido antes de executar rotinas.')
                    : tr(
                        'Confirmação exibida antes de executar rotinas. Ative o PIN no Centro de Segurança para proteção extra.',
                      ),
                key: const Key('routines_pin_footer'),
                style: const TextStyle(
                  color: Colors.white60,
                  fontSize: 12,
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildRoutineRow(
    RoutineDefinitionData routine, {
    required bool isBound,
    required bool pinEnabled,
  }) {
    final accent = _accentOn(_cardBg);
    final errorColor = _errorOn(_cardBg);
    final isRunning = _executingRoutineId == routine.id;
    final stepLabel = routine.steps.length == 1
        ? tr('1 passo')
        : tr('{count} passos', {'count': routine.steps.length});
    final badgeLabel = isBound
        ? tr('Atalho Android')
        : routine.isPreset
            ? tr('Preset')
            : tr('Personalizada');

    return InkWell(
      key: Key('routine_row_${routine.id}'),
      borderRadius: BorderRadius.circular(10),
      onTap: () => _openRoutineDetails(routine),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    routine.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                      fontSize: 15,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '$stepLabel · $badgeLabel',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: isBound ? accent : Colors.white60,
                      fontSize: 12,
                      fontWeight: isBound ? FontWeight.w500 : FontWeight.normal,
                    ),
                  ),
                  if (routine.description.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      routine.description,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white54,
                        fontSize: 11.5,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 6),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!isBound)
                  IconButton(
                    key: Key('btn_bind_routine_${routine.id}'),
                    icon: const Icon(
                      Icons.push_pin_outlined,
                      size: 18,
                      color: Colors.white70,
                    ),
                    tooltip: tr('Fixar como Atalho Android'),
                    visualDensity: VisualDensity.compact,
                    constraints: const BoxConstraints(
                      minWidth: 36,
                      minHeight: 36,
                    ),
                    padding: EdgeInsets.zero,
                    onPressed: isRunning ? null : () => _bindRoutine(routine),
                  ),
                IconButton(
                  key: Key('btn_edit_routine_${routine.id}'),
                  icon: const Icon(
                    Icons.edit_outlined,
                    size: 19,
                    color: Colors.white70,
                  ),
                  tooltip: tr('Editar {name}', {'name': routine.name}),
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints(
                    minWidth: 36,
                    minHeight: 36,
                  ),
                  padding: EdgeInsets.zero,
                  onPressed: isRunning ? null : () => _openBuilder(routine),
                ),
                if (!routine.isPreset)
                  IconButton(
                    key: Key('btn_delete_routine_${routine.id}'),
                    icon: Icon(
                      Icons.delete_outline,
                      size: 19,
                      color: errorColor,
                    ),
                    tooltip: tr('Excluir {name}', {'name': routine.name}),
                    visualDensity: VisualDensity.compact,
                    constraints: const BoxConstraints(
                      minWidth: 36,
                      minHeight: 36,
                    ),
                    padding: EdgeInsets.zero,
                    onPressed: isRunning ? null : () => _deleteRoutine(routine),
                  ),
                const SizedBox(width: 4),
                _buildExecuteButton(
                  routine,
                  isBound: isBound,
                  pinEnabled: pinEnabled,
                  isRunning: isRunning,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildExecuteButton(
    RoutineDefinitionData routine, {
    required bool isBound,
    required bool pinEnabled,
    required bool isRunning,
  }) {
    final accent = _accentOn(_cardBg);
    final showLock = pinEnabled || routine.requiresConfirmation;
    final iconWidget = isRunning
        ? SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: isBound ? _onAmethystContainer : accent,
            ),
          )
        : Icon(
            showLock ? Icons.lock_outline : Icons.play_arrow_rounded,
            size: 15,
          );

    if (isBound) {
      return FilledButton.icon(
        key: Key('btn_run_routine_${routine.id}'),
        style: FilledButton.styleFrom(
          backgroundColor: _amethystContainer,
          foregroundColor: _onAmethystContainer,
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
          minimumSize: const Size(0, 36),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(999),
          ),
        ),
        onPressed: isRunning ? null : () => _executeRoutine(routine),
        icon: iconWidget,
        label: Text(
          tr('Executar'),
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
      );
    }

    return OutlinedButton.icon(
      key: Key('btn_run_routine_${routine.id}'),
      style: OutlinedButton.styleFrom(
        foregroundColor: accent,
        side: const BorderSide(color: _borderColor),
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
        minimumSize: const Size(0, 36),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(999),
        ),
      ),
      onPressed: isRunning ? null : () => _executeRoutine(routine),
      icon: iconWidget,
      label: Text(
        tr('Executar'),
        style: const TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _RoutineInspectSheet extends StatelessWidget {
  const _RoutineInspectSheet({
    required this.routine,
    required this.isBound,
    required this.pinGuardEnabled,
    required this.onToggleBind,
    required this.onEdit,
    required this.onExecute,
    this.onDelete,
  });

  final RoutineDefinitionData routine;
  final bool isBound;
  final bool pinGuardEnabled;
  final VoidCallback onToggleBind;
  final VoidCallback onEdit;
  final VoidCallback onExecute;
  final VoidCallback? onDelete;

  static const Color _surfaceBg = Color(0xFF161424);
  static const Color _stepBg = Color(0xFF1E1B2E);
  static const Color _borderColor = Color(0xFF2E2A4A);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = StatusTheme.of(context);
    final accent = ensureMinContrast(
      status.accent,
      _surfaceBg,
      minRatio: kWcagMinNormalTextContrast,
    );
    final errorColor = ensureMinContrast(
      status.error,
      _surfaceBg,
      minRatio: kWcagMinNormalTextContrast,
    );
    final onAccent = bestForegroundColor(accent);
    return SafeArea(
      child: Container(
        decoration: const BoxDecoration(
          color: _surfaceBg,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          border: Border(
            top: BorderSide(color: _borderColor, width: 1.5),
            left: BorderSide(color: _borderColor, width: 1.5),
            right: BorderSide(color: _borderColor, width: 1.5),
          ),
        ),
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                routine.name,
                style: theme.textTheme.titleLarge?.copyWith(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                ),
              ),
              if (routine.description.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  routine.description,
                  style: const TextStyle(color: Colors.white70, fontSize: 13),
                ),
              ],
              const SizedBox(height: 14),
              Container(
                decoration: BoxDecoration(
                  color: _stepBg,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: _borderColor),
                ),
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tr('Passos ({count})', {'count': routine.steps.length}),
                      style: TextStyle(
                        color: accent,
                        fontWeight: FontWeight.w600,
                        fontSize: 12,
                      ),
                    ),
                    const SizedBox(height: 8),
                    for (var i = 0; i < routine.steps.length; i++) ...[
                      if (i > 0)
                        const Divider(height: 14, color: _borderColor),
                      Row(
                        children: [
                          Icon(
                            iconForRoutineStep(routine.steps[i].actionType),
                            size: 16,
                            color: accent,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '${i + 1}. ${formatRoutineActionLabel(routine.steps[i])}',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 13,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: onToggleBind,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: accent,
                      side: const BorderSide(color: _borderColor),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                    icon: Icon(
                      isBound ? Icons.push_pin : Icons.push_pin_outlined,
                      size: 16,
                    ),
                    label: Text(
                      isBound
                          ? tr('Remover Atalho Android')
                          : tr('Definir como Atalho Android'),
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: onEdit,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: const BorderSide(color: _borderColor),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                    icon: const Icon(Icons.edit_outlined, size: 16),
                    label: Text(tr('Editar')),
                  ),
                  if (onDelete != null)
                    OutlinedButton.icon(
                      onPressed: onDelete,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: errorColor,
                        side: BorderSide(color: errorColor),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                      icon: const Icon(Icons.delete_outline, size: 16),
                      label: Text(tr('Excluir')),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: accent,
                  foregroundColor: onAccent,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
                onPressed: onExecute,
                icon: Icon(
                  (pinGuardEnabled || routine.requiresConfirmation)
                      ? Icons.lock_outline
                      : Icons.play_arrow_rounded,
                  size: 18,
                ),
                label: Text(
                  tr('Executar'),
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
