import 'package:command/core/core.dart';
import 'package:command/src/stream_deck/actions/editors/action_editor.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

/// Ordem canônica dos modificadores aceitos por `KeyAllowlist` no PC.
const hotkeyModifiers = <String>['Ctrl', 'Shift', 'Alt', 'Win'];

/// Presets comuns compatíveis com `KeyAllowlist`.
const hotkeyPresets = <({String keys, String label})>[
  (keys: 'Win+D', label: 'Área de trabalho'),
  (keys: 'Alt+Tab', label: 'Alternar janela'),
  (keys: 'Ctrl+C', label: 'Copiar'),
  (keys: 'Ctrl+V', label: 'Colar'),
  (keys: 'Ctrl+Z', label: 'Desfazer'),
  (keys: 'Ctrl+S', label: 'Salvar'),
  (keys: 'Win', label: 'Menu Iniciar'),
  (keys: 'Esc', label: 'Esc'),
  (keys: 'Enter', label: 'Enter'),
  (keys: 'Space', label: 'Espaço'),
  (keys: 'F5', label: 'Atualizar'),
  (keys: 'F11', label: 'Tela cheia'),
  (keys: 'PrtSc', label: 'Print'),
];

enum HotkeyCategory { navigation, function, media, alphanumeric }

typedef HotkeyOption = ({String key, String label});

