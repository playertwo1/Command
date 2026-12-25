import 'dart:async';
import 'dart:convert';

import 'package:command/core/core.dart';
import 'package:command/src/home/friendly_pc_error.dart';
import 'package:command/src/stream_deck/actions/action_picker.dart';
import 'package:command/src/stream_deck/actions/editors/action_editor.dart';
import 'package:material_ui/material_ui.dart';

/// Limite seguro de espera antes de cada passo (60 s), espelhando MultiProvider.MaxStepDelayMs.
const int maxMultiStepDelayMs = 60000;

class _StepConditionEntry {
  String type;
  String target;
  String value;
  bool negate;

  _StepConditionEntry({
    required this.type,
    this.target = '',
    this.value = '',
    this.negate = false,
  });

  Map<String, dynamic> toJson() => {
    'type': type,
    if (target.trim().isNotEmpty) 'target': target.trim(),
    if (value.trim().isNotEmpty) 'value': value.trim(),
    'negate': negate,
  };
}

class _MultiStepEntry {
  final int id;
  String type;
  Map<String, String> parameters;
  int delayMs;
  bool continueOnError;
  _StepConditionEntry? condition;

  _MultiStepEntry({
    required this.id,
    required this.type,
    required this.parameters,
    this.delayMs = 0,
    this.continueOnError = false,
    this.condition,
  });
}

/// Multi-ação: passos em sequência, cada um com uma espera antes e tolerância opcional a erro.
///
/// No botão vira o JSON [{type, parameters, delayMs, continueOnError}] que o PC executa.
class MultiActionEditor extends StatefulWidget {
  final ActionEditorArgs args;

  const MultiActionEditor({super.key, required this.args});

  @override
  State<MultiActionEditor> createState() => _MultiActionEditorState();
}

class _MultiActionEditorState extends State<MultiActionEditor> {
  List<_MultiStepEntry> _steps = [];
  int _seq = 0;
  bool _testing = false;

