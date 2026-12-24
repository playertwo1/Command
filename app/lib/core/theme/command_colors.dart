import 'package:material_ui/material_ui.dart';

import 'app_theme.dart';
import 'color_contrast.dart';
import 'status_theme.dart';

/// Tokens semânticos de superfície, texto, estado e sobreposição de mídia do Command.
///
/// Registrado no [ThemeData] via [buildAppTheme] e lido em widgets com
/// [CommandColors.of]. Quando um widget é montado em testes com um [MaterialApp]
/// cru sem a extensão, [CommandColors.of] deriva um conjunto seguro do
/// [ColorScheme] sem lançar exceções.
@immutable
class CommandColors extends ThemeExtension<CommandColors> {
  const CommandColors({
    required this.canvas,
    required this.shell,
    required this.surface,
    required this.elevated,
    required this.border,
    required this.foreground,
    required this.muted,
    required this.success,
    required this.onSuccess,
    required this.successContainer,
    required this.warning,
    required this.onWarning,
    required this.warningContainer,
    required this.danger,
    required this.onDanger,
    required this.dangerContainer,
    required this.info,
    required this.onInfo,
    required this.infoContainer,
    required this.neutral,
    required this.onNeutral,
    required this.neutralContainer,
    required this.mediaCanvas,
    required this.scrim,
    required this.onScrim,
    required this.onScrimMuted,
    required this.onScrimPrimary,
    required this.onScrimSuccess,
    required this.onScrimWarning,
    required this.onScrimDanger,
  });

  /// Fundo principal da janela/tela (`DESIGN.md` canvas: `#050408` no Ametista, `#000000` no OLED).
  final Color canvas;

  /// Camada de navegação/shell (`DESIGN.md` shell: `#13101B` no Ametista).
  final Color shell;

  /// Superfície de cartões e painéis (`DESIGN.md` surface: `#1E1829` no Ametista).
  final Color surface;

  /// Camada elevada para controles internos e botões de cartão (`DESIGN.md` elevated: `#271E35`).
  final Color elevated;

  /// Contorno fino que separa níveis de elevação sem sombras fortes (`DESIGN.md` border: `#352B45`).
  final Color border;

  /// Texto e ícones principais sobre [canvas], [shell], [surface] e [elevated].
  final Color foreground;

  /// Texto secundário, metadados e rótulos de apoio.
  final Color muted;

  /// Estado positivo/online (`DESIGN.md`: `#34D5A0` no escuro; verde escuro acessível no claro).
  final Color success;
  final Color onSuccess;
  final Color successContainer;

  /// Estado de atenção/alerta (`DESIGN.md`: `#F0B65F` no escuro; âmbar escuro acessível no claro).
  final Color warning;
  final Color onWarning;
  final Color warningContainer;

  /// Estado de erro/crítico/offline (`DESIGN.md`: `#F87171` no escuro; vermelho escuro acessível no claro).
  final Color danger;
  final Color onDanger;
  final Color dangerContainer;

  /// Estado informativo / destaque secundário de dados (streaming, imagens, rede).
  final Color info;
  final Color onInfo;
  final Color infoContainer;

  /// Estado neutro/desconhecido/indisponível.
  final Color neutral;
  final Color onNeutral;
  final Color neutralContainer;

  /// Fundo escuro dedicado a mídia (vídeo ao vivo, visualizador de captura, câmera QR).
  final Color mediaCanvas;

  /// Película semitransparente para controles sobre mídia/câmera.
  final Color scrim;

  /// Texto e ícones principais sobre [mediaCanvas] ou [scrim].
  final Color onScrim;

  /// Texto secundário sobre [mediaCanvas] ou [scrim].
  final Color onScrimMuted;

  /// Destaque primário com contraste garantido sobre [mediaCanvas] ou [scrim].
  final Color onScrimPrimary;

  /// Estado positivo com contraste garantido sobre [mediaCanvas] ou [scrim].
  final Color onScrimSuccess;

  /// Estado de atenção com contraste garantido sobre [mediaCanvas] ou [scrim].
  final Color onScrimWarning;

  /// Estado de erro/crítico com contraste garantido sobre [mediaCanvas] ou [scrim].
  final Color onScrimDanger;

