import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../i18n/i18n.dart';
import '../../theme/color_contrast.dart';
import '../../theme/command_colors.dart';
import '../../theme/deck_theme.dart';
import '../../theme/theme_controller.dart';
import '../accessible_surface.dart';

/// Moldura de um botão do deck, no estilo do tema atual. O conteúdo (ícone,
/// rótulo) herda a cor certa via IconTheme/DefaultTextStyle — leia com
/// [DeckTile.foregroundOf] quando precisar dela explicitamente.
class DeckTile extends StatefulWidget {
  const DeckTile({
    super.key,
    required this.child,
    this.color,
    this.active = false,
    this.activeColor,
    this.failed = false,
    this.onTap,
    this.onLongPress,
    this.onDoubleTap,
    this.onHoldStart,
    this.onHoldEnd,
    this.radius,
    this.borderWidth,
    this.borderColor,
    this.haptic,
    this.semanticLabel,
    this.onLongPressHint,
    this.onDoubleTapHint,
    this.onHoldHint,
  });

  final Widget child;

  /// Cor escolhida para o botão; nula usa a do tema.
  final Color? color;

  /// Toggle ligado (mute, gravando, luz acesa...).
  final bool active;

  /// Cor de "ligado"; nula usa a do tema.
  final Color? activeColor;

  /// Indica que a última execução deste botão falhou.
  final bool failed;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onDoubleTap;
  final VoidCallback? onHoldStart;
  final VoidCallback? onHoldEnd;

  /// Nulo usa o canto do tema. 0 é quadrado.
  final double? radius;
  final double? borderWidth;
  final Color? borderColor;

  /// off, light, medium, heavy. Nulo usa a vibração do app.
  final String? haptic;
  final String? semanticLabel;
  final String? onLongPressHint;
  final String? onDoubleTapHint;
  final String? onHoldHint;

  static const pressedOverlayKey = ValueKey('deck_tile_pressed_overlay');
  static const errorIndicatorKey = ValueKey('deck_tile_error_indicator');

  static Color foregroundOf(BuildContext context) =>
      IconTheme.of(context).color ?? CommandColors.of(context).foreground;

  /// Ajusta a luminosidade para a cor continuar visível sobre o fundo: um botão
  /// cinza-escuro vira cinza-claro num tema escuro, por exemplo.
  static Color legibleOn(Color c, Color background) {
    final hsl = HSLColor.fromColor(c);
    if (background.computeLuminance() < 0.3) {
      return hsl.lightness < 0.62 ? hsl.withLightness(0.62).toColor() : c;
    }
    return hsl.lightness > 0.42 ? hsl.withLightness(0.42).toColor() : c;
  }

  @override
  State<DeckTile> createState() => _DeckTileState();
}

