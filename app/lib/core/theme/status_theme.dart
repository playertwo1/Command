import 'package:material_ui/material_ui.dart';

import 'color_contrast.dart';

/// Semantic status, accent, and muted tokens that adapt across Light Theme and
/// all dark [ThemePreset] palettes while enforcing WCAG 2.2 Level AA contrast.
///
/// Any widget can read these tokens with [StatusTheme.of].
@immutable
class StatusTheme extends ThemeExtension<StatusTheme> {
  const StatusTheme({
    required this.success,
    required this.warning,
    required this.error,
    required this.info,
    required this.accent,
    required this.neutral,
    required this.mutedText,
    required this.mutedBorder,
  });

  /// Positive status (online, connected, healthy temperature, low latency).
  final Color success;

  /// Caution status (elevated temperature, moderate latency, pending state).
  final Color warning;

  /// Error or critical status (offline, high temperature, high latency, alert).
  final Color error;

  /// Informational status (media, transfer, secondary telemetry).
  final Color info;

  /// Primary interactive/highlight accent adapted for text and icons.
  final Color accent;

  /// Neutral/unknown status (unavailable telemetry, idle state).
  final Color neutral;

  /// Secondary/helper/hint text guaranteed >= 4.5:1 against reference surfaces.
  final Color mutedText;

  /// Input and container border strokes guaranteed >= 3.0:1 against surfaces.
  final Color mutedBorder;

  /// Reads [StatusTheme] from [Theme.of], falling back to
  /// [StatusTheme.fromScheme] for bare [MaterialApp] widget tests.
  static StatusTheme of(BuildContext context) {
    final theme = Theme.of(context);
    return theme.extension<StatusTheme>() ??
        StatusTheme.fromScheme(theme.colorScheme);
  }

  /// Derives a WCAG 2.2 AA compliant [StatusTheme] from [scheme] and an
  /// optional worst-case [referenceSurface].
  factory StatusTheme.fromScheme(
    ColorScheme scheme, {
    Color? referenceSurface,
  }) {
    final dark = scheme.brightness == Brightness.dark;
    final refSurface =
        referenceSurface ??
        (dark
            ? [
                scheme.surface,
                scheme.surfaceContainerLow,
                scheme.surfaceContainerHighest,
              ].reduce(
                (a, b) => a.computeLuminance() >= b.computeLuminance() ? a : b,
              )
            : [
                scheme.surface,
                scheme.surfaceContainerLow,
                scheme.surfaceContainerHighest,
              ].reduce(
                (a, b) => a.computeLuminance() <= b.computeLuminance() ? a : b,
              ));

    Color ensureText(Color seed) => ensureMinContrast(
      seed,
      refSurface,
      minRatio: kWcagMinNormalTextContrast,
    );

    Color ensureNonText(Color seed) => ensureMinContrast(
      seed,
      refSurface,
      minRatio: kWcagMinNonTextContrast,
    );

    if (dark) {
      return StatusTheme(
        success: ensureText(const Color(0xFF34D5A0)),
        warning: ensureText(const Color(0xFFF0B65F)),
        error: ensureText(const Color(0xFFF87171)),
        info: ensureText(const Color(0xFF38BDF8)),
        accent: ensureText(scheme.primary),
        neutral: ensureText(const Color(0xFF9CA3AF)),
        mutedText: ensureText(scheme.onSurfaceVariant),
        mutedBorder: ensureNonText(scheme.outlineVariant),
      );
    }

    return StatusTheme(
      success: ensureText(const Color(0xFF047857)),
      warning: ensureText(const Color(0xFFB45309)),
      error: ensureText(const Color(0xFFB91C1C)),
      info: ensureText(const Color(0xFF0369A1)),
      accent: ensureText(scheme.primary),
      neutral: ensureText(const Color(0xFF4B5563)),
      mutedText: ensureText(scheme.onSurfaceVariant),
      mutedBorder: ensureNonText(scheme.outlineVariant),
    );
  }

  /// Returns a foreground color derived from [token] that meets [minRatio]
  /// contrast over [token] alpha-blended at [tintAlpha] onto [surface].
  static Color onTintedSurface(
    Color token,
    Color surface, {
    double tintAlpha = 0.15,
    double minRatio = kWcagMinNormalTextContrast,
  }) {
    final effectiveBg = Color.alphaBlend(
      token.withValues(alpha: tintAlpha),
      surface,
    );
    return ensureMinContrast(token, effectiveBg, minRatio: minRatio);
  }

  @override
  StatusTheme copyWith({
    Color? success,
    Color? warning,
    Color? error,
    Color? info,
    Color? accent,
    Color? neutral,
    Color? mutedText,
    Color? mutedBorder,
  }) {
    return StatusTheme(
      success: success ?? this.success,
      warning: warning ?? this.warning,
      error: error ?? this.error,
      info: info ?? this.info,
      accent: accent ?? this.accent,
      neutral: neutral ?? this.neutral,
      mutedText: mutedText ?? this.mutedText,
      mutedBorder: mutedBorder ?? this.mutedBorder,
    );
  }

  @override
  StatusTheme lerp(StatusTheme? other, double t) {
    if (other == null) return this;
    return StatusTheme(
      success: Color.lerp(success, other.success, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      error: Color.lerp(error, other.error, t)!,
      info: Color.lerp(info, other.info, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      neutral: Color.lerp(neutral, other.neutral, t)!,
      mutedText: Color.lerp(mutedText, other.mutedText, t)!,
      mutedBorder: Color.lerp(mutedBorder, other.mutedBorder, t)!,
    );
  }
}
