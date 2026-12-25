import 'package:command/core/core.dart';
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
        _error = e.toString();
        _loading = false;
      });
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
      await _load();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('Não foi possível testar o gatilho.'))),
      );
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

    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final appCtrl = TextEditingController(text: existing?.targetApp ?? '');
    final timeCtrl = TextEditingController(
      text: existing?.scheduleTime ?? '09:00',
    );
    final weekdaysCtrl = TextEditingController(text: existing?.weekdays ?? '');
    final hotkeyCtrl = TextEditingController(
      text: existing?.hotkey ?? 'Ctrl+Alt+F8',
    );
    String eventType = existing?.eventType ?? 'startup';
    String buttonId = existing?.buttonId ?? allButtons.first.button.id;
    bool enabled = existing?.enabled ?? true;

    final saved = await showDialog<DeckTrigger>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(
            existing == null ? tr('Novo gatilho') : tr('Editar gatilho'),
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: InputDecoration(
                    labelText: tr('Nome'),
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: eventType,
                  decoration: InputDecoration(
                    labelText: tr('Evento'),
                    border: const OutlineInputBorder(),
                  ),
                  items: [
                    DropdownMenuItem(
                      value: 'startup',
                      child: Text(tr('Ao iniciar o PC')),
                    ),
                    DropdownMenuItem(
                      value: 'resume',
                      child: Text(tr('Ao retornar da suspensão')),
                    ),
                    DropdownMenuItem(
                      value: 'app_start',
                      child: Text(tr('Ao abrir aplicativo')),
                    ),
                    DropdownMenuItem(
                      value: 'app_exit',
                      child: Text(tr('Ao fechar aplicativo')),
                    ),
                    DropdownMenuItem(
                      value: 'schedule',
                      child: Text(tr('Horário agendado')),
                    ),
                    DropdownMenuItem(
                      value: 'hotkey',
                      child: Text(tr('Atalho global do teclado')),
                    ),
                  ],
                  onChanged: (v) {
                    if (v != null) setDialogState(() => eventType = v);
                  },
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: allButtons.any((e) => e.button.id == buttonId)
                      ? buttonId
                      : allButtons.first.button.id,
                  decoration: InputDecoration(
                    labelText: tr('Botão salvo'),
                    border: const OutlineInputBorder(),
                  ),
                  items: allButtons.map((entry) {
                    final label = entry.button.label?.trim();
                    final text =
                        '${entry.profile.name} › ${(label != null && label.isNotEmpty) ? label : entry.button.id}';
                    return DropdownMenuItem(
                      value: entry.button.id,
                      child: Text(text, overflow: TextOverflow.ellipsis),
                    );
                  }).toList(),
                  onChanged: (v) {
                    if (v != null) setDialogState(() => buttonId = v);
                  },
                ),
                if (eventType == 'app_start' || eventType == 'app_exit') ...[
                  const SizedBox(height: 12),
                  TextField(
                    controller: appCtrl,
                    decoration: InputDecoration(
                      labelText: tr('Processo (ex.: obs64)'),
                      border: const OutlineInputBorder(),
                    ),
                  ),
                ],
                if (eventType == 'schedule') ...[
                  const SizedBox(height: 12),
                  TextField(
                    controller: timeCtrl,
                    decoration: InputDecoration(
                      labelText: tr('Horário (HH:mm)'),
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: weekdaysCtrl,
                    decoration: InputDecoration(
                      labelText: tr(
                        'Dias da semana (opcional, ex.: mon,wed,fri)',
                      ),
                      border: const OutlineInputBorder(),
                    ),
                  ),
                ],
                if (eventType == 'hotkey') ...[
                  const SizedBox(height: 12),
                  TextField(
                    controller: hotkeyCtrl,
                    decoration: InputDecoration(
                      labelText: tr('Atalho (ex.: Ctrl+Alt+F8)'),
                      helperText: tr(
                        'Use modificador (Ctrl, Alt, Shift, Win) ou F1-F12',
                      ),
                      border: const OutlineInputBorder(),
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(tr('Ativo')),
                  value: enabled,
                  onChanged: (v) => setDialogState(() => enabled = v),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(tr('Cancelar')),
            ),
            FilledButton(
              onPressed: () {
                final match = allButtons.firstWhere(
                  (e) => e.button.id == buttonId,
                  orElse: () => allButtons.first,
                );
                Navigator.of(ctx).pop(
                  DeckTrigger(
                    id: existing?.id ?? '',
                    name: nameCtrl.text.trim(),
                    enabled: enabled,
                    eventType: eventType,
                    buttonId: buttonId,
                    profileId: match.profile.id,
                    targetApp:
                        (eventType == 'app_start' || eventType == 'app_exit')
                        ? appCtrl.text.trim()
                        : null,
                    scheduleTime: eventType == 'schedule'
                        ? timeCtrl.text.trim()
                        : null,
                    weekdays:
                        eventType == 'schedule' &&
                            weekdaysCtrl.text.trim().isNotEmpty
                        ? weekdaysCtrl.text.trim()
                        : null,
                    hotkey: eventType == 'hotkey'
                        ? hotkeyCtrl.text.trim()
                        : null,
                  ),
                );
              },
              child: Text(tr('Salvar')),
            ),
          ],
        ),
      ),
    );

    nameCtrl.dispose();
    appCtrl.dispose();
    timeCtrl.dispose();
    weekdaysCtrl.dispose();
    hotkeyCtrl.dispose();

    if (saved == null || !mounted) return;
    try {
      if (existing == null) {
        await _client.triggers.create(saved);
      } else {
        await _client.triggers.update(existing.id, saved);
      }
      await _load();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('Não foi possível salvar o gatilho.'))),
      );
    }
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
                          label: t.name.trim().isNotEmpty
                              ? t.name
                              : _eventLabel(t.eventType),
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
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            TextButton.icon(
                              onPressed: () => _testTrigger(t),
                              icon: const Icon(Icons.play_arrow, size: 18),
                              label: Text(tr('Testar')),
                            ),
                            TextButton.icon(
                              onPressed: () => _openEditor(t),
                              icon: const Icon(Icons.edit, size: 18),
                              label: Text(tr('Editar')),
                            ),
                            TextButton.icon(
                              onPressed: () => _deleteTrigger(t),
                              icon: Icon(
                                Icons.delete_outline,
                                size: 18,
                                color: CommandColors.of(context).danger,
                              ),
                              label: Text(
                                tr('Excluir'),
                                style: TextStyle(
                                  color: CommandColors.of(context).danger,
                                ),
                              ),
                            ),
                          ],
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
