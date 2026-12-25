import 'package:command/core/core.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:command/src/stream_deck/actions/installed_app_picker_dialog.dart';
import 'package:command/src/stream_deck/actions/installed_app_picker_logic.dart';
import 'package:command/src/config/integrations_page.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

/// Formulário montado a partir do [ActionSchema]. Avisa o painel a cada mudança com
/// os parâmetros dos campos visíveis (os escondidos não vão para o botão).
class SchemaActionForm extends StatefulWidget {
  final ActionSchema schema;
  final Map<String, String> initial;
  final ValueChanged<Map<String, String>> onChanged;
  final ValueChanged<String>? suggestLabel;
  final ValueChanged<String>? suggestIcon;
  final CommandClient? client;
  final bool? initialScriptsEnabled;
  final ValueChanged<bool>? onScriptsPolicyChanged;

  const SchemaActionForm({
    super.key,
    required this.schema,
    required this.initial,
    required this.onChanged,
    this.suggestLabel,
    this.suggestIcon,
    this.client,
    this.initialScriptsEnabled,
    this.onScriptsPolicyChanged,
  });

  @override
  State<SchemaActionForm> createState() => _SchemaActionFormState();
}

class _SchemaActionFormState extends State<SchemaActionForm> {
  late final Map<String, String> _values;

  /// Opções carregadas por URL já resolvida (com os {placeholders} trocados).
  final Map<String, List<FieldOption>> _options = {};
  final Map<String, String> _errors = {};
  final Set<String> _loading = {};

  static const _installedUrl = '/api/installed-apps';
  static const _outdatedPc =
      'Este PC não oferece a lista de apps instalados. Confira a conexão e atualize o Command no Windows.';

  /// PC de onde vieram as listas em cache.
  String? _host;
  bool? _scriptsEnabled;
  bool _checkingScriptsPolicy = false;

  CommandClient get _client => widget.client ?? Injector.get<CommandClient>();

  CommandClient? _tryClient() {
    if (widget.client != null) return widget.client;
    try {
      return Injector.get<CommandClient>();
    } catch (_) {
      return null;
    }
  }

