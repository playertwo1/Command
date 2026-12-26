import 'package:command/core/core.dart';
import 'package:command/src/home/friendly_pc_error.dart';
import 'package:command/src/stream_deck/buttons/label_template.dart';
import 'package:material_ui/material_ui.dart';

/// Bottom sheet para listar, criar, editar e excluir variáveis personalizadas do PC.
class VariableManagerSheet extends StatefulWidget {
  final CommandClient? client;

  const VariableManagerSheet({super.key, this.client});

  static Future<void> show(BuildContext context, {CommandClient? client}) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => VariableManagerSheet(client: client),
    );
  }

  @override
  State<VariableManagerSheet> createState() => _VariableManagerSheetState();
}

class _VariableManagerSheetState extends State<VariableManagerSheet> {
  CommandClient get _client => widget.client ?? Injector.get<CommandClient>();

  List<UserVariableModel> _variables = const [];
  bool _loading = true;
  bool _isMutating = false;
  String? _deletingName;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_isMutating) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await _client.getVariables();
      if (!mounted) return;
      setState(() {
        _variables = list;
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

  Future<void> _openEditor([UserVariableModel? existing]) async {
    if (_isMutating) return;
    final saved = await showDialog<_VariableFormResult>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _VariableEditorDialog(
        existing: existing,
        existingNames: _variables.map((v) => v.name).toList(growable: false),
        onSave: (result) => _client.upsertVariable(
          name: result.name,
          type: result.type,
          value: result.value,
          initialValue: result.initialValue,
        ),
      ),
    );
    if (saved == null || !mounted) return;

    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          existing == null
              ? tr('Variável criada.')
              : tr('Variável atualizada.'),
        ),
      ),
    );
    await _load();
  }

  Future<void> _confirmDelete(UserVariableModel variable) async {
    if (_isMutating) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Excluir variável?')),
        content: Text(
          tr(
            'Excluir "{name}"? Botões que usam este nome mostrarão o valor padrão.',
            {'name': variable.name},
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr('Cancelar')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(context).colorScheme.error,
            ),
            child: Text(tr('Excluir')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    final messenger = ScaffoldMessenger.of(context);
    setState(() {
      _isMutating = true;
      _deletingName = variable.name;
    });
    var deleted = false;
    try {
      await _client.deleteVariable(variable.name);
      deleted = true;
      if (!mounted) return;
      messenger.showSnackBar(SnackBar(content: Text(tr('Variável excluída.'))));
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            tr('Falha ao excluir variável: {error}', {
              'error': friendlyPcError(e),
            }),
          ),
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _isMutating = false;
          _deletingName = null;
        });
      }
    }
    if (deleted && mounted) {
      await _load();
    }
  }

  String _typeLabel(String type) => switch (type) {
    'number' => tr('Número'),
    'bool' => tr('Booleano'),
    _ => tr('Texto'),
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.8;
    final controlsDisabled = _loading || _isMutating;

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AccessibleSectionHeader.sheet(
              title: tr('Variáveis personalizadas'),
              titleStyle: theme.textTheme.titleLarge,
              subtitle: tr(
                'Use {{ vars.nome }} no rótulo de qualquer botão para exibir o valor ao vivo.',
              ),
              subtitleStyle: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
              subtitleSpacing: 6,
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AccessibleIconButton(
                    key: const Key('variable_manager_refresh'),
                    icon: const Icon(Icons.refresh),
                    tooltip: tr('Atualizar variáveis'),
                    onPressed: controlsDisabled ? null : _load,
                  ),
                  FilledButton.icon(
                    key: const Key('variable_manager_add'),
                    onPressed: controlsDisabled ? null : () => _openEditor(),
                    icon: const Icon(Icons.add),
                    label: Text(tr('Nova')),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            if (_loading)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: SectionStateView(
                  kind: SectionStateKind.loading,
                  title: tr('Carregando variáveis'),
                ),
              )
            else if (_error != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: SectionStateView(
                  kind: SectionStateKind.error,
                  title: _error!,
                  actionLabel: tr('Tentar novamente'),
                  onAction: _isMutating ? null : _load,
                ),
              )
            else if (_variables.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: SectionStateView(
                  kind: SectionStateKind.empty,
                  icon: Icons.data_object_outlined,
                  title: tr(
                    'Nenhuma variável criada ainda. Toque em "Nova" para criar a primeira.',
                  ),
                ),
              )
            else
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: _variables.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final v = _variables[index];
                    final isDeletingThis = _deletingName == v.name;
                    return Card(
                      key: ValueKey('variable_row_${v.name}'),
                      margin: EdgeInsets.zero,
                      child: ListTile(
                        title: Row(
                          children: [
                            Expanded(
                              child: Text(
                                v.name,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: colors.secondaryContainer,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Text(
                                _typeLabel(v.type),
                                style: theme.textTheme.labelMedium?.copyWith(
                                  color: colors.onSecondaryContainer,
                                ),
                              ),
                            ),
                          ],
                        ),
                        subtitle: Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            '${tr('Valor')}: ${v.value.isEmpty ? '""' : v.value}  ·  {{ vars.${v.name} }}',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        trailing: isDeletingThis
                            ? SizedBox(
                                width: 36,
                                height: 36,
                                child: Center(
                                  child: SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      semanticsLabel: tr(
                                        'Excluindo variável...',
                                      ),
                                    ),
                                  ),
                                ),
                              )
                            : Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  AccessibleIconButton(
                                    key: ValueKey('variable_edit_${v.name}'),
                                    icon: const Icon(Icons.edit_outlined),
                                    tooltip: tr('Editar variável {name}', {
                                      'name': v.name,
                                    }),
                                    onPressed: _isMutating
                                        ? null
                                        : () => _openEditor(v),
                                  ),
                                  AccessibleIconButton(
                                    key: ValueKey('variable_delete_${v.name}'),
                                    icon: Icon(
                                      Icons.delete_outline,
                                      color: CommandColors.of(context).danger,
                                    ),
                                    tooltip: tr('Excluir variável {name}', {
                                      'name': v.name,
                                    }),
                                    onPressed: _isMutating
                                        ? null
                                        : () => _confirmDelete(v),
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
    );
  }
}

class _VariableFormResult {
  final String name;
  final String type;
  final String value;
  final String initialValue;

  const _VariableFormResult({
    required this.name,
    required this.type,
    required this.value,
    required this.initialValue,
  });
}

class _VariableEditorDialog extends StatefulWidget {
  final UserVariableModel? existing;
  final List<String> existingNames;
  final Future<void> Function(_VariableFormResult result) onSave;

  const _VariableEditorDialog({
    required this.existing,
    required this.existingNames,
    required this.onSave,
  });

  @override
  State<_VariableEditorDialog> createState() => _VariableEditorDialogState();
}

class _VariableEditorDialogState extends State<_VariableEditorDialog> {
  late final TextEditingController _nameController;
  late final TextEditingController _valueController;
  late final TextEditingController _initialController;
  late String _type;
  bool _boolValue = false;
  bool _boolInitial = false;
  bool _isSaving = false;
  String? _validationError;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _type = e?.type ?? 'string';
    _nameController = TextEditingController(text: e?.name ?? '');
    _valueController = TextEditingController(
      text: e?.value ?? (_type == 'number' ? '0' : ''),
    );
    _initialController = TextEditingController(
      text: e?.initialValue ?? (_type == 'number' ? '0' : ''),
    );
    _boolValue = e?.value.toLowerCase() == 'true';
    _boolInitial = e?.initialValue.toLowerCase() == 'true';
  }

  @override
  void dispose() {
    _nameController.dispose();
    _valueController.dispose();
    _initialController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_isSaving) return;
    final isEditing = widget.existing != null;
    final name = isEditing
        ? widget.existing!.name
        : _nameController.text.trim();

    if (!isEditing) {
      if (!isValidVariableName(name)) {
        setState(() {
          _validationError = tr(
            'Use letras, números, _, - ou . começando por letra ou _ (máx. 64 caracteres).',
          );
        });
        return;
      }

      String? collidingName;
      final lower = name.toLowerCase();
      for (final existingName in widget.existingNames) {
        if (existingName.toLowerCase() == lower) {
          collidingName = existingName;
          break;
        }
      }
      if (collidingName != null) {
        setState(() {
          _validationError = tr('Já existe uma variável chamada "{name}".', {
            'name': collidingName!,
          });
        });
        return;
      }
    }

    late final String value;
    late final String initial;
    if (_type == 'bool') {
      value = _boolValue ? 'true' : 'false';
      initial = _boolInitial ? 'true' : 'false';
    } else if (_type == 'number') {
      final rawVal = _valueController.text.trim();
      final parsedVal = double.tryParse(rawVal.isEmpty ? '0' : rawVal);
      if (parsedVal == null || parsedVal.isNaN || parsedVal.isInfinite) {
        setState(() => _validationError = tr('Informe um número válido.'));
        return;
      }
      final rawInit = _initialController.text.trim();
      final parsedInit = double.tryParse(
        rawInit.isEmpty
            ? rawVal.isEmpty
                  ? '0'
                  : rawVal
            : rawInit,
      );
      if (parsedInit == null || parsedInit.isNaN || parsedInit.isInfinite) {
        setState(
          () => _validationError = tr(
            'Informe um valor inicial numérico válido.',
          ),
        );
        return;
      }
      value = rawVal.isEmpty ? '0' : rawVal;
      initial = rawInit.isEmpty ? value : rawInit;
    } else {
      value = _valueController.text;
      initial = _initialController.text.isEmpty
          ? value
          : _initialController.text;
    }

    final result = _VariableFormResult(
      name: name,
      type: _type,
      value: value,
      initialValue: initial,
    );

    setState(() {
      _isSaving = true;
      _validationError = null;
    });

    try {
      await widget.onSave(result);
      if (!mounted) return;
      Navigator.of(context).pop(result);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isSaving = false;
        _validationError = friendlyPcError(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isEditing = widget.existing != null;
    return PopScope(
      canPop: !_isSaving,
      child: AlertDialog(
        title: Text(isEditing ? tr('Editar variável') : tr('Nova variável')),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextFormField(
                key: const Key('variable_form_name'),
                controller: _nameController,
                enabled: !isEditing && !_isSaving,
                decoration: InputDecoration(
                  labelText: tr('Nome da variável'),
                  hintText: 'deaths',
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                key: const Key('variable_form_type'),
                initialValue: _type,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: tr('Tipo'),
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
                items: [
                  DropdownMenuItem(value: 'string', child: Text(tr('Texto'))),
                  DropdownMenuItem(value: 'number', child: Text(tr('Número'))),
                  DropdownMenuItem(value: 'bool', child: Text(tr('Booleano'))),
                ],
                onChanged: _isSaving
                    ? null
                    : (v) {
                        if (v == null) return;
                        setState(() {
                          _type = v;
                          _validationError = null;
                          if (v == 'number' &&
                              _valueController.text.trim().isEmpty) {
                            _valueController.text = '0';
                            _initialController.text = '0';
                          }
                        });
                      },
              ),
              const SizedBox(height: 12),
              if (_type == 'bool') ...[
                SwitchListTile(
                  key: const Key('variable_form_bool_value'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(tr('Valor atual')),
                  value: _boolValue,
                  onChanged: _isSaving
                      ? null
                      : (v) => setState(() => _boolValue = v),
                ),
                SwitchListTile(
                  key: const Key('variable_form_bool_initial'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(tr('Valor inicial (reset)')),
                  value: _boolInitial,
                  onChanged: _isSaving
                      ? null
                      : (v) => setState(() => _boolInitial = v),
                ),
              ] else ...[
                TextFormField(
                  key: const Key('variable_form_value'),
                  controller: _valueController,
                  enabled: !_isSaving,
                  keyboardType: _type == 'number'
                      ? const TextInputType.numberWithOptions(
                          decimal: true,
                          signed: true,
                        )
                      : TextInputType.text,
                  decoration: InputDecoration(
                    labelText: tr('Valor atual'),
                    border: const OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  key: const Key('variable_form_initial'),
                  controller: _initialController,
                  enabled: !_isSaving,
                  keyboardType: _type == 'number'
                      ? const TextInputType.numberWithOptions(
                          decimal: true,
                          signed: true,
                        )
                      : TextInputType.text,
                  decoration: InputDecoration(
                    labelText: tr('Valor inicial (reset)'),
                    border: const OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ],
              if (_validationError != null) ...[
                const SizedBox(height: 12),
                StatusBanner(
                  tone: StatusBannerTone.error,
                  icon: Icons.error_outline,
                  liveRegion: true,
                  announcement: _validationError,
                  child: Text(_validationError!),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _isSaving ? null : () => Navigator.of(context).pop(),
            child: Text(tr('Cancelar')),
          ),
          FilledButton(
            key: const Key('variable_form_save'),
            onPressed: _isSaving ? null : _submit,
            child: _isSaving
                ? SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      semanticsLabel: tr('Salvando variável...'),
                    ),
                  )
                : Text(tr('Salvar')),
          ),
        ],
      ),
    );
  }
}
