import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';

/// Shared WCAG-checked color helpers for [PowerControlCard] and its sub-widgets.
abstract final class PowerCardColors {
  static const Color cardBackground = Color(0xFF161424);
  static const Color buttonBg = Color(0xFF1E1B2E);
  static const Color dialogBackground = Color(0xFF1A1829);

  static Color _onDark(Color token) => ensureMinContrast(
    token,
    buttonBg,
    minRatio: kWcagMinNormalTextContrast,
  );

  static Color accentOf(BuildContext context) =>
      _onDark(StatusTheme.of(context).accent);

  static Color successOf(BuildContext context) =>
      _onDark(StatusTheme.of(context).success);

  static Color warningOf(BuildContext context) =>
      _onDark(StatusTheme.of(context).warning);

  static Color errorOf(BuildContext context) =>
      _onDark(StatusTheme.of(context).error);
}