class _DeckTileState extends State<DeckTile> {
  bool _pressed = false;
  bool _holding = false;
  ScrollPosition? _scrollPosition;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final position = Scrollable.maybeOf(context)?.position;
    if (position != _scrollPosition) {
      _scrollPosition?.isScrollingNotifier.removeListener(_onScrollChanged);
      _scrollPosition = position;
      _scrollPosition?.isScrollingNotifier.addListener(_onScrollChanged);
    }
  }

  @override
  void didUpdateWidget(DeckTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.onTap == null &&
        widget.onLongPress == null &&
        widget.onDoubleTap == null &&
        widget.onHoldStart == null &&
        _pressed) {
      _pressed = false;
    }
    if (widget.onHoldStart == null && _holding) {
      _holding = false;
      oldWidget.onHoldEnd?.call();
    }
    if (!oldWidget.failed && widget.failed) {
      _announceFailure();
    }
  }

  void _announceFailure() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !widget.failed) return;
      final view = View.maybeOf(context);
      if (view == null) return;
      final label = widget.semanticLabel?.trim();
      final message = (label != null && label.isNotEmpty)
          ? tr('{label}: falha ao executar ação.', {'label': label})
          : tr('Falha ao executar ação.');
      unawaited(
        SemanticsService.sendAnnouncement(
          view,
          message,
          Directionality.of(context),
          assertiveness: Assertiveness.assertive,
        ),
      );
    });
  }

  @override
  void dispose() {
    if (_holding) {
      _holding = false;
      widget.onHoldEnd?.call();
    }
    _scrollPosition?.isScrollingNotifier.removeListener(_onScrollChanged);
    super.dispose();
  }

  void _onScrollChanged() {
    if ((_scrollPosition?.isScrollingNotifier.value ?? false) &&
        (_pressed || _holding)) {
      _endHoldIfNeeded();
      setState(() => _pressed = false);
    }
  }

  void _endHoldIfNeeded() {
    if (!_holding) return;
    _holding = false;
    widget.onHoldEnd?.call();
  }

  void _setPressed(bool value) {
    if (_pressed == value) return;
    if (!mounted) {
      _pressed = value;
      return;
    }
    setState(() => _pressed = value);
  }

  void _handleHoldStart() {
    if (_holding) return;
    _holding = true;
    playButtonHaptic(widget.haptic);
    _setPressed(true);
    widget.onHoldStart?.call();
  }

  void _handleHoldEnd() {
    if (!_holding) return;
    _holding = false;
    _setPressed(false);
    widget.onHoldEnd?.call();
  }

  void _handleTapDown(TapDownDetails _) {
    if (widget.onHoldStart != null) return;
    // Vibra ao encostar, não ao soltar: é o que dá a sensação de botão físico.
    if (widget.onTap != null) {
      playButtonHaptic(widget.haptic);
    }
    _setPressed(true);
  }

  void _handleTapUp(TapUpDetails _) {
    if (widget.onHoldStart != null) return;
    _setPressed(false);
  }

  void _handleTapCancel() {
    if (widget.onHoldStart != null) return;
    _setPressed(false);
  }

  void _handleLongPress() {
    _setPressed(false);
    widget.onLongPress?.call();
  }

  @override
  Widget build(BuildContext context) {
    final deck = DeckTheme.of(context);
    final errorColor = Theme.of(context).colorScheme.error;
    final on = widget.activeColor ?? deck.activeColor;
    // Nos estilos de traço, cor neutra (o cinza padrão do editor) não tem o que
    // destacar: fica como "sem cor" e usa o branco/traço do tema.
    final accent =
        widget.color != null &&
            HSLColor.fromColor(widget.color!).saturation >= 0.15
        ? widget.color
        : null;

    final customChrome =
        widget.radius != null ||
        (widget.borderWidth != null && widget.borderWidth! > 0);
    final Widget tile;
    final Color fg;
    if (customChrome) {
      final fill = widget.active ? on : (widget.color ?? deck.tileColor);
      fg = bestForegroundColor(fill);
      final borderRadius = BorderRadius.circular(widget.radius ?? 8);
      tile = Container(
        decoration: BoxDecoration(
          color: fill,
          borderRadius: borderRadius,
          border: widget.borderWidth != null && widget.borderWidth! > 0
              ? Border.all(
                  color: widget.borderColor ?? fg,
                  width: widget.borderWidth!,
                )
              : null,
        ),
        clipBehavior: Clip.antiAlias,
        child: _withFeedbackOverlays(
          child: _content(fg, const EdgeInsets.all(4)),
          fg: fg,
          errorColor: errorColor,
          borderRadius: borderRadius,
        ),
      );
    } else {
      switch (deck.tileStyle) {
        case DeckTileStyle.solid:
          final fill = widget.active ? on : (widget.color ?? deck.tileColor);
          fg = bestForegroundColor(fill);
          final borderRadius = BorderRadius.circular(8);
          tile = Container(
            decoration: BoxDecoration(
              color: fill,
              borderRadius: borderRadius,
              boxShadow: [
                BoxShadow(
                  color: Theme.of(
                    context,
                  ).shadowColor.withValues(alpha: _pressed ? 0.15 : 0.3),
                  blurRadius: _pressed ? 2 : 4,
                  offset: Offset(0, _pressed ? 1 : 2),
                ),
              ],
            ),
            clipBehavior: Clip.antiAlias,
            child: _withFeedbackOverlays(
              child: _content(fg, const EdgeInsets.all(4)),
              fg: fg,
              errorColor: errorColor,
              borderRadius: borderRadius,
            ),
          );
        case DeckTileStyle.outline:
          final tint = DeckTile.legibleOn(
            widget.active ? on : (accent ?? deck.outline),
            deck.background,
          );
          fg = widget.active
              ? deck.foreground
              : (accent != null ? tint : deck.foreground);
          final borderRadius = BorderRadius.circular(10);
          tile = Container(
            decoration: BoxDecoration(
              color: Color.alphaBlend(
                tint.withValues(
                  alpha: widget.active ? 0.35 : (_pressed ? 0.22 : 0.08),
                ),
                deck.tileColor,
              ),
              borderRadius: borderRadius,
              border: Border.all(
                color: widget.failed ? errorColor : tint,
                width: 2,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: _withFeedbackOverlays(
              child: _content(fg, const EdgeInsets.all(4)),
              fg: fg,
              errorColor: errorColor,
              borderRadius: borderRadius,
            ),
          );
        case DeckTileStyle.frame:
          final tint = accent != null
              ? DeckTile.legibleOn(accent, deck.background)
              : deck.outline;
          final activeTint = DeckTile.legibleOn(on, deck.background);
          fg = accent != null ? tint : deck.foreground;
          tile = LayoutBuilder(
            builder: (context, c) {
              final side = math.min(c.maxWidth, c.maxHeight);
              final outerRadius = _FramePainter.outerRadius(side);
              final borderRadius = BorderRadius.circular(outerRadius);
              return CustomPaint(
                painter: _FramePainter(
                  outline: widget.failed ? errorColor : deck.outline,
                  fill: widget.active
                      ? Color.alphaBlend(
                          activeTint.withValues(alpha: 0.30),
                          deck.tileColor,
                        )
                      : _pressed
                      ? Color.alphaBlend(
                          tint.withValues(alpha: 0.18),
                          deck.tileColor,
                        )
                      : deck.tileColor,
                  innerStroke: widget.failed
                      ? errorColor
                      : (widget.active ? activeTint : deck.outline),
                  corner: widget.failed
                      ? errorColor
                      : (widget.active ? activeTint : tint),
                  radius: outerRadius,
                ),
                child: _withFeedbackOverlays(
                  child: _content(fg, EdgeInsets.all(side * 0.12)),
                  fg: fg,
                  errorColor: errorColor,
                  borderRadius: borderRadius,
                ),
              );
            },
          );
      }
    }

    final animatedTile = AnimatedScale(
      scale: _pressed ? 0.96 : 1.0,
      duration: const Duration(milliseconds: 90),
      curve: Curves.easeOut,
      child: tile,
    );

    if (widget.onTap == null &&
        widget.onLongPress == null &&
        widget.onDoubleTap == null &&
        widget.onHoldStart == null) {
      return animatedTile;
    }
    final focusRadius = BorderRadius.circular(
      widget.radius ?? (deck.tileStyle == DeckTileStyle.outline ? 10 : 8),
    );
    final baseLabel = widget.semanticLabel?.trim();
    final effectiveSemanticLabel = widget.failed
        ? (baseLabel != null && baseLabel.isNotEmpty
              ? '$baseLabel, ${tr('Erro na execução')}'
              : tr('Erro na execução'))
        : widget.semanticLabel;
    return AccessibleSurface(
      onTapDown: _handleTapDown,
      onTapUp: _handleTapUp,
      onTapCancel: _handleTapCancel,
      onTap: widget.onHoldStart != null ? null : widget.onTap,
      onLongPress: widget.onHoldStart != null || widget.onLongPress == null
          ? null
          : _handleLongPress,
      onDoubleTap: widget.onHoldStart != null ? null : widget.onDoubleTap,
      onHoldStart: widget.onHoldStart != null ? _handleHoldStart : null,
      onHoldEnd: widget.onHoldStart != null ? _handleHoldEnd : null,
      toggled: widget.active,
      semanticLabel: effectiveSemanticLabel,
      onLongPressHint: widget.onHoldStart == null && widget.onLongPress != null
          ? (widget.onLongPressHint ?? tr('Editar botão'))
          : null,
      onDoubleTapHint: widget.onHoldStart == null && widget.onDoubleTap != null
          ? (widget.onDoubleTapHint ?? tr('Executar ação de toque duplo'))
          : null,
      onHoldHint: widget.onHoldStart != null
          ? (widget.onHoldHint ??
                tr('Segure para manter pressionado ou toque para alternar'))
          : null,
      borderRadius: focusRadius,
      focusBackgroundColor: deck.background,
      child: animatedTile,
    );
  }

  Widget _withFeedbackOverlays({
    required Widget child,
    required Color fg,
    required Color errorColor,
    required BorderRadius borderRadius,
  }) {
    if (!_pressed && !widget.failed) return child;
    return Stack(
      fit: StackFit.expand,
      children: [
        child,
        if (_pressed)
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                key: DeckTile.pressedOverlayKey,
                decoration: BoxDecoration(
                  color: fg.withValues(alpha: 0.16),
                  borderRadius: borderRadius,
                  border: Border.all(
                    color: fg.withValues(alpha: 0.45),
                    width: 1.5,
                  ),
                ),
              ),
            ),
          ),
        if (widget.failed)
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: errorColor.withValues(alpha: 0.18),
                  borderRadius: borderRadius,
                  border: Border.all(color: errorColor, width: 2),
                ),
              ),
            ),
          ),
        if (widget.failed)
          Positioned(
            top: 4,
            right: 4,
            child: IgnorePointer(
              child: Container(
                key: DeckTile.errorIndicatorKey,
                padding: const EdgeInsets.all(2),
                decoration: BoxDecoration(
                  color: errorColor,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.error_outline,
                  size: 14,
                  color: Theme.of(context).colorScheme.onError,
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _content(Color fg, EdgeInsets padding) {
    return IconTheme.merge(
      data: IconThemeData(color: fg),
      child: DefaultTextStyle.merge(
        style: TextStyle(color: fg),
        child: Padding(
          padding: padding,
          child: Center(child: widget.child),
        ),
      ),
    );
  }
}

/// Vibração do toque. Nulo segue o ajuste global do app.
void playButtonHaptic(String? level) {
  switch (level) {
    case 'off':
      return;
    case 'light':
      HapticFeedback.lightImpact();
    case 'medium':
      HapticFeedback.mediumImpact();
    case 'heavy':
      HapticFeedback.heavyImpact();
    default:
      ThemeController.instance.tapFeedback();
  }
}

/// Slot sem botão. Toque cria um botão novo.
class DeckEmptyTile extends StatelessWidget {
  const DeckEmptyTile({
    super.key,
    this.onTap,
    this.onLongPress,
    this.semanticLabel,
  });

  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final deck = DeckTheme.of(context);
    final frame = deck.tileStyle == DeckTileStyle.frame;
    final add = Icon(
      Icons.add,
      color: ensureMinContrast(
        deck.outline,
        deck.emptyTileColor,
        minRatio: kWcagMinNonTextContrast,
      ),
    );

    final Widget tile;
    if (frame) {
      tile = LayoutBuilder(
        builder: (context, c) {
          final side = math.min(c.maxWidth, c.maxHeight);
          return Container(
            decoration: BoxDecoration(
              color: deck.emptyTileColor,
              borderRadius: BorderRadius.circular(
                _FramePainter.outerRadius(side),
              ),
              border: Border.all(
                color: deck.outline.withValues(alpha: 0.6),
                width: _FramePainter.outerStroke(side),
              ),
            ),
            child: Center(child: add),
          );
        },
      );
    } else {
      final outline = deck.tileStyle == DeckTileStyle.outline;
      tile = Container(
        decoration: BoxDecoration(
          color: deck.emptyTileColor,
          borderRadius: BorderRadius.circular(outline ? 10 : 8),
          border: Border.all(
            color: deck.outline.withValues(alpha: outline ? 0.25 : 0.12),
            width: outline ? 1.5 : 1,
          ),
        ),
        child: Center(child: add),
      );
    }

    if (onTap == null && onLongPress == null) return tile;
    return AccessibleSurface(
      onTap: onTap,
      onLongPress: onLongPress,
      semanticLabel: semanticLabel ?? tr('Adicionar botão'),
      excludeSemantics: true,
      borderRadius: BorderRadius.circular(
        deck.tileStyle == DeckTileStyle.outline ? 10 : 8,
      ),
      focusBackgroundColor: deck.background,
      child: tile,
    );
  }
}

/// Moldura externa fina + moldura interna grossa com o canto inferior direito
/// chanfrado, e um triângulo de cor encaixado nesse canto.
class _FramePainter extends CustomPainter {
  _FramePainter({
    required this.outline,
    required this.fill,
    required this.innerStroke,
    required this.corner,
    required this.radius,
  });

  final Color outline;
  final Color fill;
  final Color innerStroke;
  final Color corner;
  final double radius;

  static double outerRadius(double side) => side * 0.12;
  static double outerStroke(double side) => math.max(1.2, side * 0.015);

  @override
  void paint(Canvas canvas, Size size) {
    final side = math.min(size.width, size.height);
    final outer = Offset.zero & size;
    final ow = outerStroke(side);

    canvas.drawRRect(
      RRect.fromRectAndRadius(outer.deflate(ow / 2), Radius.circular(radius)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = ow
        ..color = outline.withValues(alpha: 0.6),
    );

    final iw = math.max(2.0, side * 0.03);
    final inner = outer.deflate(side * 0.08 + iw / 2);
    final r = side * 0.08;
    final c = side * 0.26; // chanfro
    final t = side * 0.15; // triângulo
    final l = inner.left,
        top = inner.top,
        right = inner.right,
        b = inner.bottom;

    final path = Path()
      ..moveTo(l + r, top)
      ..lineTo(right - r, top)
      ..arcToPoint(Offset(right, top + r), radius: Radius.circular(r))
      ..lineTo(right, b - c)
      ..lineTo(right - c, b)
      ..lineTo(l + r, b)
      ..arcToPoint(Offset(l, b - r), radius: Radius.circular(r))
      ..lineTo(l, top + r)
      ..arcToPoint(Offset(l + r, top), radius: Radius.circular(r))
      ..close();

    canvas.drawPath(path, Paint()..color = fill);
    // Brilho leve atrás do traço: dá o ar de tela iluminada.
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = iw * 2
        ..color = innerStroke.withValues(alpha: 0.18)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, iw),
    );
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = iw
        ..strokeJoin = StrokeJoin.round
        ..color = innerStroke,
    );

    final tri = Path()
      ..moveTo(right + iw / 2, b - t)
      ..lineTo(right + iw / 2, b + iw / 2)
      ..lineTo(right - t, b + iw / 2)
      ..close();
    canvas.drawPath(tri, Paint()..color = corner);
  }

  @override
  bool shouldRepaint(_FramePainter old) =>
      old.outline != outline ||
      old.fill != fill ||
      old.innerStroke != innerStroke ||
      old.corner != corner ||
      old.radius != radius;
}
