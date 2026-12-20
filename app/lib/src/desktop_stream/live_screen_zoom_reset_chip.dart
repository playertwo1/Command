import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';

/// Accessible HUD pill displayed while a Live Screen surface is zoomed (> 1.01x)
/// so the user can reset to 100% fit-to-screen with one tap.
class LiveScreenZoomResetChip extends StatelessWidget {
  final double scale;
  final VoidCallback onReset;
  final EdgeInsetsGeometry? margin;

  const LiveScreenZoomResetChip({
    super.key,
    required this.scale,
    required this.onReset,
    this.margin,
  });

  @override
  Widget build(BuildContext context) {
    final status = StatusTheme.of(context);
    final foreground = ensureMinContrast(
      status.accent,
      Colors.black,
      minRatio: kWcagMinNormalTextContrast,
    );
    final label = '${scale.toStringAsFixed(1)}x · 100%';

    final chip = AccessibleSurface(
      minHeight: 28,
      semanticLabel: tr('Redefinir zoom para 100%'),
      excludeSemantics: true,
      borderRadius: BorderRadius.circular(10),
      focusBackgroundColor: Colors.black,
      onTap: onReset,
      child: Container(
        constraints: const BoxConstraints(minHeight: 28),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.78),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: foreground.withValues(alpha: 0.65),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.center_focus_strong,
              size: 13,
              color: foreground,
            ),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                color: foreground,
                fontSize: 12,
                letterSpacing: 0,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
      ),
    );

    if (margin != null) {
      return Padding(padding: margin!, child: chip);
    }
    return chip;
  }
}
