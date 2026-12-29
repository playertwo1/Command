import 'package:command/core/i18n/i18n.dart';
import 'package:material_ui/material_ui.dart';

import 'color_contrast.dart';
import 'command_colors.dart';
import 'command_theme.dart';
import 'deck_theme.dart';
import 'status_theme.dart';

/// Tema nomeado: define o visual escuro inteiro (fundo, superfícies, destaque e
/// estilo dos botões). O claro deriva da cor de destaque.
@immutable
class ThemePreset {
  const ThemePreset({
    required this.id,
    required String name,
    required this.accent,
    required this.background,
    required this.surface,
    required this.elevated,
    required this.border,
    required this.tile,
    required this.outline,
    required this.tileStyle,
  }) : ptName = name;

  final String id;

  /// Nome em português (chave de tradução); a tela usa [name].
  final String ptName;
  String get name => tr(ptName);
  final Color accent;
  final Color background;
  final Color surface;
  final Color elevated;
  final Color border;
  final Color tile;
  final Color outline;
  final DeckTileStyle tileStyle;
}

const kThemePresets = <ThemePreset>[
  ThemePreset(
    id: 'ametista',
    name: 'Ametista',
    accent: Color(0xFFA78BFA),
    background: Color(0xFF050408),
    surface: Color(0xFF13101B),
    elevated: Color(0xFF271E35),
    border: Color(0xFF352B45),
    tile: Color(0xFF1E1829),
    outline: Color(0xFF352B45),
    tileStyle: DeckTileStyle.frame,
  ),
  ThemePreset(
    id: 'classico',
    name: 'Clássico',
    accent: Color(0xFF42A5F5),
    background: Color(0xFF121212),
    surface: Color(0xFF1E1E1E),
    elevated: Color(0xFF2C2C2C),
    border: Color(0xFF3D3D3D),
    tile: Color(0xFF303030),
    outline: Color(0xFFE0E0E0),
    tileStyle: DeckTileStyle.solid,
  ),
  ThemePreset(
    id: 'neon',
    name: 'Neon',
    accent: Color(0xFF4FC3F7),
    background: Color(0xFF0B1020),
    surface: Color(0xFF141A2E),
    elevated: Color(0xFF1D2642),
    border: Color(0xFF2B3A63),
    tile: Color(0xFF111729),
    outline: Color(0xFFDCE6FF),
    tileStyle: DeckTileStyle.frame,
  ),
  ThemePreset(
    id: 'oled',
    name: 'OLED',
    accent: Color(0xFFFFFFFF),
    background: Color(0xFF000000),
    surface: Color(0xFF0D0D0D),
    elevated: Color(0xFF171717),
    border: Color(0xFF2B2B2B),
    tile: Color(0xFF000000),
    outline: Color(0xFF8A8A8A),
    tileStyle: DeckTileStyle.outline,
  ),
  ThemePreset(
    id: 'ambar',
    name: 'Âmbar',
    accent: Color(0xFFFFB300),
    background: Color(0xFF15120B),
    surface: Color(0xFF221D13),
    elevated: Color(0xFF2E2719),
    border: Color(0xFF453A24),
    tile: Color(0xFF2E2719),
    outline: Color(0xFFFFE0A3),
    tileStyle: DeckTileStyle.solid,
  ),
  ThemePreset(
    id: 'synthwave',
    name: 'Synthwave',
    accent: Color(0xFFE040FB),
    background: Color(0xFF140A24),
    surface: Color(0xFF211338),
    elevated: Color(0xFF2E1B4D),
    border: Color(0xFF472A73),
    tile: Color(0xFF1A0F2E),
    outline: Color(0xFFF3C6FF),
    tileStyle: DeckTileStyle.frame,
  ),
];

/// Opção de cor de destaque com nome localizável para leitores de tela e tooltips.
@immutable
class AccentChoice {
  const AccentChoice({required this.color, required String name})
    : ptName = name;

  final Color color;

  /// Nome em português (chave de tradução); a interface usa [name].
  final String ptName;
  String get name => tr(ptName);
}

