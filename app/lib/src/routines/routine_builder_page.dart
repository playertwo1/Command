import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';

import '../home/friendly_pc_error.dart';
import 'routine_builder_draft.dart';
import 'routine_step_card.dart';

/// Construtor visual de rotinas seguras e macros encadeadas (v1.6 - Fase R4).
class RoutineBuilderPage extends StatefulWidget {
  final CommandClient client;
  final RoutineDefinitionData? initialRoutine;
  final ValueChanged<RoutineDefinitionData>? onSaved;

  const RoutineBuilderPage({
    super.key,
    required this.client,
    this.initialRoutine,
    this.onSaved,
  });

  @override
  State<RoutineBuilderPage> createState() => _RoutineBuilderPageState();
}

class _RoutineBuilderPageState extends State<RoutineBuilderPage> {
  late TextEditingController _nameController;
  late TextEditingController _descController;
  late RoutineBuilderDraft _draft;
  final Map<String, TextEditingController> _shortcutControllers = {};

  bool _lastDirty = false;
  bool _allowPopAfterSave = false;
  bool _isConfirmingDiscard = false;

  bool _isSaving = false;
  bool _isLoadingApps = false;
  String? _appsLoadError;
  String? _errorMessage;
  List<AllowedApp> _availableApps = [];

  @override
  void initState() {
    super.initState();
    final init = widget.initialRoutine;
    _nameController = TextEditingController(text: init?.name ?? '');
    _descController = TextEditingController(text: init?.description ?? '');
    _draft = RoutineBuilderDraft(initialRoutine: init);
    _nameController.addListener(_onFormTextChanged);
    _descController.addListener(_onFormTextChanged);
    _loadApps(fromInit: true);
  }

  bool get _isDirty => _draft.isDirty(
    name: _nameController.text,
    description: _descController.text,
  );

  void _onFormTextChanged() {
    final dirty = _isDirty;
    if (dirty != _lastDirty && mounted) {
      setState(() => _lastDirty = dirty);
    }
  }

  TextEditingController _shortcutControllerFor(RoutineStepData step) {
    return _shortcutControllers.putIfAbsent(
      step.stepId,
      () => TextEditingController(text: step.targetId),
    );
  }

  void _setShortcutControllerText(String stepId, String text) {
    final controller = _shortcutControllers[stepId];
    if (controller != null) {
      controller.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
    } else {
      _shortcutControllers[stepId] = TextEditingController(text: text);
    }
  }

  Future<void> _loadApps({bool fromInit = false}) async {
    if (_isLoadingApps && !fromInit) return;
    if (fromInit) {
      _isLoadingApps = true;
      _appsLoadError = null;
    } else {
      setState(() {
        _isLoadingApps = true;
        _appsLoadError = null;
      });
    }
    try {
      final apps = await widget.client.getApps();
      if (!mounted) return;
      setState(() {
        _availableApps = apps;
        _isLoadingApps = false;
        _appsLoadError = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoadingApps = false;
        _appsLoadError = friendlyPcError(e);
      });
    }
  }

  @override
  void dispose() {
    _nameController.removeListener(_onFormTextChanged);
    _descController.removeListener(_onFormTextChanged);
    _nameController.dispose();
    _descController.dispose();
    for (final controller in _shortcutControllers.values) {
      controller.dispose();
    }
    _shortcutControllers.clear();
    super.dispose();
  }

  void _addStep() {
    if (_isSaving) return;
    setState(() => _draft.addStep(availableApps: _availableApps));
  }

  void _removeStep(int index) {
    if (_isSaving) return;
    setState(() {
      final removed = _draft.removeStep(index);
      _shortcutControllers.remove(removed.stepId)?.dispose();
    });
  }

  void _moveStep(int fromIndex, int toIndex) {
    if (_isSaving) return;
    if (!_draft.moveStep(fromIndex, toIndex)) return;
    setState(() {});
  }

  void _handleStepActionChanged(int index, String actionType) {
    final updated = _draft.updateStepAction(
      index,
      actionType,
      availableApps: _availableApps,
    );
    if (actionType == 'system.shortcut') {
      _setShortcutControllerText(updated.stepId, updated.targetId);
    } else {
      _shortcutControllers.remove(updated.stepId)?.dispose();
    }
    setState(() {});
  }

