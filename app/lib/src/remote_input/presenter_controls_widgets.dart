import 'package:command/core/core.dart';
import 'package:command/src/remote_input/presenter_timer_controller.dart';
import 'package:material_ui/material_ui.dart';

/// Elapsed presentation timer bar with play/pause and reset controls.
class PresenterTimerBar extends StatelessWidget {
  final PresenterTimerController controller;
  final Color accent;

  const PresenterTimerBar({
    super.key,
    required this.controller,
    required this.accent,
  });

  @override
  Widget build(BuildContext context) {
    final colors = CommandColors.of(context);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final running = controller.isRunning;
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: colors.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: colors.border),
          ),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: colors.elevated,
                  borderRadius: BorderRadius.circular(10),
                ),
                alignment: Alignment.center,
                child: Icon(
                  Icons.timer_outlined,
                  color: running ? accent : colors.muted,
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
                      tr('Cronômetro da apresentação'),
                      style: TextStyle(
                        color: colors.muted,
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    Text(
                      controller.formattedTime,
                      key: const Key('presenter-timer-display'),
                      style: TextStyle(
                        color: colors.foreground,
                        fontSize: 28,
                        fontWeight: FontWeight.bold,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
              AccessibleIconButton(
                key: const Key('presenter-timer-toggle'),
                tooltip: running
                    ? tr('Pausar cronômetro')
                    : tr('Iniciar cronômetro'),
                toggled: running,
                icon: Icon(
                  running ? Icons.pause_rounded : Icons.play_arrow_rounded,
                  color: running ? accent : colors.foreground,
                ),
                onPressed: controller.toggle,
              ),
              AccessibleIconButton(
                key: const Key('presenter-timer-reset'),
                tooltip: tr('Zerar cronômetro'),
                icon: Icon(Icons.replay_rounded, color: colors.muted),
                onPressed: controller.reset,
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Responsive row/grid of secondary slideshow actions (start, current, blank,
/// end).
class PresenterSlideshowActionRow extends StatelessWidget {
  final bool wideLayout;
  final bool enabled;
  final Color accent;
  final String startShortcut;
  final String currentShortcut;
  final String blankShortcut;
  final String endShortcut;
  final VoidCallback onStartBeginning;
  final VoidCallback onStartCurrent;
  final VoidCallback onBlankScreen;
  final VoidCallback onEndSlideshow;

  const PresenterSlideshowActionRow({
    super.key,
    required this.wideLayout,
    required this.enabled,
    required this.accent,
    this.startShortcut = 'F5',
    this.currentShortcut = 'Shift+F5',
    this.blankShortcut = 'B',
    this.endShortcut = 'Esc',
    required this.onStartBeginning,
    required this.onStartCurrent,
    required this.onBlankScreen,
    required this.onEndSlideshow,
  });

  @override
  Widget build(BuildContext context) {
    final startTile = _SecondaryActionTile(
      key: const Key('presenter-action-start'),
      icon: Icons.play_arrow_rounded,
      label: tr('Iniciar do início'),
      shortcut: startShortcut,
      enabled: enabled,
      accent: accent,
      onPressed: onStartBeginning,
    );
    final currentTile = _SecondaryActionTile(
      key: const Key('presenter-action-current'),
      icon: Icons.slideshow_rounded,
      label: tr('Slide atual'),
      shortcut: currentShortcut,
      enabled: enabled,
      accent: accent,
      onPressed: onStartCurrent,
    );
    final blankTile = _SecondaryActionTile(
      key: const Key('presenter-action-blank'),
      icon: Icons.visibility_off_outlined,
      label: tr('Tela preta'),
      shortcut: blankShortcut,
      enabled: enabled,
      accent: accent,
      onPressed: onBlankScreen,
    );
    final endTile = _SecondaryActionTile(
      key: const Key('presenter-action-end'),
      icon: Icons.stop_circle_outlined,
      label: tr('Encerrar'),
      shortcut: endShortcut,
      enabled: enabled,
      accent: accent,
      onPressed: onEndSlideshow,
    );

    if (wideLayout) {
      return IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: startTile),
            const SizedBox(width: 8),
            Expanded(child: currentTile),
            const SizedBox(width: 8),
            Expanded(child: blankTile),
            const SizedBox(width: 8),
            Expanded(child: endTile),
          ],
        ),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: startTile),
              const SizedBox(width: 8),
              Expanded(child: currentTile),
            ],
          ),
        ),
        const SizedBox(height: 8),
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: blankTile),
              const SizedBox(width: 8),
              Expanded(child: endTile),
            ],
          ),
        ),
      ],
    );
  }
}