/// Cores oferecidas para trocar o destaque do tema.
const kAccentChoices = <AccentChoice>[
  AccentChoice(color: Color(0xFFA78BFA), name: 'Ametista'),
  AccentChoice(color: Color(0xFF42A5F5), name: 'Azul'),
  AccentChoice(color: Color(0xFF4FC3F7), name: 'Ciano'),
  AccentChoice(color: Color(0xFF26A69A), name: 'Verde-água'),
  AccentChoice(color: Color(0xFF66BB6A), name: 'Verde'),
  AccentChoice(color: Color(0xFFFFB300), name: 'Âmbar'),
  AccentChoice(color: Color(0xFFFF7043), name: 'Laranja'),
  AccentChoice(color: Color(0xFFEF5350), name: 'Vermelho'),
  AccentChoice(color: Color(0xFFEC407A), name: 'Rosa'),
  AccentChoice(color: Color(0xFFAB47BC), name: 'Roxo'),
  AccentChoice(color: Color(0xFF7E57C2), name: 'Violeta'),
];

/// Nome localizado de cada cor de destaque de [kAccentChoices].
String accentColorName(Color color) {
  return switch (color.toARGB32()) {
    0xFFA78BFA => tr('Ametista'),
    0xFF42A5F5 => tr('Azul'),
    0xFF4FC3F7 => tr('Ciano'),
    0xFF26A69A => tr('Verde-água'),
    0xFF66BB6A => tr('Verde'),
    0xFFFFB300 => tr('Âmbar'),
    0xFFFF7043 => tr('Laranja'),
    0xFFEF5350 => tr('Vermelho'),
    0xFFEC407A => tr('Rosa'),
    0xFFAB47BC => tr('Roxo'),
    0xFF7E57C2 => tr('Violeta'),
    _ => tr('Cor personalizada'),
  };
}

ThemePreset presetById(String? id) => kThemePresets.firstWhere(
  (p) => p.id == id,
  orElse: () => kThemePresets.firstWhere(
    (p) => p.id == 'ametista',
    orElse: () => kThemePresets.first,
  ),
);

/// Escolhas do usuário. Destaque e estilo nulos seguem o tema escolhido.
@immutable
class ThemeSettings {
  const ThemeSettings({
    this.presetId = 'ametista',
    this.mode = ThemeMode.dark,
    this.accent,
    this.tileStyle,
  });

  final String presetId;
  final ThemeMode mode;
  final Color? accent;
  final DeckTileStyle? tileStyle;

  ThemePreset get preset => presetById(presetId);
  Color get effectiveAccent => accent ?? preset.accent;
  DeckTileStyle get effectiveTileStyle => tileStyle ?? preset.tileStyle;

  ThemeSettings copyWith({
    String? presetId,
    ThemeMode? mode,
    Color? Function()? accent,
    DeckTileStyle? Function()? tileStyle,
  }) {
    return ThemeSettings(
      presetId: presetId ?? this.presetId,
      mode: mode ?? this.mode,
      accent: accent != null ? accent() : this.accent,
      tileStyle: tileStyle != null ? tileStyle() : this.tileStyle,
    );
  }
}

Color _onColor(Color c) => bestForegroundColor(c);

