import 'package:command/core/core.dart';
import 'package:command/src/stream_deck/widgets/mixer_slider_deck_button.dart';
import 'package:command/src/stream_deck/widgets/slider_types.dart';
import 'package:material_ui/material_ui.dart';

/// "Mostrar no botão": monitor do PC ou informação (relógio, clima, comando, URL...),
/// com os campos de cada tipo. Quem chama guarda o tipo e os parâmetros.
class InfoSection extends StatelessWidget {
  final String? type;
  final Map<String, String> params;

  /// Tipo gravado no botão antes da edição (para saber se está travado no celular).
  final String? savedType;

  /// Editando no celular (comando e URL só mudam no configurador do PC).
  final bool remote;

  final void Function(String? type, Map<String, String> params) onChanged;

  const InfoSection({
    super.key,
    required this.type,
    required this.params,
    required this.savedType,
    required this.remote,
    required this.onChanged,
  });

  static const labels = {
    'cpu_monitor': 'Uso da CPU',
    'memory_monitor': 'Uso da memória',
    'gpu_monitor': 'Uso da GPU',
    'temp_monitor': 'Temperatura',
    'network_monitor': 'Rede',
    'clock': 'Relógio',
    'weather': 'Clima',
    'now_playing': 'Tocando agora',
    'command': 'Saída de um comando (PC)',
    'url': 'Valor de uma URL (PC)',
    'slider': 'Controle deslizante',
    'mixer_slider': 'Controle de volume do PC',
    'display_brightness_slider': 'Brilho do monitor (PC)',
  };

  /// Comando e URL rodam no PC: como os atalhos, só mudam no configurador.
  static const privileged = {'command', 'url'};

  bool get _locked => remote && privileged.contains(savedType);

  String _p(String key, [String fallback = '']) => params[key] ?? fallback;

  void _set(String key, String value) {
    final next = Map.of(params);
    if (value.isEmpty) {
      next.remove(key);
    } else {
      next[key] = value;
    }
    onChanged(type, next);
  }

