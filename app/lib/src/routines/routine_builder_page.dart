import 'dart:convert';

import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';
import '../home/friendly_pc_error.dart';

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
  late List<RoutineStepData> _steps;
  final Map<String, TextEditingController> _shortcutControllers = {};

  late String _initialDraftJson;
  bool _lastDirty = false;
  bool _allowPopAfterSave = false;
  bool _isConfirmingDiscard = false;
  int _nextStepCounter = 0;

  bool _isSaving = false;
  bool _isLoadingApps = false;
  String? _appsLoadError;
  String? _errorMessage;
  List<AllowedApp> _availableApps = [];

  static const List<String> _allowedActionTypes = [
    'app.launch',
    'app.kill',
    'screenshot.capture',
    'system.shortcut',
    'media.control',
    'power.action',
    'delay',
  ];

  static const Map<String, String> _actionTypeLabels = {
    'app.launch': 'Iniciar Aplicativo',
    'app.kill': 'Encerrar Aplicativo',
    'screenshot.capture': 'Captura de Tela',
    'system.shortcut': 'Atalho do Teclado',
    'media.control': 'Controle de Mídia',
    'power.action': 'Energia do PC',
    'delay': 'Pausa / Espera',
  };

  static const String _customShortcutValue = '__custom__';

  static const List<String> _commonShortcuts = [
    'Win+D',
    'Alt+Tab',
    'Ctrl+C',
    'Ctrl+V',
    'Ctrl+Z',
    'Ctrl+S',
    'Win',
    'Esc',
    'Enter',
    'Space',
    'F5',
    'F11',
    'PRTSC',
  ];

  static const List<Map<String, String>> _mediaCommands = [
    {'id': 'play_pause', 'label': 'Reproduzir / Pausar'},
    {'id': 'next', 'label': 'Próxima Faixa'},
    {'id': 'prev', 'label': 'Faixa Anterior'},
    {'id': 'stop', 'label': 'Parar Reprodução'},
    {'id': 'volume_up', 'label': 'Aumentar Volume'},
    {'id': 'volume_down', 'label': 'Diminuir Volume'},
    {'id': 'mute', 'label': 'Mutar Áudio'},
  ];

  static const List<Map<String, String>> _powerCommands = [
    {'id': 'lock', 'label': 'Bloquear Sessão (Lock)'},
    {'id': 'sleep', 'label': 'Suspender PC (Sleep)'},
  ];

  static const List<String> _fallbackAppIds = [
    'obsidian',
    'orbit',
    'notepad',
    'chrome',
    'spotify',
    'discord',
    'code',
  ];

  @override
  void initState() {
    super.initState();
    final init = widget.initialRoutine;
    _nameController = TextEditingController(text: init?.name ?? '');
    _descController = TextEditingController(text: init?.description ?? '');
    _steps = init != null ? _normalizeSteps(init.steps) : [];
    _initialDraftJson = _serializeDraft();
    _nameController.addListener(_onFormTextChanged);
    _descController.addListener(_onFormTextChanged);
    _loadApps(fromInit: true);
  }

  List<RoutineStepData> _normalizeSteps(List<RoutineStepData> source) {
    final seenIds = <String>{};
    final normalized = <RoutineStepData>[];
    for (final step in source) {
      var stepId = step.stepId.trim();
      if (stepId.isEmpty || seenIds.contains(stepId)) {
        do {
          _nextStepCounter += 1;
          stepId = 'step_init_$_nextStepCounter';
        } while (seenIds.contains(stepId));
        normalized.add(step.copyWith(stepId: stepId));
      } else {
        normalized.add(step);
      }
      seenIds.add(stepId);
    }
    return normalized;
  }

  String _generateStepId() {
    String candidate;
    do {
      _nextStepCounter += 1;
      candidate =
          'step_${DateTime.now().millisecondsSinceEpoch}_$_nextStepCounter';
    } while (_steps.any((s) => s.stepId == candidate));
    return candidate;
  }

  String _serializeDraft() => jsonEncode({
    'name': _nameController.text.trim(),
    'description': _descController.text.trim(),
    'steps': _steps.map((s) => s.toJson()).toList(),
  });

  bool get _isDirty => _serializeDraft() != _initialDraftJson;

  void _onFormTextChanged() {
    final dirty = _isDirty;
    if (dirty != _lastDirty && mounted) {
      setState(() {
        _lastDirty = dirty;
      });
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
    setState(() {
      _steps.add(
        RoutineStepData(
          stepId: _generateStepId(),
          actionType: 'app.launch',
          targetId: _availableApps.isNotEmpty
              ? _availableApps.first.id
              : 'obsidian',
          delayMs: 0,
          continueOnError: false,
        ),
      );
    });
  }

  void _removeStep(int index) {
    if (_isSaving) return;
    setState(() {
      final removed = _steps.removeAt(index);
      _shortcutControllers.remove(removed.stepId)?.dispose();
    });
  }

  void _moveStep(int fromIndex, int toIndex) {
    if (_isSaving) return;
    if (fromIndex < 0 ||
        fromIndex >= _steps.length ||
        toIndex < 0 ||
        toIndex >= _steps.length ||
        fromIndex == toIndex) {
      return;
    }
    setState(() {
      final moved = _steps.removeAt(fromIndex);
      _steps.insert(toIndex, moved);
    });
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
        setState(() {
          _allowPopAfterSave = true;
        });
        if (Navigator.of(context).canPop()) {
          Navigator.of(context).pop();
        }
      }
    } finally {
      _isConfirmingDiscard = false;
    }
  }

  Future<void> _handleSave() async {
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      setState(() => _errorMessage = tr('O nome da rotina é obrigatório.'));
      return;
    }

    if (_steps.isEmpty) {
      setState(
        () => _errorMessage = tr('Adicione pelo menos um passo na rotina.'),
      );
      return;
    }

    setState(() {
      _isSaving = true;
      _errorMessage = null;
    });

    try {
      final routineToSave = RoutineDefinitionData(
        id:
            widget.initialRoutine?.id ??
            'routine_${DateTime.now().millisecondsSinceEpoch}',
        name: name,
        description: _descController.text.trim(),
        icon: widget.initialRoutine?.icon ?? 'auto_mode',
        isPreset: widget.initialRoutine?.isPreset ?? false,
        requiresConfirmation: true,
        steps: _steps,
      );

      final saved = await widget.client.saveRoutine(routineToSave);

      if (mounted) {
        widget.onSaved?.call(saved);
        setState(() {
          _initialDraftJson = _serializeDraft();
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
              // Campo Nome da Rotina
              TextField(
                controller: _nameController,
                enabled: !_isSaving,
                style: TextStyle(color: colors.foreground),
                decoration: InputDecoration(
                  labelText: tr('Nome da Rotina'),
                  labelStyle: TextStyle(color: colors.muted),
                  hintText: tr('ex: Modo Estudo & Vault'),
                  hintStyle: TextStyle(color: hintColor),
                  filled: true,
                  fillColor: colors.surface,
                  prefixIcon: Icon(Icons.playlist_play, color: accent),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: borderColor),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: borderColor),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: accent),
                  ),
                ),
              ),
              const SizedBox(height: 14),

              // Campo Descrição
              TextField(
                controller: _descController,
                enabled: !_isSaving,
                style: TextStyle(color: colors.foreground),
                decoration: InputDecoration(
                  labelText: tr('Descrição'),
                  labelStyle: TextStyle(color: colors.muted),
                  hintText: tr('ex: Abre apps de anotação e organiza foco'),
                  hintStyle: TextStyle(color: hintColor),
                  filled: true,
                  fillColor: colors.surface,
                  prefixIcon: Icon(Icons.description_outlined, color: accent),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: borderColor),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: borderColor),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: accent),
                  ),
                ),
              ),
              const SizedBox(height: 20),

              // Cabeçalho dos Passos
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      tr('Passos da Sequência ({length})', {
                        'length': _steps.length,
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

              if (_steps.isEmpty)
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
                  itemCount: _steps.length,
                  onReorderItem: _moveStep,
                  itemBuilder: (context, index) {
                    final step = _steps[index];
                    return _buildStepCard(step, index);
                  },
                ),

              if (_errorMessage != null) ...[
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: colors.dangerContainer,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.error_outline, color: colors.danger, size: 18),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _errorMessage!,
                          style: TextStyle(color: colors.danger, fontSize: 13),
                        ),
                      ),
                    ],
                  ),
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

  Widget _buildStepCard(RoutineStepData step, int index) {
    final colors = CommandColors.of(context);
    final accent = ensureMinContrast(
      StatusTheme.of(context).accent,
      colors.elevated,
      minRatio: kWcagMinNormalTextContrast,
    );
    final onAccent = bestForegroundColor(accent);
    final canMoveUp = !_isSaving && index > 0;
    final canMoveDown = !_isSaving && index < _steps.length - 1;
    final canDrag = !_isSaving && _steps.length > 1;
    final dragTooltip = tr('Arrastar para reordenar passo {n}', {
      'n': index + 1,
    });

    return Container(
      key: ValueKey(step.stepId),
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: colors.elevated,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: accent.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 12,
                backgroundColor: accent,
                child: Text(
                  '${index + 1}',
                  style: TextStyle(
                    color: onAccent,
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  tr('Passo {n}', {'n': index + 1}),
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: colors.foreground,
                    fontWeight: FontWeight.bold,
                    fontSize: 14,
                  ),
                ),
              ),
              AccessibleIconButton(
                icon: Icon(
                  Icons.arrow_upward,
                  color: canMoveUp
                      ? colors.muted
                      : colors.muted.withValues(alpha: 0.35),
                  size: 20,
                ),
                tooltip: tr('Mover passo {n} para cima', {'n': index + 1}),
                visualDensity: VisualDensity.compact,
                onPressed: canMoveUp ? () => _moveStep(index, index - 1) : null,
              ),
              AccessibleIconButton(
                icon: Icon(
                  Icons.arrow_downward,
                  color: canMoveDown
                      ? colors.muted
                      : colors.muted.withValues(alpha: 0.35),
                  size: 20,
                ),
                tooltip: tr('Mover passo {n} para baixo', {'n': index + 1}),
                visualDensity: VisualDensity.compact,
                onPressed: canMoveDown
                    ? () => _moveStep(index, index + 1)
                    : null,
              ),
              ReorderableDragStartListener(
                index: index,
                enabled: canDrag,
                child: Tooltip(
                  message: dragTooltip,
                  child: Semantics(
                    label: dragTooltip,
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: Icon(
                        Icons.drag_handle,
                        color: canDrag
                            ? colors.muted
                            : colors.muted.withValues(alpha: 0.35),
                        size: 20,
                      ),
                    ),
                  ),
                ),
              ),
              AccessibleIconButton(
                icon: Icon(
                  Icons.delete_outline,
                  color: _isSaving
                      ? colors.muted.withValues(alpha: 0.35)
                      : colors.danger,
                  size: 20,
                ),
                tooltip: tr('Remover passo {n}', {'n': index + 1}),
                visualDensity: VisualDensity.compact,
                onPressed: _isSaving ? null : () => _removeStep(index),
              ),
            ],
          ),
          const SizedBox(height: 10),

          // Dropdown ActionType
          DropdownButtonFormField<String>(
            key: ValueKey(
              'step_action_${step.stepId}_${_allowedActionTypes.contains(step.actionType) ? step.actionType : _allowedActionTypes.first}',
            ),
            initialValue: _allowedActionTypes.contains(step.actionType)
                ? step.actionType
                : _allowedActionTypes.first,
            dropdownColor: colors.surface,
            style: TextStyle(color: colors.foreground, fontSize: 13),
            decoration: InputDecoration(
              labelText: tr('Tipo de Ação'),
              labelStyle: TextStyle(color: colors.muted),
              filled: true,
              fillColor: colors.surface,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 8,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            items: _allowedActionTypes.map((type) {
              return DropdownMenuItem<String>(
                value: type,
                child: Text(tr(_actionTypeLabels[type] ?? type)),
              );
            }).toList(),
            onChanged: _isSaving
                ? null
                : (val) {
                    if (val != null) {
                      String newTarget = step.targetId;
                      if (val == 'screenshot.capture') {
                        newTarget = 'primary';
                      } else if (val == 'system.shortcut') {
                        newTarget = 'Win+D';
                        _setShortcutControllerText(step.stepId, newTarget);
                      } else if (val == 'media.control') {
                        newTarget = 'play_pause';
                      } else if (val == 'power.action') {
                        newTarget = 'lock';
                      } else if (val == 'delay') {
                        newTarget = 'delay';
                      } else if (val == 'app.launch' || val == 'app.kill') {
                        newTarget = _availableApps.isNotEmpty
                            ? _availableApps.first.id
                            : 'obsidian';
                      }
                      if (val != 'system.shortcut') {
                        _shortcutControllers.remove(step.stepId)?.dispose();
                      }
                      setState(() {
                        _steps[index] = step.copyWith(
                          actionType: val,
                          targetId: newTarget,
                        );
                      });
                    }
                  },
          ),
          const SizedBox(height: 10),

          // Seletor de Target dinâmico dependendo do ActionType
          _buildTargetSelector(step, index),
          const SizedBox(height: 10),

          // Slider / Input de Delay (ms)
          Row(
            children: [
              Icon(Icons.timer_outlined, color: accent, size: 18),
              const SizedBox(width: 8),
              Text(
                tr('Delay após ação: {delayMs} ms', {'delayMs': step.delayMs}),
                style: TextStyle(color: colors.muted, fontSize: 12),
              ),
            ],
          ),
          LabeledSlider(
            label: tr('Delay após ação do passo {n}', {'n': index + 1}),
            value: step.delayMs.toDouble().clamp(0.0, 5000.0),
            min: 0,
            max: 5000,
            divisions: 10,
            valueLabel: '${step.delayMs} ms',
            semanticFormatterCallback: (val) => '${val.round()} ms',
            activeColor: accent,
            onChanged: (val) {
              setState(() {
                _steps[index] = step.copyWith(delayMs: val.toInt());
              });
            },
          ),

          // Switch Continuar se falhar
          LabeledSwitchRow(
            label: tr('Continuar se falhar'),
            labelStyle: TextStyle(color: colors.foreground, fontSize: 13),
            activeThumbColor: accent,
            value: step.continueOnError,
            onChanged: (val) {
              setState(() {
                _steps[index] = step.copyWith(continueOnError: val);
              });
            },
          ),
        ],
      ),
    );
  }

  Widget _buildTargetSelector(RoutineStepData step, int index) {
    final colors = CommandColors.of(context);
    if (step.actionType == 'delay') {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: colors.border),
        ),
        child: Text(
          tr('Pausa temporal (ajuste os milissegundos no controle abaixo)'),
          style: TextStyle(color: colors.muted, fontSize: 12),
        ),
      );
    }

    if (step.actionType == 'screenshot.capture') {
      return DropdownButtonFormField<String>(
        key: ValueKey('target_screenshot_${step.stepId}'),
        initialValue: 'primary',
        dropdownColor: colors.surface,
        style: TextStyle(color: colors.foreground, fontSize: 13),
        decoration: InputDecoration(
          labelText: tr('Monitor de Captura'),
          labelStyle: TextStyle(color: colors.muted),
          filled: true,
          fillColor: colors.surface,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 8,
          ),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
        ),
        items: [
          DropdownMenuItem(
            value: 'primary',
            child: Text(tr('Monitor Principal')),
          ),
        ],
        onChanged: (_) {},
      );
    }

    if (step.actionType == 'media.control') {
      final currentTarget = _mediaCommands.any((m) => m['id'] == step.targetId)
          ? step.targetId
          : _mediaCommands.first['id']!;
      return DropdownButtonFormField<String>(
        key: ValueKey('target_media_${step.stepId}_$currentTarget'),
        initialValue: currentTarget,
        dropdownColor: colors.surface,
        style: TextStyle(color: colors.foreground, fontSize: 13),
        decoration: InputDecoration(
          labelText: tr('Comando de Mídia'),
          labelStyle: TextStyle(color: colors.muted),
          filled: true,
          fillColor: colors.surface,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 8,
          ),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
        ),
        items: _mediaCommands.map((item) {
          return DropdownMenuItem<String>(
            value: item['id'],
            child: Text(tr(item['label']!)),
          );
        }).toList(),
        onChanged: (val) {
          if (val != null) {
            setState(() {
              _steps[index] = step.copyWith(targetId: val);
            });
          }
        },
      );
    }

    if (step.actionType == 'power.action') {
      final currentTarget = _powerCommands.any((p) => p['id'] == step.targetId)
          ? step.targetId
          : _powerCommands.first['id']!;
      return DropdownButtonFormField<String>(
        key: ValueKey('target_power_${step.stepId}_$currentTarget'),
        initialValue: currentTarget,
        dropdownColor: colors.surface,
        style: TextStyle(color: colors.foreground, fontSize: 13),
        decoration: InputDecoration(
          labelText: tr('Ação de Energia'),
          labelStyle: TextStyle(color: colors.muted),
          filled: true,
          fillColor: colors.surface,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 8,
          ),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
        ),
        items: _powerCommands.map((item) {
          return DropdownMenuItem<String>(
            value: item['id'],
            child: Text(tr(item['label']!)),
          );
        }).toList(),
        onChanged: (val) {
          if (val != null) {
            setState(() {
              _steps[index] = step.copyWith(targetId: val);
            });
          }
        },
      );
    }

    if (step.actionType == 'system.shortcut') {
      final isCommon = _commonShortcuts.contains(step.targetId);
      final currentTarget = isCommon ? step.targetId : _customShortcutValue;
      final shortcutController = _shortcutControllerFor(step);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DropdownButtonFormField<String>(
            key: ValueKey('target_shortcut_${step.stepId}_$currentTarget'),
            initialValue: currentTarget,
            dropdownColor: colors.surface,
            style: TextStyle(color: colors.foreground, fontSize: 13),
            decoration: InputDecoration(
              labelText: tr('Atalhos Predefinidos'),
              labelStyle: TextStyle(color: colors.muted),
              filled: true,
              fillColor: colors.surface,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 8,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            items: [
              ..._commonShortcuts.map((sc) {
                return DropdownMenuItem<String>(value: sc, child: Text(sc));
              }),
              DropdownMenuItem<String>(
                value: _customShortcutValue,
                child: Text(tr('Personalizado')),
              ),
            ],
            onChanged: _isSaving
                ? null
                : (val) {
                    if (val == null || val == _customShortcutValue) {
                      return;
                    }
                    _setShortcutControllerText(step.stepId, val);
                    setState(() {
                      _steps[index] = step.copyWith(targetId: val);
                    });
                  },
          ),
          const SizedBox(height: 6),
          TextFormField(
            key: ValueKey('target_shortcut_input_${step.stepId}'),
            controller: shortcutController,
            enabled: !_isSaving,
            style: TextStyle(color: colors.foreground, fontSize: 13),
            decoration: InputDecoration(
              labelText: tr(
                'Ou digite tecla/atalho personalizado (ex: Ctrl+Shift+Esc)',
              ),
              labelStyle: TextStyle(color: colors.muted, fontSize: 12),
              filled: true,
              fillColor: colors.surface,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 8,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            onChanged: (val) {
              setState(() {
                _steps[index] = step.copyWith(targetId: val.trim());
              });
            },
          ),
        ],
      );
    }

    // Caso padrão: app.launch ou app.kill
    final baseApps = _availableApps.isNotEmpty
        ? _availableApps.map((a) => a.id).toList()
        : List<String>.from(_fallbackAppIds);
    final appOptions = <String>[
      ...baseApps,
      if (step.targetId.trim().isNotEmpty && !baseApps.contains(step.targetId))
        step.targetId,
    ];
    final currentApp = appOptions.contains(step.targetId)
        ? step.targetId
        : appOptions.first;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DropdownButtonFormField<String>(
          key: ValueKey(
            'target_app_${step.stepId}_${step.actionType}_${appOptions.length}_$currentApp',
          ),
          initialValue: currentApp,
          dropdownColor: colors.surface,
          style: TextStyle(color: colors.foreground, fontSize: 13),
          decoration: InputDecoration(
            labelText: step.actionType == 'app.kill'
                ? tr('Aplicativo a Encerrar')
                : tr('Aplicativo a Iniciar'),
            labelStyle: TextStyle(color: colors.muted),
            filled: true,
            fillColor: colors.surface,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 8,
            ),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
          ),
          items: appOptions.map((target) {
            final appMatch = _availableApps
                .where((a) => a.id == target)
                .firstOrNull;
            final label = appMatch != null
                ? '${appMatch.name} ($target)'
                : target;
            return DropdownMenuItem<String>(value: target, child: Text(label));
          }).toList(),
          onChanged: _isSaving
              ? null
              : (val) {
                  if (val != null) {
                    setState(() {
                      _steps[index] = step.copyWith(targetId: val);
                    });
                  }
                },
        ),
        if (_isLoadingApps) ...[
          const SizedBox(height: 6),
          Row(
            children: [
              const SizedBox(
                width: 14,
                height: 14,
                child: AccessibleProgressIndicator.decorative(strokeWidth: 2),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  tr('Carregando aplicativos...'),
                  style: TextStyle(color: colors.muted, fontSize: 12),
                ),
              ),
            ],
          ),
        ] else if (_appsLoadError != null) ...[
          const SizedBox(height: 6),
          Row(
            children: [
              Icon(
                Icons.warning_amber_rounded,
                color: colors.warning,
                size: 16,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  tr(
                    'Não foi possível carregar os aplicativos do PC. Usando lista padrão.',
                  ),
                  style: TextStyle(color: colors.warning, fontSize: 12),
                ),
              ),
              TextButton(
                onPressed: _isSaving ? null : () => _loadApps(),
                child: Text(tr('Tentar novamente')),
              ),
            ],
          ),
        ],
      ],
    );
  }
}