  @override
  void initState() {
    super.initState();
    _values = {...widget.schema.defaults(), ...widget.initial};
    _scriptsEnabled = widget.initialScriptsEnabled;
    // O painel precisa dos valores padrão mesmo que o usuário não toque em nada.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _emit();
      if (widget.schema.type == 'script' && _scriptsEnabled == null) {
        _checkScriptsPolicy();
      }
    });
  }

  @override
  void didUpdateWidget(covariant SchemaActionForm oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialScriptsEnabled != oldWidget.initialScriptsEnabled &&
        widget.initialScriptsEnabled != null) {
      _scriptsEnabled = widget.initialScriptsEnabled;
    }
  }

  Future<void> _checkScriptsPolicy() async {
    final client = _tryClient();
    if (client == null || _checkingScriptsPolicy) return;
    setState(() => _checkingScriptsPolicy = true);
    try {
      final policy = await client.getScriptsPolicy();
      if (mounted) {
        setState(() => _scriptsEnabled = policy.enabled);
        widget.onScriptsPolicyChanged?.call(policy.enabled);
      }
    } catch (_) {
      // Mantém o estado atual se a consulta falhar.
    } finally {
      if (mounted) {
        setState(() => _checkingScriptsPolicy = false);
      }
    }
  }

  void _emit() {
    final out = <String, String>{};
    for (final f in widget.schema.fields) {
      if (!f.isVisible(_values)) continue;
      final v = _values[f.key];
      if (v != null && v.isNotEmpty) out[f.key] = v;
    }
    widget.onChanged(out);
  }

  void _set(String key, String value) {
    setState(() => _values[key] = value);
    _emit();
  }

  /// Troca {chave} pelo valor atual; null se alguma dependência ainda está vazia.
  String? _resolve(String source) {
    var missing = false;
    final url = source.replaceAllMapped(RegExp(r'\{(\w+)\}'), (m) {
      final v = _values[m.group(1)!] ?? '';
      if (v.isEmpty) missing = true;
      return Uri.encodeQueryComponent(v);
    });
    return missing ? null : url;
  }

  Future<void> _fetch(String url, {bool force = false}) async {
    if (_loading.contains(url) || (!force && _options.containsKey(url))) return;
    setState(() {
      _loading.add(url);
      _errors.remove(url);
    });
    try {
      final client = _client;
      final host = client.currentBaseUrl;
      final list = force && url == '/api/installed-apps'
          ? await client.refreshInstalledApps()
          : await client.getActionOptions(url);
      if (mounted && host == client.currentBaseUrl) {
        setState(() => _options[url] = list);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _options[url] = const [];
          _errors[url] = _errorText(e, url);
        });
      }
    } finally {
      if (mounted) setState(() => _loading.remove(url));
    }
  }

  String _errorText(Object e, String url) {
    if (e is DioException) {
      if (url == _installedUrl) {
        final status = e.response?.statusCode;
        if (status == 401 || status == 403) {
          return tr('O PC não autorizou o acesso. Pareie o celular novamente.');
        }
        if (status == 404) return tr(_outdatedPc);
        if (e.response == null) return tr('Não foi possível conectar ao PC.');
      }
      final data = e.response?.data;
      if (data is Map && data['error'] is String) {
        return data['error'] as String;
      }
    }
    return tr('Não foi possível carregar a lista.');
  }

  @override
  Widget build(BuildContext context) {
    final schema = widget.schema;
    final muted = TextStyle(
      fontSize: 12,
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    );

    final children = <Widget>[
      if (schema.type == 'script' && _scriptsEnabled == false)
        _buildScriptDisabledBanner(context),
      if (schema.settings != null && schema.stateEvent != null)
        IntegrationWarning(schema: schema),
      if (schema.description != null) ...[
        Text(schema.description!, style: muted.copyWith(fontSize: 12)),
        const SizedBox(height: 12),
      ],
    ];

    for (final f in schema.fields) {
      if (!f.isVisible(_values)) continue;
      children
        ..add(_field(f))
        ..add(const SizedBox(height: 12));
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
  }

  Widget _buildScriptDisabledBanner(BuildContext context) {
    final warningMessage = tr(
      'A execução de scripts está desativada no seu PC. Clique com o botão direito no Command na bandeja do Windows e ative Permitir execução de scripts.',
    );
    final colors = StatusBanner.resolveColors(
      context,
      tone: StatusBannerTone.warning,
    );
    return StatusBanner(
      key: const Key('script_policy_disabled_banner'),
      tone: StatusBannerTone.warning,
      icon: Icons.warning_amber_rounded,
      iconSize: 20,
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      borderRadius: 12,
      crossAxisAlignment: CrossAxisAlignment.start,
      liveRegion: true,
      announcement: warningMessage,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            warningMessage,
            style: const TextStyle(fontSize: 13, height: 1.4),
          ),
          const SizedBox(height: 6),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              key: const Key('btn_recheck_script_policy'),
              style: TextButton.styleFrom(
                foregroundColor: colors.text,
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                minimumSize: const Size(24, 32),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: _checkingScriptsPolicy ? null : _checkScriptsPolicy,
              child: Text(
                _checkingScriptsPolicy
                    ? tr('Verificando…')
                    : tr('Verificar status novamente'),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _field(ActionField f) {
    if (widget.schema.type == 'catalog_app' && f.key == 'appId') {
      if (f.optionsSource != _installedUrl) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tr(_outdatedPc)),
            const SizedBox(height: 8),
            _genericField(f),
          ],
        );
      }
      final host = _client.currentBaseUrl;
      if (_host != host) {
        _host = host;
        _options.remove(_installedUrl);
        _errors.remove(_installedUrl);
      }
      if (!_options.containsKey(_installedUrl)) {
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _fetch(_installedUrl),
        );
      }
      return _installedAppPicker(f, _installedUrl);
    }
    return _genericField(f);
  }

  Widget _genericField(ActionField f) {
    switch (f.kind) {
      case 'select':
        return f.optionsSource != null
            ? _dynamicSelect(f)
            : _select(f, f.options);
      case 'toggle':
        return SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(f.label),
          subtitle: f.help != null ? Text(f.help!) : null,
          value: _values[f.key] == 'true',
          onChanged: (v) => _set(f.key, v ? 'true' : 'false'),
        );
      case 'number':
        return _number(f);
      case 'multiline':
        return _text(f, maxLines: 5);
      default:
        return _text(f);
    }
  }

  Widget _installedAppPicker(ActionField f, String url) {
    final apps = _options[url] ?? const <FieldOption>[];
    final loading = _loading.contains(url);
    final loaded =
        _options.containsKey(url) && !loading && _errors[url] == null;
    final selected = _values[f.key];
    final hasSelection = selected != null && selected.isNotEmpty;
    final matches = hasSelection
        ? apps.where((a) => a.value == selected)
        : const Iterable<FieldOption>.empty();
    final selectedOption = matches.isEmpty ? null : matches.first;
    final missing =
        loaded &&
        hasSelection &&
        selected.startsWith('installed:') &&
        selectedOption == null;
    final savedLegacy =
        hasSelection &&
        !selected.startsWith('installed:') &&
        selectedOption == null;
    final label =
        selectedOption?.label ??
        (loading && hasSelection && !_options.containsKey(url)
            ? tr('Carregando aplicativos...')
            : missing
            ? tr('App não encontrado')
            : savedLegacy
            ? tr('App autorizado salvo: {id}', {'id': selected})
            : tr('Selecionar aplicativo'));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        OutlinedButton.icon(
          icon: InstalledAppIcon(
            iconBase64: selectedOption?.iconBase64,
            size: 20,
          ),
          label: Text(label, overflow: TextOverflow.ellipsis),
          onPressed: loading || !loaded
              ? null
              : () => _chooseInstalledApp(f, url),
        ),
        if (missing || savedLegacy)
          TextButton(
            onPressed: loading || !loaded
                ? null
                : () => _chooseInstalledApp(f, url),
            child: Text(tr('Trocar aplicativo')),
          ),
        if (loading)
          LinearProgressIndicator(
            semanticsLabel: tr('Carregando aplicativos...'),
          ),
        if (_errors[url] != null)
          Text(
            _errors[url]!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        if (loaded && apps.isEmpty)
          Text(tr('O PC não encontrou nenhum aplicativo instalado.')),
        TextButton.icon(
          onPressed: loading ? null : () => _fetch(url, force: true),
          icon: const Icon(Icons.refresh),
          label: Text(tr('Atualizar aplicativos')),
        ),
      ],
    );
  }

  Future<void> _chooseInstalledApp(ActionField field, String url) async {
    final options = List<FieldOption>.from(_options[url] ?? const []);
    if (!mounted) return;
    final chosen = await showDialog<FieldOption>(
      context: context,
      builder: (_) => InstalledAppPickerDialog(
        apps: options,
        translate: (key) => tr(key),
        // No web o configurador é sempre o próprio PC; as chaves antigas continuam valendo.
        hostKey: kIsWeb ? '' : _client.currentBaseUrl,
        onRefresh: () async {
          await _fetch(url, force: true);
          if (_errors[url] != null) {
            throw _RefreshMessageException(_errors[url]!);
          }
          return List<FieldOption>.from(_options[url] ?? const []);
        },
      ),
    );
    if (chosen == null || !mounted) return;
    _set(field.key, chosen.value);
    widget.suggestLabel?.call(
      InstalledAppPickerLogic.displayName(chosen.label),
    );
    if (chosen.iconBase64 != null) {
      widget.suggestIcon?.call(chosen.iconBase64!);
    }
  }

  InputDecoration _decoration(
    ActionField f, {
    String? helper,
    Widget? suffix,
  }) => InputDecoration(
    labelText: f.label,
    hintText: f.hint,
    helperText: helper ?? f.help,
    helperMaxLines: 3,
    suffixText: f.unit,
    suffixIcon: suffix,
    border: const OutlineInputBorder(),
  );

  Widget _text(ActionField f, {int maxLines = 1}) {
    final maxLen = f.max?.round();
    return TextFormField(
      key: ValueKey('f_${f.key}'),
      initialValue: _values[f.key] ?? '',
      minLines: maxLines > 1 ? 3 : 1,
      maxLines: maxLines,
      maxLength: maxLen,
      autovalidateMode: (f.required || maxLen != null)
          ? AutovalidateMode.onUserInteraction
          : null,
      validator: (v) {
        final value = v ?? '';
        if (f.required && value.isEmpty) {
          return tr('Campo obrigatório.');
        }
        if (maxLen != null && value.length > maxLen) {
          return tr('Máximo de {max} caracteres.', {'max': '$maxLen'});
        }
        return null;
      },
      decoration: _decoration(f),
      onChanged: (v) => _set(f.key, v),
    );
  }

  Widget _number(ActionField f) {
    final current = double.tryParse(_values[f.key] ?? '') ?? f.min ?? 0;
    final min = f.min, max = f.max;
    // Faixa curta e limitada: slider. O resto (segundos, ms...) é digitado.
    if (min != null && max != null && max - min <= 200) {
      final v = current.clamp(min, max).toDouble();
      final unit = f.unit ?? '';
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('${f.label}: ${_fmt(v)}$unit'),
          LabeledSlider(
            label: f.label,
            value: v,
            min: min,
            max: max,
            divisions: (max - min).round().clamp(1, 200),
            valueLabel: '${_fmt(v)}$unit',
            semanticFormatterCallback: (val) => '${_fmt(val)}$unit',
            onChanged: (n) => _set(f.key, _fmt(n)),
          ),
          if (f.help != null)
            Text(
              f.help!,
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
        ],
      );
    }
    return TextFormField(
      key: ValueKey('f_${f.key}'),
      initialValue: _values[f.key] ?? '',
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      decoration: _decoration(f),
      onChanged: (v) => _set(f.key, v.replaceAll(',', '.')),
    );
  }

  static String _fmt(double v) =>
      v == v.roundToDouble() ? '${v.round()}' : v.toStringAsFixed(1);

  Widget _select(
    ActionField f,
    List<FieldOption> options, {
    String? helper,
    Widget? suffix,
  }) {
    final value = _values[f.key];
    final known = options.any((o) => o.value == value);
    return LabeledDropdownFormField<String>(
      fieldKey: ValueKey('f_${f.key}_${options.length}'),
      labelText: f.label,
      initialValue: (value != null && value.isNotEmpty) ? value : null,
      isExpanded: true,
      isDense: false,
      decoration: _decoration(f, helper: helper, suffix: suffix),
      items: [
        ...options.map(
          (o) => DropdownMenuItem(
            value: o.value,
            child: Text(o.label, overflow: TextOverflow.ellipsis),
          ),
        ),
        // Valor salvo que a lista não traz (fonte apagada, OBS fechado): continua
        // selecionável, senão salvar de novo apagaria a configuração sem aviso.
        if (value != null && value.isNotEmpty && !known)
          DropdownMenuItem(
            value: value,
            child: Text(
              tr('{value} (salvo)', {'value': value}),
              overflow: TextOverflow.ellipsis,
            ),
          ),
      ],
      onChanged: (v) {
        if (v == null) return;
        _set(f.key, v);
        // Campos que dependem deste (ex.: filtros de uma fonte) recarregam sozinhos
        // no próximo build, pela URL nova.
      },
    );
  }

  Widget _dynamicSelect(ActionField f) {
    final url = _resolve(f.optionsSource!);
    if (url == null) {
      return InputDecorator(
        decoration: _decoration(
          f,
          helper: tr('Escolha o campo acima primeiro.'),
        ),
        child: const SizedBox(height: 20),
      );
    }
    if (!_options.containsKey(url)) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _fetch(url));
    }

    final options = _options[url] ?? const [];
    final loading = _loading.contains(url);
    final error = _errors[url];
    final refresh = loading
        ? Padding(
            padding: const EdgeInsets.all(12),
            child: SizedBox(
              width: 18,
              height: 18,
              child: AccessibleProgressIndicator(
                strokeWidth: 2,
                semanticsLabel: tr('Carregando...'),
              ),
            ),
          )
        : IconButton(
            tooltip: tr('Recarregar a lista'),
            icon: const Icon(Icons.refresh),
            onPressed: () => _fetch(url, force: true),
          );

    // Sem lista (erro ou vazia) e o campo aceita texto livre: deixa digitar.
    if (options.isEmpty && !loading && (f.allowCustom || error != null)) {
      return TextFormField(
        key: ValueKey('f_${f.key}_text'),
        initialValue: _values[f.key] ?? '',
        decoration: _decoration(
          f,
          helper: error != null
              ? tr('{error} Digite o nome.', {'error': error})
              : f.help,
          suffix: refresh,
        ),
        onChanged: (v) => _set(f.key, v),
      );
    }

    return _select(
      f,
      options,
      helper: options.isEmpty && !loading ? tr('Lista vazia.') : f.help,
      suffix: refresh,
    );
  }
}

