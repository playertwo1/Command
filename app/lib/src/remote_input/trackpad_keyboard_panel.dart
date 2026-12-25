import 'package:command/core/core.dart';
import 'package:command/src/remote_input/keyboard_input_queue.dart';
import 'package:material_ui/material_ui.dart';

enum KeyboardInputMode { live, compose }

class _ShortcutItem {
  final String key;
  final String label;

  const _ShortcutItem(this.key, {String? label}) : label = label ?? key;
}

const List<String> trackpadModifierOrder = ['Ctrl', 'Alt', 'Shift', 'Win'];

String buildTrackpadKeyCombo(String key, Set<String> activeModifiers) {
  if (activeModifiers.isEmpty) return key;

  final parts = key
      .split('+')
      .map((p) => p.trim())
      .where((p) => p.isNotEmpty)
      .toList();
  if (parts.isEmpty) return key;

  final baseKey = parts.last;
  final existingModsLower = parts
      .sublist(0, parts.length - 1)
      .map((m) => m.toLowerCase())
      .toSet();
  final combinedModsLower = {
    ...existingModsLower,
    ...activeModifiers.map((m) => m.toLowerCase()),
  };

  final orderedMods = trackpadModifierOrder
      .where((mod) => combinedModsLower.contains(mod.toLowerCase()))
      .toList();

  if (orderedMods.isEmpty) return key;
  return '${orderedMods.join('+')}+$baseKey';
}

/// Manages keyboard panel state: Live vs Compose mode, sentinel buffer for
/// real-time Backspace/character detection, sticky modifier chips, and focus.
class TrackpadKeyboardController extends ChangeNotifier {
  static const String liveSentinel = '\u200B';
  static const TextEditingValue _initialLiveValue = TextEditingValue(
    text: liveSentinel,
    selection: TextSelection.collapsed(offset: 1),
  );

  final bool Function() _isInputBlocked;
  final void Function(String key) _onSendKey;
  final void Function(String text) _onEnqueueText;
  final bool Function(String text) _onSendComposeText;
  final VoidCallback _onResetQueue;

  final TextEditingController liveTextController =
      TextEditingController.fromValue(_initialLiveValue);
  final TextEditingController composeTextController = TextEditingController();
  final FocusNode textFocusNode = FocusNode();
  final Set<String> _activeModifiers = <String>{};

  bool _showPanel = false;
  KeyboardInputMode _mode = KeyboardInputMode.live;
  bool _isUpdatingLiveController = false;
  bool _disposed = false;

  TrackpadKeyboardController({
    required bool Function() isInputBlocked,
    required void Function(String key) onSendKey,
    required void Function(String text) onEnqueueText,
    required bool Function(String text) onSendComposeText,
    required VoidCallback onResetQueue,
  }) : _isInputBlocked = isInputBlocked,
       _onSendKey = onSendKey,
       _onEnqueueText = onEnqueueText,
       _onSendComposeText = onSendComposeText,
       _onResetQueue = onResetQueue {
    liveTextController.addListener(_ensureLiveCursorAfterSentinel);
  }

  bool get showPanel => _showPanel;
  KeyboardInputMode get mode => _mode;
  Set<String> get activeModifiers => Set<String>.unmodifiable(_activeModifiers);

  void togglePanel() {
    final opening = !_showPanel;
    _showPanel = opening;
    if (!opening) {
      _activeModifiers.clear();
    }
    _notify();

    if (!opening) {
      _onResetQueue();
      resetLiveBuffer();
      textFocusNode.unfocus();
    } else if (_mode == KeyboardInputMode.live) {
      resetLiveBuffer();
      _focusLiveInputPostFrame();
    }
  }

  void setMode(KeyboardInputMode mode) {
    if (_mode == mode) return;
    _mode = mode;
    _notify();
    if (mode == KeyboardInputMode.live) {
      resetLiveBuffer();
      _focusLiveInputPostFrame();
    }
  }

  void setModifier(String modifier, bool selected) {
    final changed = selected
        ? _activeModifiers.add(modifier)
        : _activeModifiers.remove(modifier);
    if (changed) {
      _notify();
    }
  }

  void resetLiveBuffer() {
    if (_disposed) return;
    _isUpdatingLiveController = true;
    liveTextController.value = _initialLiveValue;
    _isUpdatingLiveController = false;
  }

