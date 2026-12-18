import 'package:command/core/core.dart';
import 'package:command/src/remote_input/trackpad_header_widgets.dart';
import 'package:flutter/material.dart';

class _ShortcutItem {
  final String key;
  final String label;

  const _ShortcutItem(this.key, {String? label}) : label = label ?? key;
}

const List<String> trackpadModifierOrder = ['Ctrl', 'Alt', 'Shift', 'Win'];

String buildTrackpadKeyCombo(String key, Set<String> activeModifiers) {
  if (activeModifiers.isEmpty) return key;

  final parts = key.split('+').map((p) => p.trim()).where((p) => p.isNotEmpty).toList();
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

class TrackpadKeyboardPanel extends StatelessWidget {
  static const List<_ShortcutItem> _commonShortcuts = [
    _ShortcutItem('Esc'),
    _ShortcutItem('Tab'),
    _ShortcutItem('Alt+Tab'),
    _ShortcutItem('Win'),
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

  final TextEditingController textController;
  final FocusNode textFocusNode;
  final Set<String> activeModifiers;
  final bool wrapShortcuts;
  final VoidCallback onSendText;
  final void Function(String modifier, bool selected) onModifierChanged;
  final ValueChanged<String> onShortcutTap;

  const TrackpadKeyboardPanel({
    super.key,
    required this.textController,
    required this.textFocusNode,
    required this.activeModifiers,
    required this.onSendText,
    required this.onModifierChanged,
    required this.onShortcutTap,
    this.wrapShortcuts = false,
  });

  Widget _buildShortcutGroup({
    required String title,
    required List<Widget> chips,
  }) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Text(
            title,
            style: const TextStyle(
              color: Colors.white54,
              fontSize: 10,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.4,
            ),
          ),
        ),
        if (wrapShortcuts)
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: chips,
          )
        else
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: chips
                  .map((chip) => Padding(padding: const EdgeInsets.only(right: 6), child: chip))
                  .toList(),
            ),
          ),
      ],
    );
  }

  List<Widget> _buildShortcutChips(List<_ShortcutItem> items) {
    return items.map((item) {
      return ActionChip(
        key: Key('shortcut-${item.key}'),
        visualDensity: VisualDensity.compact,
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 0),
        backgroundColor: TrackpadPalette.buttonBg,
        side: const BorderSide(color: TrackpadPalette.borderColor),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
        ),
        label: Text(
          item.label,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
        onPressed: () => onShortcutTap(item.key),
      );
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final modifierChips = trackpadModifierOrder.map((modifier) {
      final selected = activeModifiers.contains(modifier);
      return FilterChip(
        key: Key('modifier-$modifier'),
        visualDensity: VisualDensity.compact,
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 0),
        showCheckmark: false,
        selected: selected,
        backgroundColor: TrackpadPalette.buttonBg,
        selectedColor: TrackpadPalette.amethystAccent.withValues(alpha: 0.25),
        side: BorderSide(
          color: selected ? TrackpadPalette.amethystAccent : TrackpadPalette.borderColor,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
        ),
        label: Text(
          modifier,
          style: TextStyle(
            color: selected ? TrackpadPalette.amethystAccent : Colors.white,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
        onSelected: (isSelected) => onModifierChanged(modifier, isSelected),
      );
    }).toList();

    return Container(
      decoration: const BoxDecoration(
        color: TrackpadPalette.surface,
        border: Border(top: BorderSide(color: TrackpadPalette.borderColor)),
      ),
      padding: const EdgeInsets.all(12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: TextField(
                  key: const Key('remote-text-input'),
                  controller: textController,
                  focusNode: textFocusNode,
                  maxLength: 500,
                  maxLines: 2,
                  minLines: 1,
                  style: const TextStyle(color: Colors.white, fontSize: 14),
                  decoration: InputDecoration(
                    hintText: tr('Digite o texto para enviar ao PC...'),
                    hintStyle: const TextStyle(color: Colors.white38, fontSize: 13),
                    filled: true,
                    fillColor: TrackpadPalette.trackpadColor,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    counterStyle: const TextStyle(color: Colors.white38, fontSize: 11),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: const BorderSide(color: TrackpadPalette.borderColor),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: const BorderSide(color: TrackpadPalette.borderColor),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: const BorderSide(color: TrackpadPalette.amethystAccent),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filled(
                key: const Key('send-text-button'),
                style: IconButton.styleFrom(
                  backgroundColor: TrackpadPalette.amethystAccent,
                  foregroundColor: Colors.black,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                  padding: const EdgeInsets.all(12),
                ),
                tooltip: tr('Enviar texto'),
                icon: const Icon(Icons.send, size: 18),
                onPressed: onSendText,
              ),
            ],
          ),
          const SizedBox(height: 8),
          _buildShortcutGroup(
            title: tr('Modificadores'),
            chips: modifierChips,
          ),
          const SizedBox(height: 8),
          _buildShortcutGroup(
            title: tr('Atalhos'),
            chips: _buildShortcutChips(_commonShortcuts),
          ),
          const SizedBox(height: 8),
          _buildShortcutGroup(
            title: tr('Setas'),
            chips: _buildShortcutChips(_arrowShortcuts),
          ),
          const SizedBox(height: 8),
          _buildShortcutGroup(
            title: tr('Navegação'),
            chips: _buildShortcutChips(_navigationShortcuts),
          ),
          const SizedBox(height: 8),
          _buildShortcutGroup(
            title: tr('Teclas F1-F12'),
            chips: _buildShortcutChips(_functionShortcuts),
          ),
        ],
      ),
    );
  }
}
