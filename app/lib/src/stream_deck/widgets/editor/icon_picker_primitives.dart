import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';

/// Shared selectable tile primitive for Stream Deck icon pickers.
///
/// Requires [selected] explicitly so every built-in, pack, and clear tile
/// exposes programmatic selection state (WCAG 2.2 SC 4.1.2) and active styling.
class IconPickerTile extends StatelessWidget {
  final bool selected;
  final String semanticLabel;
  final String? tooltip;
  final VoidCallback onTap;
  final Widget child;
  final double size;
  final double? minSize;
  final double borderRadius;
  final EdgeInsetsGeometry? padding;
  final double selectedFillAlpha;

  const IconPickerTile({
    super.key,
    required this.selected,
    required this.semanticLabel,
    this.tooltip,
    required this.onTap,
    required this.child,
    this.size = 40,
    this.minSize,
    this.borderRadius = 4,
    this.padding,
    this.selectedFillAlpha = 0.3,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final radius = BorderRadius.circular(borderRadius);
    final targetMin = minSize ?? size;

    return AccessibleSurface(
      onTap: onTap,
      semanticLabel: semanticLabel,
      tooltip: tooltip ?? semanticLabel,
      selected: selected,
      excludeSemantics: true,
      minWidth: targetMin,
      minHeight: targetMin,
      borderRadius: radius,
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        padding: padding,
        decoration: BoxDecoration(
          color: selected
              ? scheme.primary.withValues(alpha: selectedFillAlpha)
              : scheme.surfaceContainerHighest,
          borderRadius: radius,
          border: Border.all(
            color: selected ? scheme.primary : scheme.outlineVariant,
          ),
        ),
        child: child,
      ),
    );
  }
}

/// Shared compact section heading primitive for Stream Deck icon pickers.
///
/// Exposes semantic header + heading level (WCAG 2.2 SC 1.3.1) while keeping
/// the compact 12px `onSurfaceVariant` editor style.
class IconPickerSectionHeader extends StatelessWidget {
  final String title;
  final int headingLevel;

  const IconPickerSectionHeader({
    super.key,
    required this.title,
    this.headingLevel = 3,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AccessibleSectionHeader(
      title: title,
      headingLevel: headingLevel,
      titleStyle: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
    );
  }
}
