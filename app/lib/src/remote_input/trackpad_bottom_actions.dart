import 'dart:async';
import 'package:command/core/core.dart';
import 'package:command/src/remote_input/trackpad_header_widgets.dart';
import 'package:material_ui/material_ui.dart';

class TrackpadBottomActions extends StatefulWidget {
  static const int scrollStepDelta = 120;
  static const Duration _scrollRepeatInterval = Duration(milliseconds: 120);

  final bool showKeyboardPanel;
  final VoidCallback onLeftClick;
  final VoidCallback onRightClick;
  final VoidCallback onToggleKeyboard;
  final void Function(int deltaX, int deltaY) onScroll;

  const TrackpadBottomActions({
    super.key,
    required this.showKeyboardPanel,
    required this.onLeftClick,
    required this.onRightClick,
    required this.onToggleKeyboard,
    required this.onScroll,
  });

  @override
  State<TrackpadBottomActions> createState() => _TrackpadBottomActionsState();
}

class _TrackpadBottomActionsState extends State<TrackpadBottomActions> {
  Timer? _scrollRepeatTimer;

  @override
  void dispose() {
    _scrollRepeatTimer?.cancel();
    super.dispose();
  }

  void _startContinuousScroll(int deltaY) {
    _scrollRepeatTimer?.cancel();
    widget.onScroll(0, deltaY);
    _scrollRepeatTimer = Timer.periodic(
      TrackpadBottomActions._scrollRepeatInterval,
      (_) {
        if (!mounted) {
          _stopContinuousScroll();
          return;
        }
        widget.onScroll(0, deltaY);
      },
    );
  }

  void _stopContinuousScroll() {
    _scrollRepeatTimer?.cancel();
    _scrollRepeatTimer = null;
  }

  Widget _buildScrollActionButton({
    required Key buttonKey,
    required IconData icon,
    required String tooltip,
    required int deltaY,
  }) {
    return GestureDetector(
      onLongPressStart: (_) => _startContinuousScroll(deltaY),
      onLongPressEnd: (_) => _stopContinuousScroll(),
      onLongPressCancel: _stopContinuousScroll,
      child: IconButton.filled(
        key: buttonKey,
        style: IconButton.styleFrom(
          backgroundColor: TrackpadPalette.buttonBg,
          foregroundColor: Colors.white,
          minimumSize: const Size(44, 44),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: const BorderSide(color: TrackpadPalette.borderColor),
          ),
          padding: const EdgeInsets.all(10),
        ),
        tooltip: tooltip,
        icon: Icon(icon, size: 22),
        onPressed: () => widget.onScroll(0, deltaY),
      ),
    );
  }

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
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 14),
              ),
              onPressed: widget.onLeftClick,
              child: Text(
                tr('Clique Esquerdo'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
              ),
            ),
          ),
          const SizedBox(width: 6),
          _buildScrollActionButton(
            buttonKey: const Key('scroll-up-button'),
            icon: Icons.keyboard_arrow_up,
            tooltip: tr('Rolar para cima'),
            deltaY: TrackpadBottomActions.scrollStepDelta,
          ),
          const SizedBox(width: 6),
          IconButton.filled(
            key: const Key('toggle-keyboard-button'),
            style: IconButton.styleFrom(
              backgroundColor: widget.showKeyboardPanel
                  ? accent
                  : TrackpadPalette.buttonBg,
              foregroundColor: widget.showKeyboardPanel
                  ? bestForegroundColor(accent)
                  : Colors.white,
              minimumSize: const Size(44, 44),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
                side: const BorderSide(color: TrackpadPalette.borderColor),
              ),
              padding: const EdgeInsets.all(12),
            ),
            tooltip: tr('Alternar Teclado'),
            icon: const Icon(Icons.keyboard, size: 20),
            onPressed: widget.onToggleKeyboard,
          ),
          const SizedBox(width: 6),
          _buildScrollActionButton(
            buttonKey: const Key('scroll-down-button'),
            icon: Icons.keyboard_arrow_down,
            tooltip: tr('Rolar para baixo'),
            deltaY: -TrackpadBottomActions.scrollStepDelta,
          ),
          const SizedBox(width: 6),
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
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 14),
              ),
              onPressed: widget.onRightClick,
              child: Text(
                tr('Clique Direito'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
