import 'package:material_ui/material_ui.dart';

import 'app_theme.dart';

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
  );

  /// Lê os tokens do tema atual, derivando do [ColorScheme] se a extensão não estiver registrada.
  static CommandColors of(BuildContext context) {
    final theme = Theme.of(context);
    return theme.extension<CommandColors>() ??
        CommandColors.fromScheme(theme.colorScheme);
  }

  /// Deriva tokens para um [ThemePreset] escuro e [ColorScheme] atual.
  factory CommandColors.fromPreset(ThemePreset preset, ColorScheme scheme) {
    final isAmetista = preset.id == 'ametista';
    final isOled = preset.id == 'oled';
    final elevated = isAmetista
        ? const Color(0xFF271E35)
        : isOled
            ? const Color(0xFF141414)
            : Color.lerp(preset.tile, preset.outline, 0.14)!;
    final border = isAmetista
        ? preset.outline
        : isOled
            ? const Color(0xFF2E2E2E)
            : preset.outline.withValues(alpha: 0.28);

    return darkDefault.copyWith(
      canvas: preset.background,
      shell: preset.surface,
      surface: preset.tile,
      elevated: elevated,
      border: border,
      foreground: isAmetista ? const Color(0xFFF7F4FC) : scheme.onSurface,
      muted: isAmetista ? const Color(0xFFA99FB8) : scheme.onSurfaceVariant,
    );
  }

  /// Deriva tokens a partir de um [ColorScheme] (usado no Modo Claro e como fallback em testes).
  factory CommandColors.fromScheme(ColorScheme scheme) {
    if (scheme.brightness == Brightness.dark) {
      return darkDefault.copyWith(
        canvas: scheme.surfaceContainerLowest,
        shell: scheme.surface,
        surface: scheme.surfaceContainer,
        elevated: scheme.surfaceContainerHigh,
        border: scheme.outlineVariant,
        foreground: scheme.onSurface,
        muted: scheme.onSurfaceVariant,
      );
    }

    return CommandColors(
      canvas: scheme.surface,
      shell: scheme.surfaceContainerLow,
      surface: scheme.surfaceContainer,
      elevated: scheme.surfaceContainerHigh,
      border: scheme.outlineVariant,
      foreground: scheme.onSurface,
      muted: scheme.onSurfaceVariant,
      success: const Color(0xFF047857),
      onSuccess: const Color(0xFFFFFFFF),
      successContainer: const Color(0xFFD1FAE5),
      warning: const Color(0xFFB45309),
      onWarning: const Color(0xFFFFFFFF),
      warningContainer: const Color(0xFFFEF3C7),
      danger: const Color(0xFFB91C1C),
      onDanger: const Color(0xFFFFFFFF),
      dangerContainer: const Color(0xFFFEE2E2),
      info: const Color(0xFF0369A1),
      onInfo: const Color(0xFFFFFFFF),
      infoContainer: const Color(0xFFE0F2FE),
      neutral: const Color(0xFF4B5563),
      onNeutral: const Color(0xFFFFFFFF),
      neutralContainer: const Color(0xFFF3F4F6),
      mediaCanvas: const Color(0xFF000000),
      scrim: const Color(0xB3000000),
      onScrim: const Color(0xFFFFFFFF),
      onScrimMuted: const Color(0xB3FFFFFF),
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
      successContainer: Color.lerp(successContainer, other.successContainer, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      onWarning: Color.lerp(onWarning, other.onWarning, t)!,
      warningContainer: Color.lerp(warningContainer, other.warningContainer, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
      onDanger: Color.lerp(onDanger, other.onDanger, t)!,
      dangerContainer: Color.lerp(dangerContainer, other.dangerContainer, t)!,
      info: Color.lerp(info, other.info, t)!,
      onInfo: Color.lerp(onInfo, other.onInfo, t)!,
      infoContainer: Color.lerp(infoContainer, other.infoContainer, t)!,
      neutral: Color.lerp(neutral, other.neutral, t)!,
      onNeutral: Color.lerp(onNeutral, other.onNeutral, t)!,
      neutralContainer: Color.lerp(neutralContainer, other.neutralContainer, t)!,
      mediaCanvas: Color.lerp(mediaCanvas, other.mediaCanvas, t)!,
      scrim: Color.lerp(scrim, other.scrim, t)!,
      onScrim: Color.lerp(onScrim, other.onScrim, t)!,
      onScrimMuted: Color.lerp(onScrimMuted, other.onScrimMuted, t)!,
    );
  }
}