  @override
  Widget build(BuildContext context) {
    final hint = TextStyle(
      fontSize: 12,
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    );
    final options = labels.entries
        .where(
          (e) =>
              (!remote || !privileged.contains(e.key) || e.key == type) &&
              (e.key != 'mixer_slider' || type == 'mixer_slider'),
        )
        .toList();
    final hasType = type != null && type!.isNotEmpty;
    return Card(
      margin: EdgeInsets.zero,
      child: ExpansionTile(
        initiallyExpanded: hasType,
        shape: const Border(),
        leading: const Icon(Icons.insights_outlined),
        title: Text(tr('Mostrar no botão')),
        subtitle: Text(
          hasType
              ? (labels[type] != null ? tr(labels[type]!) : type!)
              : tr('Opcional'),
          style: const TextStyle(fontSize: 12),
        ),
        childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        children: [
          DropdownButtonFormField<String?>(
            isExpanded: true,
            initialValue: hasType ? type : null,
            decoration: InputDecoration(
              labelText: tr('Informação'),
              border: const OutlineInputBorder(),
            ),
            items: [
              DropdownMenuItem(
                value: null,
                child: Text(
                  tr('Nenhuma'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              ...options.map(
                (e) => DropdownMenuItem(
                  value: e.key,
                  child: Text(
                    tr(e.value),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ],
            // Trocar o tipo zera os parâmetros do anterior.
            onChanged: _locked
                ? null
                : (v) => onChanged(v, v == type ? params : {}),
          ),
          if (_locked)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                tr(
                  'Botões que rodam um comando ou leem uma URL no PC só mudam no '
                  'configurador do PC (http://localhost:4787).',
                ),
                style: hint,
              ),
            ),
          ..._fields(context),
          if (hasType && !isSliderDynamicType(type))
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                tr(
                  'O toque continua executando a ação do botão, se houver uma.',
                ),
                style: hint,
              ),
            ),
        ],
      ),
    );
  }

  Widget _field(
    String key,
    String label, {
    String? hint,
    String? help,
    bool number = false,
    int maxLines = 1,
  }) {
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: TextFormField(
        key: ValueKey('info_${type}_$key'),
        initialValue: _p(key),
        enabled: !_locked,
        keyboardType: number ? TextInputType.number : null,
        maxLines: maxLines,
        decoration: InputDecoration(
          labelText: label,
          hintText: hint,
          helperText: help,
          helperMaxLines: 3,
          border: const OutlineInputBorder(),
        ),
        onChanged: (v) => _set(key, v.trim()),
      ),
    );
  }

  Widget _switch(
    String key,
    String label,
    bool def, {
    String on = 'true',
    String off = 'false',
  }) {
    return SwitchListTile(
      contentPadding: EdgeInsets.zero,
      dense: true,
      title: Text(label),
      value: _p(key, def ? on : off) == on,
      onChanged: (v) => _set(key, v ? on : off),
    );
  }

  List<Widget> _fields(BuildContext context) {
    switch (type) {
      case 'clock':
        return [
          _switch('format24', tr('24 horas'), true),
          _switch('showSeconds', tr('Mostrar os segundos'), false),
          _switch('showDate', tr('Mostrar a data'), true),
        ];
      case 'weather':
        return [
          _field('city', tr('Cidade'), hint: 'São Paulo'),
          _switch('units', tr('Em Fahrenheit'), false, on: 'f', off: 'c'),
        ];
      case 'command':
        return [
          _field(
            'command',
            tr('Comando'),
            hint: 'powershell -c "(Get-Date).DayOfYear"',
            help: tr('Roda no cmd do PC; o botão mostra a saída (até 10 s).'),
            maxLines: 2,
          ),
          _field(
            'format',
            tr('Modelo'),
            hint: '{value}',
            help: tr('{value} é a saída. Ex.: "Dia {value}"'),
          ),
          _field(
            'interval',
            tr('Atualizar a cada (segundos)'),
            hint: '60',
            number: true,
          ),
        ];
      case 'url':
        return [
          _field('url', tr('URL'), hint: 'https://api.exemplo.com/status'),
          _field(
            'path',
            tr('Campo do JSON'),
            hint: 'data.items[0].name',
            help: tr('Vazio = a resposta inteira.'),
          ),
          _field(
            'format',
            tr('Modelo'),
            hint: '{value}',
            help: tr('{value} é o valor lido.'),
          ),
          _field(
            'interval',
            tr('Atualizar a cada (segundos)'),
            hint: '60',
            number: true,
          ),
        ];
      case 'slider':
      case 'mixer_slider':
      case 'display_brightness':
        return [
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              tr(
                'Ajusta um controle contínuo no PC ou casa inteligente. Este controle não executa comandos.',
              ),
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          SliderSettings(
            dynamicType: type,
            parameters: params,
            onChanged: (next) => onChanged(type, next),
          ),
        ];
      case 'display_brightness_slider':
        return [
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              tr(
                'Ajusta o brilho do monitor selecionado ou de todos os monitores compatíveis no PC atual.',
              ),
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          DisplayBrightnessSliderSettings(
            parameters: params,
            onChanged: (next) => onChanged(type, next),
          ),
        ];
      default:
        return const [];
    }
  }
}

class SliderSettings extends StatefulWidget {
  final String? dynamicType;
  final Map<String, String> parameters;
  final ValueChanged<Map<String, String>> onChanged;

  const SliderSettings({
    super.key,
    this.dynamicType,
    required this.parameters,
    required this.onChanged,
  });

  @override
  State<SliderSettings> createState() => _SliderSettingsState();
}

class _SliderSettingsState extends State<SliderSettings> {
  String? _target;
  String? _entityId;
  List<SliderTargetCategory> _categories = const [];
  bool _loading = false;
  bool _loadFailed = false;
  int _loadRequestId = 0;

  SliderTargetCategory? get _selectedCategory {
    if (_target == null) return null;
    for (final category in _categories) {
      if (category.target == _target) return category;
    }
    return null;
  }