  @override
  void initState() {
    super.initState();
    _steps = _decode(widget.args.initial['steps']);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _emit();
    });
  }

  void _emit() => widget.args.onChanged({'steps': _encode(_steps)});

  void _update(VoidCallback change) {
    setState(change);
    _emit();
  }

  bool get _hasExecutableSteps =>
      _steps.any((s) => s.type.isNotEmpty && s.type != 'none');

  List<_MultiStepEntry> _decode(String? json) {
    if (json == null || json.isEmpty) return [];
    try {
      final list = jsonDecode(json) as List;
      final decoded = <_MultiStepEntry>[];
      for (final e in list) {
        if (e is! Map) continue;
        final type = (e['type'] as String? ?? 'none').trim();
        final rawParams = e['parameters'];
        final params = rawParams is Map
            ? rawParams.map((k, v) => MapEntry('$k', v?.toString() ?? ''))
            : <String, String>{};
        final delayMs = ((e['delayMs'] as num?)?.toInt() ?? 0).clamp(
          0,
          maxMultiStepDelayMs,
        );
        final continueOnError = e['continueOnError'] == true;
        final rawIf = e['if'];
        _StepConditionEntry? condition;
        if (rawIf is Map) {
          final condType = (rawIf['type'] as String? ?? '').trim();
          if (condType.isNotEmpty) {
            condition = _StepConditionEntry(
              type: condType,
              target: (rawIf['target'] as String? ?? '').trim(),
              value: (rawIf['value'] as String? ?? '').trim(),
              negate: rawIf['negate'] == true,
            );
          }
        }
        decoded.add(
          _MultiStepEntry(
            id: _seq++,
            type: type.isEmpty ? 'none' : type,
            parameters: params,
            delayMs: delayMs,
            continueOnError: continueOnError,
            condition: condition,
          ),
        );
      }
      return decoded;
    } catch (_) {
      return [];
    }
  }

  String _encode(List<_MultiStepEntry> steps) {
    final out = <Map<String, dynamic>>[];
    for (final s in steps) {
      if (s.type.isEmpty || s.type == 'none') continue;
      out.add({
        'type': s.type,
        'parameters': Map<String, String>.from(s.parameters),
        'delayMs': s.delayMs.clamp(0, maxMultiStepDelayMs),
        'continueOnError': s.continueOnError,
        if (s.condition != null && s.condition!.type.isNotEmpty)
          'if': s.condition!.toJson(),
      });
    }
    return jsonEncode(out);
  }

  void _moveStep(int index, int delta) {
    final target = index + delta;
    if (target < 0 || target >= _steps.length) return;
    _update(() {
      final item = _steps.removeAt(index);
      _steps.insert(target, item);
    });
  }

  /// Executa a sequência em rascunho no PC via POST /api/StreamDeck/execute.
  Future<void> _testRun() async {
    final encoded = _encode(_steps);
    final steps = jsonDecode(encoded) as List;
    if (steps.isEmpty) {
      _snack(tr('Adicione ao menos um passo para testar.'));
      return;
    }
    setState(() => _testing = true);
    try {
      final client = Injector.get<CommandClient>();
      await client.executeAction(
        DeckAction(type: 'multi', parameters: {'steps': encoded}),
      );
      if (!mounted) return;
      _snack(tr('Multi-ação executada com sucesso.'));
    } catch (e) {
      if (!mounted) return;
      _snack(
        tr('Falha ao testar multi-ação: {error}', {
          'error': friendlyPcError(e),
        }),
      );
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  /// Grava o que for digitado no PC e acrescenta os passos.
  Future<void> _record() async {
    final client = Injector.get<CommandClient>();
    try {
      await client.streamDeck.startMacroRecording();
    } catch (_) {
      _snack(
        tr('Não foi possível gravar (só funciona no configurador do PC).'),
      );
      return;
    }
    if (!mounted) return;
    final stepsJson = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const _RecordingDialog(),
    );
    if (stepsJson == null || !mounted) return;
    final recorded = _decode(stepsJson);
    if (recorded.isEmpty) {
      _snack(tr('Nenhuma tecla gravada.'));
      return;
    }
    _update(() => _steps.addAll(recorded));
    _snack(tr('{n} passo(s) gravado(s).', {'n': recorded.length}));
  }

  void _snack(String m) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  @override
  Widget build(BuildContext context) {
    final remote = widget.args.remote;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AccessibleSectionHeader.section(
          title: tr('Passos (executados em sequência):'),
          titleStyle: const TextStyle(fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 8),
        for (var index = 0; index < _steps.length; index++)
          _buildStepCard(index, _steps[index], remote),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            TextButton.icon(
              key: const Key('multi_add_step_button'),
              onPressed: () => _update(
                () => _steps.add(
                  _MultiStepEntry(id: _seq++, type: 'none', parameters: {}),
                ),
              ),
              icon: const Icon(Icons.add),
              label: Text(tr('Adicionar passo')),
            ),
            // Gravar lê o teclado do PC: só no configurador, no próprio PC.
            if (!remote)
              TextButton.icon(
                key: const Key('multi_record_button'),
                onPressed: _record,
                icon: Icon(
                  Icons.fiber_manual_record,
                  color: CommandColors.of(context).danger,
                ),
                label: Text(tr('Gravar do teclado')),
              ),
            TextButton.icon(
              key: const Key('multi_test_button'),
              onPressed: _testing || !_hasExecutableSteps ? null : _testRun,
              icon: _testing
                  ? const ExcludeSemantics(
                      child: SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  : const Icon(Icons.play_arrow),
              label: Text(tr('Testar')),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildStepCard(int index, _MultiStepEntry step, bool remote) {
    final k = step.id;
    return Card(
      key: ValueKey('multi_step_$k'),
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    tr('Passo {n}', {'n': index + 1}),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
                AccessibleIconButton(
                  key: ValueKey('multi_step_up_$k'),
                  icon: const Icon(Icons.arrow_upward),
                  tooltip: tr('Mover passo para cima'),
                  onPressed: index > 0 ? () => _moveStep(index, -1) : null,
                ),
                AccessibleIconButton(
                  key: ValueKey('multi_step_down_$k'),
                  icon: const Icon(Icons.arrow_downward),
                  tooltip: tr('Mover passo para baixo'),
                  onPressed: index < _steps.length - 1
                      ? () => _moveStep(index, 1)
                      : null,
                ),
                AccessibleIconButton(
                  key: ValueKey('multi_step_delete_$k'),
                  icon: Icon(
                    Icons.delete_outline,
                    color: CommandColors.of(context).danger,
                  ),
                  tooltip: tr('Remover passo'),
                  onPressed: () => _update(() => _steps.removeAt(index)),
                ),
              ],
            ),
            const SizedBox(height: 8),
            ActionPicker(
              key: ValueKey('multi_step_picker_$k'),
              initial: step.type == 'none'
                  ? null
                  : DeckAction(
                      type: step.type,
                      parameters: Map<String, String>.from(step.parameters),
                    ),
              onChanged: (action) {
                setState(() {
                  step.type = action?.type ?? 'none';
                  step.parameters = Map<String, String>.from(
                    action?.parameters ?? const {},
                  );
                });
                _emit();
              },
              remote: remote,
              profiles: widget.args.profiles,
              activeProfileId: widget.args.activeProfileId,
              suggestLabel: (_) {},
              suggestIcon: (_) {},
              excludeTypes: const {'multi'},
              label: tr('Ação do passo'),
            ),
            const SizedBox(height: 12),
            TextFormField(
              key: ValueKey('d$k'),
              initialValue: step.delayMs.toString(),
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: tr('Esperar antes (ms)'),
                hintText: '0–$maxMultiStepDelayMs',
                isDense: true,
                border: const OutlineInputBorder(),
              ),
              onChanged: (v) {
                final parsed = int.tryParse(v.trim()) ?? 0;
                step.delayMs = parsed.clamp(0, maxMultiStepDelayMs);
                _emit();
              },
            ),
            const SizedBox(height: 4),
            SwitchListTile(
              key: ValueKey('multi_step_continue_$k'),
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: Text(tr('Continuar em caso de erro')),
              value: step.continueOnError,
              onChanged: (v) => _update(() => step.continueOnError = v),
            ),
            const SizedBox(height: 4),
            _buildConditionEditor(k, step),
          ],
        ),
      ),
    );
  }

  static List<(String, String)> _conditionOptions() => [
    ('', tr('Sempre executar')),
    ('obs_streaming', tr('OBS está transmitindo')),
    ('obs_recording', tr('OBS está gravando')),
    ('obs_scene_is', tr('Cena do OBS é...')),
    ('discord_muted', tr('Discord está mutado')),
    ('discord_deafened', tr('Discord está ensurdecido')),
    ('app_running', tr('App está em execução')),
    ('foreground_app_is', tr('Janela em foco é...')),
    ('media_playing', tr('Mídia está tocando')),
    ('mic_muted', tr('Microfone está mutado')),
    ('app_muted', tr('App está mutado')),
    ('var_equals', tr('Variável é igual a...')),
    ('var_not_equals', tr('Variável é diferente de...')),
    ('var_gt', tr('Variável é maior que...')),
    ('var_gte', tr('Variável é maior ou igual a...')),
    ('var_lt', tr('Variável é menor que...')),
    ('var_lte', tr('Variável é menor ou igual a...')),
    ('var_truthy', tr('Variável é verdadeira')),
  ];

  static bool _isVariableCondition(String type) => type.startsWith('var_');

  static bool _isNumericVariableCondition(String type) =>
      type == 'var_gt' ||
      type == 'var_gte' ||
      type == 'var_lt' ||
      type == 'var_lte';

  static bool _needsTarget(String type) =>
      type == 'app_running' ||
      type == 'foreground_app_is' ||
      type == 'app_muted' ||
      _isVariableCondition(type);

  static bool _needsValue(String type) =>
      type == 'obs_scene_is' ||
      (_isVariableCondition(type) && type != 'var_truthy');

  Widget _buildConditionEditor(int k, _MultiStepEntry step) {
    final options = _conditionOptions();
    final currentType = step.condition?.type ?? '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DropdownButtonFormField<String>(
          key: ValueKey('multi_step_cond_type_$k'),
          initialValue: options.any((c) => c.$1 == currentType)
              ? currentType
              : '',
          isExpanded: true,
          decoration: InputDecoration(
            labelText: tr('Condição (opcional)'),
            isDense: true,
            border: const OutlineInputBorder(),
          ),
          items: [
            for (final (value, label) in options)
              DropdownMenuItem(value: value, child: Text(label)),
          ],
          onChanged: (value) {
            _update(() {
              if (value == null || value.isEmpty) {
                step.condition = null;
              } else {
                step.condition = _StepConditionEntry(
                  type: value,
                  target: step.condition?.target ?? '',
                  value: step.condition?.value ?? '',
                  negate: step.condition?.negate ?? false,
                );
              }
            });
          },
        ),
        if (step.condition != null) ...[
          if (_needsTarget(step.condition!.type)) ...[
            const SizedBox(height: 8),
            TextFormField(
              key: ValueKey(
                'multi_step_cond_target_${k}_${step.condition!.type}',
              ),
              initialValue: step.condition!.target,
              decoration: InputDecoration(
                labelText: _isVariableCondition(step.condition!.type)
                    ? tr('Nome da variável')
                    : tr('Nome do processo'),
                hintText: _isVariableCondition(step.condition!.type)
                    ? 'deaths'
                    : 'spotify.exe',
                isDense: true,
                border: const OutlineInputBorder(),
              ),
              onChanged: (v) {
                step.condition!.target = v;
                _emit();
              },
            ),
          ],
          if (_needsValue(step.condition!.type)) ...[
            const SizedBox(height: 8),
            TextFormField(
              key: ValueKey(
                'multi_step_cond_value_${k}_${step.condition!.type}',
              ),
              initialValue: step.condition!.value,
              keyboardType: _isNumericVariableCondition(step.condition!.type)
                  ? const TextInputType.numberWithOptions(
                      decimal: true,
                      signed: true,
                    )
                  : TextInputType.text,
              decoration: InputDecoration(
                labelText: _isVariableCondition(step.condition!.type)
                    ? (_isNumericVariableCondition(step.condition!.type)
                          ? tr('Valor numérico')
                          : tr('Valor esperado'))
                    : tr('Nome da cena'),
                isDense: true,
                border: const OutlineInputBorder(),
              ),
              onChanged: (v) {
                step.condition!.value = v;
                _emit();
              },
            ),
          ],
          SwitchListTile(
            key: ValueKey('multi_step_cond_negate_$k'),
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: Text(tr('Inverter condição (NÃO)')),
            value: step.condition!.negate,
            onChanged: (v) => _update(() => step.condition!.negate = v),
          ),
        ],
      ],
    );
  }
}

