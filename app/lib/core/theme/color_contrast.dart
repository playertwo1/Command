import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Minimum WCAG 2.2 Level AA contrast ratio for normal text (SC 1.4.3, G18).
const double kWcagMinNormalTextContrast = 4.5;

/// Minimum WCAG 2.2 Level AA contrast ratio for large text (SC 1.4.3, G145).
const double kWcagMinLargeTextContrast = 3.0;

/// Minimum WCAG 2.2 Level AA contrast ratio for UI components and graphical
/// objects (SC 1.4.11, G207, G209).
const double kWcagMinNonTextContrast = 3.0;

/// Computes the WCAG 2.2 relative-luminance contrast ratio between [foreground]
/// and [background].
///
/// If [foreground] is semi-transparent, it is alpha-blended over [background]
/// before computing relative luminance. Returns a value in `[1.0, 21.0]`.
double contrastRatio(Color foreground, Color background) {
  final effectiveBg = background.a < 1.0
      ? background.withValues(alpha: 1.0)
      : background;
  final effectiveFg = foreground.a < 1.0
      ? Color.alphaBlend(foreground, effectiveBg)
      : foreground;

  final l1 = effectiveFg.computeLuminance();
  final l2 = effectiveBg.computeLuminance();
  final lighter = math.max(l1, l2);
  final darker = math.min(l1, l2);
  return (lighter + 0.05) / (darker + 0.05);
}

/// Whether [foreground] over [background] satisfies WCAG 2.2 AA normal text
/// contrast (>= 4.5:1, Technique G18).
bool meetsNormalTextContrast(Color foreground, Color background) =>
    contrastRatio(foreground, background) >= kWcagMinNormalTextContrast;

/// Whether [foreground] over [background] satisfies WCAG 2.2 AA large text
/// contrast (>= 3.0:1, Technique G145).
bool meetsLargeTextContrast(Color foreground, Color background) =>
    contrastRatio(foreground, background) >= kWcagMinLargeTextContrast;

/// Whether [foreground] over [background] satisfies WCAG 2.2 AA non-text
/// contrast (>= 3.0:1, Techniques G207 and G209).
bool meetsNonTextContrast(Color foreground, Color background) =>
    contrastRatio(foreground, background) >= kWcagMinNonTextContrast;

/// Picks whichever of [dark] or [light] achieves the higher WCAG 2.2 contrast
/// ratio against [background].
///
/// With the default [Colors.black] and [Colors.white], this naturally crosses
/// over near relative luminance 0.179 and guarantees at least ~4.58:1 contrast
/// against any opaque background color.
Color bestForegroundColor(
  Color background, {
  Color dark = Colors.black,
  Color light = Colors.white,
}) {
  final darkRatio = contrastRatio(dark, background);
  final lightRatio = contrastRatio(light, background);
  return darkRatio >= lightRatio ? dark : light;
}

/// Returns a color derived from [color] that meets at least [minRatio] contrast
/// against [background].
///
/// - If [color] already meets [minRatio] over [background], it is returned
///   unchanged.
/// - If [color] is semi-transparent and its opaque form meets [minRatio], its
///   alpha is raised just enough to satisfy [minRatio].
/// - Otherwise, its opaque HSL lightness is adjusted toward white or black
///   (whichever offers higher contrast against [background]) by the minimal
///   amount needed to reach [minRatio], preserving hue and saturation.
Color ensureMinContrast(
  Color color,
  Color background, {
  double minRatio = kWcagMinNonTextContrast,
}) {
  if (contrastRatio(color, background) >= minRatio) {
    return color;
  }

  final opaque = color.withValues(alpha: 1.0);
  if (color.a < 1.0 && contrastRatio(opaque, background) >= minRatio) {
    var low = color.a;
    var high = 1.0;
    for (var i = 0; i < 16; i++) {
      final mid = (low + high) / 2;
      if (contrastRatio(color.withValues(alpha: mid), background) >= minRatio) {
        high = mid;
      } else {
        low = mid;
      }
    }
    return color.withValues(alpha: high);
  }

  final hsl = HSLColor.fromColor(opaque);
  final lighten =
      contrastRatio(Colors.white, background) >=
      contrastRatio(Colors.black, background);

  if (lighten) {
    var low = hsl.lightness;
    var high = 1.0;
    for (var i = 0; i < 18; i++) {
      final mid = (low + high) / 2;
      final candidate = hsl.withLightness(mid).toColor();
      if (contrastRatio(candidate, background) >= minRatio) {
        high = mid;
      } else {
        low = mid;
      }
    }
    final result = hsl.withLightness(high).toColor();
    return contrastRatio(result, background) >= minRatio
        ? result
        : Colors.white;
  } else {
    var low = 0.0;
    var high = hsl.lightness;
    for (var i = 0; i < 18; i++) {
      final mid = (low + high) / 2;
      final candidate = hsl.withLightness(mid).toColor();
      if (contrastRatio(candidate, background) >= minRatio) {
        low = mid;
      } else {
        high = mid;
      }
    }
    final result = hsl.withLightness(low).toColor();
    return contrastRatio(result, background) >= minRatio
        ? result
        : Colors.black;
  }
}