  List<SliderTargetItem> get _items => _selectedCategory?.items ?? const [];

  @override
  void initState() {
    super.initState();
    final initial = SliderBinding.fromParameters(
      widget.dynamicType,
      widget.parameters,
    );
    _target = initial.target.isEmpty ? null : initial.target;
    _entityId = initial.entityId.isEmpty ? null : initial.entityId;
    _loadTargets();
  }

  Future<void> _loadTargets() async {
    final requestId = ++_loadRequestId;
    setState(() {
      _loading = true;
      _loadFailed = false;
    });
    try {
      final client = Injector.get<CommandClient>();
      final categories = await client.getSliderTargets();
      if (!mounted || requestId != _loadRequestId) return;
      setState(() {
        _categories = categories;
      });
    } catch (_) {
      if (!mounted || requestId != _loadRequestId) return;
      setState(() => _loadFailed = true);
    } finally {
      if (mounted && requestId == _loadRequestId) {
        setState(() => _loading = false);
      }
    }
  }

  void _publish({String? target, String? entityId, bool clearEntity = false}) {
    final next = Map<String, String>.of(widget.parameters)
      ..remove('deviceKind')
      ..remove('deviceId');
    final resolvedTarget = target ?? _target;
    if (resolvedTarget == null || resolvedTarget.isEmpty) {
      next.remove('target');
    } else {
      next['target'] = resolvedTarget;
    }
    if (clearEntity || entityId == null || entityId.isEmpty) {
      next.remove('entityId');
    } else {
      next['entityId'] = entityId;
    }
    widget.onChanged(next);
  }

  String _itemLabel(SliderTargetItem item) =>
      item.available ? item.label : '${item.label} (${tr('Indisponível')})';

