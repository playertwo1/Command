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
    required this.inputHint,
    required this.staleIndicator,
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

  /// Cor opaca com contraste mínimo 4.5:1 (WCAG 2.2 SC 1.4.3) para placeholders
  /// de entrada e textos secundários atenuados (ex.: rodapé de telemetria stale).
  final Color inputHint;

  /// Cor opaca com contraste mínimo 3.0:1 (WCAG 2.2 SC 1.4.11) para indicadores
  /// gráficos e ícones atenuados (ex.: barras de progresso e ícones stale).
  final Color staleIndicator;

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
    final surface = dark
        ? scheme.surfaceContainer
        : scheme.surfaceContainerLowest;
    final elevated = dark
        ? scheme.surfaceContainerHigh
        : scheme.surfaceContainerLow;
    final refSurface =
        referenceSurface ??
        (dark
            ? [
                scheme.surface,
                scheme.surfaceContainerLow,
                scheme.surfaceContainerHighest,
                surface,
                elevated,
              ].reduce(
                (a, b) => a.computeLuminance() >= b.computeLuminance() ? a : b,
              )
            : [
                scheme.surface,
                scheme.surfaceContainerLow,
                scheme.surfaceContainerHighest,
                surface,
                elevated,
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

    final muted = ensureText(scheme.onSurfaceVariant);
    final inputHint = ensureText(
      Color.alphaBlend(
        scheme.onSurfaceVariant.withValues(alpha: 0.70),
        refSurface,
      ),
    );
    final staleIndicator = ensureNonText(
      Color.alphaBlend(
        scheme.onSurfaceVariant.withValues(alpha: 0.55),
        refSurface,
      ),
    );

    return CommandTheme(
      surface: surface,
      elevated: elevated,
      border: ensureNonText(scheme.outlineVariant),
      muted: muted,
      inputHint: inputHint,
      staleIndicator: staleIndicator,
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
    Color? inputHint,
    Color? staleIndicator,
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
      inputHint: inputHint ?? this.inputHint,
      staleIndicator: staleIndicator ?? this.staleIndicator,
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
      inputHint: Color.lerp(inputHint, other.inputHint, t)!,
      staleIndicator: Color.lerp(staleIndicator, other.staleIndicator, t)!,
      success: Color.lerp(success, other.success, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
      telemetryStyle:
          TextStyle.lerp(telemetryStyle, other.telemetryStyle, t) ??
          telemetryStyle,
    );
  }
}
