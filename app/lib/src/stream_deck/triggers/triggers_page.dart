import 'package:command/core/core.dart';
import 'package:command/src/home/friendly_pc_error.dart';
import 'package:material_ui/material_ui.dart';

/// Page for managing automated Stream Deck button triggers (`startup`,
/// `resume`, `app_start`, `app_exit`, `schedule`).
class TriggersPage extends StatefulWidget {
  final CommandClient? client;
  final List<DeckProfile>? initialProfiles;

  const TriggersPage({super.key, this.client, this.initialProfiles});

  @override
  State<TriggersPage> createState() => _TriggersPageState();
}

class _TriggersPageState extends State<TriggersPage> {
  CommandClient get _client => widget.client ?? Injector.get<CommandClient>();

  List<DeckTrigger> _triggers = const [];
  List<DeckProfile> _profiles = const [];
  bool _loading = true;
  String? _error;
  final Set<String> _testingIds = <String>{};

  @override
  void initState() {
    super.initState();
    _profiles = widget.initialProfiles ?? const [];
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final results = await Future.wait<dynamic>([
        _client.triggers.list(),
        if (_profiles.isEmpty)
          _client.getProfiles()
        else
          Future.value(_profiles),
      ]);
      if (!mounted) return;
      setState(() {
        _triggers = results[0] as List<DeckTrigger>;
        _profiles = results[1] as List<DeckProfile>;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = friendlyPcError(e);
        _loading = false;
      });
    }
  }

  Future<void> _refreshTriggersSilently() async {
    try {
      final list = await _client.triggers.list();
      if (!mounted) return;
      setState(() => _triggers = list);
    } catch (_) {
      // Keep current list on silent refresh failure.
    }
  }

  String _buttonLabel(String buttonId) {
    for (final profile in _profiles) {
      for (final button in profile.buttons) {
        if (button.id == buttonId) {
          final label = button.label?.trim();
          return '${profile.name} › ${(label != null && label.isNotEmpty) ? label : button.id}';
        }
      }
    }
    return buttonId;
  }

  String _eventLabel(String eventType) => switch (eventType) {
    'startup' => tr('Ao iniciar o PC'),
    'resume' => tr('Ao retornar da suspensão'),
    'app_start' => tr('Ao abrir aplicativo'),
    'app_exit' => tr('Ao fechar aplicativo'),
    'schedule' => tr('Horário agendado'),
    'hotkey' => tr('Atalho global do teclado'),
    _ => eventType,
  };

  Future<void> _toggleEnabled(DeckTrigger trigger, bool value) async {
    try {
      final updated = await _client.triggers.setEnabled(trigger.id, value);
      if (!mounted) return;
      setState(() {
        _triggers = _triggers
            .map((t) => t.id == updated.id ? updated : t)
            .toList();
      });
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('Não foi possível atualizar o gatilho.'))),
      );
    }
  }

  Future<void> _testTrigger(DeckTrigger trigger) async {
    if (_testingIds.contains(trigger.id)) return;
    setState(() => _testingIds.add(trigger.id));
    try {
      final result = await _client.triggers.test(trigger.id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            result.success
                ? tr('Gatilho executado com sucesso.')
                : result.message,
          ),
        ),
      );
      await _refreshTriggersSilently();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('Não foi possível testar o gatilho.'))),
      );
    } finally {
      if (mounted) {
        setState(() => _testingIds.remove(trigger.id));
      }
    }
  }

  Future<void> _deleteTrigger(DeckTrigger trigger) async {
    final scheme = Theme.of(context).colorScheme;
    final colors = CommandColors.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Excluir gatilho')),
        content: Text(
          tr('Deseja excluir o gatilho "{name}"?', {'name': trigger.name}),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(tr('Cancelar')),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: colors.danger,
              foregroundColor: colors.onDanger,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(tr('Excluir')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await _client.triggers.delete(trigger.id);
      if (!mounted) return;
      setState(() {
        _triggers = _triggers.where((t) => t.id != trigger.id).toList();
      });
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: scheme.errorContainer,
          content: Text(
            tr('Não foi possível excluir o gatilho.'),
            style: TextStyle(color: scheme.onErrorContainer),
          ),
        ),
      );
    }
  }

  Future<void> _openEditor([DeckTrigger? existing]) async {
    final allButtons = <({DeckProfile profile, DeckButton button})>[];
    for (final profile in _profiles) {
      for (final button in profile.buttons) {
        if (button.action != null) {
          allButtons.add((profile: profile, button: button));
        }
      }
    }
    if (allButtons.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr(
              'Crie pelo menos um botão no Stream Deck antes de criar gatilhos.',
            ),
          ),
        ),
      );
      return;
    }

    Future<DeckTrigger> submit(DeckTrigger draft) async {
      if (existing == null) {
        return _client.triggers.create(draft);
      }
      return _client.triggers.update(existing.id, draft);
    }

    final isCompact = MediaQuery.sizeOf(context).width < 600;
    final DeckTrigger? saved;
    if (isCompact) {
      saved = await showModalBottomSheet<DeckTrigger>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (ctx) => TriggerEditorSheet(
          existing: existing,
          allButtons: allButtons,
          onSubmit: submit,
        ),
      );
    } else {
      saved = await showDialog<DeckTrigger>(
        context: context,
        builder: (ctx) => Dialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480, maxHeight: 680),
            child: TriggerEditorSheet(
              existing: existing,
              allButtons: allButtons,
              onSubmit: submit,
              inDialog: true,
            ),
          ),
        ),
      );
    }

    if (saved == null || !mounted) return;
    await _refreshTriggersSilently();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Gatilhos do Deck')),
        actions: [
          AccessibleIconButton(
            icon: const Icon(Icons.refresh),
            tooltip: tr('Atualizar'),
            onPressed: _load,
          ),
          AccessibleIconButton(
            key: const ValueKey('triggers_add_button'),
            icon: const Icon(Icons.add),
            tooltip: tr('Novo gatilho'),
            onPressed: () => _openEditor(),
          ),
        ],
      ),
      body: _loading
          ? SectionStateView(
              kind: SectionStateKind.loading,
              title: tr('Carregando...'),
            )
          : _error != null
          ? SectionStateView(
              kind: SectionStateKind.error,
              title: tr('Não foi possível carregar os gatilhos.'),
              message: _error,
              actionLabel: tr('Tentar novamente'),
              onAction: _load,
            )
          : _triggers.isEmpty
          ? SectionStateView(
              kind: SectionStateKind.empty,
              title: tr('Nenhum gatilho configurado'),
              message: tr(
                'Execute botões salvos automaticamente ao iniciar o PC, abrir apps ou em horários agendados.',
              ),
              actionLabel: tr('Novo gatilho'),
              onAction: () => _openEditor(),
            )
          : ListView.separated(
              padding: const EdgeInsets.all(16),
              itemCount: _triggers.length,
              separatorBuilder: (_, __) => const SizedBox(height: 8),
              itemBuilder: (context, index) {
                final t = _triggers[index];
                final isTesting = _testingIds.contains(t.id);
                final triggerTitle = t.name.trim().isNotEmpty
                    ? t.name
                    : _eventLabel(t.eventType);
                final detailParts = <String>[
                  _eventLabel(t.eventType),
                  if (t.targetApp != null && t.targetApp!.isNotEmpty)
                    t.targetApp!,
                  if (t.scheduleTime != null && t.scheduleTime!.isNotEmpty)
                    t.scheduleTime!,
                  if (t.hotkey != null && t.hotkey!.isNotEmpty) t.hotkey!,
                  _buttonLabel(t.buttonId),
                ];
                return Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        LabeledSwitchRow(
                          label: triggerTitle,
                          labelStyle: Theme.of(context).textTheme.titleMedium,
                          value: t.enabled,
                          onChanged: (v) => _toggleEnabled(t, v),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          detailParts.join(' • '),
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: scheme.onSurfaceVariant),
                        ),
                        const SizedBox(height: 8),
                        Align(
                          alignment: Alignment.centerRight,
                          child: Wrap(
                            alignment: WrapAlignment.end,
                            spacing: 4,
                            runSpacing: 4,
                            children: [
                              TextButton.icon(
                                key: ValueKey('trigger_test_${t.id}'),
                                onPressed: isTesting
                                    ? null
                                    : () => _testTrigger(t),
                                icon: isTesting
                                    ? SizedBox(
                                        width: 16,
                                        height: 16,
                                        child: AccessibleProgressIndicator(
                                          strokeWidth: 2,
                                          semanticsLabel: tr('Testando...'),
                                        ),
                                      )
                                    : const Icon(Icons.play_arrow, size: 18),
                                label: Text(
                                  tr('Testar'),
                                  semanticsLabel: tr('Testar gatilho {name}', {
                                    'name': triggerTitle,
                                  }),
                                ),
                              ),
                              TextButton.icon(
                                key: ValueKey('trigger_edit_${t.id}'),
                                onPressed: () => _openEditor(t),
                                icon: const Icon(Icons.edit, size: 18),
                                label: Text(
                                  tr('Editar'),
                                  semanticsLabel: tr('Editar gatilho {name}', {
                                    'name': triggerTitle,
                                  }),
                                ),
                              ),
                              TextButton.icon(
                                key: ValueKey('trigger_delete_${t.id}'),
                                onPressed: () => _deleteTrigger(t),
                                icon: Icon(
                                  Icons.delete_outline,
                                  size: 18,
                                  color: CommandColors.of(context).danger,
                                ),
                                label: Text(
                                  tr('Excluir'),
                                  semanticsLabel: tr('Excluir gatilho {name}', {
                                    'name': triggerTitle,
                                  }),
                                  style: TextStyle(
                                    color: CommandColors.of(context).danger,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
    );
  }
}

/// Validated bottom-sheet / dialog editor for creating and editing [DeckTrigger]s.
class TriggerEditorSheet extends StatefulWidget {
  const TriggerEditorSheet({
    super.key,
    required this.allButtons,
    required this.onSubmit,
    this.existing,
    this.inDialog = false,
  });

  final DeckTrigger? existing;
  final List<({DeckProfile profile, DeckButton button})> allButtons;
  final Future<DeckTrigger> Function(DeckTrigger trigger) onSubmit;
  final bool inDialog;

  @override
  State<TriggerEditorSheet> createState() => _TriggerEditorSheetState();
}

class _TriggerEditorSheetState extends State<TriggerEditorSheet> {
  static const List<({String token, String label})> _weekdayOptions = [
    (token: 'sun', label: 'Dom'),
    (token: 'mon', label: 'Seg'),
    (token: 'tue', label: 'Ter'),
    (token: 'wed', label: 'Qua'),
    (token: 'thu', label: 'Qui'),
    (token: 'fri', label: 'Sex'),
    (token: 'sat', label: 'Sab'),
  ];

  static final RegExp _timePattern = RegExp(r'^([01]\d|2[0-3]):[0-5]\d$');

  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameCtrl;
  late final TextEditingController _appCtrl;
  late final TextEditingController _timeCtrl;
  late final TextEditingController _hotkeyCtrl;
  late String _eventType;
  late String _buttonId;
  late bool _enabled;
  late final Set<String> _selectedWeekdays;

  bool _saving = false;
  String? _submitError;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _nameCtrl = TextEditingController(text: existing?.name ?? '');
    _appCtrl = TextEditingController(text: existing?.targetApp ?? '');
    _timeCtrl = TextEditingController(text: existing?.scheduleTime ?? '09:00');
    _hotkeyCtrl = TextEditingController(
      text: existing?.hotkey ?? 'Ctrl+Alt+F8',
    );
    _eventType = existing?.eventType ?? 'startup';
    final existingButtonId = existing?.buttonId;
    _buttonId =
        (existingButtonId != null &&
            widget.allButtons.any((e) => e.button.id == existingButtonId))
        ? existingButtonId
        : widget.allButtons.first.button.id;
    _enabled = existing?.enabled ?? true;
    _selectedWeekdays = _parseWeekdays(existing?.weekdays);
  }

  static Set<String> _parseWeekdays(String? raw) {
    if (raw == null || raw.trim().isEmpty) return <String>{};
    const aliases = <String, String>{
      'sun': 'sun',
      'sunday': 'sun',
      'dom': 'sun',
      '0': 'sun',
      'mon': 'mon',
      'monday': 'mon',
      'seg': 'mon',
      '1': 'mon',
      'tue': 'tue',
      'tuesday': 'tue',
      'ter': 'tue',
      '2': 'tue',
      'wed': 'wed',
      'wednesday': 'wed',
      'qua': 'wed',
      '3': 'wed',
      'thu': 'thu',
      'thursday': 'thu',
      'qui': 'thu',
      '4': 'thu',
      'fri': 'fri',
      'friday': 'fri',
      'sex': 'fri',
      '5': 'fri',
      'sat': 'sat',
      'saturday': 'sat',
      'sab': 'sat',
      'sáb': 'sat',
      '6': 'sat',
    };
    final result = <String>{};
    for (final part in raw.split(',')) {
      final normalized = aliases[part.trim().toLowerCase()];
      if (normalized != null) {
        result.add(normalized);
      }
    }
    return result;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _appCtrl.dispose();
    _timeCtrl.dispose();
    _hotkeyCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickTime() async {
    TimeOfDay initial = const TimeOfDay(hour: 9, minute: 0);
    final raw = _timeCtrl.text.trim();
    if (_timePattern.hasMatch(raw)) {
      final parts = raw.split(':');
      initial = TimeOfDay(
        hour: int.parse(parts[0]),
        minute: int.parse(parts[1]),
      );
    }
    final picked = await showTimePicker(context: context, initialTime: initial);
    if (picked == null || !mounted) return;
    final hh = picked.hour.toString().padLeft(2, '0');
    final mm = picked.minute.toString().padLeft(2, '0');
    setState(() {
      _timeCtrl.text = '$hh:$mm';
    });
  }

  String _extractErrorMessage(Object error) {
    if (error is DioException) {
      final data = error.response?.data;
      if (data is Map) {
        for (final key in const ['error', 'message', 'detail', 'title']) {
          final v = data[key];
          if (v is String && v.trim().isNotEmpty) {
            return v.trim();
          }
        }
      } else if (data is String && data.trim().isNotEmpty) {
        return data.trim();
      }
    }
    return friendlyPcError(error);
  }

  Future<void> _submit() async {
    if (_saving) return;
    if (_formKey.currentState != null && !_formKey.currentState!.validate()) {
      return;
    }

    final match = widget.allButtons.firstWhere(
      (e) => e.button.id == _buttonId,
      orElse: () => widget.allButtons.first,
    );
    final orderedWeekdays = _weekdayOptions
        .where((o) => _selectedWeekdays.contains(o.token))
        .map((o) => o.token)
        .join(',');

    final draft = DeckTrigger(
      id: widget.existing?.id ?? '',
      name: _nameCtrl.text.trim(),
      enabled: _enabled,
      eventType: _eventType,
      buttonId: _buttonId,
      profileId: match.profile.id,
      targetApp: (_eventType == 'app_start' || _eventType == 'app_exit')
          ? _appCtrl.text.trim()
          : null,
      scheduleTime: _eventType == 'schedule' ? _timeCtrl.text.trim() : null,
      weekdays: _eventType == 'schedule' && orderedWeekdays.isNotEmpty
          ? orderedWeekdays
          : null,
      hotkey: _eventType == 'hotkey' ? _hotkeyCtrl.text.trim() : null,
    );

    setState(() {
      _saving = true;
      _submitError = null;
    });
    try {
      final saved = await widget.onSubmit(draft);
      if (!mounted) return;
      Navigator.of(context).pop(saved);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _submitError = _extractErrorMessage(error);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        widget.inDialog ? 18 : 12,
        20,
        (widget.inDialog ? 16 : 16) + (widget.inDialog ? 0 : bottomInset),
      ),
      child: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!widget.inDialog)
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.outlineVariant,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
            Text(
              widget.existing == null
                  ? tr('Novo gatilho')
                  : tr('Editar gatilho'),
              style: theme.textTheme.titleLarge,
            ),
            const SizedBox(height: 12),
            if (_submitError != null) ...[
              StatusBanner(
                key: const ValueKey('trigger_editor_error_banner'),
                tone: StatusBannerTone.error,
                icon: Icons.error_outline,
                liveRegion: true,
                announcement: _submitError!,
                child: Text(_submitError!),
              ),
              const SizedBox(height: 12),
            ],
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextFormField(
                      key: const ValueKey('trigger_name_field'),
                      controller: _nameCtrl,
                      decoration: InputDecoration(
                        labelText: tr('Nome'),
                        border: const OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      key: const ValueKey('trigger_event_dropdown'),
                      isExpanded: true,
                      initialValue: _eventType,
                      decoration: InputDecoration(
                        labelText: tr('Evento'),
                        border: const OutlineInputBorder(),
                      ),
                      items: [
                        DropdownMenuItem(
                          value: 'startup',
                          child: Text(
                            tr('Ao iniciar o PC'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        DropdownMenuItem(
                          value: 'resume',
                          child: Text(
                            tr('Ao retornar da suspensão'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        DropdownMenuItem(
                          value: 'app_start',
                          child: Text(
                            tr('Ao abrir aplicativo'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        DropdownMenuItem(
                          value: 'app_exit',
                          child: Text(
                            tr('Ao fechar aplicativo'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        DropdownMenuItem(
                          value: 'schedule',
                          child: Text(
                            tr('Horário agendado'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        DropdownMenuItem(
                          value: 'hotkey',
                          child: Text(
                            tr('Atalho global do teclado'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                      onChanged: _saving
                          ? null
                          : (v) {
                              if (v != null) setState(() => _eventType = v);
                            },
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      key: const ValueKey('trigger_button_dropdown'),
                      isExpanded: true,
                      initialValue: _buttonId,
                      decoration: InputDecoration(
                        labelText: tr('Botão salvo'),
                        border: const OutlineInputBorder(),
                      ),
                      items: widget.allButtons.map((entry) {
                        final label = entry.button.label?.trim();
                        final text =
                            '${entry.profile.name} › ${(label != null && label.isNotEmpty) ? label : entry.button.id}';
                        return DropdownMenuItem(
                          value: entry.button.id,
                          child: Text(
                            text,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        );
                      }).toList(),
                      onChanged: _saving
                          ? null
                          : (v) {
                              if (v != null) setState(() => _buttonId = v);
                            },
                    ),
                    if (_eventType == 'app_start' ||
                        _eventType == 'app_exit') ...[
                      const SizedBox(height: 12),
                      TextFormField(
                        key: const ValueKey('trigger_target_app_field'),
                        controller: _appCtrl,
                        decoration: InputDecoration(
                          labelText: tr('Processo (ex.: obs64)'),
                          border: const OutlineInputBorder(),
                        ),
                        validator: (value) {
                          if (value == null || value.trim().isEmpty) {
                            return tr('Informe o nome do processo.');
                          }
                          return null;
                        },
                      ),
                    ],
                    if (_eventType == 'schedule') ...[
                      const SizedBox(height: 12),
                      TextFormField(
                        key: const ValueKey('trigger_schedule_time_field'),
                        controller: _timeCtrl,
                        decoration: InputDecoration(
                          labelText: tr('Horário (HH:mm)'),
                          border: const OutlineInputBorder(),
                          suffixIcon: IconButton(
                            key: const ValueKey('trigger_time_picker_button'),
                            tooltip: tr('Selecionar horário'),
                            icon: const Icon(Icons.access_time),
                            onPressed: _saving ? null : _pickTime,
                          ),
                        ),
                        validator: (value) {
                          final trimmed = value?.trim() ?? '';
                          if (!_timePattern.hasMatch(trimmed)) {
                            return tr('Informe um horário válido (HH:mm).');
                          }
                          return null;
                        },
                      ),
                      const SizedBox(height: 12),
                      Text(
                        tr('Dias da semana (opcional)'),
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final day in _weekdayOptions)
                            FilterChip(
                              key: ValueKey('trigger_weekday_${day.token}'),
                              label: Text(tr(day.label)),
                              selected: _selectedWeekdays.contains(day.token),
                              onSelected: _saving
                                  ? null
                                  : (selected) {
                                      setState(() {
                                        if (selected) {
                                          _selectedWeekdays.add(day.token);
                                        } else {
                                          _selectedWeekdays.remove(day.token);
                                        }
                                      });
                                    },
                            ),
                        ],
                      ),
                    ],
                    if (_eventType == 'hotkey') ...[
                      const SizedBox(height: 12),
                      TextFormField(
                        key: const ValueKey('trigger_hotkey_field'),
                        controller: _hotkeyCtrl,
                        decoration: InputDecoration(
                          labelText: tr('Atalho (ex.: Ctrl+Alt+F8)'),
                          helperText: tr(
                            'Use modificador (Ctrl, Alt, Shift, Win) ou F1-F12',
                          ),
                          border: const OutlineInputBorder(),
                        ),
                        validator: (value) {
                          if (value == null || value.trim().isEmpty) {
                            return tr('Informe um atalho global.');
                          }
                          return null;
                        },
                      ),
                    ],
                    const SizedBox(height: 8),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(tr('Ativo')),
                      value: _enabled,
                      onChanged: _saving
                          ? null
                          : (v) => setState(() => _enabled = v),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: _saving ? null : () => Navigator.of(context).pop(),
                  child: Text(tr('Cancelar')),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  key: const ValueKey('trigger_editor_save_button'),
                  onPressed: _saving ? null : _submit,
                  child: _saving
                      ? SizedBox(
                          width: 16,
                          height: 16,
                          child: AccessibleProgressIndicator(
                            strokeWidth: 2,
                            semanticsLabel: tr('Salvando…'),
                          ),
                        )
                      : Text(tr('Salvar')),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