class _SecondaryActionTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final String shortcut;
  final bool enabled;
  final Color accent;
  final VoidCallback onPressed;

  const _SecondaryActionTile({
    super.key,
    required this.icon,
    required this.label,
    required this.shortcut,
    required this.enabled,
    required this.accent,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final colors = CommandColors.of(context);
    final semanticText = '$label ($shortcut)';
    final borderRadius = BorderRadius.circular(12);

    final tileContent = Container(
      alignment: Alignment.centerLeft,
      constraints: const BoxConstraints(minHeight: 56),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: colors.elevated,
        borderRadius: borderRadius,
        border: Border.all(color: colors.border),
      ),
      child: Opacity(
        opacity: enabled ? 1.0 : 0.45,
        child: Row(
          children: [
            Icon(icon, size: 20, color: accent),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    label,
                    softWrap: true,
                    style: TextStyle(
                      color: colors.foreground,
                      fontSize: 13,
                      height: 1.2,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    shortcut,
                    style: TextStyle(
                      color: colors.muted,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );

    return AccessibleSurface(
      onTap: enabled ? onPressed : null,
      semanticLabel: semanticText,
      excludeSemantics: true,
      enableInkSplash: true,
      minHeight: 56,
      borderRadius: borderRadius,
      focusBackgroundColor: colors.canvas,
      child: tileContent,
    );
  }
}

/// Large haptic slide navigation button (Previous / Next).
class PresenterSlideNavButton extends StatelessWidget {
  final String label;
  final String semanticLabel;
  final IconData icon;
  final bool enabled;
  final bool isPrimary;
  final bool compact;
  final Color accent;
  final VoidCallback onPressed;

  const PresenterSlideNavButton({
    super.key,
    required this.label,
    required this.semanticLabel,
    required this.icon,
    required this.enabled,
    required this.isPrimary,
    this.compact = false,
    required this.accent,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final colors = CommandColors.of(context);
    final textScale = MediaQuery.textScalerOf(context).scale(14.0) / 14.0;
    final useCompact = compact || textScale > 1.2;
    final borderRadius = BorderRadius.circular(20);
    final minHeight = isPrimary ? 92.0 : 88.0;
    final bgColor = isPrimary
        ? accent.withValues(alpha: 0.22)
        : colors.elevated;
    final borderColor = isPrimary
        ? accent.withValues(alpha: 0.7)
        : colors.border;

    final buttonBody = Container(
      alignment: Alignment.center,
      constraints: BoxConstraints(minHeight: minHeight),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: borderRadius,
        border: Border.all(color: borderColor, width: isPrimary ? 2 : 1.5),
      ),
      child: Opacity(
        opacity: enabled ? 1.0 : 0.45,
        child: useCompact
            ? Row(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    icon,
                    size: isPrimary ? 28 : 24,
                    color: isPrimary ? colors.foreground : accent,
                  ),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: colors.foreground,
                        fontSize: isPrimary ? 20 : 18,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 0.3,
                      ),
                    ),
                  ),
                ],
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    icon,
                    size: isPrimary ? 36 : 28,
                    color: isPrimary ? accent : colors.muted,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: colors.foreground,
                      fontSize: isPrimary ? 22 : 18,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 0.3,
                    ),
                  ),
                ],
              ),
      ),
    );

    return AccessibleSurface(
      onTap: enabled ? onPressed : null,
      semanticLabel: semanticLabel,
      excludeSemantics: true,
      enableInkSplash: true,
      minHeight: minHeight,
      borderRadius: borderRadius,
      focusBackgroundColor: colors.canvas,
      child: buttonBody,
    );
  }
}
