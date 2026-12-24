import 'dart:convert';

import 'package:command/core/core.dart';
import 'package:command/src/stream_deck/actions/action_catalog.dart';
import 'package:command/src/stream_deck/actions/action_schema.dart';
import 'package:command/src/stream_deck/actions/action_type_picker_dialog.dart';
import 'package:command/src/stream_deck/actions/editors/action_editor.dart';
import 'package:command/src/stream_deck/actions/editors/hotkey_action_editor.dart';
import 'package:command/src/stream_deck/actions/schema_action_form.dart';
import 'package:material_ui/material_ui.dart';

/// Escolha de uma ação: o tipo (agrupado por categoria) e os campos dele. Um botão tem
/// uma destas para o toque e, opcionalmente, para o toque longo e o toque duplo.
///
/// Os campos vêm do catálogo do PC (GET /api/actions/schema): tipos simples viram um
/// formulário gerado ([SchemaActionForm]); os que precisam de tela própria (Discord,
/// Tuya, soundboard...) ficam em actions/editors/.
class ActionPicker extends StatefulWidget {
  final DeckAction? initial;

  /// Nova ação a cada mudança; null = "Nenhuma".
  final ValueChanged<DeckAction?> onChanged;

  /// Editando de fora do PC (celular): sem tipos que executam código.
  final bool remote;
  final List<DeckProfile> profiles;
  final String? activeProfileId;
  final ValueChanged<String> suggestLabel;
  final ValueChanged<String> suggestIcon;

  /// Rótulo do seletor; null = "Ação".
  final String? label;

  /// Tipos ocultos do seletor (ex.: `{'multi'}` dentro do editor de passos).
  final Set<String> excludeTypes;
  final CommandClient? client;

  /// Sobrescrita opcional do status da política de scripts no PC (usada em testes).
  final bool? scriptsEnabled;

  /// Chave estável do campo que abre o seletor pesquisável de ação.
  static const typePickerKey = Key('action_type_picker_trigger');
  static const scriptDisabledBannerKey = Key('script_disabled_guidance_banner');

  const ActionPicker({
    super.key,
    required this.initial,
    required this.onChanged,
    required this.remote,
    required this.suggestLabel,
    required this.suggestIcon,
    this.profiles = const [],
    this.activeProfileId,
    this.label,
    this.excludeTypes = const {},
    this.client,
    this.scriptsEnabled,
  });

  /// Abrir app, atalho, ativar janela e HTTP executam código (ou acessam a rede) a
  /// partir do PC. O backend só aceita criá-los ou alterá-los pelo configurador em
  /// localhost (ActionPolicy): no celular o seletor não oferece esses tipos e trava a
  /// ação dos botões que já os têm — o botão continua funcionando.
  static const privilegedTypes = {
    'hotkey',
    'type_text',
    'launch_app',
    'launchapp',
    'activatewindow',
    'http',
  };

  static bool isPrivilegedType(String type) =>
      privilegedTypes.contains(type.toLowerCase()) ||
      (ActionCatalog.instance.find(type)?.privileged ?? false);

  /// Atalho no formato da allowlist do PC (ex.: Ctrl+C, Win+D, F5) não é privilegiado.
  static bool isAllowlistedHotkey(DeckAction? action) {
    if (action == null || action.type.toLowerCase() != 'hotkey') return false;
    return parseAllowlistedHotkey(action.parameters['keys'] ?? '') != null;
  }

  static bool isPrivileged(DeckAction? action) {
    if (action == null) return false;
    if (isAllowlistedHotkey(action)) return false;
    if (action.type.toLowerCase() == 'catalog_app' &&
        (action.parameters['appId'] ?? '').startsWith('installed:')) {
      return true;
    }
    if (isPrivilegedType(action.type)) return true;
    if (action.type.toLowerCase() != 'multi') return false;
    final stepsJson = action.parameters['steps'];
    if (stepsJson == null || stepsJson.trim().isEmpty) return false;
    try {
      final steps = jsonDecode(stepsJson) as List;
      return steps.any((s) {
        if (s is! Map) return true;
        final rawParams = s['parameters'];
        final params = rawParams is Map
            ? rawParams.map((k, v) => MapEntry('$k', v?.toString() ?? ''))
            : const <String, String>{};
        return isPrivileged(
          DeckAction(type: '${s['type'] ?? ''}', parameters: params),
        );
      });
    } catch (_) {
      return true;
    }
  }

  @override
  State<ActionPicker> createState() => _ActionPickerState();
}

class _ActionPickerState extends State<ActionPicker> {
  final _catalog = ActionCatalog.instance;
  late String _type;
  late Map<String, String> _params;
  bool? _scriptsEnabled;

  /// App instalado é privilegiado, mas o celular pareado pode trocá-lo: o PC valida o ID.
  late final bool _locked =
      widget.remote &&
      ActionPicker.isPrivileged(widget.initial) &&
      widget.initial?.type != 'catalog_app';