  Future<void> _confirmDiscardAndPop() async {
    if (_isConfirmingDiscard || _isSaving) return;
    _isConfirmingDiscard = true;
    try {
      final discard = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(tr('Descartar as alterações?')),
          content: Text(
            tr('A rotina tem mudanças que ainda não foram salvas.'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(tr('Continuar editando')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr('Descartar')),
            ),
          ],
        ),
      );
      if (discard == true && mounted) {
        setState(() => _allowPopAfterSave = true);
        if (Navigator.of(context).canPop()) {
          Navigator.of(context).pop();
        }
      }
    } finally {
      _isConfirmingDiscard = false;
    }
  }

  Future<void> _handleSave() async {
    final validationError = _draft.validate(name: _nameController.text);
    if (validationError != null) {
      setState(() => _errorMessage = validationError);
      return;
    }

    setState(() {
      _isSaving = true;
      _errorMessage = null;
    });

    try {
      final routineToSave = _draft.buildRoutineToSave(
        initialRoutine: widget.initialRoutine,
        name: _nameController.text,
        description: _descController.text,
      );

      final saved = await widget.client.saveRoutine(routineToSave);

      if (mounted) {
        widget.onSaved?.call(saved);
        setState(() {
          _draft.markClean(
            name: _nameController.text,
            description: _descController.text,
          );
          _lastDirty = false;
          _allowPopAfterSave = true;
          _isSaving = false;
        });
        if (Navigator.of(context).canPop()) {
          Navigator.of(context).pop(saved);
        }
      }
    } catch (e) {
      if (mounted) {
        setState(
          () => _errorMessage = tr('Falha ao salvar rotina: {e}', {
            'e': friendlyPcError(e),
          }),
        );
      }
    } finally {
      if (mounted && _isSaving) {
        setState(() => _isSaving = false);
      }
    }
  }

  InputDecoration _fieldDecoration({
    required CommandColors colors,
    required Color accent,
    required Color hintColor,
    required Color borderColor,
    required String labelText,
    required String hintText,
    required IconData icon,
  }) {
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(color: borderColor),
    );
    return InputDecoration(
      labelText: labelText,
      labelStyle: TextStyle(color: colors.muted),
      hintText: hintText,
      hintStyle: TextStyle(color: hintColor),
      filled: true,
      fillColor: colors.surface,
      prefixIcon: Icon(icon, color: accent),
      border: border,
      enabledBorder: border,
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: accent),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = CommandColors.of(context);
    final status = StatusTheme.of(context);
    final accent = ensureMinContrast(
      status.accent,
      colors.surface,
      minRatio: kWcagMinNormalTextContrast,
    );
    final onAccent = bestForegroundColor(accent);
    final hintColor = ensureMinContrast(
      status.mutedText,
      colors.surface,
      minRatio: kWcagMinNormalTextContrast,
    );
    final borderColor = ensureMinContrast(
      status.mutedBorder,
      colors.surface,
      minRatio: kWcagMinNonTextContrast,
    );
    final isDirty = _isDirty;
    _lastDirty = isDirty;
    final canPop = _allowPopAfterSave || (!_isSaving && !isDirty);
    final steps = _draft.steps;

    return PopScope(
      canPop: canPop,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || _isSaving) return;
        _confirmDiscardAndPop();
      },
      child: Scaffold(
        backgroundColor: colors.canvas,
        appBar: AppBar(
          backgroundColor: colors.canvas,
          elevation: 0,
          title: Row(
            children: [
              Icon(Icons.auto_mode, color: accent, size: 22),
              const SizedBox(width: 8),
              Text(
                widget.initialRoutine == null
                    ? tr('Nova Rotina')
                    : tr('Editar Rotina'),
                style: TextStyle(
                  color: colors.foreground,
                  fontWeight: FontWeight.bold,
                  fontSize: 18,
                ),
              ),
            ],
          ),
          actions: [
            AccessibleIconButton(
              icon: _isSaving
                  ? SizedBox(
                      width: 20,
                      height: 20,
                      child: AccessibleProgressIndicator.decorative(
                        strokeWidth: 2,
                        color: accent,
                      ),
                    )
                  : Icon(Icons.check, color: accent),
              tooltip: _isSaving ? tr('Salvando…') : tr('Salvar rotina'),
              onPressed: _isSaving ? null : _handleSave,
            ),
          ],
        ),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _nameController,
                enabled: !_isSaving,
                style: TextStyle(color: colors.foreground),
                decoration: _fieldDecoration(
                  colors: colors,
                  accent: accent,
                  hintColor: hintColor,
                  borderColor: borderColor,
                  labelText: tr('Nome da Rotina'),
                  hintText: tr('ex: Modo Estudo & Vault'),
                  icon: Icons.playlist_play,
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _descController,
                enabled: !_isSaving,
                style: TextStyle(color: colors.foreground),
                decoration: _fieldDecoration(
                  colors: colors,
                  accent: accent,
                  hintColor: hintColor,
                  borderColor: borderColor,
                  labelText: tr('Descrição'),
                  hintText: tr('ex: Abre apps de anotação e organiza foco'),
                  icon: Icons.description_outlined,
                ),
              ),
              const SizedBox(height: 20),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      tr('Passos da Sequência ({length})', {
                        'length': steps.length,
                      }),
                      style: TextStyle(
                        color: colors.foreground,
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton.icon(
                    icon: const Icon(Icons.add, size: 18),
                    label: Text(tr('Adicionar Passo')),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: accent,
                      foregroundColor: onAccent,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                    ),
                    onPressed: _isSaving ? null : _addStep,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (steps.isEmpty)
                Container(
                  padding: const EdgeInsets.all(24),
                  decoration: BoxDecoration(
                    color: colors.surface,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: colors.border),
                  ),
                  child: Center(
                    child: Column(
                      children: [
                        Icon(Icons.playlist_add, size: 40, color: colors.muted),
                        const SizedBox(height: 10),
                        Text(
                          tr('Nenhum passo adicionado ainda.'),
                          style: TextStyle(color: colors.muted, fontSize: 13),
                        ),
                      ],
                    ),
                  ),
                )
              else
                ReorderableListView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  buildDefaultDragHandles: false,
                  itemCount: steps.length,
                  onReorderItem: _moveStep,
                  itemBuilder: (context, index) {
                    final step = steps[index];
                    return RoutineStepCard(
                      key: ValueKey(step.stepId),
                      step: step,
                      index: index,
                      stepCount: steps.length,
                      isSaving: _isSaving,
                      availableApps: _availableApps,
                      isLoadingApps: _isLoadingApps,
                      appsLoadError: _appsLoadError,
                      shortcutController: step.actionType == 'system.shortcut'
                          ? _shortcutControllerFor(step)
                          : null,
                      onMoveUp: () => _moveStep(index, index - 1),
                      onMoveDown: () => _moveStep(index, index + 1),
                      onRemove: () => _removeStep(index),
                      onActionTypeChanged: (val) =>
                          _handleStepActionChanged(index, val),
                      onTargetChanged: (val) =>
                          setState(() => _draft.updateStepTarget(index, val)),
                      onShortcutPresetSelected: (val) {
                        _setShortcutControllerText(step.stepId, val);
                        setState(() => _draft.updateStepTarget(index, val));
                      },
                      onDelayChanged: (val) =>
                          setState(() => _draft.updateStepDelay(index, val)),
                      onContinueOnErrorChanged: (val) => setState(
                        () => _draft.updateStepContinueOnError(index, val),
                      ),
                      onRetryLoadApps: () => _loadApps(),
                    );
                  },
                ),
              if (_errorMessage != null) ...[
                const SizedBox(height: 14),
                StatusBanner(
                  tone: StatusBannerTone.error,
                  icon: Icons.error_outline,
                  liveRegion: true,
                  announcement: _errorMessage,
                  child: Text(_errorMessage!),
                ),
              ],
              const SizedBox(height: 24),
              ElevatedButton(
                onPressed: _isSaving ? null : _handleSave,
                style: ElevatedButton.styleFrom(
                  backgroundColor: accent,
                  foregroundColor: onAccent,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: _isSaving
                    ? Row(
                        mainAxisSize: MainAxisSize.min,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          AccessibleProgressIndicator.decorative(
                            size: 18,
                            strokeWidth: 2,
                            color: onAccent,
                          ),
                          const SizedBox(width: 10),
                          Text(
                            tr('Salvando…'),
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 15,
                            ),
                          ),
                        ],
                      )
                    : Text(
                        tr('Salvar Rotina'),
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 15,
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
