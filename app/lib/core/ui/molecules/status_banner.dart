import 'package:material_ui/material_ui.dart';

import '../../theme/color_contrast.dart';
import '../../theme/status_theme.dart';

/// Semantic tone categories supported by [StatusBanner].
enum StatusBannerTone { success, warning, error, info, neutral }

/// Resolved WCAG 2.2 AA compliant colors for a [StatusBanner].
@immutable
class StatusBannerColors {
  const StatusBannerColors({
    required this.background,
    required this.border,
    required this.icon,
    required this.text,
  });

  /// Opaque tinted surface painted behind banner content.
  final Color background;

  /// Border stroke guaranteed >= 3.0:1 against both [background] and the outer
  /// surface (WCAG 2.2 SC 1.4.11, Techniques G207 and G209).
  final Color border;

  /// Leading icon color guaranteed >= 3.0:1 against [background]
  /// (WCAG 2.2 SC 1.4.11, Technique G207).
  final Color icon;

  /// Foreground text color guaranteed >= 4.5:1 against [background]
  /// (WCAG 2.2 SC 1.4.3, Technique G18).
  final Color text;
}

/// Shared tinted status banner molecule backed by [StatusTheme] and
/// [StatusTheme.onTintedSurface].
///
/// Computes an opaque alpha-blended surface tint, a >= 3.0:1 border and icon
/// color, and a >= 4.5:1 text color across Light Theme and all dark
/// [ThemePreset] palettes.
class StatusBanner extends StatelessWidget {
  const StatusBanner({
    super.key,
    required this.tone,
    required this.icon,
    required this.child,
    this.trailing,
    this.surfaceColor,
    this.tintAlpha = 0.14,
    this.iconSize = 20,
    this.padding = const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    this.margin,
    this.borderRadius = 10,
    this.crossAxisAlignment = CrossAxisAlignment.center,
    this.centerContent = false,
  });

  final StatusBannerTone tone;
  final IconData icon;
  final Widget child;
  final Widget? trailing;

  /// Underlying surface color behind the banner (for example a dialog or card
  /// background). Defaults to `Theme.of(context).colorScheme.surface`.
  final Color? surfaceColor;

  /// Alpha used to tint [surfaceColor] with the semantic status token.
  final double tintAlpha;

  final double iconSize;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry? margin;
  final double borderRadius;
  final CrossAxisAlignment crossAxisAlignment;

  /// When `true`, centers the icon and body horizontally (used by compact
  /// confirmation banners such as pairing dialogs).
  final bool centerContent;

  /// Resolves the WCAG 2.2 AA compliant banner colors for [tone] in [context].
  static StatusBannerColors resolveColors(
    BuildContext context, {
    required StatusBannerTone tone,
    Color? surfaceColor,
    double tintAlpha = 0.14,
  }) {
    final status = StatusTheme.of(context);
    final effectiveSurface =
        surfaceColor ?? Theme.of(context).colorScheme.surface;
    final token = switch (tone) {
      StatusBannerTone.success => status.success,
      StatusBannerTone.warning => status.warning,
      StatusBannerTone.error => status.error,
      StatusBannerTone.info => status.info,
      StatusBannerTone.neutral => status.neutral,
    };

    final background = Color.alphaBlend(
      token.withValues(alpha: tintAlpha),
      effectiveSurface,
    );
    final text = StatusTheme.onTintedSurface(
      token,
      effectiveSurface,
      tintAlpha: tintAlpha,
      minRatio: kWcagMinNormalTextContrast,
    );
    final icon = StatusTheme.onTintedSurface(
      token,
      effectiveSurface,
      tintAlpha: tintAlpha,
      minRatio: kWcagMinNonTextContrast,
    );
    final border = StatusTheme.onTintedSurface(
      token,
      effectiveSurface,
      tintAlpha: tintAlpha,
      minRatio: kWcagMinNonTextContrast,
    );

    return StatusBannerColors(
      background: background,
      border: border,
      icon: icon,
      text: text,
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = resolveColors(
      context,
      tone: tone,
      surfaceColor: surfaceColor,
      tintAlpha: tintAlpha,
    );

    final body = DefaultTextStyle.merge(
      style: TextStyle(color: colors.text),
      child: child,
    );

    final trailingWidget = trailing == null
        ? null
        : IconTheme.merge(
            data: IconThemeData(color: colors.icon),
            child: TextButtonTheme(
              data: TextButtonThemeData(
                style: TextButton.styleFrom(foregroundColor: colors.text),
              ),
              child: trailing!,
            ),
          );

    return Container(
      margin: margin,
      padding: padding,
      decoration: BoxDecoration(
        color: colors.background,
        border: Border.all(color: colors.border),
        borderRadius: BorderRadius.circular(borderRadius),
      ),
      child: Row(
        mainAxisAlignment: centerContent
            ? MainAxisAlignment.center
            : MainAxisAlignment.start,
        crossAxisAlignment: crossAxisAlignment,
        children: [
          Icon(icon, color: colors.icon, size: iconSize),
          const SizedBox(width: 10),
          if (centerContent) Flexible(child: body) else Expanded(child: body),
          if (trailingWidget != null) ...[
            const SizedBox(width: 8),
            trailingWidget,
          ],
        ],
      ),
    );
  }
}
