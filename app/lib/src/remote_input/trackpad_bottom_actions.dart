import 'dart:async';
import 'package:command/core/core.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

class TrackpadBottomActions extends StatefulWidget {
  static const int scrollStepDelta = 120;
  static const double compactWidthBreakpoint = 460;
  static const Duration _scrollRepeatInterval = Duration(milliseconds: 120);

  final bool showKeyboardPanel;
  final bool isDragLocked;
  final bool directTouchMode;
  final VoidCallback onLeftClick;
  final VoidCallback onToggleDragLock;
  final VoidCallback onMiddleClick;
  final VoidCallback onRightClick;
  final VoidCallback onToggleKeyboard;
  final void Function(int deltaX, int deltaY) onScroll;

  const TrackpadBottomActions({
    super.key,
    required this.showKeyboardPanel,
    required this.isDragLocked,
    this.directTouchMode = false,
    required this.onLeftClick,
    required this.onToggleDragLock,
    required this.onMiddleClick,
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
    required CommandTheme cmd,
    required ColorScheme scheme,
  }) {
    return GestureDetector(
      onLongPressStart: (_) => _startContinuousScroll(deltaY),
      onLongPressEnd: (_) => _stopContinuousScroll(),
      onLongPressCancel: _stopContinuousScroll,
      child: IconButton.filled(
        key: buttonKey,
        style: IconButton.styleFrom(
          backgroundColor: cmd.elevated,
          foregroundColor: scheme.onSurface,
          minimumSize: const Size(44, 44),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(color: cmd.border),
          ),
          padding: const EdgeInsets.all(10),
        ),
        tooltip: tooltip,
        icon: Icon(icon, size: 22),
        onPressed: () => widget.onScroll(0, deltaY),
      ),
    );
  }

  Widget _buildLeftClickButton(
    BuildContext context, {
    required ColorScheme scheme,
    required CommandTheme cmd,
    required Color leftFg,
  }) {
    return Semantics(
      toggled: widget.isDragLocked,
      child: ElevatedButton(
        key: const Key('left-click-button'),
        style: ElevatedButton.styleFrom(
          backgroundColor: widget.isDragLocked ? scheme.primary : cmd.elevated,
          foregroundColor: leftFg,
          minimumSize: const Size(0, 44),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          side: BorderSide(
            color: widget.isDragLocked ? scheme.primary : cmd.border,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 12),
        ),
        onPressed: widget.onLeftClick,
        onLongPress: () {
          HapticFeedback.mediumImpact();
          widget.onToggleDragLock();
        },
        child: widget.isDragLocked
            ? Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.lock, size: 14, color: leftFg),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      tr('Arrastando'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                      ),
                    ),
                  ),
                ],
              )
            : Text(
                tr('Clique Esquerdo'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 13,
                ),
              ),
      ),
    );
  }

  Widget _buildRightClickButton({
    required ColorScheme scheme,
    required CommandTheme cmd,
  }) {
    return ElevatedButton(
      key: const Key('right-click-button'),
      style: ElevatedButton.styleFrom(
        backgroundColor: cmd.elevated,
        foregroundColor: scheme.onSurface,
        minimumSize: const Size(0, 44),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        side: BorderSide(color: cmd.border),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 12),
      ),
      onPressed: widget.onRightClick,
      child: Text(
        tr('Clique Direito'),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
      ),
    );
  }

  Widget _buildMiddleClickButton({
    required ColorScheme scheme,
    required CommandTheme cmd,
  }) {
    return IconButton.filled(
      key: const Key('middle-click-button'),
      style: IconButton.styleFrom(
        backgroundColor: cmd.elevated,
        foregroundColor: scheme.onSurface,
        minimumSize: const Size(44, 44),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: cmd.border),
        ),
        padding: const EdgeInsets.all(10),
      ),
      tooltip: tr('Clique do Meio'),
      icon: const Icon(Icons.adjust, size: 20),
      onPressed: widget.onMiddleClick,
    );
  }

  Widget _buildDragLockButton({
    required ColorScheme scheme,
    required CommandTheme cmd,
  }) {
    return AccessibleIconButton.filled(
      key: const Key('toggle-drag-lock-button'),
      toggled: widget.isDragLocked,
      style: IconButton.styleFrom(
        backgroundColor: widget.isDragLocked ? scheme.primary : cmd.elevated,
        foregroundColor: widget.isDragLocked
            ? scheme.onPrimary
            : scheme.onSurface,
        disabledBackgroundColor: cmd.elevated.withValues(alpha: 0.5),
        disabledForegroundColor: cmd.muted,
        minimumSize: const Size(44, 44),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(
            color: widget.isDragLocked ? scheme.primary : cmd.border,
          ),
        ),
        padding: const EdgeInsets.all(10),
      ),
      tooltip: widget.isDragLocked
          ? tr('Soltar arraste')
          : tr('Travar arraste'),
      icon: Icon(
        widget.isDragLocked ? Icons.lock : Icons.lock_open,
        size: 20,
      ),
      onPressed: widget.directTouchMode ? null : widget.onToggleDragLock,
    );
  }

  Widget _buildKeyboardToggleButton({
    required ColorScheme scheme,
    required CommandTheme cmd,
  }) {
    return AccessibleIconButton.filled(
      key: const Key('toggle-keyboard-button'),
      toggled: widget.showKeyboardPanel,
      style: IconButton.styleFrom(
        backgroundColor: widget.showKeyboardPanel
            ? scheme.primary
            : cmd.elevated,
        foregroundColor: widget.showKeyboardPanel
            ? scheme.onPrimary
            : scheme.onSurface,
        minimumSize: const Size(44, 44),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(
            color: widget.showKeyboardPanel ? scheme.primary : cmd.border,
          ),
        ),
        padding: const EdgeInsets.all(10),
      ),
      tooltip: tr('Alternar Teclado'),
      icon: const Icon(Icons.keyboard, size: 20),
      onPressed: widget.onToggleKeyboard,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final cmd = CommandTheme.of(context);
    final leftFg = widget.isDragLocked ? scheme.onPrimary : scheme.onSurface;

    return LayoutBuilder(
      builder: (context, constraints) {
        final isCompact =
            constraints.maxWidth < TrackpadBottomActions.compactWidthBreakpoint;

        final dragLockButton = _buildDragLockButton(scheme: scheme, cmd: cmd);
        final middleButton = _buildMiddleClickButton(scheme: scheme, cmd: cmd);
        final scrollUpButton = _buildScrollActionButton(
          buttonKey: const Key('scroll-up-button'),
          icon: Icons.keyboard_arrow_up,
          tooltip: tr('Rolar para cima'),
          deltaY: TrackpadBottomActions.scrollStepDelta,
          cmd: cmd,
          scheme: scheme,
        );
        final keyboardButton = _buildKeyboardToggleButton(
          scheme: scheme,
          cmd: cmd,
        );
        final scrollDownButton = _buildScrollActionButton(
          buttonKey: const Key('scroll-down-button'),
          icon: Icons.keyboard_arrow_down,
          tooltip: tr('Rolar para baixo'),
          deltaY: -TrackpadBottomActions.scrollStepDelta,
          cmd: cmd,
          scheme: scheme,
        );
        final leftButton = _buildLeftClickButton(
          context,
          scheme: scheme,
          cmd: cmd,
          leftFg: leftFg,
        );
        final rightButton = _buildRightClickButton(scheme: scheme, cmd: cmd);

        if (isCompact) {
          return Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            color: theme.scaffoldBackgroundColor,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: SizedBox(
                        width: double.infinity,
                        height: 44,
                        child: dragLockButton,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: SizedBox(
                        width: double.infinity,
                        height: 44,
                        child: middleButton,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: SizedBox(
                        width: double.infinity,
                        height: 44,
                        child: scrollUpButton,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: SizedBox(
                        width: double.infinity,
                        height: 44,
                        child: keyboardButton,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: SizedBox(
                        width: double.infinity,
                        height: 44,
                        child: scrollDownButton,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(child: leftButton),
                    const SizedBox(width: 8),
                    Expanded(child: rightButton),
                  ],
                ),
              ],
            ),
          );
        }

        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          color: theme.scaffoldBackgroundColor,
          child: Row(
            children: [
              Expanded(child: leftButton),
              const SizedBox(width: 4),
              dragLockButton,
              const SizedBox(width: 4),
              middleButton,
              const SizedBox(width: 4),
              scrollUpButton,
              const SizedBox(width: 4),
              keyboardButton,
              const SizedBox(width: 4),
              scrollDownButton,
              const SizedBox(width: 4),
              Expanded(child: rightButton),
            ],
          ),
        );
      },
    );
  }
}
