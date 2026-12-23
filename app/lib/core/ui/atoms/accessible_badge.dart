import 'package:material_ui/material_ui.dart';

import '../../theme/color_contrast.dart';
import '../../theme/command_colors.dart';
import '../../theme/status_theme.dart';

/// Resolved WCAG 2.2 AA compliant colors for an [AccessibleBadge].
@immutable
class AccessibleBadgeColors {
  const AccessibleBadgeColors({
    required this.background,
    required this.foreground,
    required this.border,
  });

  /// Opaque alpha-blended pill background.
  final Color background;

  /// Foreground text and indicator color guaranteed >= 4.5:1 against
  /// [background] (WCAG 2.2 SC 1.4.3, Technique G18).
  final Color foreground;

  /// Optional subtle border tint derived from [foreground].
  final Color border;
}

/// Shared semantic status and value badge atom with automatic WCAG 2.2 Level AA
/// contrast guarding across Light Theme and all dark [ThemePreset] palettes.
///
/// Computes its foreground text and indicator color through
/// [StatusTheme.onTintedSurface] (or [CommandColors.onTintedPrimary] when
/// [usePrimaryToken] is `true`) against the resolved underlying surface so
/// 12px badge labels never dip below 4.5:1 contrast.
///
/// Semantics remain transparent by default so parent [ListTile], [Row], or
/// [AccessibleStatusRegion] widgets announce badge text naturally without
/// introducing extra focus stops.
class AccessibleBadge extends StatelessWidget {
  const AccessibleBadge({
    super.key,
    required this.label,
    required this.tintColor,
    this.usePrimaryToken = false,
    this.leadingIcon,
    this.leadingIconSize = 13,
    this.leadingDot = false,
    this.leadingDotSize = 6,
    this.showSpinner = false,
    this.spinnerSize = 12,
    this.leading,
    this.leadingSpacing = 4,
    this.tintAlpha = 0.14,
    this.borderRadius = 8,
    this.padding = const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    this.textStyle,
    this.surfaceColor,
    this.showBorder = false,
    this.borderAlpha = 0.35,
  });

  final String label;
  final Color tintColor;

  /// When `true`, resolves foreground via [CommandColors.onTintedPrimary]
  /// against the worst-case container surface when [surfaceColor] is omitted.
  final bool usePrimaryToken;

  final IconData? leadingIcon;
  final double leadingIconSize;
  final bool leadingDot;
  final double leadingDotSize;
  final bool showSpinner;
  final double spinnerSize;

  /// Optional custom leading widget. Prefer [leadingIcon], [leadingDot], or
  /// [showSpinner] so the indicator automatically adopts the contrast-guarded
  /// foreground color.
  final Widget? leading;
  final double leadingSpacing;

  /// Alpha applied to [tintColor] over the underlying surface (default 0.14).
  final double tintAlpha;
  final double borderRadius;
  final EdgeInsetsGeometry padding;
  final TextStyle? textStyle;

  /// Explicit underlying surface color behind the badge (for example
  /// `scheme.surfaceContainer` inside a modal dialog). When omitted, resolves
  /// against the worst-case container surface for the current [ColorScheme].
  final Color? surfaceColor;
  final bool showBorder;
  final double borderAlpha;

  /// Resolves the worst-case container surface in [scheme] for contrast checks.
  static Color resolveReferenceSurface(
    ColorScheme scheme, {
    Color? surfaceColor,
  }) {
    if (surfaceColor != null) return surfaceColor;
    final dark = scheme.brightness == Brightness.dark;
    final candidates = [
      scheme.surface,
      scheme.surfaceContainerLow,
      scheme.surfaceContainer,
      scheme.surfaceContainerHigh,
      scheme.surfaceContainerHighest,
    ];
    return candidates.reduce(
      (a, b) => dark
          ? (a.computeLuminance() >= b.computeLuminance() ? a : b)
          : (a.computeLuminance() <= b.computeLuminance() ? a : b),
    );
  }

  /// Resolves WCAG 2.2 AA compliant colors for a tinted badge in [context].
  static AccessibleBadgeColors resolveColors(
    BuildContext context, {
    required Color tintColor,
    bool usePrimaryToken = false,
    Color? surfaceColor,
    double tintAlpha = 0.14,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final refSurface = resolveReferenceSurface(
      scheme,
      surfaceColor: surfaceColor,
    );
    final token = usePrimaryToken ? scheme.primary : tintColor;
    final background = Color.alphaBlend(
      token.withValues(alpha: tintAlpha),
      refSurface,
    );
    final foreground = usePrimaryToken
        ? CommandColors.onTintedPrimary(
            scheme,
            surfaceColor: refSurface,
            tintAlpha: tintAlpha,
          )
        : StatusTheme.onTintedSurface(
            token,
            refSurface,
            tintAlpha: tintAlpha,
            minRatio: kWcagMinNormalTextContrast,
          );
    final border = StatusTheme.onTintedSurface(
      token,
      refSurface,
      tintAlpha: tintAlpha,
      minRatio: kWcagMinNonTextContrast,
    );
    return AccessibleBadgeColors(
      background: background,
      foreground: foreground,
      border: border,
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = resolveColors(
      context,
      tintColor: tintColor,
      usePrimaryToken: usePrimaryToken,
      surfaceColor: surfaceColor,
      tintAlpha: tintAlpha,
    );

    final Widget? indicator;
    if (leading != null) {
      indicator = leading;
    } else if (showSpinner) {
      indicator = ExcludeSemantics(
        child: SizedBox(
          width: spinnerSize,
          height: spinnerSize,
          child: CircularProgressIndicator(
            strokeWidth: 1.8,
            color: colors.foreground,
          ),
        ),
      );
    } else if (leadingIcon != null) {
      indicator = ExcludeSemantics(
        child: Icon(
          leadingIcon,
          size: leadingIconSize,
          color: colors.foreground,
        ),
      );
    } else if (leadingDot) {
      indicator = ExcludeSemantics(
        child: Container(
          width: leadingDotSize,
          height: leadingDotSize,
          decoration: BoxDecoration(
            color: colors.foreground,
            shape: BoxShape.circle,
          ),
        ),
      );
    } else {
      indicator = null;
    }

    final baseStyle = textStyle ??
        const TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
        );
    final effectiveFontSize =
        (baseStyle.fontSize != null && baseStyle.fontSize! < 12)
            ? 12.0
            : (baseStyle.fontSize ?? 12.0);
    final resolvedStyle = baseStyle.copyWith(
      fontSize: effectiveFontSize,
      color: colors.foreground,
    );

    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: colors.background,
        borderRadius: BorderRadius.circular(borderRadius),
        border: showBorder
            ? Border.all(color: colors.border.withValues(alpha: borderAlpha))
            : null,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (indicator != null) ...[
            indicator,
            SizedBox(width: leadingSpacing),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: resolvedStyle,
            ),
          ),
        ],
      ),
    );
  }
}