/// Enquanto grava: mostra quantas teclas já vieram e para no botão (ou sozinho no tempo máximo).
class _RecordingDialog extends StatefulWidget {
  const _RecordingDialog();

  @override
  State<_RecordingDialog> createState() => _RecordingDialogState();
}

class _RecordingDialogState extends State<_RecordingDialog> {
  final _client = Injector.get<CommandClient>();
  Timer? _poll;
  int _keys = 0;
  int _seconds = 0;
  int _max = 60;
  bool _stopping = false;

  @override
  void initState() {
    super.initState();
    _poll = Timer.periodic(const Duration(milliseconds: 500), (_) async {
      try {
        final s = await _client.streamDeck.getMacroStatus();
        if (!mounted) return;
        setState(() {
          _keys = s.keys;
          _seconds = s.seconds;
          _max = s.maxSeconds;
        });
        if (!s.recording) unawaited(_stop());
      } catch (_) {}
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _stop() async {
    if (_stopping) return;
    _stopping = true;
    _poll?.cancel();
    String? steps;
    try {
      final r = await _client.streamDeck.stopMacroRecording();
      steps = r.steps;
    } catch (_) {}
    if (mounted) Navigator.of(context).pop(steps);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Row(
        children: [
          Icon(
            Icons.fiber_manual_record,
            color: CommandColors.of(context).danger,
          ),
          const SizedBox(width: 8),
          Text(tr('Gravando')),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            tr(
              'Vá para o programa e digite a sequência no teclado do PC. '
              'Pausas de mais de meio segundo viram espera entre os passos.',
            ),
          ),
          const SizedBox(height: 16),
          Text(
            tr('{keys} tecla(s) · {seconds}s de {max} s', {
              'keys': _keys,
              'seconds': _seconds,
              'max': _max,
            }),
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
        ],
      ),
      actions: [
        FilledButton.icon(
          onPressed: _stop,
          icon: const Icon(Icons.stop),
          label: Text(tr('Parar')),
        ),
      ],
    );
  }
}