  void _ensureLiveCursorAfterSentinel() {
    if (_isUpdatingLiveController || _disposed) return;
    final value = liveTextController.value;
    if (value.text == liveSentinel &&
        value.selection.isCollapsed &&
        value.selection.baseOffset == 0 &&
        (!value.composing.isValid || value.composing.isCollapsed)) {
      resetLiveBuffer();
    }
  }

  void _focusLiveInputPostFrame() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_disposed && _showPanel && _mode == KeyboardInputMode.live) {
        textFocusNode.requestFocus();
      }
    });
  }

  String _consumeModifiersForKey(String key) {
    final combo = buildTrackpadKeyCombo(key, _activeModifiers);
    if (_activeModifiers.isNotEmpty) {
      _activeModifiers.clear();
      _notify();
    }
    return combo;
  }

  void handleShortcutTap(String key) {
    final combo = _consumeModifiersForKey(key);
    _onSendKey(combo);
  }

  void handleLiveEnter() {
    if (!_isInputBlocked()) {
      final combo = _consumeModifiersForKey('Enter');
      _onSendKey(combo);
    }
    resetLiveBuffer();
    if (!_disposed &&
        _showPanel &&
        _mode == KeyboardInputMode.live &&
        !textFocusNode.hasFocus) {
      textFocusNode.requestFocus();
    }
  }

  void handleLiveTextChanged(String newText) {
    if (_isUpdatingLiveController || _disposed) return;
    final value = liveTextController.value;
    if (value.composing.isValid && !value.composing.isCollapsed) {
      return;
    }

    if (newText == liveSentinel) {
      return;
    }

    if (newText.isEmpty) {
      if (!_isInputBlocked()) {
        final combo = _consumeModifiersForKey('Backspace');
        _onSendKey(combo);
      }
      resetLiveBuffer();
      return;
    }

    final inserted = newText.replaceAll(liveSentinel, '');
    resetLiveBuffer();

    if (inserted.isEmpty || _isInputBlocked()) {
      return;
    }

    _processLiveInsertedText(inserted);
  }

  void _processLiveInsertedText(String inserted) {
    if (_activeModifiers.isNotEmpty && inserted.length == 1) {
      if (inserted == '\n' || inserted == '\r') {
        _onSendKey(_consumeModifiersForKey('Enter'));
        return;
      }
      if (inserted == '\t') {
        _onSendKey(_consumeModifiersForKey('Tab'));
        return;
      }
      if (inserted == ' ') {
        _onSendKey(_consumeModifiersForKey('Space'));
        return;
      }
      if (KeyboardInputQueue.isAllowlistedSingleKeyChar(inserted)) {
        _onSendKey(_consumeModifiersForKey(inserted));
        return;
      }
      _activeModifiers.clear();
      _notify();
      if (!KeyboardInputQueue.containsControlCharacter(inserted)) {
        _onEnqueueText(inserted);
      }
      return;
    }

    final buffer = StringBuffer();
    void flushBuffer() {
      if (buffer.isNotEmpty) {
        _onEnqueueText(buffer.toString());
        buffer.clear();
      }
    }

    for (var i = 0; i < inserted.length; i++) {
      final code = inserted.codeUnitAt(i);
      if (code == 0x0D) {
        flushBuffer();
        _onSendKey('Enter');
        if (i + 1 < inserted.length && inserted.codeUnitAt(i + 1) == 0x0A) {
          i++;
        }
      } else if (code == 0x0A) {
        flushBuffer();
        _onSendKey('Enter');
      } else if (code == 0x09) {
        flushBuffer();
        _onSendKey('Tab');
      } else if (code <= 0x1F || code == 0x7F) {
        // Skip unsupported control characters.
      } else {
        buffer.writeCharCode(code);
      }
    }
    flushBuffer();
  }

  void sendComposeText() {
    final text = composeTextController.text;
    if (_onSendComposeText(text)) {
      composeTextController.clear();
    }
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    liveTextController.removeListener(_ensureLiveCursorAfterSentinel);
    liveTextController.dispose();
    composeTextController.dispose();
    textFocusNode.dispose();
    super.dispose();
  }
}