/// Aviso de integração desconectada, com atalho para a tela de configuração.
class IntegrationWarning extends StatelessWidget {
  final ActionSchema schema;

  const IntegrationWarning({super.key, required this.schema});

  static Widget? settingsPage(String? key) => IntegrationsPage.pageFor(key);

  @override
  Widget build(BuildContext context) {
    final signalR = Injector.get<SignalRService>();
    return Watch((context) {
      // Lê o signal certo para o Watch se inscrever nele.
      signalR.obsState.value;
      signalR.discordState.value;
      signalR.tuyaState.value;
      signalR.actionStates.value;
      final state = signalR.stateOf(schema.stateEvent!);
      if (state['connected'] == true) return const SizedBox.shrink();

      final page = settingsPage(schema.settings);
      final warningMessage = tr(
        '{name} não está conectado — esta ação não funciona até conectar.',
        {'name': schema.title},
      );
      return StatusBanner(
        tone: StatusBannerTone.warning,
        icon: Icons.warning_amber_rounded,
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(10),
        borderRadius: 8,
        liveRegion: true,
        announcement: warningMessage,
        trailing: page != null
            ? TextButton(
                onPressed: () => Navigator.of(
                  context,
                ).push(MaterialPageRoute(builder: (_) => page)),
                child: Text(tr('Configurar')),
              )
            : null,
        child: Text(warningMessage, style: const TextStyle(fontSize: 12)),
      );
    });
  }
}

class _RefreshMessageException implements Exception {
  final String message;

  const _RefreshMessageException(this.message);

  @override
  String toString() => message;
}
