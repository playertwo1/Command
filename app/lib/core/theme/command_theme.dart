import 'package:material_ui/material_ui.dart';

import 'color_contrast.dart';

/// Família tipográfica principal da interface (DESIGN.md).
const String kUiFontFamily = 'Roboto Flex';

/// Família tipográfica monoespaçada para métricas e telemetria (DESIGN.md).
const String kTelemetryFontFamily = 'JetBrains Mono';

/// Tokens semânticos de superfície, borda, status e telemetria do Command.
/// Registrada em [ThemeData.extensions] pelo [buildAppTheme] e lida via [CommandTheme.of].
@immutable
class CommandTheme extends ThemeExtension<CommandTheme> {
  const CommandTheme({
    required this.surface,
    required this.elevated,
    required this.border,
    required this.muted,
    required this.success,
    required this.warning,
    required this.danger,
    required this.telemetryStyle,
  });

  /// Superfície principal de cartões, sheets e diálogos.
  final Color surface;

  /// Superfície elevada para botões internos, campos e blocos aninhados.
  final Color elevated;

  /// Contorno sutil de cartões, entradas e separadores.
  final Color border;

  /// Texto secundário / descritivo de menor ênfase.
  final Color muted;

  /// Estado positivo / online / íntegro (sempre pareado com texto ou ícone).
  final Color success;

  /// Estado de atenção / aviso (sempre pareado com texto ou ícone).
  final Color warning;

  /// Estado de erro / falha / ação destrutiva (sempre pareado com texto ou ícone).
  final Color danger;

  /// Estilo base para métricas e telemetria em JetBrains Mono com números tabulares.
  final TextStyle telemetryStyle;

  /// Lê [CommandTheme] do contexto, com fallback seguro para testes com [MaterialApp] cru.
  static CommandTheme of(BuildContext context) {
    final theme = Theme.of(context);
    return theme.extension<CommandTheme>() ??
        CommandTheme.fromScheme(theme.colorScheme);
  }

  /// Deriva tokens coerentes a partir de um [ColorScheme] quando a extensão não está registrada.
  factory CommandTheme.fromScheme(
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

    Color ensureNonText(Color seed) =>
        ensureMinContrast(seed, refSurface, minRatio: kWcagMinNonTextContrast);

    return CommandTheme(
      surface: dark ? scheme.surfaceContainer : scheme.surfaceContainerLowest,
      elevated: dark ? scheme.surfaceContainerHigh : scheme.surfaceContainerLow,
      border: ensureNonText(scheme.outlineVariant),
      muted: ensureText(scheme.onSurfaceVariant),
      success: ensureText(
        dark ? const Color(0xFF34D5A0) : const Color(0xFF006C49),
      ),
      warning: ensureText(
        dark ? const Color(0xFFF0B65F) : const Color(0xFF9A6100),
      ),
      danger: ensureText(
        dark ? const Color(0xFFF87171) : const Color(0xFFBA1A1A),
      ),
      telemetryStyle: const TextStyle(
        fontFamily: kTelemetryFontFamily,
        fontWeight: FontWeight.w500,
        fontFeatures: [FontFeature.tabularFigures()],
      ),
    );
  }

  @override
  CommandTheme copyWith({
    Color? surface,
    Color? elevated,
    Color? border,
    Color? muted,
    Color? success,
    Color? warning,
    Color? danger,
    TextStyle? telemetryStyle,
  }) {
    return CommandTheme(
      surface: surface ?? this.surface,
      elevated: elevated ?? this.elevated,
      border: border ?? this.border,
      muted: muted ?? this.muted,
      success: success ?? this.success,
      warning: warning ?? this.warning,
      danger: danger ?? this.danger,
      telemetryStyle: telemetryStyle ?? this.telemetryStyle,
    );
  }

  @override
  CommandTheme lerp(CommandTheme? other, double t) {
    if (other == null) return this;
    return CommandTheme(
      surface: Color.lerp(surface, other.surface, t)!,
      elevated: Color.lerp(elevated, other.elevated, t)!,
      border: Color.lerp(border, other.border, t)!,
      muted: Color.lerp(muted, other.muted, t)!,
      success: Color.lerp(success, other.success, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
      telemetryStyle:
          TextStyle.lerp(telemetryStyle, other.telemetryStyle, t) ??
          telemetryStyle,
    );
  }
}