class TrackpadKeyboardPanel extends StatelessWidget {
  static const List<_ShortcutItem> _commonShortcuts = [
    _ShortcutItem('Esc'),
    _ShortcutItem('Tab'),
    _ShortcutItem('Alt+Tab'),
    _ShortcutItem('Win'),
    _ShortcutItem('Win+D'),
    _ShortcutItem('Ctrl+Shift+Esc'),
    _ShortcutItem('Alt+F4'),
    _ShortcutItem('Win+Ctrl+Left'),
    _ShortcutItem('Win+Ctrl+Right'),
    _ShortcutItem('Ctrl+C'),
    _ShortcutItem('Ctrl+V'),
    _ShortcutItem('Ctrl+Z'),
    _ShortcutItem('Ctrl+A'),
    _ShortcutItem('Enter'),
    _ShortcutItem('Backspace'),
  ];

  static const List<_ShortcutItem> _arrowShortcuts = [
    _ShortcutItem('Up', label: '↑'),
    _ShortcutItem('Down', label: '↓'),
    _ShortcutItem('Left', label: '←'),
    _ShortcutItem('Right', label: '→'),
  ];

  static const List<_ShortcutItem> _navigationShortcuts = [
    _ShortcutItem('Home'),
    _ShortcutItem('End'),
    _ShortcutItem('PgUp'),
    _ShortcutItem('PgDn'),
    _ShortcutItem('Delete', label: 'Del'),
    _ShortcutItem('Insert', label: 'Ins'),
    _ShortcutItem('Space'),
    _ShortcutItem('PrtSc'),
  ];

  static const List<_ShortcutItem> _functionShortcuts = [
    _ShortcutItem('F1'),
    _ShortcutItem('F2'),
    _ShortcutItem('F3'),
    _ShortcutItem('F4'),
    _ShortcutItem('F5'),
    _ShortcutItem('F6'),
    _ShortcutItem('F7'),
    _ShortcutItem('F8'),
    _ShortcutItem('F9'),
    _ShortcutItem('F10'),
    _ShortcutItem('F11'),
    _ShortcutItem('F12'),
  ];

  final TrackpadKeyboardController controller;
  final bool wrapShortcuts;
  final VoidCallback? onSendClipboard;
  final VoidCallback? onPullClipboard;
  final VoidCallback? onOpenClipboardHistory;
  final bool clipboardEnabled;

  const TrackpadKeyboardPanel({
    super.key,
    required this.controller,
    this.wrapShortcuts = false,
    this.onSendClipboard,
    this.onPullClipboard,
    this.onOpenClipboardHistory,
    this.clipboardEnabled = true,
  });