/// Teclas agrupadas por categoria, todas compatíveis com `KeyAllowlist`.
final Map<HotkeyCategory, List<HotkeyOption>> hotkeyCategories = {
  HotkeyCategory.navigation: const [
    (key: 'Esc', label: 'Esc'),
    (key: 'Tab', label: 'Tab'),
    (key: 'Enter', label: 'Enter'),
    (key: 'Backspace', label: 'Backspace'),
    (key: 'Space', label: 'Espaço'),
    (key: 'Delete', label: 'Delete'),
    (key: 'Insert', label: 'Insert'),
    (key: 'Home', label: 'Home'),
    (key: 'End', label: 'End'),
    (key: 'PageUp', label: 'PageUp'),
    (key: 'PageDown', label: 'PageDown'),
    (key: 'Up', label: 'Seta cima'),
    (key: 'Down', label: 'Seta baixo'),
    (key: 'Left', label: 'Seta esquerda'),
    (key: 'Right', label: 'Seta direita'),
    (key: 'PrtSc', label: 'Print'),
    (key: 'Apps', label: 'Menu de contexto'),
    (key: 'Win', label: 'Menu Iniciar'),
  ],
  HotkeyCategory.function: [
    for (var i = 1; i <= 12; i++) (key: 'F$i', label: 'F$i'),
  ],
  HotkeyCategory.media: const [
    (key: 'Volume_Mute', label: 'Mudo'),
    (key: 'Volume_Down', label: 'Volume −'),
    (key: 'Volume_Up', label: 'Volume +'),
    (key: 'Media_Play_Pause', label: 'Play / Pause'),
    (key: 'Media_Next', label: 'Próxima faixa'),
    (key: 'Media_Prev', label: 'Faixa anterior'),
    (key: 'Media_Stop', label: 'Parar mídia'),
  ],
  HotkeyCategory.alphanumeric: [
    for (var code = 65; code <= 90; code++)
      (key: String.fromCharCode(code), label: String.fromCharCode(code)),
    for (var d = 0; d <= 9; d++) (key: '$d', label: '$d'),
    for (final sym in const ['-', '=', '[', ']', r'\', '/', ',', '.'])
      (key: sym, label: sym),
  ],
};

/// Mapa case-insensitive de nomes aceitos por `KeyAllowlist.cs` -> nome canônico.
final Map<String, String> _canonicalNamedKeys = {
  'esc': 'Esc',
  'escape': 'Esc',
  'tab': 'Tab',
  'enter': 'Enter',
  'return': 'Enter',
  'backspace': 'Backspace',
  'bs': 'Backspace',
  'bksp': 'Backspace',
  'space': 'Space',
  'delete': 'Delete',
  'del': 'Delete',
  'insert': 'Insert',
  'ins': 'Insert',
  'home': 'Home',
  'end': 'End',
  'pgup': 'PageUp',
  'pageup': 'PageUp',
  'pgdn': 'PageDown',
  'pagedown': 'PageDown',
  'up': 'Up',
  'down': 'Down',
  'left': 'Left',
  'right': 'Right',
  'win': 'Win',
  'lwin': 'Win',
  'rwin': 'Win',
  'apps': 'Apps',
  'prtsc': 'PrtSc',
  'printscreen': 'PrtSc',
  'volume_mute': 'Volume_Mute',
  'mute': 'Volume_Mute',
  'volume_down': 'Volume_Down',
  'volume_up': 'Volume_Up',
  'media_next': 'Media_Next',
  'next': 'Media_Next',
  'media_prev': 'Media_Prev',
  'prev': 'Media_Prev',
  'media_stop': 'Media_Stop',
  'stop': 'Media_Stop',
  'media_play_pause': 'Media_Play_Pause',
  'play_pause': 'Media_Play_Pause',
  for (var i = 1; i <= 12; i++) 'f$i': 'F$i',
};

const _canonicalModifiers = <String, String>{
  'ctrl': 'Ctrl',
  'control': 'Ctrl',
  'shift': 'Shift',
  'alt': 'Alt',
  'win': 'Win',
  'windows': 'Win',
  'meta': 'Win',
};

final _safeSingleChar = RegExp(r'^[A-Za-z0-9\-=\[\]\\/,\.]$');

/// Representação estruturada de um atalho compatível com `KeyAllowlist`.
class ParsedHotkey {
  final Set<String> modifiers;
  final String baseKey;

  const ParsedHotkey({required this.modifiers, required this.baseKey});

  String format() => formatHotkeyCombination(modifiers, baseKey);
}

/// Formata modificadores (na ordem canônica) + tecla base no padrão `KeyAllowlist`.
String formatHotkeyCombination(Set<String> modifiers, String baseKey) {
  final parts = <String>[
    for (final mod in hotkeyModifiers)
      if (modifiers.contains(mod) &&
          !(mod == 'Win' && baseKey.toLowerCase() == 'win'))
        mod,
    baseKey,
  ];
  return parts.join('+');
}

/// Faz parse de uma string no formato `KeyAllowlist` (ex.: `Ctrl+Shift+F5`, `F5`).
/// Retorna `null` para sequências SendKeys legadas (ex.: `^C`, `{F5}`) ou inválidas.
ParsedHotkey? parseAllowlistedHotkey(String input) {
  final raw = input.trim();
  if (raw.isEmpty) return null;
  if (raw.contains(RegExp(r'''[;&|`$<>"'\n\r\x00]'''))) return null;

  final direct = _canonicalNamedKeys[raw.toLowerCase()];
  if (direct != null) {
    return ParsedHotkey(modifiers: const {}, baseKey: direct);
  }

  final parts = raw
      .split('+')
      .map((p) => p.trim())
      .where((p) => p.isNotEmpty)
      .toList();
  if (parts.isEmpty) return null;

  if (parts.length == 1) {
    final token = parts.first;
    if (token.length == 1 && _safeSingleChar.hasMatch(token)) {
      return ParsedHotkey(modifiers: const {}, baseKey: token.toUpperCase());
    }
    return null;
  }

  final mods = <String>{};
  for (var i = 0; i < parts.length - 1; i++) {
    final mod = _canonicalModifiers[parts[i].toLowerCase()];
    if (mod == null) return null;
    mods.add(mod);
  }

  final last = parts.last;
  final namedBase = _canonicalNamedKeys[last.toLowerCase()];
  if (namedBase != null) {
    if (namedBase == 'Win') mods.remove('Win');
    return ParsedHotkey(modifiers: mods, baseKey: namedBase);
  }
  if (last.length == 1 && _safeSingleChar.hasMatch(last)) {
    return ParsedHotkey(modifiers: mods, baseKey: last.toUpperCase());
  }
  return null;
}

/// Retorna true se `key` for um modificador puro (não deve concluir a gravação sozinho).
bool isModifierLogicalKey(LogicalKeyboardKey key) =>
    key == LogicalKeyboardKey.control ||
    key == LogicalKeyboardKey.controlLeft ||
    key == LogicalKeyboardKey.controlRight ||
    key == LogicalKeyboardKey.shift ||
    key == LogicalKeyboardKey.shiftLeft ||
    key == LogicalKeyboardKey.shiftRight ||
    key == LogicalKeyboardKey.alt ||
    key == LogicalKeyboardKey.altLeft ||
    key == LogicalKeyboardKey.altRight ||
    key == LogicalKeyboardKey.meta ||
    key == LogicalKeyboardKey.metaLeft ||
    key == LogicalKeyboardKey.metaRight;

/// Converte uma `LogicalKeyboardKey` capturada pelo Flutter para o nome aceito
/// por `KeyAllowlist.cs`, ou retorna `null` se não for suportada.
String? logicalKeyToAllowlistName(LogicalKeyboardKey key) {
  final mapped = _logicalKeyMap[key];
  if (mapped != null) return mapped;

  final label = key.keyLabel;
  if (label.length == 1 && _safeSingleChar.hasMatch(label)) {
    return label.toUpperCase();
  }
  return null;
}

final Map<LogicalKeyboardKey, String> _logicalKeyMap = {
  LogicalKeyboardKey.escape: 'Esc',
  LogicalKeyboardKey.tab: 'Tab',
  LogicalKeyboardKey.enter: 'Enter',
  LogicalKeyboardKey.numpadEnter: 'Enter',
  LogicalKeyboardKey.backspace: 'Backspace',
  LogicalKeyboardKey.space: 'Space',
  LogicalKeyboardKey.delete: 'Delete',
  LogicalKeyboardKey.insert: 'Insert',
  LogicalKeyboardKey.home: 'Home',
  LogicalKeyboardKey.end: 'End',
  LogicalKeyboardKey.pageUp: 'PageUp',
  LogicalKeyboardKey.pageDown: 'PageDown',
  LogicalKeyboardKey.arrowUp: 'Up',
  LogicalKeyboardKey.arrowDown: 'Down',
  LogicalKeyboardKey.arrowLeft: 'Left',
  LogicalKeyboardKey.arrowRight: 'Right',
  LogicalKeyboardKey.printScreen: 'PrtSc',
  LogicalKeyboardKey.contextMenu: 'Apps',
  LogicalKeyboardKey.audioVolumeMute: 'Volume_Mute',
  LogicalKeyboardKey.audioVolumeDown: 'Volume_Down',
  LogicalKeyboardKey.audioVolumeUp: 'Volume_Up',
  LogicalKeyboardKey.mediaPlayPause: 'Media_Play_Pause',
  LogicalKeyboardKey.mediaTrackNext: 'Media_Next',
  LogicalKeyboardKey.mediaTrackPrevious: 'Media_Prev',
  LogicalKeyboardKey.mediaStop: 'Media_Stop',
  LogicalKeyboardKey.f1: 'F1',
  LogicalKeyboardKey.f2: 'F2',
  LogicalKeyboardKey.f3: 'F3',
  LogicalKeyboardKey.f4: 'F4',
  LogicalKeyboardKey.f5: 'F5',
  LogicalKeyboardKey.f6: 'F6',
  LogicalKeyboardKey.f7: 'F7',
  LogicalKeyboardKey.f8: 'F8',
  LogicalKeyboardKey.f9: 'F9',
  LogicalKeyboardKey.f10: 'F10',
  LogicalKeyboardKey.f11: 'F11',
  LogicalKeyboardKey.f12: 'F12',
  LogicalKeyboardKey.digit0: '0',
  LogicalKeyboardKey.digit1: '1',
  LogicalKeyboardKey.digit2: '2',
  LogicalKeyboardKey.digit3: '3',
  LogicalKeyboardKey.digit4: '4',
  LogicalKeyboardKey.digit5: '5',
  LogicalKeyboardKey.digit6: '6',
  LogicalKeyboardKey.digit7: '7',
  LogicalKeyboardKey.digit8: '8',
  LogicalKeyboardKey.digit9: '9',
  LogicalKeyboardKey.numpad0: '0',
  LogicalKeyboardKey.numpad1: '1',
  LogicalKeyboardKey.numpad2: '2',
  LogicalKeyboardKey.numpad3: '3',
  LogicalKeyboardKey.numpad4: '4',
  LogicalKeyboardKey.numpad5: '5',
  LogicalKeyboardKey.numpad6: '6',
  LogicalKeyboardKey.numpad7: '7',
  LogicalKeyboardKey.numpad8: '8',
  LogicalKeyboardKey.numpad9: '9',
  LogicalKeyboardKey.keyA: 'A',
  LogicalKeyboardKey.keyB: 'B',
  LogicalKeyboardKey.keyC: 'C',
  LogicalKeyboardKey.keyD: 'D',
  LogicalKeyboardKey.keyE: 'E',
  LogicalKeyboardKey.keyF: 'F',
  LogicalKeyboardKey.keyG: 'G',
  LogicalKeyboardKey.keyH: 'H',
  LogicalKeyboardKey.keyI: 'I',
  LogicalKeyboardKey.keyJ: 'J',
  LogicalKeyboardKey.keyK: 'K',
  LogicalKeyboardKey.keyL: 'L',
  LogicalKeyboardKey.keyM: 'M',
  LogicalKeyboardKey.keyN: 'N',
  LogicalKeyboardKey.keyO: 'O',
  LogicalKeyboardKey.keyP: 'P',
  LogicalKeyboardKey.keyQ: 'Q',
  LogicalKeyboardKey.keyR: 'R',
  LogicalKeyboardKey.keyS: 'S',
  LogicalKeyboardKey.keyT: 'T',
  LogicalKeyboardKey.keyU: 'U',
  LogicalKeyboardKey.keyV: 'V',
  LogicalKeyboardKey.keyW: 'W',
  LogicalKeyboardKey.keyX: 'X',
  LogicalKeyboardKey.keyY: 'Y',
  LogicalKeyboardKey.keyZ: 'Z',
  LogicalKeyboardKey.minus: '-',
  LogicalKeyboardKey.numpadSubtract: '-',
  LogicalKeyboardKey.equal: '=',
  LogicalKeyboardKey.numpadEqual: '=',
  LogicalKeyboardKey.bracketLeft: '[',
  LogicalKeyboardKey.bracketRight: ']',
  LogicalKeyboardKey.backslash: r'\',
  LogicalKeyboardKey.slash: '/',
  LogicalKeyboardKey.numpadDivide: '/',
  LogicalKeyboardKey.comma: ',',
  LogicalKeyboardKey.numpadComma: ',',
  LogicalKeyboardKey.period: '.',
  LogicalKeyboardKey.numpadDecimal: '.',
};

/// Editor de atalho de teclado compartilhado entre PC e celular.
///
/// Oferece captura por pressão de teclas (Record), chips de modificadores,
/// seletor categorizado compatível com `KeyAllowlist` e, apenas no PC
/// (`!args.remote`), um campo expansível para sintaxe SendKeys legada.
class HotkeyActionEditor extends StatefulWidget {
  final ActionEditorArgs args;

  const HotkeyActionEditor({super.key, required this.args});

  @override
  State<HotkeyActionEditor> createState() => _HotkeyActionEditorState();
}

class _HotkeyActionEditorState extends State<HotkeyActionEditor> {
  final FocusNode _recordFocusNode = FocusNode(debugLabel: 'hotkey_record');
  late final TextEditingController _rawController;

  late String _rawValue;
  final Set<String> _modifiers = {};
  String? _baseKey;
  HotkeyCategory _category = HotkeyCategory.navigation;

  bool _recording = false;
  Set<String> _heldRecordingModifiers = const {};
  String? _captureError;

  bool get _isLegacyValue =>
      _rawValue.isNotEmpty && parseAllowlistedHotkey(_rawValue) == null;

  @override
  void initState() {
    super.initState();
    _rawValue = widget.args.initial['keys'] ?? '';
    _rawController = TextEditingController(text: _rawValue);
    _syncStructuredFromRaw(_rawValue);
    _recordFocusNode.addListener(_onRecordFocusChange);
  }

  @override
  void dispose() {
    _recordFocusNode.removeListener(_onRecordFocusChange);
    _recordFocusNode.dispose();
    _rawController.dispose();
    super.dispose();
  }

  void _onRecordFocusChange() {
    if (!_recordFocusNode.hasFocus && _recording && mounted) {
      setState(() {
        _recording = false;
        _heldRecordingModifiers = const {};
      });
    }
  }

  void _syncStructuredFromRaw(String raw) {
    final parsed = parseAllowlistedHotkey(raw);
    _modifiers.clear();
    if (parsed == null) {
      _baseKey = null;
      return;
    }
    _modifiers.addAll(parsed.modifiers);
    _baseKey = parsed.baseKey;
    _category = _categoryForKey(parsed.baseKey) ?? _category;
  }

  HotkeyCategory? _categoryForKey(String key) {
    for (final entry in hotkeyCategories.entries) {
      if (entry.value.any((o) => o.key == key)) return entry.key;
    }
    return null;
  }

  void _emit(String value) {
    _rawValue = value;
    if (_rawController.text != value) {
      _rawController.value = TextEditingValue(
        text: value,
        selection: TextSelection.collapsed(offset: value.length),
      );
    }
    widget.args.onChanged(value.isEmpty ? {} : {'keys': value});
  }

  void _startRecording() {
    setState(() {
      _recording = true;
      _heldRecordingModifiers = _currentHardwareModifiers();
      _captureError = null;
    });
    _recordFocusNode.requestFocus();
  }

  void _cancelRecording() {
    setState(() {
      _recording = false;
      _heldRecordingModifiers = const {};
      _captureError = null;
    });
    _recordFocusNode.unfocus();
  }

  void _clearShortcut() {
    setState(() {
      _recording = false;
      _heldRecordingModifiers = const {};
      _captureError = null;
      _modifiers.clear();
      _baseKey = null;
    });
    _emit('');
  }

  Set<String> _currentHardwareModifiers() {
    final hw = HardwareKeyboard.instance;
    return {
      if (hw.isControlPressed) 'Ctrl',
      if (hw.isShiftPressed) 'Shift',
      if (hw.isAltPressed) 'Alt',
      if (hw.isMetaPressed) 'Win',
    };
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (!_recording) return KeyEventResult.ignored;

    if (event is KeyUpEvent) {
      setState(() => _heldRecordingModifiers = _currentHardwareModifiers());
      return KeyEventResult.handled;
    }
    if (event is! KeyDownEvent) {
      return KeyEventResult.handled;
    }

    final logical = event.logicalKey;
    if (isModifierLogicalKey(logical)) {
      setState(() {
        _heldRecordingModifiers = _currentHardwareModifiers();
        _captureError = null;
      });
      return KeyEventResult.handled;
    }

    final baseKey = logicalKeyToAllowlistName(logical);
    if (baseKey == null) {
      setState(() => _captureError = tr('Tecla não suportada para atalho.'));
      return KeyEventResult.handled;
    }

    final mods = _currentHardwareModifiers();
    if (baseKey == 'Win') mods.remove('Win');
    final formatted = formatHotkeyCombination(mods, baseKey);

    setState(() {
      _recording = false;
      _heldRecordingModifiers = const {};
      _captureError = null;
      _modifiers
        ..clear()
        ..addAll(mods);
      _baseKey = baseKey;
      _category = _categoryForKey(baseKey) ?? _category;
    });
    _recordFocusNode.unfocus();
    _emit(formatted);
    return KeyEventResult.handled;
  }

  void _toggleModifier(String mod, bool selected) {
    setState(() {
      _captureError = null;
      if (selected) {
        _modifiers.add(mod);
      } else {
        _modifiers.remove(mod);
      }
      if (_baseKey != null) {
        if (_baseKey == 'Win') _modifiers.remove('Win');
        _emit(formatHotkeyCombination(_modifiers, _baseKey!));
      }
    });
  }

  void _selectBaseKey(String? key) {
    if (key == null) return;
    setState(() {
      _captureError = null;
      _baseKey = key;
      if (key == 'Win') _modifiers.remove('Win');
      _category = _categoryForKey(key) ?? _category;
    });
    _emit(formatHotkeyCombination(_modifiers, key));
  }

  void _selectPreset(String presetKeys) {
    final parsed = parseAllowlistedHotkey(presetKeys);
    setState(() {
      _recording = false;
      _heldRecordingModifiers = const {};
      _captureError = null;
      _modifiers.clear();
      if (parsed != null) {
        _modifiers.addAll(parsed.modifiers);
        _baseKey = parsed.baseKey;
        _category = _categoryForKey(parsed.baseKey) ?? _category;
      }
    });
    _recordFocusNode.unfocus();
    _emit(parsed?.format() ?? presetKeys);
  }

  void _onRawChanged(String value) {
    setState(() {
      _captureError = null;
      _rawValue = value;
      _syncStructuredFromRaw(value);
    });
    widget.args.onChanged(value.isEmpty ? {} : {'keys': value});
  }

  String _categoryLabel(HotkeyCategory category) => switch (category) {
    HotkeyCategory.navigation => tr('Navegação'),
    HotkeyCategory.function => tr('Função'),
    HotkeyCategory.media => tr('Mídia'),
    HotkeyCategory.alphanumeric => tr('Letras e números'),
  };

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final currentOptions = hotkeyCategories[_category]!;
    final dropdownKeyValue = currentOptions.any((o) => o.key == _baseKey)
        ? _baseKey
        : null;

    final recordingPreview = _heldRecordingModifiers.isEmpty
        ? tr('Pressione a combinação de teclas…')
        : '${[for (final mod in hotkeyModifiers)
            if (_heldRecordingModifiers.contains(mod)) mod].join('+')} + …';
    final statusAnnouncement = _recording
        ? tr('Pressione a combinação de teclas…')
        : (_rawValue.isEmpty ? tr('Nenhum atalho definido') : _rawValue);

    return Focus(
      focusNode: _recordFocusNode,
      onKeyEvent: _handleKeyEvent,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Cartão de pré-visualização e controle de gravação
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: _recording
                  ? cs.primaryContainer.withValues(alpha: 0.35)
                  : cs.surfaceContainerHighest.withValues(alpha: 0.35),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: _recording ? cs.primary : cs.outlineVariant,
                width: _recording ? 1.5 : 1,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(
                      _recording
                          ? Icons.fiber_manual_record
                          : Icons.keyboard_outlined,
                      size: 18,
                      color: _recording ? cs.error : cs.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: AccessibleStatusRegion(
                        announcement: statusAnnouncement,
                        assertiveness: Assertiveness.polite,
                        child: Text(
                          _recording
                              ? recordingPreview
                              : (_rawValue.isEmpty
                                    ? tr('Nenhum atalho definido')
                                    : _rawValue),
                          style: TextStyle(
                            fontFamily: _recording || _rawValue.isEmpty
                                ? null
                                : 'monospace',
                            fontSize: 15,
                            fontWeight: _rawValue.isEmpty && !_recording
                                ? FontWeight.normal
                                : FontWeight.w600,
                            color: _rawValue.isEmpty && !_recording
                                ? cs.onSurfaceVariant
                                : cs.onSurface,
                          ),
                        ),
                      ),
                    ),
                    if (_isLegacyValue && !_recording) ...[
                      const SizedBox(width: 8),
                      Chip(
                        label: Text(
                          tr('Legado (SendKeys)'),
                          style: const TextStyle(fontSize: 12),
                        ),
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (!_recording)
                      FilledButton.tonalIcon(
                        key: const Key('hotkey_record_button'),
                        onPressed: _startRecording,
                        icon: const Icon(Icons.fiber_manual_record, size: 16),
                        label: Text(tr('Gravar')),
                      )
                    else
                      OutlinedButton.icon(
                        key: const Key('hotkey_cancel_button'),
                        onPressed: _cancelRecording,
                        icon: const Icon(Icons.close, size: 16),
                        label: Text(tr('Cancelar')),
                      ),
                    if (_rawValue.isNotEmpty && !_recording)
                      TextButton.icon(
                        key: const Key('hotkey_clear_button'),
                        onPressed: _clearShortcut,
                        icon: const Icon(Icons.backspace_outlined, size: 16),
                        label: Text(tr('Limpar')),
                      ),
                  ],
                ),
                if (_captureError != null) ...[
                  const SizedBox(height: 6),
                  AccessibleStatusRegion(
                    announcement: _captureError,
                    assertiveness: Assertiveness.assertive,
                    child: Text(
                      _captureError!,
                      style: TextStyle(fontSize: 12, color: cs.error),
                    ),
                  ),
                ],
              ],
            ),
          ),

          const SizedBox(height: 12),

          // Chips de modificadores
          Text(
            tr('Modificadores'),
            style: Theme.of(
              context,
            ).textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final mod in hotkeyModifiers)
                FilterChip(
                  key: Key('hotkey_mod_$mod'),
                  label: Text(mod),
                  selected: _modifiers.contains(mod),
                  onSelected: (selected) => _toggleModifier(mod, selected),
                ),
            ],
          ),

          const SizedBox(height: 12),

          // Seletor categorizado de teclas
          Text(
            tr('Escolher tecla'),
            style: Theme.of(
              context,
            ).textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final cat in HotkeyCategory.values)
                ChoiceChip(
                  key: Key('hotkey_cat_${cat.name}'),
                  label: Text(_categoryLabel(cat)),
                  selected: _category == cat,
                  onSelected: (selected) {
                    if (selected) setState(() => _category = cat);
                  },
                ),
            ],
          ),
          const SizedBox(height: 8),
          DropdownButtonFormField<String>(
            key: ValueKey('hotkey_key_${_category.name}_$dropdownKeyValue'),
            initialValue: dropdownKeyValue,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: tr('Tecla'),
              border: const OutlineInputBorder(),
              isDense: true,
            ),
            items: [
              for (final opt in currentOptions)
                DropdownMenuItem<String>(
                  value: opt.key,
                  child: Text(
                    opt.label == opt.key
                        ? opt.key
                        : '${tr(opt.label)} (${opt.key})',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: _selectBaseKey,
          ),

          const SizedBox(height: 12),

          // Atalhos comuns (presets)
          Text(
            tr('Atalhos comuns'),
            style: Theme.of(
              context,
            ).textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final preset in hotkeyPresets)
                ActionChip(
                  key: Key('hotkey_preset_${preset.keys}'),
                  label: Text('${tr(preset.label)} (${preset.keys})'),
                  onPressed: () => _selectPreset(preset.keys),
                ),
            ],
          ),

          // Entrada manual de SendKeys apenas no PC (!args.remote)
          if (!widget.args.remote) ...[
            const SizedBox(height: 8),
            ExpansionTile(
              key: const Key('hotkey_raw_expansion'),
              tilePadding: EdgeInsets.zero,
              initiallyExpanded: _isLegacyValue,
              title: Text(
                tr('Sintaxe avançada (SendKeys)'),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: cs.onSurfaceVariant,
                  fontWeight: FontWeight.w600,
                ),
              ),
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 4, bottom: 4),
                  child: TextFormField(
                    key: const Key('hotkey_raw_input'),
                    controller: _rawController,
                    decoration: InputDecoration(
                      labelText: tr('Teclas (SendKeys)'),
                      hintText: '^C',
                      helperText: tr(
                        '^ = Ctrl, + = Shift, % = Alt, # = Win, {ENTER}, {F5}…',
                      ),
                      border: const OutlineInputBorder(),
                      isDense: true,
                    ),
                    onChanged: _onRawChanged,
                  ),
                ),
              ],
            ),
          ],

          EditorHint(
            widget.args.remote
                ? tr(
                    'No celular, apenas teclas da lista permitida podem ser salvas.',
                  )
                : tr(
                    'Use os chips e o seletor para atalhos reservados pelo sistema (ex.: Alt+Tab, Win+D, Ctrl+W).',
                  ),
          ),
        ],
      ),
    );
  }
}
