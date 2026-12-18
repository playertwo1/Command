import 'package:command/core/core.dart';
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
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final cmd = CommandTheme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      color: theme.scaffoldBackgroundColor,
      child: Row(
        children: [
          Expanded(
            child: ElevatedButton(
              key: const Key('left-click-button'),
              style: ElevatedButton.styleFrom(
                backgroundColor: cmd.elevated,
                foregroundColor: scheme.onSurface,
                side: BorderSide(color: cmd.border),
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
              backgroundColor: showKeyboardPanel ? scheme.primary : cmd.elevated,
              foregroundColor:
                  showKeyboardPanel ? scheme.onPrimary : scheme.onSurface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
                side: BorderSide(
                  color: showKeyboardPanel ? scheme.primary : cmd.border,
                ),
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
                backgroundColor: cmd.elevated,
                foregroundColor: scheme.onSurface,
                side: BorderSide(color: cmd.border),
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