  @override
  Widget build(BuildContext context) {
    final availableTargets = _categories.map((c) => c.target).toSet();
    final availableEntityIds = _items.map((item) => item.id).toSet();
    final currentTarget = _target;
    final currentEntityId = _entityId;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          key: ValueKey('slider_target_${currentTarget ?? ''}'),
          isExpanded: true,
          initialValue: currentTarget,
          decoration: InputDecoration(
            labelText: tr('Alvo'),
            hintText: tr('Selecione um alvo'),
            border: const OutlineInputBorder(),
          ),
          items: [
            if (currentTarget != null &&
                !availableTargets.contains(currentTarget))
              DropdownMenuItem(
                value: currentTarget,
                child: Text(
                  tr('Alvo indisponível'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            for (final category in _categories)
              DropdownMenuItem(
                value: category.target,
                child: Text(
                  category.available
                      ? category.label
                      : '${category.label} (${tr('Indisponível')})',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: (value) {
            if (value == null || value == _target) return;
            setState(() {
              _target = value;
              _entityId = null;
            });
            _publish(target: value, clearEntity: true);
          },
        ),
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          key: ValueKey('slider_entity_${currentTarget ?? ''}'),
          isExpanded: true,
          initialValue: currentEntityId,
          decoration: InputDecoration(
            labelText: tr('Item'),
            hintText: tr('Selecione um item'),
            border: const OutlineInputBorder(),
          ),
          items: [
            if (currentEntityId != null &&
                !availableEntityIds.contains(currentEntityId))
              DropdownMenuItem(
                value: currentEntityId,
                child: Text(
                  tr('Item indisponível'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            for (final item in _items)
              DropdownMenuItem(
                value: item.id,
                child: Text(
                  _itemLabel(item),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: (value) {
            setState(() => _entityId = value);
            _publish(entityId: value, clearEntity: value == null);
          },
        ),
        if (_loading)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: LinearProgressIndicator(
              minHeight: 2,
              semanticsLabel: tr('Carregando...'),
            ),
          ),
        if (_loadFailed)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: AccessibleStatusRegion(
              announcement: tr(
                'Não foi possível listar os controles deslizantes.',
              ),
              assertiveness: Assertiveness.assertive,
              child: Text(
                tr('Não foi possível listar os controles deslizantes.'),
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.error,
                ),
              ),
            ),
          ),
        if (!_loading &&
            !_loadFailed &&
            currentTarget != null &&
            _items.isEmpty)
          Padding(
            key: const ValueKey('unified_slider_empty_state'),
            padding: const EdgeInsets.only(top: 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                tr('Nenhum alvo disponível nesta categoria.'),
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: _loading ? null : _loadTargets,
            icon: const Icon(Icons.refresh, size: 16),
            label: Text(tr('Atualizar lista')),
          ),
        ),
      ],
    );
  }
}

class DisplayBrightnessSliderSettings extends StatefulWidget {
  final Map<String, String> parameters;
  final ValueChanged<Map<String, String>> onChanged;

  const DisplayBrightnessSliderSettings({
    super.key,
    required this.parameters,
    required this.onChanged,
  });

  @override
  State<DisplayBrightnessSliderSettings> createState() =>
      _DisplayBrightnessSliderSettingsState();
}

class _DisplayBrightnessSliderSettingsState
    extends State<DisplayBrightnessSliderSettings> {
  late String _monitorId =
      widget.parameters['monitorId']?.trim().isNotEmpty == true
      ? widget.parameters['monitorId']!.trim()
      : 'all';
  List<DisplayMonitorState> _displays = const [];
  bool _loading = false;
  bool _loadFailed = false;
  bool _oldBackend = false;

  @override
  void initState() {
    super.initState();
    _loadDisplays();
  }

  Future<void> _loadDisplays() async {
    setState(() {
      _loading = true;
      _loadFailed = false;
      _oldBackend = false;
    });
    try {
      final client = Injector.get<CommandClient>();
      final state = await client.getDisplayState();
      if (!mounted) return;
      setState(() {
        _displays = state.displays;
        _oldBackend = state.isOldBackend;
      });
    } catch (_) {
      if (mounted) setState(() => _loadFailed = true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _publish(String monitorId) {
    final next = Map<String, String>.of(widget.parameters);
    next['monitorId'] = monitorId;
    widget.onChanged(next);
  }

  @override
  Widget build(BuildContext context) {
    final availableIds = {'all', ..._displays.map((d) => d.monitorId)};
    return Column(
      children: [
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          isExpanded: true,
          initialValue: availableIds.contains(_monitorId) ? _monitorId : 'all',
          decoration: InputDecoration(
            labelText: tr('Monitor'),
            border: const OutlineInputBorder(),
          ),
          items: [
            DropdownMenuItem(
              value: 'all',
              child: Text(
                tr('Todos os monitores'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            for (final display in _displays)
              DropdownMenuItem(
                value: display.monitorId,
                child: Text(
                  display.supportsBrightness
                      ? display.friendlyName
                      : '${display.friendlyName} (${tr('sem suporte')})',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: (value) {
            if (value == null) return;
            setState(() => _monitorId = value);
            _publish(value);
          },
        ),
        if (_loading)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: LinearProgressIndicator(
              minHeight: 2,
              semanticsLabel: tr('Carregando monitores...'),
            ),
          ),
        if (_oldBackend)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: AccessibleStatusRegion(
              announcement: tr(
                'Atualize o Command no PC para listar monitores compatíveis.',
              ),
              assertiveness: Assertiveness.polite,
              child: Text(
                tr(
                  'Atualize o Command no PC para listar monitores compatíveis.',
                ),
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
        if (_loadFailed)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: AccessibleStatusRegion(
              announcement: tr(
                'Não foi possível listar os monitores conectados.',
              ),
              assertiveness: Assertiveness.assertive,
              child: Text(
                tr('Não foi possível listar os monitores conectados.'),
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.error,
                ),
              ),
            ),
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: _loading ? null : _loadDisplays,
            icon: const Icon(Icons.refresh, size: 16),
            label: Text(tr('Atualizar lista')),
          ),
        ),
      ],
    );
  }
}