ThemeData buildAppTheme(ThemeSettings s, Brightness brightness) {
  final preset = s.preset;
  final accent = s.effectiveAccent;
  final style = s.effectiveTileStyle;
  final dark = brightness == Brightness.dark;

  var scheme = ColorScheme.fromSeed(seedColor: accent, brightness: brightness);

  DeckTheme deck;
  CommandTheme command;
  CommandColors commandColors;
  StatusTheme status;
  Color scaffold;
  Color cardBorderColor;
  if (dark) {
    final cardSurface = preset.tile;
    final mutedText = preset.id == 'ametista'
        ? const Color(0xFFA99FB8)
        : scheme.onSurfaceVariant;
    final elevated = CommandColors.elevatedForPreset(preset);
    final darkReferenceSurface = [
      preset.background,
      preset.surface,
      preset.tile,
      preset.elevated,
      elevated,
    ].reduce((a, b) => a.computeLuminance() >= b.computeLuminance() ? a : b);
    final outlineStroke = ensureMinContrast(
      Color.alphaBlend(
        preset.outline.withValues(alpha: 0.45),
        darkReferenceSurface,
      ),
      darkReferenceSurface,
      minRatio: kWcagMinNonTextContrast,
    );
    scheme = scheme.copyWith(
      primary: accent,
      onPrimary: _onColor(accent),
      surface: preset.surface,
      onSurface: const Color(0xFFF7F4FC),
      onSurfaceVariant: mutedText,
      surfaceContainerLowest: preset.background,
      surfaceContainerLow: preset.surface,
      surfaceContainer: cardSurface,
      surfaceContainerHigh: preset.elevated,
      surfaceContainerHighest: preset.elevated,
      outline: preset.border,
      outlineVariant: outlineStroke,
    );
    cardBorderColor = outlineStroke;
    scaffold = preset.background;
    commandColors = CommandColors.fromPreset(preset, scheme);
    deck = DeckTheme(
      tileStyle: style,
      background: preset.background,
      tileColor: preset.tile,
      emptyTileColor: Color.lerp(preset.background, preset.tile, 0.6)!,
      outline: preset.outline,
      foreground: Colors.white,
      accent: accent,
      activeColor: const Color(0xFFB71C1C),
    );
    final darkInputHint = ensureMinContrast(
      Color.alphaBlend(mutedText.withValues(alpha: 0.70), darkReferenceSurface),
      darkReferenceSurface,
      minRatio: kWcagMinNormalTextContrast,
    );
    final darkStaleIndicator = ensureMinContrast(
      Color.alphaBlend(mutedText.withValues(alpha: 0.55), darkReferenceSurface),
      darkReferenceSurface,
      minRatio: kWcagMinNonTextContrast,
    );
    command = CommandTheme(
      surface: cardSurface,
      elevated: preset.elevated,
      border: ensureMinContrast(
        preset.border,
        darkReferenceSurface,
        minRatio: kWcagMinNonTextContrast,
      ),
      muted: ensureMinContrast(
        mutedText,
        darkReferenceSurface,
        minRatio: kWcagMinNormalTextContrast,
      ),
      inputHint: darkInputHint,
      staleIndicator: darkStaleIndicator,
      success: ensureMinContrast(
        const Color(0xFF34D5A0),
        darkReferenceSurface,
        minRatio: kWcagMinNormalTextContrast,
      ),
      warning: ensureMinContrast(
        const Color(0xFFF0B65F),
        darkReferenceSurface,
        minRatio: kWcagMinNormalTextContrast,
      ),
      danger: ensureMinContrast(
        const Color(0xFFF87171),
        darkReferenceSurface,
        minRatio: kWcagMinNormalTextContrast,
      ),
      telemetryStyle: const TextStyle(
        fontFamily: kTelemetryFontFamily,
        fontWeight: FontWeight.w500,
        fontFeatures: [FontFeature.tabularFigures()],
      ),
    );
    status = StatusTheme.fromScheme(
      scheme,
      referenceSurface: darkReferenceSurface,
    );
  } else {
    // Em modo claro, usa o primário gerado pelo ColorScheme.fromSeed para
    // garantir contraste WCAG AA sobre superfícies claras em todos os presets.
    final lightPrimary = scheme.primary;
    scheme = scheme.copyWith(
      primary: lightPrimary,
      onPrimary: _onColor(lightPrimary),
      surface: const Color(0xFFF8F9FF),
      onSurface: const Color(0xFF0B1C30),
      onSurfaceVariant: const Color(0xFF484556),
      surfaceContainerLowest: Colors.white,
      surfaceContainerLow: const Color(0xFFEFF4FF),
      surfaceContainer: const Color(0xFFE5EEFF),
      surfaceContainerHigh: const Color(0xFFDCE9FF),
      surfaceContainerHighest: const Color(0xFFD3E4FE),
      outlineVariant: const Color(0xFFC9C4D9),
    );
    final lightReferenceSurface = [
      scheme.surface,
      scheme.surfaceContainerLow,
      scheme.surfaceContainerHighest,
    ].reduce((a, b) => a.computeLuminance() <= b.computeLuminance() ? a : b);
    final lightOutlineStroke = ensureMinContrast(
      scheme.outlineVariant,
      lightReferenceSurface,
      minRatio: kWcagMinNonTextContrast,
    );
    scheme = scheme.copyWith(outlineVariant: lightOutlineStroke);
    cardBorderColor = lightOutlineStroke;
    scaffold = scheme.surface;
    commandColors = CommandColors.fromScheme(scheme).copyWith(
      surface: scheme.surfaceContainerLowest,
      elevated: scheme.surfaceContainerLow,
    );
    deck = DeckTheme.fromScheme(scheme, style: style);
    final lightInputHint = ensureMinContrast(
      Color.alphaBlend(
        scheme.onSurfaceVariant.withValues(alpha: 0.70),
        lightReferenceSurface,
      ),
      lightReferenceSurface,
      minRatio: kWcagMinNormalTextContrast,
    );
    final lightStaleIndicator = ensureMinContrast(
      Color.alphaBlend(
        scheme.onSurfaceVariant.withValues(alpha: 0.55),
        lightReferenceSurface,
      ),
      lightReferenceSurface,
      minRatio: kWcagMinNonTextContrast,
    );
    command = CommandTheme(
      surface: scheme.surfaceContainerLowest,
      elevated: scheme.surfaceContainerLow,
      border: ensureMinContrast(
        scheme.outlineVariant,
        lightReferenceSurface,
        minRatio: kWcagMinNonTextContrast,
      ),
      muted: ensureMinContrast(
        scheme.onSurfaceVariant,
        lightReferenceSurface,
        minRatio: kWcagMinNormalTextContrast,
      ),
      inputHint: lightInputHint,
      staleIndicator: lightStaleIndicator,
      success: ensureMinContrast(
        const Color(0xFF006C49),
        lightReferenceSurface,
        minRatio: kWcagMinNormalTextContrast,
      ),
      warning: ensureMinContrast(
        const Color(0xFF9A6100),
        lightReferenceSurface,
        minRatio: kWcagMinNormalTextContrast,
      ),
      danger: ensureMinContrast(
        const Color(0xFFBA1A1A),
        lightReferenceSurface,
        minRatio: kWcagMinNormalTextContrast,
      ),
      telemetryStyle: const TextStyle(
        fontFamily: kTelemetryFontFamily,
        fontWeight: FontWeight.w500,
        fontFeatures: [FontFeature.tabularFigures()],
      ),
    );
    status = StatusTheme.fromScheme(
      scheme,
      referenceSurface: lightReferenceSurface,
    );
  }

  final baseTextTheme =
      (dark ? Typography.material2021().white : Typography.material2021().black)
          .apply(fontFamily: kUiFontFamily);
  final textTheme = baseTextTheme.copyWith(
    headlineSmall: baseTextTheme.headlineSmall?.copyWith(
      fontSize: 26,
      fontWeight: FontWeight.w600,
      height: 32 / 26,
    ),
    titleMedium: baseTextTheme.titleMedium?.copyWith(
      fontSize: 16,
      fontWeight: FontWeight.w600,
    ),
    bodyMedium: baseTextTheme.bodyMedium?.copyWith(
      fontSize: 14,
      height: 20 / 14,
    ),
    bodySmall: baseTextTheme.bodySmall?.copyWith(fontSize: 12, height: 16 / 12),
    labelMedium: baseTextTheme.labelMedium?.copyWith(
      fontSize: 12,
      fontWeight: FontWeight.w600,
      height: 16 / 12,
    ),
    labelSmall: baseTextTheme.labelSmall?.copyWith(
      fontSize: 12,
      fontWeight: FontWeight.w500,
      height: 16 / 12,
      letterSpacing: 0.2,
    ),
  );

  return ThemeData(
    colorScheme: scheme,
    fontFamily: kUiFontFamily,
    scaffoldBackgroundColor: scaffold,
    textTheme: textTheme,
    cardTheme: CardThemeData(
      color: command.surface,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: cardBorderColor, width: 1.0),
      ),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: scaffold,
      surfaceTintColor: Colors.transparent,
    ),
    extensions: [deck, command, commandColors, status],
  );
}