  Widget _buildShortcutGroup({
    required String title,
    required List<Widget> chips,
    required CommandTheme cmd,
  }) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Text(
            title,
            style: TextStyle(
              color: cmd.muted,
              fontSize: 12,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.4,
            ),
          ),
        ),
        if (wrapShortcuts)
          Wrap(spacing: 6, runSpacing: 6, children: chips)
        else
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: chips
                  .map(
                    (chip) => Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: chip,
                    ),
                  )
                  .toList(),
            ),
          ),
      ],
    );
  }

  List<Widget> _buildShortcutChips(
    List<_ShortcutItem> items,
    ColorScheme scheme,
    CommandTheme cmd,
  ) {
    return items.map((item) {
      return ActionChip(
        key: Key('shortcut-${item.key}'),
        visualDensity: VisualDensity.compact,
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 0),
        backgroundColor: cmd.elevated,
        side: BorderSide(color: cmd.border),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        label: Text(
          item.label,
          style: TextStyle(
            color: scheme.onSurface,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
        onPressed: () => controller.handleShortcutTap(item.key),
      );
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final cmd = CommandTheme.of(context);
    final hintColor = ensureMinContrast(
      cmd.muted,
      cmd.elevated,
      minRatio: kWcagMinNormalTextContrast,
    );
    final counterColor = ensureMinContrast(
      cmd.muted,
      cmd.surface,
      minRatio: kWcagMinNormalTextContrast,
    );
    final activeModifiers = controller.activeModifiers;
    final keyboardMode = controller.mode;
    final selectedChipForeground = CommandColors.onTintedPrimary(
      scheme,
      surfaceColor: cmd.elevated,
      tintAlpha: 0.25,
    );

    final modifierChips = trackpadModifierOrder.map((modifier) {
      final selected = activeModifiers.contains(modifier);
      return FilterChip(
        key: Key('modifier-$modifier'),
        visualDensity: VisualDensity.compact,
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 0),
        showCheckmark: false,
        selected: selected,
        backgroundColor: cmd.elevated,
        selectedColor: scheme.primary.withValues(alpha: 0.25),
        side: BorderSide(color: selected ? scheme.primary : cmd.border),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        label: Text(
          modifier,
          style: TextStyle(
            color: selected ? selectedChipForeground : scheme.onSurface,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
        onSelected: (isSelected) =>
            controller.setModifier(modifier, isSelected),
      );
    }).toList();

    return Container(
      decoration: BoxDecoration(
        color: cmd.surface,
        border: Border(top: BorderSide(color: cmd.border)),
      ),
      padding: const EdgeInsets.all(12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (onSendClipboard != null ||
              onPullClipboard != null ||
              onOpenClipboardHistory != null) ...[
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    key: const Key('trackpad-send-clipboard-button'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: scheme.onSurface,
                      side: BorderSide(color: cmd.border),
                      backgroundColor: cmd.elevated,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    icon: Icon(
                      Icons.upload_rounded,
                      size: 16,
                      color: ensureMinContrast(scheme.primary, cmd.elevated),
                    ),
                    label: Text(
                      tr('Enviar área de transferência'),
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    onPressed: clipboardEnabled ? onSendClipboard : null,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    key: const Key('trackpad-pull-clipboard-button'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: scheme.onSurface,
                      side: BorderSide(color: cmd.border),
                      backgroundColor: cmd.elevated,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    icon: Icon(
                      Icons.download_rounded,
                      size: 16,
                      color: ensureMinContrast(cmd.success, cmd.elevated),
                    ),
                    label: Text(
                      tr('Trazer do PC'),
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    onPressed: clipboardEnabled ? onPullClipboard : null,
                  ),
                ),
                if (onOpenClipboardHistory != null) ...[
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    key: const Key('trackpad-clipboard-history-button'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: scheme.onSurface,
                      side: BorderSide(color: cmd.border),
                      backgroundColor: cmd.elevated,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    icon: Icon(
                      Icons.history_rounded,
                      size: 16,
                      color: ensureMinContrast(scheme.primary, cmd.elevated),
                    ),
                    label: Text(
                      tr('Histórico'),
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    onPressed: clipboardEnabled ? onOpenClipboardHistory : null,
                  ),
                ],
              ],
            ),
            const SizedBox(height: 10),
          ],
          Row(
            children: [
              ChoiceChip(
                key: const Key('keyboard-mode-live'),
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                showCheckmark: false,
                selected: keyboardMode == KeyboardInputMode.live,
                backgroundColor: cmd.elevated,
                selectedColor: scheme.primary.withValues(alpha: 0.25),
                side: BorderSide(
                  color: keyboardMode == KeyboardInputMode.live
                      ? scheme.primary
                      : cmd.border,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
                avatar: Icon(
                  Icons.bolt,
                  size: 14,
                  color: keyboardMode == KeyboardInputMode.live
                      ? selectedChipForeground
                      : cmd.muted,
                ),
                label: Text(
                  tr('Ao vivo'),
                  style: TextStyle(
                    color: keyboardMode == KeyboardInputMode.live
                        ? selectedChipForeground
                        : scheme.onSurface,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                onSelected: (_) => controller.setMode(KeyboardInputMode.live),
              ),
              const SizedBox(width: 6),
              ChoiceChip(
                key: const Key('keyboard-mode-compose'),
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                showCheckmark: false,
                selected: keyboardMode == KeyboardInputMode.compose,
                backgroundColor: cmd.elevated,
                selectedColor: scheme.primary.withValues(alpha: 0.25),
                side: BorderSide(
                  color: keyboardMode == KeyboardInputMode.compose
                      ? scheme.primary
                      : cmd.border,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
                avatar: Icon(
                  Icons.edit_note,
                  size: 14,
                  color: keyboardMode == KeyboardInputMode.compose
                      ? selectedChipForeground
                      : cmd.muted,
                ),
                label: Text(
                  tr('Compor'),
                  style: TextStyle(
                    color: keyboardMode == KeyboardInputMode.compose
                        ? selectedChipForeground
                        : scheme.onSurface,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                onSelected: (_) =>
                    controller.setMode(KeyboardInputMode.compose),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (keyboardMode == KeyboardInputMode.live)
            Stack(
              alignment: Alignment.centerLeft,
              children: [
                LabeledTextField(
                  fieldKey: const Key('live-text-input'),
                  controller: controller.liveTextController,
                  focusNode: controller.textFocusNode,
                  labelText: tr('Digitação ao vivo'),
                  semanticLabel: tr('Digitação ao vivo para o PC'),
                  autocorrect: false,
                  enableSuggestions: false,
                  enableIMEPersonalizedLearning: false,
                  maxLines: 1,
                  textInputAction: TextInputAction.send,
                  onChanged: controller.handleLiveTextChanged,
                  onEditingComplete: () {},
                  onSubmitted: (_) => controller.handleLiveEnter(),
                  style: TextStyle(color: scheme.onSurface, fontSize: 14),
                  decoration: InputDecoration(
                    labelStyle: TextStyle(color: hintColor, fontSize: 13),
                    floatingLabelStyle: TextStyle(
                      color: scheme.primary,
                      fontSize: 12,
                    ),
                    prefixIcon: Icon(
                      Icons.bolt,
                      size: 18,
                      color: scheme.primary,
                    ),
                    prefixIconConstraints: const BoxConstraints(
                      minWidth: 36,
                      minHeight: 36,
                    ),
                    filled: true,
                    fillColor: cmd.elevated,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: BorderSide(color: cmd.border),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: BorderSide(color: cmd.border),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: BorderSide(color: scheme.primary),
                    ),
                  ),
                ),
                Positioned.fill(
                  child: ExcludeSemantics(
                    child: IgnorePointer(
                      child: ValueListenableBuilder<TextEditingValue>(
                        valueListenable: controller.liveTextController,
                        builder: (context, value, _) {
                          if (value.text !=
                              TrackpadKeyboardController.liveSentinel) {
                            return const SizedBox.shrink();
                          }
                          return Padding(
                            padding: const EdgeInsets.only(left: 38, right: 12),
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: Text(
                                tr(
                                  'Digite aqui — enviado em tempo real ao PC...',
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: hintColor,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                ),
              ],
            )
          else
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: LabeledTextField(
                    fieldKey: const Key('remote-text-input'),
                    controller: controller.composeTextController,
                    focusNode: controller.textFocusNode,
                    labelText: tr('Texto para enviar ao PC'),
                    hintText: tr('Digite o texto para enviar ao PC...'),
                    maxLength: 500,
                    maxLines: 2,
                    minLines: 1,
                    style: TextStyle(color: scheme.onSurface, fontSize: 14),
                    decoration: InputDecoration(
                      labelStyle: TextStyle(color: hintColor, fontSize: 13),
                      floatingLabelStyle: TextStyle(
                        color: scheme.primary,
                        fontSize: 12,
                      ),
                      hintStyle: TextStyle(color: hintColor, fontSize: 13),
                      filled: true,
                      fillColor: cmd.elevated,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      counterStyle: TextStyle(
                        color: counterColor,
                        fontSize: 12,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: BorderSide(color: cmd.border),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: BorderSide(color: cmd.border),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: BorderSide(color: scheme.primary),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filled(
                  key: const Key('send-text-button'),
                  style: IconButton.styleFrom(
                    backgroundColor: scheme.primary,
                    foregroundColor: scheme.onPrimary,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                    padding: const EdgeInsets.all(12),
                  ),
                  tooltip: tr('Enviar texto'),
                  icon: const Icon(Icons.send, size: 18),
                  onPressed: controller.sendComposeText,
                ),
              ],
            ),
          const SizedBox(height: 8),
          _buildShortcutGroup(
            title: tr('Modificadores'),
            chips: modifierChips,
            cmd: cmd,
          ),
          const SizedBox(height: 8),
          _buildShortcutGroup(
            title: tr('Atalhos'),
            chips: _buildShortcutChips(_commonShortcuts, scheme, cmd),
            cmd: cmd,
          ),
          const SizedBox(height: 8),
          _buildShortcutGroup(
            title: tr('Setas'),
            chips: _buildShortcutChips(_arrowShortcuts, scheme, cmd),
            cmd: cmd,
          ),
          const SizedBox(height: 8),
          _buildShortcutGroup(
            title: tr('Navegação'),
            chips: _buildShortcutChips(_navigationShortcuts, scheme, cmd),
            cmd: cmd,
          ),
          const SizedBox(height: 8),
          _buildShortcutGroup(
            title: tr('Teclas F1-F12'),
            chips: _buildShortcutChips(_functionShortcuts, scheme, cmd),
            cmd: cmd,
          ),
        ],
      ),
    );
  }
}