  /// Paleta padrão Amethyst Dark (`DESIGN.md:L4-L17`), útil como fallback fora de árvores de widgets.
  static const CommandColors darkDefault = CommandColors(
    canvas: Color(0xFF050408),
    shell: Color(0xFF13101B),
    surface: Color(0xFF1E1829),
    elevated: Color(0xFF271E35),
    border: Color(0xFF352B45),
    foreground: Color(0xFFF7F4FC),
    muted: Color(0xFFA99FB8),
    success: Color(0xFF34D5A0),
    onSuccess: Color(0xFF042F22),
    successContainer: Color(0x2934D5A0),
    warning: Color(0xFFF0B65F),
    onWarning: Color(0xFF2B1B04),
    warningContainer: Color(0x29F0B65F),
    danger: Color(0xFFF87171),
    onDanger: Color(0xFF2D0707),
    dangerContainer: Color(0x29F87171),
    info: Color(0xFF38BDF8),
    onInfo: Color(0xFF062436),
    infoContainer: Color(0x2938BDF8),
    neutral: Color(0xFF9CA3AF),
    onNeutral: Color(0xFF111827),
    neutralContainer: Color(0x299CA3AF),
    mediaCanvas: Color(0xFF000000),
    scrim: Color(0xB3000000),
    onScrim: Color(0xFFFFFFFF),
    onScrimMuted: Color(0xB3FFFFFF),
    onScrimPrimary: Color(0xFFC4B5FD),
    onScrimSuccess: Color(0xFF34D5A0),
    onScrimWarning: Color(0xFFF0B65F),
    onScrimDanger: Color(0xFFFDB2B2),
  );

  /// Lê os tokens do tema atual, derivando do [ColorScheme] se a extensão não estiver registrada.
  static CommandColors of(BuildContext context) {
    final theme = Theme.of(context);
    return theme.extension<CommandColors>() ??
        CommandColors.fromScheme(theme.colorScheme);
  }

  /// Camada elevada padrão para um [ThemePreset] escuro, compartilhada com [buildAppTheme].
  static Color elevatedForPreset(ThemePreset preset) {
    if (preset.id == 'ametista') return const Color(0xFF271E35);
    if (preset.id == 'oled') return const Color(0xFF141414);
    return Color.lerp(preset.tile, preset.outline, 0.14)!;
  }

  /// Returns a foreground color derived from [scheme.primary] that guarantees
  /// at least [minRatio] contrast (default 4.5:1, WCAG 2.2 SC 1.4.3 / G18) over
  /// `scheme.primary.withValues(alpha: tintAlpha)` blended onto [surfaceColor]
  /// (or the worst-case container surface in [scheme] when omitted).
  static Color onTintedPrimary(
    ColorScheme scheme, {
    Color? surfaceColor,
    double tintAlpha = 0.14,
    double minRatio = kWcagMinNormalTextContrast,
  }) {
    final dark = scheme.brightness == Brightness.dark;
    final refSurface =
        surfaceColor ??
        _worstCaseSurface([
          scheme.surface,
          scheme.surfaceContainerLow,
          scheme.surfaceContainer,
          scheme.surfaceContainerHigh,
          scheme.surfaceContainerHighest,
        ], dark: dark);
    return StatusTheme.onTintedSurface(
      scheme.primary,
      refSurface,
      tintAlpha: tintAlpha,
      minRatio: minRatio,
    );
  }

  static Color _worstCaseSurface(List<Color> surfaces, {required bool dark}) {
    return surfaces.reduce(
      (a, b) => dark
          ? (a.computeLuminance() >= b.computeLuminance() ? a : b)
          : (a.computeLuminance() <= b.computeLuminance() ? a : b),
    );
  }

  static Color _guardBorder(Color seed, Color referenceSurface) {
    final opaqueSeed = seed.a < 1.0
        ? Color.alphaBlend(seed, referenceSurface)
        : seed;
    return ensureMinContrast(
      opaqueSeed,
      referenceSurface,
      minRatio: kWcagMinNonTextContrast,
    );
  }

  static Color _guardStatusToken(Color seed, Color referenceSurface) {
    var token = seed;
    for (var i = 0; i < 6; i++) {
      final next = StatusTheme.onTintedSurface(
        token,
        referenceSurface,
        tintAlpha: 0.15,
        minRatio: kWcagMinNormalTextContrast,
      );
      if (next == token) break;
      token = next;
    }
    return token;
  }

