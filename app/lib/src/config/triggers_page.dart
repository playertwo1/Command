import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';

import '../home/friendly_pc_error.dart';

/// Tela de gerenciamento de gatilhos do deck: executa botões salvos em eventos do PC
/// (inicialização, retorno da suspensão, abertura/fechamento de app) e horários agendados.
class TriggersPage extends StatefulWidget {
  final CommandClient? client;

  const TriggersPage({super.key, this.client});

  @override
  State<TriggersPage> createState() => _TriggersPageState();
}

class _TriggersPageState extends State<TriggersPage> {
  List<DeckTriggerData> _triggers = [];
  List<DeckProfile> _profiles = [];
  bool _isLoading = false;
  bool _isSaving = false;
  String? _testingId;
  String? _errorMessage;

  CommandClient get _client => widget.client ?? Injector.get<CommandClient>();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        _isLoading = true;
        _errorMessage = null;
      });
    }
    try {
      final results = await Future.wait<dynamic>([
        _client.getTriggers(),
        _client.getProfiles(),
      ]);
      if (!mounted) return;
      setState(() {
        _triggers = results[0] as List<DeckTriggerData>;
        _profiles = results[1] as List<DeckProfile>;
        _isLoading = false;
        _errorMessage = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _errorMessage = friendlyPcError(e);
      });
    }
  }

  Future<void> _toggleEnabled(DeckTriggerData trigger, bool enabled) async {
    setState(() => _isSaving = true);
    try {
      final updated = await _client.saveTrigger(
        trigger.copyWith(enabled: enabled),
      );
      if (!mounted) return;
      setState(() {
        _triggers = [
          for (final item in _triggers)
            if (item.id == updated.id) updated else item,
        ];
        _isSaving = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSaving = false);
      _showSnack(friendlyPcError(e));
    }
  }

  Future<void> _testTrigger(DeckTriggerData trigger) async {
    setState(() => _testingId = trigger.id);
    try {
      final result = await _client.testTrigger(trigger.id);
      if (!mounted) return;
      setState(() => _testingId = null);
      if (result.success) {
        _showSnack(tr('Gatilho executado com sucesso.'));
      } else {
        _showSnack(
          result.errorMessage ?? tr('Não foi possível executar o gatilho.'),
        );
      }
    } on DioException catch (e) {
      if (!mounted) return;
      setState(() => _testingId = null);
      final data = e.response?.data;
      final serverMessage =
          data is Map ? (data['error'] ?? data['errorMessage'])?.toString() : null;
      _showSnack(
        (serverMessage != null && serverMessage.isNotEmpty)
            ? serverMessage
            : friendlyPcError(e),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _testingId = null);
      _showSnack(friendlyPcError(e));
    }
  }

  Future<void> _confirmAndDelete(DeckTriggerData trigger) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Excluir gatilho')),
        content: Text(
          tr('Deseja excluir este gatilho? O botão salvo no Deck não será removido.'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(tr('Cancelar')),
          ),
          FilledButton(
            key: const Key('btn_confirm_delete_trigger'),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(tr('Excluir')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _isSaving = true);
    try {
      await _client.deleteTrigger(trigger.id);
      if (!mounted) return;
      setState(() {
        _triggers = _triggers.where((t) => t.id != trigger.id).toList();
        _isSaving = false;
      });
      _showSnack(tr('Gatilho excluído.'));
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSaving = false);
      _showSnack(friendlyPcError(e));
    }
  }

  Future<void> _openEditor([DeckTriggerData? existing]) async {
    final result = await showDialog<DeckTriggerData>(
      context: context,
      builder: (_) => _TriggerEditorDialog(
        existing: existing,
        profiles: _profiles,
      ),
    );
    if (result == null || !mounted) return;

    setState(() => _isSaving = true);
    try {
      final saved = await _client.saveTrigger(result);
      if (!mounted) return;
      setState(() {
        final exists = _triggers.any((t) => t.id == saved.id);
        _triggers = exists
            ? [
                for (final item in _triggers)
                  if (item.id == saved.id) saved else item,
              ]
            : [..._triggers, saved];
        _isSaving = false;
      });
      _showSnack(tr('Gatilho salvo.'));
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSaving = false);
      _showSnack(friendlyPcError(e));
    }
  }

  void _showSnack(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  String _describeEvent(DeckTriggerData t) {
    switch (t.event) {
      case 'startup':
        return tr('Ao iniciar o Command');
      case 'resume':
        return tr('Ao sair da suspensão');
      case 'app_start':
        final proc = t.parameters['process'] ?? '';
        return proc.isEmpty
            ? tr('Ao abrir aplicativo')
            : '${tr('Ao abrir aplicativo')}: $proc';
      case 'app_exit':
        final proc = t.parameters['process'] ?? '';
        return proc.isEmpty
            ? tr('Ao fechar aplicativo')
            : '${tr('Ao fechar aplicativo')}: $proc';
      case 'schedule':
        final time = t.parameters['time'] ?? '';
        final days = t.parameters['days'] ?? '';
        if (days.isNotEmpty) {
          return '${tr('Agendamento')}: $time ($days)';
        }
        return '${tr('Agendamento')}: $time';
      default:
        return t.event;
    }
  }

  String _describeTarget(DeckTriggerData t) {
    DeckProfile? profile;
    for (final p in _profiles) {
      if (p.id == t.profileId) {
        profile = p;
        break;
      }
    }
    DeckButton? button;
    if (profile != null) {
      for (final b in profile.buttons) {
        if (b.id == t.buttonId) {
          button = b;
          break;
        }
      }
    }
    final profileName = profile?.name ?? t.profileId;
    final buttonLabel = (button?.label != null && button!.label!.trim().isNotEmpty)
        ? button.label!.trim()
        : t.buttonId;
    return '$profileName / $buttonLabel';
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final colors = CommandColors.of(context);

    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Gatilhos do Deck')),
        actions: [
          IconButton(
            key: const Key('btn_refresh_triggers'),
            tooltip: tr('Atualizar gatilhos'),
            onPressed: _isLoading ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton.icon(
              key: const Key('btn_new_trigger'),
              onPressed: _isSaving ? null : () => _openEditor(),
              icon: const Icon(Icons.add),
              label: Text(tr('Novo gatilho')),
            ),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Column(
            children: [
              if (_isLoading || _isSaving)
                LinearProgressIndicator(
                  key: const Key('triggers_loading_indicator'),
                  color: scheme.primary,
                ),
              if (_errorMessage != null)
                Container(
                  key: const Key('triggers_error_banner'),
                  width: double.infinity,
                  margin: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: colors.danger.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: colors.danger.withValues(alpha: 0.4),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            Icons.wifi_off,
                            color: colors.danger,
                            size: 20,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              _errorMessage!,
                              style: TextStyle(
                                color: colors.danger,
                                fontSize: 13,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton.icon(
                          key: const Key('btn_retry_triggers'),
                          onPressed: _isLoading ? null : _load,
                          icon: const Icon(Icons.refresh, size: 16),
                          label: Text(tr('Tentar novamente')),
                        ),
                      ),
                    ],
                  ),
                ),
              Expanded(
                child: _triggers.isEmpty && !_isLoading
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.bolt_outlined,
                                size: 48,
                                color: scheme.onSurfaceVariant,
                              ),
                              const SizedBox(height: 12),
                              Text(
                                tr('Nenhum gatilho configurado'),
                                style: Theme.of(context).textTheme.titleMedium,
                                textAlign: TextAlign.center,
                              ),
                              const SizedBox(height: 8),
                              Text(
                                tr('Crie gatilhos para executar botões salvos automaticamente ao abrir apps, acordar o PC ou em horários definidos.'),
                                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                                      color: scheme.onSurfaceVariant,
                                    ),
                                textAlign: TextAlign.center,
                              ),
                            ],
                          ),
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 88),
                        itemCount: _triggers.length,
                        itemBuilder: (context, index) {
                          final trigger = _triggers[index];
                          final isTesting = _testingId == trigger.id;
                          return Card(
                            key: Key('trigger_card_${trigger.id}'),
                            margin: const EdgeInsets.only(bottom: 10),
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  LabeledSwitchRow(
                                    switchKey: Key('trigger_switch_${trigger.id}'),
                                    label: trigger.name.trim().isNotEmpty
                                        ? trigger.name
                                        : trigger.event,
                                    labelStyle:
                                        Theme.of(context).textTheme.titleSmall,
                                    value: trigger.enabled,
                                    onChanged: _isSaving
                                        ? null
                                        : (v) => _toggleEnabled(trigger, v),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    _describeEvent(trigger),
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodyMedium
                                        ?.copyWith(
                                          color: scheme.onSurfaceVariant,
                                        ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '${tr('Botão alvo')}: ${_describeTarget(trigger)}',
                                    style: Theme.of(context).textTheme.bodySmall,
                                  ),
                                  if (trigger.condition != null &&
                                      trigger.condition!.type.isNotEmpty) ...[
                                    const SizedBox(height: 2),
                                    Text(
                                      '${tr('Condição')}: ${trigger.condition!.negate ? 'NOT ' : ''}${trigger.condition!.type}',
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall
                                          ?.copyWith(
                                            color: scheme.onSurfaceVariant,
                                          ),
                                    ),
                                  ],
                                  const SizedBox(height: 8),
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.end,
                                    children: [
                                      IconButton(
                                        key: Key('trigger_test_${trigger.id}'),
                                        tooltip: tr('Testar gatilho'),
                                        onPressed: isTesting
                                            ? null
                                            : () => _testTrigger(trigger),
                                        icon: isTesting
                                            ? const SizedBox(
                                                width: 18,
                                                height: 18,
                                                child:
                                                    CircularProgressIndicator(
                                                  strokeWidth: 2,
                                                ),
                                              )
                                            : const Icon(
                                                Icons.play_arrow_outlined,
                                              ),
                                      ),
                                      IconButton(
                                        key: Key('trigger_edit_${trigger.id}'),
                                        tooltip: tr('Editar gatilho'),
                                        onPressed: _isSaving
                                            ? null
                                            : () => _openEditor(trigger),
                                        icon: const Icon(Icons.edit_outlined),
                                      ),
                                      IconButton(
                                        key: Key('trigger_delete_${trigger.id}'),
                                        tooltip: tr('Excluir gatilho'),
                                        onPressed: _isSaving
                                            ? null
                                            : () => _confirmAndDelete(trigger),
                                        icon: const Icon(Icons.delete_outline),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TriggerEditorDialog extends StatefulWidget {
  final DeckTriggerData? existing;
  final List<DeckProfile> profiles;

  const _TriggerEditorDialog({
    required this.existing,
    required this.profiles,
  });

  @override
  State<_TriggerEditorDialog> createState() => _TriggerEditorDialogState();
}

class _TriggerEditorDialogState extends State<_TriggerEditorDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late final TextEditingController _processController;
  late final TextEditingController _timeController;
  late final TextEditingController _daysController;
  late final TextEditingController _cooldownController;
  late final TextEditingController _condTargetController;
  late final TextEditingController _condValueController;

  late String _event;
  late String _profileId;
  late String _buttonId;
  late String _gesture;
  late bool _enabled;
  late String _conditionType;
  late bool _conditionNegate;

  static const _eventValues = [
    'startup',
    'resume',
    'app_start',
    'app_exit',
    'schedule',
  ];

  static const _gestureValues = [
    'tap',
    'longPress',
    'doubleTap',
  ];

  static const _conditionValues = [
    '',
    'obs_streaming',
    'obs_recording',
    'discord_mute',
    'discord_deaf',
    'toggle_on',
    'app_focused',
    'app_running',
    'app_muted',
    'time_between',
    'weekday',
  ];

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _nameController = TextEditingController(text: e?.name ?? '');
    _processController = TextEditingController(
      text: e?.parameters['process'] ?? '',
    );
    _timeController = TextEditingController(
      text: e?.parameters['time'] ?? '09:00',
    );
    _daysController = TextEditingController(
      text: e?.parameters['days'] ?? '',
    );
    _cooldownController = TextEditingController(
      text: (e?.cooldownSeconds ?? 0).toString(),
    );
    _condTargetController = TextEditingController(
      text: e?.condition?.target ?? '',
    );
    _condValueController = TextEditingController(
      text: e?.condition?.value ?? '',
    );

    _event = _eventValues.contains(e?.event) ? e!.event : 'app_start';
    _enabled = e?.enabled ?? true;
    _gesture = _gestureValues.contains(e?.gesture) ? e!.gesture : 'tap';
    _conditionType = _conditionValues.contains(e?.condition?.type ?? '')
        ? (e?.condition?.type ?? '')
        : '';
    _conditionNegate = e?.condition?.negate ?? false;

    final initialProfile = _resolveInitialProfile(e?.profileId);
    _profileId = initialProfile?.id ?? (e?.profileId ?? '');
    final initialButton = _resolveInitialButton(initialProfile, e?.buttonId);
    _buttonId = initialButton?.id ?? (e?.buttonId ?? '');
  }

  DeckProfile? _resolveInitialProfile(String? desiredId) {
    if (widget.profiles.isEmpty) return null;
    if (desiredId != null && desiredId.isNotEmpty) {
      for (final p in widget.profiles) {
        if (p.id == desiredId) return p;
      }
    }
    return widget.profiles.first;
  }

  DeckButton? _resolveInitialButton(DeckProfile? profile, String? desiredId) {
    if (profile == null || profile.buttons.isEmpty) return null;
    if (desiredId != null && desiredId.isNotEmpty) {
      for (final b in profile.buttons) {
        if (b.id == desiredId) return b;
      }
    }
    return profile.buttons.first;
  }

  DeckProfile? get _selectedProfile {
    for (final p in widget.profiles) {
      if (p.id == _profileId) return p;
    }
    return null;
  }

  List<DeckButton> get _availableButtons => _selectedProfile?.buttons ?? const [];

  @override
  void dispose() {
    _nameController.dispose();
    _processController.dispose();
    _timeController.dispose();
    _daysController.dispose();
    _cooldownController.dispose();
    _condTargetController.dispose();
    _condValueController.dispose();
    super.dispose();
  }

  String _eventLabel(String value) => switch (value) {
        'startup' => tr('Ao iniciar o Command'),
        'resume' => tr('Ao sair da suspensão'),
        'app_start' => tr('Ao abrir aplicativo'),
        'app_exit' => tr('Ao fechar aplicativo'),
        'schedule' => tr('Agendamento'),
        _ => value,
      };

  String _gestureLabel(String value) => switch (value) {
        'longPress' => tr('Toque longo'),
        'doubleTap' => tr('Toque duplo'),
        _ => tr('Toque'),
      };

  String _conditionLabel(String value) => switch (value) {
        '' => tr('Sem condição'),
        'obs_streaming' => tr('OBS transmitindo'),
        'obs_recording' => tr('OBS gravando'),
        'discord_mute' => tr('Discord mutado'),
        'discord_deaf' => tr('Discord ensurdecido'),
        'toggle_on' => tr('Botão alternador ligado'),
        'app_focused' => tr('Aplicativo em foco'),
        'app_running' => tr('Aplicativo em execução'),
        'app_muted' => tr('App está mutado'),
        'time_between' => tr('Horário entre'),
        'weekday' => tr('Dia da semana'),
        _ => value,
      };

  bool _conditionNeedsTarget(String type) =>
      type == 'app_running' ||
      type == 'app_focused' ||
      type == 'app_muted' ||
      type == 'toggle_on';

  bool _conditionNeedsValue(String type) =>
      type == 'time_between' || type == 'weekday';

  void _submit() {
    if (!_formKey.currentState!.validate()) return;
    if (_profileId.isEmpty || _buttonId.isEmpty) return;

    final params = <String, String>{};
    if (_event == 'app_start' || _event == 'app_exit') {
      params['process'] = _processController.text.trim();
    } else if (_event == 'schedule') {
      params['time'] = _timeController.text.trim();
      final days = _daysController.text.trim();
      if (days.isNotEmpty) {
        params['days'] = days;
      }
    }

    TriggerConditionData? condition;
    if (_conditionType.isNotEmpty) {
      condition = TriggerConditionData(
        type: _conditionType,
        target: _conditionNeedsTarget(_conditionType)
            ? _condTargetController.text.trim()
            : null,
        value: _conditionNeedsValue(_conditionType)
            ? _condValueController.text.trim()
            : null,
        negate: _conditionNegate,
      );
    }

    final cooldown = int.tryParse(_cooldownController.text.trim()) ?? 0;

    final trigger = DeckTriggerData(
      id: widget.existing?.id ?? '',
      name: _nameController.text.trim(),
      enabled: _enabled,
      event: _event,
      parameters: params,
      condition: condition,
      cooldownSeconds: cooldown < 0 ? 0 : cooldown,
      profileId: _profileId,
      buttonId: _buttonId,
      gesture: _gesture,
    );

    Navigator.of(context).pop(trigger);
  }

  @override
  Widget build(BuildContext context) {
    final buttons = _availableButtons;
    final hasValidProfile = widget.profiles.any((p) => p.id == _profileId);
    final hasValidButton = buttons.any((b) => b.id == _buttonId);

    return AlertDialog(
      title: Text(
        widget.existing == null ? tr('Novo gatilho') : tr('Editar gatilho'),
      ),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextFormField(
                  key: const Key('trigger_field_name'),
                  controller: _nameController,
                  decoration: InputDecoration(
                    labelText: tr('Nome do gatilho'),
                    border: const OutlineInputBorder(),
                    isDense: true,
                  ),
                  validator: (v) => (v == null || v.trim().isEmpty)
                      ? tr('Informe um nome para o gatilho.')
                      : null,
                ),
                const SizedBox(height: 12),
                LabeledDropdownFormField<String>(
                  fieldKey: const Key('trigger_field_event'),
                  initialValue: _event,
                  labelText: tr('Evento'),
                  isExpanded: true,
                  decoration: const InputDecoration(
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  items: [
                    for (final ev in _eventValues)
                      DropdownMenuItem(value: ev, child: Text(_eventLabel(ev))),
                  ],
                  onChanged: (v) {
                    if (v == null) return;
                    setState(() => _event = v);
                  },
                ),
                if (_event == 'app_start' || _event == 'app_exit') ...[
                  const SizedBox(height: 12),
                  TextFormField(
                    key: const Key('trigger_field_process'),
                    controller: _processController,
                    decoration: InputDecoration(
                      labelText: tr('Nome do processo'),
                      hintText: 'obs64.exe',
                      border: const OutlineInputBorder(),
                      isDense: true,
                    ),
                    validator: (v) => (v == null || v.trim().isEmpty)
                        ? tr('Informe o nome do processo.')
                        : null,
                  ),
                ],
                if (_event == 'schedule') ...[
                  const SizedBox(height: 12),
                  TextFormField(
                    key: const Key('trigger_field_time'),
                    controller: _timeController,
                    decoration: InputDecoration(
                      labelText: tr('Horário (HH:mm)'),
                      hintText: '08:30',
                      border: const OutlineInputBorder(),
                      isDense: true,
                    ),
                    validator: (v) {
                      final value = (v ?? '').trim();
                      if (!RegExp(r'^\d{1,2}:\d{2}$').hasMatch(value)) {
                        return tr('Informe um horário válido no formato HH:mm.');
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    key: const Key('trigger_field_days'),
                    controller: _daysController,
                    decoration: InputDecoration(
                      labelText: tr('Dias da semana (opcional)'),
                      hintText: 'mon,tue,wed,thu,fri',
                      border: const OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                if (widget.profiles.isNotEmpty)
                  LabeledDropdownFormField<String>(
                    fieldKey: const Key('trigger_field_profile'),
                    initialValue: hasValidProfile
                        ? _profileId
                        : widget.profiles.first.id,
                    labelText: tr('Perfil'),
                    isExpanded: true,
                    decoration: const InputDecoration(
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    items: [
                      for (final p in widget.profiles)
                        DropdownMenuItem(value: p.id, child: Text(p.name)),
                    ],
                    onChanged: (v) {
                      if (v == null) return;
                      setState(() {
                        _profileId = v;
                        final nextButtons = _availableButtons;
                        _buttonId =
                            nextButtons.isNotEmpty ? nextButtons.first.id : '';
                      });
                    },
                  )
                else
                  Text(
                    tr('Nenhum perfil disponível no PC.'),
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                const SizedBox(height: 12),
                if (buttons.isNotEmpty)
                  LabeledDropdownFormField<String>(
                    fieldKey: ValueKey('trigger_field_button_$_profileId'),
                    initialValue:
                        hasValidButton ? _buttonId : buttons.first.id,
                    labelText: tr('Botão alvo'),
                    isExpanded: true,
                    decoration: const InputDecoration(
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    items: [
                      for (final b in buttons)
                        DropdownMenuItem(
                          value: b.id,
                          child: Text(
                            (b.label != null && b.label!.trim().isNotEmpty)
                                ? b.label!.trim()
                                : b.id,
                          ),
                        ),
                    ],
                    onChanged: (v) {
                      if (v == null) return;
                      setState(() => _buttonId = v);
                    },
                  )
                else
                  Text(
                    tr('Este perfil não possui botões salvos.'),
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                const SizedBox(height: 12),
                LabeledDropdownFormField<String>(
                  fieldKey: const Key('trigger_field_gesture'),
                  initialValue: _gesture,
                  labelText: tr('Gesto'),
                  isExpanded: true,
                  decoration: const InputDecoration(
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  items: [
                    for (final g in _gestureValues)
                      DropdownMenuItem(value: g, child: Text(_gestureLabel(g))),
                  ],
                  onChanged: (v) {
                    if (v == null) return;
                    setState(() => _gesture = v);
                  },
                ),
                const SizedBox(height: 12),
                TextFormField(
                  key: const Key('trigger_field_cooldown'),
                  controller: _cooldownController,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: tr('Intervalo mínimo (segundos)'),
                    border: const OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 12),
                LabeledDropdownFormField<String>(
                  fieldKey: const Key('trigger_field_condition_type'),
                  initialValue: _conditionType,
                  labelText: tr('Condição (opcional)'),
                  isExpanded: true,
                  decoration: const InputDecoration(
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  items: [
                    for (final c in _conditionValues)
                      DropdownMenuItem(
                        value: c,
                        child: Text(_conditionLabel(c)),
                      ),
                  ],
                  onChanged: (v) {
                    if (v == null) return;
                    setState(() => _conditionType = v);
                  },
                ),
                if (_conditionType.isNotEmpty) ...[
                  if (_conditionNeedsTarget(_conditionType)) ...[
                    const SizedBox(height: 12),
                    TextFormField(
                      key: const Key('trigger_field_condition_target'),
                      controller: _condTargetController,
                      decoration: InputDecoration(
                        labelText: tr('Alvo da condição'),
                        border: const OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ],
                  if (_conditionNeedsValue(_conditionType)) ...[
                    const SizedBox(height: 12),
                    TextFormField(
                      key: const Key('trigger_field_condition_value'),
                      controller: _condValueController,
                      decoration: InputDecoration(
                        labelText: tr('Valor da condição'),
                        hintText: _conditionType == 'time_between'
                            ? '09:00-18:00'
                            : 'mon,tue,wed,thu,fri',
                        border: const OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ],
                  SwitchListTile(
                    key: const Key('trigger_field_condition_negate'),
                    contentPadding: EdgeInsets.zero,
                    title: Text(tr('Inverter condição (NÃO)')),
                    value: _conditionNegate,
                    onChanged: (v) => setState(() => _conditionNegate = v),
                  ),
                ],
                SwitchListTile(
                  key: const Key('trigger_field_enabled'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(tr('Gatilho ativo')),
                  value: _enabled,
                  onChanged: (v) => setState(() => _enabled = v),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(tr('Cancelar')),
        ),
        FilledButton(
          key: const Key('btn_save_trigger'),
          onPressed: (_profileId.isEmpty || _buttonId.isEmpty) ? null : _submit,
          child: Text(tr('Salvar')),
        ),
      ],
    );
  }
}