  CommandClient? _resolveClient() {
    if (widget.client != null) return widget.client;
    try {
      return Injector.get<CommandClient>();
    } catch (_) {
      return null;
    }
  }

  Future<void> _refreshScriptsPolicy() async {
    final client = _resolveClient();
    if (client == null) return;
    try {
      final policy = await client.getScriptsPolicy();
      if (mounted) {
        setState(() => _scriptsEnabled = policy.enabled);
      }
    } catch (_) {
      // Ignora erro de rede ou bridge antiga sem /api/v1/security/scripts.
    }
  }

  @override
  void initState() {
    super.initState();
    final a = widget.initial;
    _type = a == null || a.type == 'none'
        ? 'none'
        : (a.type == 'launchApp' ? 'launch_app' : a.type);
    _params = Map<String, String>.from(a?.parameters ?? const {});
    if (_type == 'script' ||
        _catalog.schemas.value.any((s) => s.type == 'script')) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _refreshScriptsPolicy(),
      );
    }
  }

  void _emit() {
    if (_locked) return; // a ação travada segue como está
    widget.onChanged(
      _type == 'none'
          ? null
          : DeckAction(type: _type, parameters: Map.of(_params)),
    );
  }

  void _selectType(String type) {
    setState(() {
      if (type != _type) _params = {};
      _type = type;
    });
    _emit();
  }

  void _setParams(Map<String, String> p) {
    setState(() => _params = p);
    _emit();
  }

  List<ActionSchema> get _available {
    final excluded = widget.excludeTypes.map((t) => t.toLowerCase()).toSet();
    return _catalog.schemas.value
        .where((s) => !excluded.contains(s.type.toLowerCase()))
        .where((s) => !widget.remote || _locked || _phoneCanCreate(s))
        .toList();
  }

  /// No celular: atalho só entra se a tecla passar na allowlist do PC.
  /// App do catálogo já não é privilegiado. Caminho livre, janela e HTTP continuam no PC.
  bool _phoneCanCreate(ActionSchema schema) =>
      !schema.privileged ||
      schema.type == 'hotkey' ||
      schema.type == 'catalog_app';

  @override
  Widget build(BuildContext context) {
    return Watch((context) {
      _catalog.schemas.value;
      final effectiveScriptsEnabled =
          widget.scriptsEnabled ??
          _scriptsEnabled ??
          _catalog.scriptsEnabled.value;
      final schema = _catalog.find(_type);
      final schemaFormHandlesScriptBanner =
          !_locked &&
          schema != null &&
          schema.editor == null &&
          schema.fields.isNotEmpty;
      final showScriptDisabledBanner =
          _type.toLowerCase() == 'script' &&
          effectiveScriptsEnabled == false &&
          !schemaFormHandlesScriptBanner;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_locked) ...[_lockedNotice(), const SizedBox(height: 16)],
          _typePicker(context, scriptsEnabled: effectiveScriptsEnabled),
          if (showScriptDisabledBanner) ...[
            const SizedBox(height: 12),
            _scriptDisabledNotice(),
          ],
          const SizedBox(height: 16),
          _editor(scriptsEnabled: effectiveScriptsEnabled),
        ],
      );
    });
  }

  Future<void> _openTypePicker(
    BuildContext context, {
    bool? scriptsEnabled,
  }) async {
    final available = _available;
    if (widget.scriptsEnabled == null &&
        available.any((s) => s.type == 'script')) {
      await _refreshScriptsPolicy();
      if (!mounted || !context.mounted) return;
    }
    final picked = await showDialog<String>(
      context: context,
      builder: (_) => ActionTypePickerDialog(
        schemas: available,
        currentType: _type,
        title: widget.label ?? tr('Escolher ação'),
        scriptsEnabled:
            widget.scriptsEnabled ?? _scriptsEnabled ?? scriptsEnabled,
      ),
    );
    if (!mounted || picked == null) return;
    _selectType(picked);
  }

  /// Seletor de tipo que abre o diálogo pesquisável agrupado por categoria.
  Widget _typePicker(BuildContext context, {bool? scriptsEnabled}) {
    final schemas = _available;
    ActionSchema? currentSchema;
    for (final s in schemas) {
      if (s.type == _type) {
        currentSchema = s;
        break;
      }
    }

    final Widget valueChild;
    final String valueLabel;
    if (_type == 'none') {
      valueLabel = tr('Nenhuma');
      valueChild = Text(valueLabel, overflow: TextOverflow.ellipsis);
    } else if (currentSchema != null) {
      final showScriptDisabled =
          currentSchema.type == 'script' && scriptsEnabled == false;
      valueLabel = showScriptDisabled
          ? '${currentSchema.title} (${tr('Desativado no PC')})'
          : currentSchema.title;
      valueChild = Row(
        children: [
          Icon(currentSchema.iconData, size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Text(currentSchema.title, overflow: TextOverflow.ellipsis),
          ),
          if (showScriptDisabled) ...[
            const SizedBox(width: 8),
            const ScriptDisabledBadge(
              key: Key('action_picker_script_disabled_badge'),
            ),
          ],
        ],
      );
    } else {
      // Tipo que este PC não anuncia (botão de uma versão mais nova/antiga).
      valueLabel = tr('{type} (desconhecido)', {'type': _type});
      valueChild = Text(valueLabel, overflow: TextOverflow.ellipsis);
    }

    final fieldLabel = widget.label ?? tr('Ação');

    return AccessibleSurface(
      key: ActionPicker.typePickerKey,
      enableInkSplash: true,
      excludeSemantics: true,
      minHeight: 48,
      borderRadius: BorderRadius.circular(4),
      semanticLabel: '$fieldLabel: $valueLabel',
      onTap: _locked
          ? null
          : () => _openTypePicker(context, scriptsEnabled: scriptsEnabled),
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: fieldLabel,
          border: const OutlineInputBorder(),
          enabled: !_locked,
          suffixIcon: const Icon(Icons.arrow_drop_down),
        ),
        child: valueChild,
      ),
    );
  }

  /// Campos do tipo escolhido: tela própria ou formulário gerado pelo schema.
  Widget _editor({bool? scriptsEnabled}) {
    final schema = _catalog.find(_type);
    if (_locked || schema == null) return const SizedBox.shrink();

    // A chave pelo tipo recria o editor (e o estado dele) ao trocar de tipo.
    final key = ValueKey('editor_${schema.type}');
    final args = ActionEditorArgs(
      initial: _params,
      onChanged: _setParams,
      suggestLabel: widget.suggestLabel,
      suggestIcon: widget.suggestIcon,
      remote: widget.remote,
      profiles: widget.profiles,
      activeProfileId: widget.activeProfileId,
    );

    final custom = schema.editor != null
        ? buildCustomActionEditor(schema.editor!, args)
        : null;
    if (custom != null) return KeyedSubtree(key: key, child: custom);

    if (schema.fields.isEmpty) {
      return schema.description != null
          ? EditorHint(schema.description!)
          : const SizedBox.shrink();
    }
    return SchemaActionForm(
      key: key,
      schema: schema,
      initial: _params,
      onChanged: _setParams,
      suggestLabel: widget.suggestLabel,
      suggestIcon: widget.suggestIcon,
      client: widget.client,
      initialScriptsEnabled: scriptsEnabled,
      onScriptsPolicyChanged: (enabled) {
        if (mounted) {
          setState(() => _scriptsEnabled = enabled);
        }
      },
    );
  }

  /// Aviso quando o tipo 'script' está selecionado, mas a execução de scripts está desativada no PC.
  Widget _scriptDisabledNotice() {
    final guidance = tr(
      'A execução de scripts está desativada no PC. Ative "Permitir execução de scripts" no ícone do Command na bandeja do Windows para executar este botão.',
    );
    return StatusBanner(
      key: ActionPicker.scriptDisabledBannerKey,
      tone: StatusBannerTone.warning,
      icon: Icons.terminal_outlined,
      iconSize: 22,
      padding: const EdgeInsets.all(12),
      borderRadius: 8,
      crossAxisAlignment: CrossAxisAlignment.start,
      liveRegion: true,
      announcement: '${tr('Desativado no PC')}. $guidance',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            tr('Desativado no PC'),
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 4),
          Text(guidance),
        ],
      ),
    );
  }

  /// Aviso no lugar dos campos de uma ação que só pode mudar no PC.
  Widget _lockedNotice() {
    final a = widget.initial!;
    final String summary;
    switch (a.type) {
      case 'hotkey':
        summary = tr('Atalho: {keys}', {'keys': a.parameters['keys'] ?? ''});
      case 'type_text':
        final raw = (a.parameters['text'] ?? '')
            .replaceAll(RegExp(r'\s+'), ' ')
            .trim();
        final preview = raw.length > 40 ? '${raw.substring(0, 40)}…' : raw;
        summary = tr('Digitar texto: {text}', {'text': preview});
      case 'launch_app':
      case 'launchApp':
        summary = tr('Abre: {path}', {'path': a.parameters['path'] ?? ''});
      case 'http':
        summary = tr('Requisição: {url}', {'url': a.parameters['url'] ?? ''});
      case 'multi':
        summary = tr('Multi-ação');
      default:
        summary = _catalog.find(a.type)?.title ?? a.type;
    }
    return StatusBanner(
      tone: StatusBannerTone.warning,
      icon: Icons.lock_outline,
      iconSize: 24,
      padding: const EdgeInsets.all(12),
      borderRadius: 8,
      crossAxisAlignment: CrossAxisAlignment.start,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(summary, style: const TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(height: 4),
          Text(
            tr(
              'Ações que abrem programas, enviam atalhos ou fazem requisições '
              'só podem ser alteradas no configurador do PC (http://localhost:4787). '
              'Aqui você pode mudar o nome, o ícone e as cores.',
            ),
          ),
        ],
      ),
    );
  }
}