  static Color _guardOnScrimToken(
    Color seed,
    Color scrim,
    Color mediaCanvas,
  ) {
    final worstScrim = Color.alphaBlend(scrim, Colors.white);
    var token = ensureMinContrast(
      seed.withValues(alpha: 1.0),
      worstScrim,
      minRatio: kWcagMinNormalTextContrast,
    );
    for (var i = 0; i < 6; i++) {
      final tinted = Color.alphaBlend(
        token.withValues(alpha: 0.30),
        mediaCanvas,
      );
      final scrimRatio = contrastRatio(token, worstScrim);
      final tintedRatio = contrastRatio(token, tinted);
      if (scrimRatio >= kWcagMinNormalTextContrast &&
          tintedRatio >= kWcagMinNormalTextContrast) {
        break;
      }
      final targetBg = tintedRatio < scrimRatio ? tinted : worstScrim;
      final next = ensureMinContrast(
        token,
        targetBg,
        minRatio: kWcagMinNormalTextContrast,
      );
      if (next == token) break;
      token = next;
    }
    return token;
  }

  /// Deriva tokens para um [ThemePreset] escuro e [ColorScheme] atual.
  factory CommandColors.fromPreset(ThemePreset preset, ColorScheme scheme) {
    final isAmetista = preset.id == 'ametista';
    final canvas = preset.background;
    final shell = preset.surface;
    final surface = preset.tile;
    final elevated = elevatedForPreset(preset);
    final referenceSurface = _worstCaseSurface([
      canvas,
      shell,
      surface,
      elevated,
    ], dark: true);
    final border = _guardBorder(scheme.outlineVariant, referenceSurface);
    final rawMuted = isAmetista
        ? const Color(0xFFA99FB8)
        : scheme.onSurfaceVariant;
    final muted = ensureMinContrast(
      rawMuted,
      referenceSurface,
      minRatio: kWcagMinNormalTextContrast,
    );
    final status = StatusTheme.fromScheme(
      scheme,
      referenceSurface: referenceSurface,
    );

    return darkDefault.copyWith(
      canvas: canvas,
      shell: shell,
      surface: surface,
      elevated: elevated,
      border: border,
      foreground: isAmetista ? const Color(0xFFF7F4FC) : scheme.onSurface,
      muted: muted,
      success: _guardStatusToken(status.success, referenceSurface),
      warning: _guardStatusToken(status.warning, referenceSurface),
      danger: _guardStatusToken(status.error, referenceSurface),
      info: _guardStatusToken(status.info, referenceSurface),
      neutral: _guardStatusToken(status.neutral, referenceSurface),
      onScrimPrimary: _guardOnScrimToken(
        scheme.primary,
        darkDefault.scrim,
        darkDefault.mediaCanvas,
      ),
      onScrimSuccess: _guardOnScrimToken(
        status.success,
        darkDefault.scrim,
        darkDefault.mediaCanvas,
      ),
      onScrimWarning: _guardOnScrimToken(
        status.warning,
        darkDefault.scrim,
        darkDefault.mediaCanvas,
      ),
      onScrimDanger: _guardOnScrimToken(
        status.error,
        darkDefault.scrim,
        darkDefault.mediaCanvas,
      ),
    );
  }

