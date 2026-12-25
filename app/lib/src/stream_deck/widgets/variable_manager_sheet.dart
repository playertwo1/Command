import 'package:command/core/core.dart';
import 'package:command/src/home/friendly_pc_error.dart';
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
  static final RegExp _namePattern = RegExp(r'^[A-Za-z0-9_.]{1,64}$');

  CommandClient get _client => widget.client ?? Injector.get<CommandClient>();

  List<UserVariableModel> _variables = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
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
    final result = await showDialog<_VariableFormResult>(
      context: context,
      builder: (_) =>
          _VariableEditorDialog(existing: existing, namePattern: _namePattern),
    );
    if (result == null || !mounted) return;

    final messenger = ScaffoldMessenger.of(context);
    try {
      await _client.upsertVariable(
        name: result.name,
        type: result.type,
        value: result.value,
        initialValue: result.initialValue,
      );
      if (!mounted) return;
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
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            tr('Falha ao salvar variável: {error}', {
              'error': friendlyPcError(e),
            }),
          ),
        ),
      );
    }
  }

  Future<void> _confirmDelete(UserVariableModel variable) async {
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
    try {
      await _client.deleteVariable(variable.name);
      if (!mounted) return;
      messenger.showSnackBar(SnackBar(content: Text(tr('Variável excluída.'))));
      await _load();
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

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    tr('Variáveis personalizadas'),
                    style: theme.textTheme.titleLarge,
                  ),
                ),
                AccessibleIconButton(
                  key: const Key('variable_manager_refresh'),
                  icon: const Icon(Icons.refresh),
                  tooltip: tr('Atualizar variáveis'),
                  onPressed: _loading ? null : _load,
                ),
                FilledButton.icon(
                  key: const Key('variable_manager_add'),
                  onPressed: () => _openEditor(),
                  icon: const Icon(Icons.add),
                  label: Text(tr('Nova')),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              tr(
                'Use {{ vars.nome }} no rótulo de qualquer botão para exibir o valor ao vivo.',
              ),
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            if (_loading)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 32),
                child: Center(
                  child: AccessibleProgressIndicator(
                    strokeWidth: 2.5,
                    semanticsLabel: tr('Carregando variáveis'),
                  ),
                ),
              )
            else if (_error != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _error!,
                      style: TextStyle(color: colors.error),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 12),
                    OutlinedButton(
                      onPressed: _load,
                      child: Text(tr('Tentar novamente')),
                    ),
                  ],
                ),
              )
            else if (_variables.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 32),
                child: Text(
                  tr(
                    'Nenhuma variável criada ainda. Toque em "Nova" para criar a primeira.',
                  ),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.onSurfaceVariant,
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
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            AccessibleIconButton(
                              key: ValueKey('variable_edit_${v.name}'),
                              icon: const Icon(Icons.edit_outlined),
                              tooltip: tr('Editar variável'),
                              onPressed: () => _openEditor(v),
                            ),
                            AccessibleIconButton(
                              key: ValueKey('variable_delete_${v.name}'),
                              icon: Icon(
                                Icons.delete_outline,
                                color: CommandColors.of(context).danger,
                              ),
                              tooltip: tr('Excluir variável'),
                              onPressed: () => _confirmDelete(v),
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
  final RegExp namePattern;

  const _VariableEditorDialog({
    required this.existing,
    required this.namePattern,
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

  void _submit() {
    final name = _nameController.text.trim();
    if (!widget.namePattern.hasMatch(name) || name == '_receivedAt') {
      setState(() {
        _validationError = tr(
          'Use apenas letras, números, _ e . (máx. 64 caracteres).',
        );
      });
      return;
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

    Navigator.of(context).pop(
      _VariableFormResult(
        name: name,
        type: _type,
        value: value,
        initialValue: initial,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isEditing = widget.existing != null;
    final colors = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Text(isEditing ? tr('Editar variável') : tr('Nova variável')),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextFormField(
              key: const Key('variable_form_name'),
              controller: _nameController,
              enabled: !isEditing,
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
              onChanged: (v) {
                if (v == null) return;
                setState(() {
                  _type = v;
                  _validationError = null;
                  if (v == 'number' && _valueController.text.trim().isEmpty) {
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
                onChanged: (v) => setState(() => _boolValue = v),
              ),
              SwitchListTile(
                key: const Key('variable_form_bool_initial'),
                contentPadding: EdgeInsets.zero,
                title: Text(tr('Valor inicial (reset)')),
                value: _boolInitial,
                onChanged: (v) => setState(() => _boolInitial = v),
              ),
            ] else ...[
              TextFormField(
                key: const Key('variable_form_value'),
                controller: _valueController,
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
              const SizedBox(height: 8),
              Text(_validationError!, style: TextStyle(color: colors.error)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(tr('Cancelar')),
        ),
        FilledButton(
          key: const Key('variable_form_save'),
          onPressed: _submit,
          child: Text(tr('Salvar')),
        ),
      ],
    );
  }
}
