import 'package:command/core/core.dart';
import 'package:command/src/remote_input/trackpad_header_widgets.dart';
import 'package:material_ui/material_ui.dart';

class TrackpadBottomActions extends StatelessWidget {
  final bool showKeyboardPanel;
  final VoidCallback onLeftClick;
  final VoidCallback onRightClick;
  final VoidCallback onToggleKeyboard;

  const TrackpadBottomActions({
    super.key,
    required this.showKeyboardPanel,
    required this.onLeftClick,
    required this.onRightClick,
    required this.onToggleKeyboard,
  });

  @override
  Widget build(BuildContext context) {
    final accent = TrackpadPalette.accentOn(
      context,
      TrackpadPalette.background,
    );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      color: TrackpadPalette.background,
      child: Row(
        children: [
          Expanded(
            child: ElevatedButton(
              key: const Key('left-click-button'),
              style: ElevatedButton.styleFrom(
                backgroundColor: TrackpadPalette.buttonBg,
                foregroundColor: Colors.white,
                side: const BorderSide(color: TrackpadPalette.borderColor),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
                padding: const EdgeInsets.symmetric(vertical: 14),
              ),
              onPressed: onLeftClick,
              child: Text(
                tr('Clique Esquerdo'),
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
              ),
            ),
          ),
          const SizedBox(width: 8),
          IconButton.filled(
            key: const Key('toggle-keyboard-button'),
            style: IconButton.styleFrom(
              backgroundColor: showKeyboardPanel
                  ? accent
                  : TrackpadPalette.buttonBg,
              foregroundColor: showKeyboardPanel
                  ? bestForegroundColor(accent)
                  : Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
                side: const BorderSide(color: TrackpadPalette.borderColor),
              ),
              padding: const EdgeInsets.all(14),
            ),
            tooltip: tr('Alternar Teclado'),
            icon: const Icon(Icons.keyboard, size: 20),
            onPressed: onToggleKeyboard,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: ElevatedButton(
              key: const Key('right-click-button'),
              style: ElevatedButton.styleFrom(
                backgroundColor: TrackpadPalette.buttonBg,
                foregroundColor: Colors.white,
                side: const BorderSide(color: TrackpadPalette.borderColor),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
                padding: const EdgeInsets.symmetric(vertical: 14),
              ),
              onPressed: onRightClick,
              child: Text(
                tr('Clique Direito'),
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