  /// Deriva tokens a partir de um [ColorScheme] (usado no Modo Claro e como fallback em testes).
  factory CommandColors.fromScheme(ColorScheme scheme) {
    if (scheme.brightness == Brightness.dark) {
      final canvas = scheme.surfaceContainerLowest;
      final shell = scheme.surface;
      final surface = scheme.surfaceContainer;
      final elevated = scheme.surfaceContainerHigh;
      final referenceSurface = _worstCaseSurface([
        canvas,
        shell,
        surface,
        elevated,
      ], dark: true);
      final status = StatusTheme.fromScheme(
        scheme,
        referenceSurface: referenceSurface,
      );
      return darkDefault.copyWith(
        canvas: canvas,
        shell: shell,
        surface: surface,
        elevated: elevated,
        border: _guardBorder(scheme.outlineVariant, referenceSurface),
        foreground: scheme.onSurface,
        muted: ensureMinContrast(
          scheme.onSurfaceVariant,
          referenceSurface,
          minRatio: kWcagMinNormalTextContrast,
        ),
        success: _guardStatusToken(status.success, referenceSurface),
        warning: _guardStatusToken(status.warning, referenceSurface),
        danger: _guardStatusToken(status.error, referenceSurface),
        info: _guardStatusToken(status.info, referenceSurface),
        neutral: _guardStatusToken(status.neutral, referenceSurface),
        onScrimPrimary: _guardOnScrimToken(
          scheme.primary,
          darkDefault.scrim,
          darkDefault.mediaCanvas,
        ),
        onScrimSuccess: _guardOnScrimToken(
          status.success,
          darkDefault.scrim,
          darkDefault.mediaCanvas,
        ),
        onScrimWarning: _guardOnScrimToken(
          status.warning,
          darkDefault.scrim,
          darkDefault.mediaCanvas,
        ),
        onScrimDanger: _guardOnScrimToken(
          status.error,
          darkDefault.scrim,
          darkDefault.mediaCanvas,
        ),
      );
    }

    final canvas = scheme.surface;
    final shell = scheme.surfaceContainerLow;
    final surface = scheme.surfaceContainer;
    final elevated = scheme.surfaceContainerHigh;
    final referenceSurface = _worstCaseSurface([
      canvas,
      shell,
      surface,
      elevated,
    ], dark: false);
    final status = StatusTheme.fromScheme(
      scheme,
      referenceSurface: referenceSurface,
    );
    const mediaCanvas = Color(0xFF000000);
    const scrim = Color(0xB3000000);

    return CommandColors(
      canvas: canvas,
      shell: shell,
      surface: surface,
      elevated: elevated,
      border: _guardBorder(scheme.outlineVariant, referenceSurface),
      foreground: scheme.onSurface,
      muted: ensureMinContrast(
        scheme.onSurfaceVariant,
        referenceSurface,
        minRatio: kWcagMinNormalTextContrast,
      ),
      success: _guardStatusToken(status.success, referenceSurface),
      onSuccess: const Color(0xFFFFFFFF),
      successContainer: const Color(0xFFD1FAE5),
      warning: _guardStatusToken(status.warning, referenceSurface),
      onWarning: const Color(0xFFFFFFFF),
      warningContainer: const Color(0xFFFEF3C7),
      danger: _guardStatusToken(status.error, referenceSurface),
      onDanger: const Color(0xFFFFFFFF),
      dangerContainer: const Color(0xFFFEE2E2),
      info: _guardStatusToken(status.info, referenceSurface),
      onInfo: const Color(0xFFFFFFFF),
      infoContainer: const Color(0xFFE0F2FE),
      neutral: _guardStatusToken(status.neutral, referenceSurface),
      onNeutral: const Color(0xFFFFFFFF),
      neutralContainer: const Color(0xFFF3F4F6),
      mediaCanvas: mediaCanvas,
      scrim: scrim,
      onScrim: const Color(0xFFFFFFFF),
      onScrimMuted: const Color(0xB3FFFFFF),
      onScrimPrimary: _guardOnScrimToken(scheme.primary, scrim, mediaCanvas),
      onScrimSuccess: _guardOnScrimToken(status.success, scrim, mediaCanvas),
      onScrimWarning: _guardOnScrimToken(status.warning, scrim, mediaCanvas),
      onScrimDanger: _guardOnScrimToken(status.error, scrim, mediaCanvas),
    );
  }

