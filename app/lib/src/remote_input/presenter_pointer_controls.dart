import 'dart:async';

import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';

/// Hold-to-point (or tap/TalkBack toggle) gyroscope pointer activation button.
class PresenterGyroPointerButton extends StatefulWidget {
  static const Duration holdThreshold = Duration(milliseconds: 250);

  final bool enabled;
  final bool isPointing;
  final Color accent;
  final VoidCallback onStartPointing;
  final VoidCallback onStopPointing;

  const PresenterGyroPointerButton({
    super.key,
    required this.enabled,
    required this.isPointing,
    required this.accent,
    required this.onStartPointing,
    required this.onStopPointing,
  });

  @override
  State<PresenterGyroPointerButton> createState() =>
      _PresenterGyroPointerButtonState();
}

class _PresenterGyroPointerButtonState
    extends State<PresenterGyroPointerButton> {
  Timer? _holdTimer;
  bool _pointerDown = false;
  bool _wasPointingOnDown = false;
  bool _heldLongEnough = false;
  bool _handledByPointer = false;

  @override
  void didUpdateWidget(covariant PresenterGyroPointerButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled && oldWidget.enabled) {
      _cancelHoldTimer();
      _pointerDown = false;
      _heldLongEnough = false;
      _handledByPointer = false;
    }
  }

  @override
  void dispose() {
    _cancelHoldTimer();
    super.dispose();
  }

  void _cancelHoldTimer() {
    _holdTimer?.cancel();
    _holdTimer = null;
  }

  void _handlePointerDown(PointerDownEvent event) {
    if (!widget.enabled) return;
    _cancelHoldTimer();
    _pointerDown = true;
    _wasPointingOnDown = widget.isPointing;
    _heldLongEnough = false;
    _handledByPointer = false;

    if (!_wasPointingOnDown) {
      widget.onStartPointing();
      _holdTimer = Timer(PresenterGyroPointerButton.holdThreshold, () {
        if (_pointerDown) {
          _heldLongEnough = true;
        }
      });
    }
  }

  void _handlePointerUp(PointerUpEvent event) {
    if (!_pointerDown) return;
    _cancelHoldTimer();
    _pointerDown = false;
    _handledByPointer = true;
    Future<void>.microtask(() {
      _handledByPointer = false;
    });

    if (_wasPointingOnDown || _heldLongEnough) {
      widget.onStopPointing();
    }
  }

  void _handlePointerCancel(PointerCancelEvent event) {
    if (!_pointerDown) return;
    _cancelHoldTimer();
    _pointerDown = false;
    _handledByPointer = false;
    if (!_wasPointingOnDown) {
      widget.onStopPointing();
    }
  }

  void _handleAccessibleActivate() {
    if (!widget.enabled) return;
    if (_handledByPointer) {
      _handledByPointer = false;
      return;
    }
    if (widget.isPointing) {
      widget.onStopPointing();
    } else {
      widget.onStartPointing();
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = CommandColors.of(context);
    final scheme = Theme.of(context).colorScheme;
    final isPointing = widget.isPointing;
    final enabled = widget.enabled;
    final accent = widget.accent;
    final borderRadius = BorderRadius.circular(14);

    final bgColor = isPointing
        ? accent.withValues(alpha: 0.22)
        : colors.elevated;
    final borderColor = isPointing ? accent : colors.border;
    final subtitleText = isPointing
        ? tr('Apontando…')
        : tr('Segure ou toque para apontar');
    final pillText = isPointing ? tr('Ativo') : tr('Pronto');
    final semanticText = '${tr('Ponteiro')} — $subtitleText';
    final semanticHint = isPointing
        ? tr('Ative novamente para parar de apontar')
        : tr('Segure para apontar ou ative para alternar');

    final buttonBody = Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: enabled ? _handlePointerDown : null,
      onPointerUp: _handlePointerUp,
      onPointerCancel: _handlePointerCancel,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: borderRadius,
          border: Border.all(color: borderColor, width: isPointing ? 2 : 1),
        ),
        child: Opacity(
          opacity: enabled ? 1.0 : 0.45,
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: isPointing ? accent : accent.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(10),
                ),
                alignment: Alignment.center,
                child: Icon(
                  isPointing
                      ? Icons.gps_fixed_rounded
                      : Icons.my_location_rounded,
                  color: isPointing ? scheme.onPrimary : accent,
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      tr('Ponteiro'),
                      style: TextStyle(
                        color: colors.foreground,
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Text(
                      subtitleText,
                      style: TextStyle(
                        color: isPointing ? colors.foreground : colors.muted,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (isPointing)
                AccessibleBadge(
                  label: pillText,
                  tintColor: accent,
                  usePrimaryToken: true,
                  surfaceColor: colors.surface,
                  tintAlpha: 0.2,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                )
              else
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: colors.surface,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: colors.border),
                  ),
                  child: Text(
                    pillText,
                    style: TextStyle(
                      color: colors.muted,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );

    return AccessibleSurface(
      onTap: enabled ? _handleAccessibleActivate : null,
      semanticLabel: semanticText,
      semanticHint: semanticHint,
      toggled: isPointing,
      excludeSemantics: true,
      enableInkSplash: true,
      minHeight: 56,
      borderRadius: borderRadius,
      focusBackgroundColor: colors.canvas,
      child: buttonBody,
    );
  }
}

/// Four-way directional nudge pad for moving the presentation pointer without
/// requiring a gyroscope.
class PresenterPointerNudgePad extends StatelessWidget {
  final bool enabled;
  final Color accent;
  final double step;
  final void Function(double dx, double dy) onNudge;

  const PresenterPointerNudgePad({
    super.key,
    required this.enabled,
    required this.accent,
    this.step = 36.0,
    required this.onNudge,
  });

  @override
  Widget build(BuildContext context) {
    final colors = CommandColors.of(context);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: colors.border),
      ),
      child: Row(
        children: [
          Icon(
            Icons.open_with_rounded,
            size: 18,
            color: enabled ? accent : colors.muted,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              tr('Mover ponteiro'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: colors.foreground,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          _PointerNudgeButton(
            key: const Key('presenter-nudge-left'),
            icon: Icons.keyboard_arrow_left_rounded,
            semanticLabel: tr('Mover ponteiro para a esquerda'),
            enabled: enabled,
            accent: accent,
            onPressed: () => onNudge(-step, 0),
          ),
          const SizedBox(width: 6),
          _PointerNudgeButton(
            key: const Key('presenter-nudge-up'),
            icon: Icons.keyboard_arrow_up_rounded,
            semanticLabel: tr('Mover ponteiro para cima'),
            enabled: enabled,
            accent: accent,
            onPressed: () => onNudge(0, -step),
          ),
          const SizedBox(width: 6),
          _PointerNudgeButton(
            key: const Key('presenter-nudge-down'),
            icon: Icons.keyboard_arrow_down_rounded,
            semanticLabel: tr('Mover ponteiro para baixo'),
            enabled: enabled,
            accent: accent,
            onPressed: () => onNudge(0, step),
          ),
          const SizedBox(width: 6),
          _PointerNudgeButton(
            key: const Key('presenter-nudge-right'),
            icon: Icons.keyboard_arrow_right_rounded,
            semanticLabel: tr('Mover ponteiro para a direita'),
            enabled: enabled,
            accent: accent,
            onPressed: () => onNudge(step, 0),
          ),
        ],
      ),
    );
  }
}

class _PointerNudgeButton extends StatelessWidget {
  final IconData icon;
  final String semanticLabel;
  final bool enabled;
  final Color accent;
  final VoidCallback onPressed;

  const _PointerNudgeButton({
    super.key,
    required this.icon,
    required this.semanticLabel,
    required this.enabled,
    required this.accent,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final colors = CommandColors.of(context);
    return AccessibleSurface(
      semanticLabel: semanticLabel,
      excludeSemantics: true,
      enableInkSplash: true,
      minWidth: 44,
      minHeight: 44,
      borderRadius: BorderRadius.circular(10),
      focusBackgroundColor: colors.surface,
      onTap: enabled ? onPressed : null,
      child: Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          color: colors.elevated,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: colors.border),
        ),
        child: Opacity(
          opacity: enabled ? 1.0 : 0.45,
          child: Icon(icon, size: 22, color: accent),
        ),
      ),
    );
  }
}