  @override
  CommandColors copyWith({
    Color? canvas,
    Color? shell,
    Color? surface,
    Color? elevated,
    Color? border,
    Color? foreground,
    Color? muted,
    Color? success,
    Color? onSuccess,
    Color? successContainer,
    Color? warning,
    Color? onWarning,
    Color? warningContainer,
    Color? danger,
    Color? onDanger,
    Color? dangerContainer,
    Color? info,
    Color? onInfo,
    Color? infoContainer,
    Color? neutral,
    Color? onNeutral,
    Color? neutralContainer,
    Color? mediaCanvas,
    Color? scrim,
    Color? onScrim,
    Color? onScrimMuted,
    Color? onScrimPrimary,
    Color? onScrimSuccess,
    Color? onScrimWarning,
    Color? onScrimDanger,
  }) {
    return CommandColors(
      canvas: canvas ?? this.canvas,
      shell: shell ?? this.shell,
      surface: surface ?? this.surface,
      elevated: elevated ?? this.elevated,
      border: border ?? this.border,
      foreground: foreground ?? this.foreground,
      muted: muted ?? this.muted,
      success: success ?? this.success,
      onSuccess: onSuccess ?? this.onSuccess,
      successContainer: successContainer ?? this.successContainer,
      warning: warning ?? this.warning,
      onWarning: onWarning ?? this.onWarning,
      warningContainer: warningContainer ?? this.warningContainer,
      danger: danger ?? this.danger,
      onDanger: onDanger ?? this.onDanger,
      dangerContainer: dangerContainer ?? this.dangerContainer,
      info: info ?? this.info,
      onInfo: onInfo ?? this.onInfo,
      infoContainer: infoContainer ?? this.infoContainer,
      neutral: neutral ?? this.neutral,
      onNeutral: onNeutral ?? this.onNeutral,
      neutralContainer: neutralContainer ?? this.neutralContainer,
      mediaCanvas: mediaCanvas ?? this.mediaCanvas,
      scrim: scrim ?? this.scrim,
      onScrim: onScrim ?? this.onScrim,
      onScrimMuted: onScrimMuted ?? this.onScrimMuted,
      onScrimPrimary: onScrimPrimary ?? this.onScrimPrimary,
      onScrimSuccess: onScrimSuccess ?? this.onScrimSuccess,
      onScrimWarning: onScrimWarning ?? this.onScrimWarning,
      onScrimDanger: onScrimDanger ?? this.onScrimDanger,
    );
  }

  @override
  CommandColors lerp(CommandColors? other, double t) {
    if (other == null) return this;
    return CommandColors(
      canvas: Color.lerp(canvas, other.canvas, t)!,
      shell: Color.lerp(shell, other.shell, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      elevated: Color.lerp(elevated, other.elevated, t)!,
      border: Color.lerp(border, other.border, t)!,
      foreground: Color.lerp(foreground, other.foreground, t)!,
      muted: Color.lerp(muted, other.muted, t)!,
      success: Color.lerp(success, other.success, t)!,
      onSuccess: Color.lerp(onSuccess, other.onSuccess, t)!,
      successContainer: Color.lerp(
        successContainer,
        other.successContainer,
        t,
      )!,
      warning: Color.lerp(warning, other.warning, t)!,
      onWarning: Color.lerp(onWarning, other.onWarning, t)!,
      warningContainer: Color.lerp(
        warningContainer,
        other.warningContainer,
        t,
      )!,
      danger: Color.lerp(danger, other.danger, t)!,
      onDanger: Color.lerp(onDanger, other.onDanger, t)!,
      dangerContainer: Color.lerp(dangerContainer, other.dangerContainer, t)!,
      info: Color.lerp(info, other.info, t)!,
      onInfo: Color.lerp(onInfo, other.onInfo, t)!,
      infoContainer: Color.lerp(infoContainer, other.infoContainer, t)!,
      neutral: Color.lerp(neutral, other.neutral, t)!,
      onNeutral: Color.lerp(onNeutral, other.onNeutral, t)!,
      neutralContainer: Color.lerp(
        neutralContainer,
        other.neutralContainer,
        t,
      )!,
      mediaCanvas: Color.lerp(mediaCanvas, other.mediaCanvas, t)!,
      scrim: Color.lerp(scrim, other.scrim, t)!,
      onScrim: Color.lerp(onScrim, other.onScrim, t)!,
      onScrimMuted: Color.lerp(onScrimMuted, other.onScrimMuted, t)!,
      onScrimPrimary: Color.lerp(onScrimPrimary, other.onScrimPrimary, t)!,
      onScrimSuccess: Color.lerp(onScrimSuccess, other.onScrimSuccess, t)!,
      onScrimWarning: Color.lerp(onScrimWarning, other.onScrimWarning, t)!,
      onScrimDanger: Color.lerp(onScrimDanger, other.onScrimDanger, t)!,
    );
  }
}
