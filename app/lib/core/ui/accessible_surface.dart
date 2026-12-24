import 'package:command/core/theme/command_colors.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../i18n/i18n.dart';

class _SecondaryActivateIntent extends Intent {
  const _SecondaryActivateIntent();
}

class _DoubleTapActivateIntent extends Intent {
  const _DoubleTapActivateIntent();
}

/// Superfície interativa acessível que combina foco por teclado, anel de foco
/// de alto contraste (WCAG 2.2 SC 2.4.7 / G195), semântica de botão e estado
/// (SC 4.1.2 / G108), tamanho mínimo de alvo 24×24 (SC 2.5.8 / C42) e gestos
/// táteis sem alterar a pintura personalizada do filho.
class AccessibleSurface extends StatefulWidget {
  const AccessibleSurface({
    super.key,
    required this.child,
    this.onTap,
    this.onTapDown,
    this.onTapUp,
    this.onTapCancel,
    this.onLongPress,
    this.onDoubleTap,
    this.onHoldStart,
    this.onHoldEnd,
    this.semanticLabel,
    this.semanticHint,
    this.onLongPressHint,
    this.onDoubleTapHint,
    this.onHoldHint,
    this.tooltip,
    this.button = true,
    this.selected,
    this.toggled,
    this.excludeSemantics = false,
    this.enableInkSplash = false,
    this.splashColor,
    this.highlightColor,
    this.minWidth = 24.0,
    this.minHeight = 24.0,
    this.alignment = Alignment.center,
    this.borderRadius,
    this.shape = BoxShape.rectangle,
    this.focusColor,
    this.focusBackgroundColor,
    this.focusNode,
    this.autofocus = false,
    this.onFocusChange,
  }) : assert(
         !excludeSemantics || (semanticLabel != null && semanticLabel != ''),
         'AccessibleSurface requires a non-empty semanticLabel when excludeSemantics is true.',
       );

  final Widget child;
  final VoidCallback? onTap;
  final GestureTapDownCallback? onTapDown;
  final GestureTapUpCallback? onTapUp;
  final GestureTapCancelCallback? onTapCancel;
  final VoidCallback? onLongPress;
  final VoidCallback? onDoubleTap;
  final VoidCallback? onHoldStart;
  final VoidCallback? onHoldEnd;
  final String? semanticLabel;
  final String? semanticHint;
  final String? onLongPressHint;
  final String? onDoubleTapHint;
  final String? onHoldHint;
  final String? tooltip;
  final bool button;
  final bool? selected;
  final bool? toggled;
  final bool excludeSemantics;
  final bool enableInkSplash;
  final Color? splashColor;
  final Color? highlightColor;
  final double minWidth;
  final double minHeight;
  final AlignmentGeometry alignment;
  final BorderRadiusGeometry? borderRadius;
  final BoxShape shape;
  final Color? focusColor;
  final Color? focusBackgroundColor;
  final FocusNode? focusNode;
  final bool autofocus;
  final ValueChanged<bool>? onFocusChange;

  /// Calcula a razão de contraste WCAG 2.2 entre duas cores opacas (1.0 a 21.0).
  static double contrastRatio(Color a, Color b) {
    final l1 = a.computeLuminance();
    final l2 = b.computeLuminance();
    final lighter = l1 > l2 ? l1 : l2;
    final darker = l1 > l2 ? l2 : l1;
    return (lighter + 0.05) / (darker + 0.05);
  }

  /// Escolhe uma cor de anel de foco com contraste mínimo de 3.0:1 em relação
  /// ao fundo adjacente (WCAG 2.2 SC 2.4.7 / 1.4.11 / Técnica G195).
  static Color resolveFocusColor(
    BuildContext context, {
    Color? focusColor,
    Color? backgroundColor,
  }) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final bg = backgroundColor ?? theme.scaffoldBackgroundColor;

    if (focusColor != null && contrastRatio(focusColor, bg) >= 3.0) {
      return focusColor;
    }
    if (contrastRatio(scheme.primary, bg) >= 3.0) {
      return scheme.primary;
    }
    if (contrastRatio(scheme.onSurface, bg) >= 3.0) {
      return scheme.onSurface;
    }
    final colors = CommandColors.of(context);
    return bg.computeLuminance() > 0.5 ? colors.mediaCanvas : colors.onScrim;
  }

  @override
  State<AccessibleSurface> createState() => _AccessibleSurfaceState();
}

class _AccessibleSurfaceState extends State<AccessibleSurface> {
  bool _focused = false;
  bool _holding = false;

  static const Map<ShortcutActivator, Intent> _shortcuts = {
    SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
    SingleActivator(LogicalKeyboardKey.numpadEnter): ActivateIntent(),
    SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
    SingleActivator(LogicalKeyboardKey.enter, shift: true):
        _DoubleTapActivateIntent(),
    SingleActivator(LogicalKeyboardKey.numpadEnter, shift: true):
        _DoubleTapActivateIntent(),
    SingleActivator(LogicalKeyboardKey.f10, shift: true):
        _SecondaryActivateIntent(),
    SingleActivator(LogicalKeyboardKey.contextMenu): _SecondaryActivateIntent(),
  };

  static const Map<ShortcutActivator, Intent> _holdShortcuts = {
    SingleActivator(LogicalKeyboardKey.enter, shift: true):
        _DoubleTapActivateIntent(),
    SingleActivator(LogicalKeyboardKey.numpadEnter, shift: true):
        _DoubleTapActivateIntent(),
    SingleActivator(LogicalKeyboardKey.f10, shift: true):
        _SecondaryActivateIntent(),
    SingleActivator(LogicalKeyboardKey.contextMenu): _SecondaryActivateIntent(),
  };

  bool get _hasHold => widget.onHoldStart != null || widget.onHoldEnd != null;

  bool get _isInteractive =>
      widget.onTap != null ||
      widget.onTapDown != null ||
      widget.onTapUp != null ||
      widget.onTapCancel != null ||
      widget.onLongPress != null ||
      widget.onDoubleTap != null ||
      widget.onHoldStart != null ||
      widget.onHoldEnd != null;

  @override
  void didUpdateWidget(AccessibleSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_hasHold && _holding) {
      _holding = false;
      oldWidget.onHoldEnd?.call();
    }
  }

  @override
  void dispose() {
    if (_holding) {
      _endHold(notifyState: false);
    }
    super.dispose();
  }

  void _startHold() {
    if (_holding || !_hasHold) return;
    setState(() => _holding = true);
    widget.onHoldStart?.call();
  }

  void _endHold({bool notifyState = true, VoidCallback? callback}) {
    if (!_holding) return;
    if (notifyState && mounted) {
      setState(() => _holding = false);
    } else {
      _holding = false;
    }
    (callback ?? widget.onHoldEnd)?.call();
  }

  void _toggleHoldForSemantics() {
    if (_holding) {
      _endHold();
    } else {
      _startHold();
    }
  }

  void _handleTapDown(TapDownDetails details) {
    widget.onTapDown?.call(details);
    _startHold();
  }

  void _handleTapUp(TapUpDetails details) {
    _endHold();
    widget.onTapUp?.call(details);
  }

  void _handleTapCancel() {
    _endHold();
    widget.onTapCancel?.call();
  }

  static bool _isHoldTriggerKey(LogicalKeyboardKey key) =>
      key == LogicalKeyboardKey.space ||
      key == LogicalKeyboardKey.enter ||
      key == LogicalKeyboardKey.numpadEnter;

  KeyEventResult _handleHoldKeyEvent(FocusNode node, KeyEvent event) {
    if (!_hasHold) return KeyEventResult.ignored;

    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      if (event is KeyDownEvent && _holding) {
        _endHold();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    if (!_isHoldTriggerKey(key)) {
      return KeyEventResult.ignored;
    }

    if (event is KeyRepeatEvent) {
      return KeyEventResult.handled;
    }

    if (event is KeyDownEvent) {
      final keyboard = HardwareKeyboard.instance;
      if (keyboard.isShiftPressed ||
          keyboard.isControlPressed ||
          keyboard.isAltPressed ||
          keyboard.isMetaPressed) {
        return KeyEventResult.ignored;
      }
      _startHold();
      return KeyEventResult.handled;
    }

    if (event is KeyUpEvent) {
      if (_holding) {
        _endHold();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    return KeyEventResult.ignored;
  }

  String? _resolveSemanticHint() {
    final baseHint = widget.semanticHint?.trim();
    final holdHint = _hasHold
        ? (widget.onHoldHint ??
                  tr('Mantenha pressionado ou toque para alternar'))
              .trim()
        : null;
    if (baseHint != null && baseHint.isNotEmpty) {
      if (holdHint != null && holdHint.isNotEmpty && holdHint != baseHint) {
        return '$baseHint. $holdHint';
      }
      return baseHint;
    }
    if (holdHint != null && holdHint.isNotEmpty) {
      return holdHint;
    }
    return null;
  }

  BoxDecoration _focusDecoration(BuildContext context) {
    final ringColor = AccessibleSurface.resolveFocusColor(
      context,
      focusColor: widget.focusColor,
      backgroundColor: widget.focusBackgroundColor,
    );
    return BoxDecoration(
      shape: widget.shape,
      borderRadius: widget.shape == BoxShape.rectangle
          ? (widget.borderRadius ?? BorderRadius.circular(8))
          : null,
      border: Border.all(
        color: ringColor,
        width: 2.5,
        strokeAlign: BorderSide.strokeAlignOutside,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    assert(
      !widget.excludeSemantics ||
          (widget.semanticLabel != null &&
              widget.semanticLabel!.trim().isNotEmpty),
      'AccessibleSurface requires a non-empty semanticLabel when excludeSemantics is true.',
    );

    if (!_isInteractive) {
      if (!widget.excludeSemantics) {
        return widget.child;
      }
      final tooltipText = widget.tooltip?.trim();
      final effectiveLabel =
          widget.semanticLabel ??
          (tooltipText != null && tooltipText.isNotEmpty ? tooltipText : null);
      return Semantics(
        container: true,
        button: widget.button,
        enabled: false,
        label: effectiveLabel,
        hint: widget.semanticHint,
        selected: widget.selected,
        toggled: widget.toggled,
        excludeSemantics: true,
        child: widget.child,
      );
    }

    final actions = <Type, Action<Intent>>{
      if (widget.onTap != null) ...{
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            widget.onTap?.call();
            return null;
          },
        ),
        ButtonActivateIntent: CallbackAction<ButtonActivateIntent>(
          onInvoke: (_) {
            widget.onTap?.call();
            return null;
          },
        ),
      },
      if (widget.onLongPress != null)
        _SecondaryActivateIntent: CallbackAction<_SecondaryActivateIntent>(
          onInvoke: (_) {
            widget.onLongPress?.call();
            return null;
          },
        ),
      if (widget.onDoubleTap != null)
        _DoubleTapActivateIntent: CallbackAction<_DoubleTapActivateIntent>(
          onInvoke: (_) {
            widget.onDoubleTap?.call();
            return null;
          },
        ),
    };

    final customActions = widget.onDoubleTap != null
        ? <CustomSemanticsAction, VoidCallback>{
            CustomSemanticsAction(
              label: widget.onDoubleTapHint ?? tr('Ação de toque duplo'),
            ): widget.onDoubleTap!,
          }
        : null;

    final innerChild = Align(
      alignment: widget.alignment,
      widthFactor: 1.0,
      heightFactor: 1.0,
      child: ExcludeSemantics(
        excluding: widget.excludeSemantics,
        child: widget.child,
      ),
    );

    final effectiveOnTapDown = (widget.onTapDown != null || _hasHold)
        ? _handleTapDown
        : null;
    final effectiveOnTapUp = (widget.onTapUp != null || _hasHold)
        ? _handleTapUp
        : null;
    final effectiveOnTapCancel = (widget.onTapCancel != null || _hasHold)
        ? _handleTapCancel
        : null;

    final Widget interactiveChild;
    if (widget.enableInkSplash) {
      final resolvedRadius = widget.shape == BoxShape.rectangle
          ? widget.borderRadius?.resolve(Directionality.of(context))
          : null;
      interactiveChild = Material(
        type: MaterialType.transparency,
        child: InkWell(
          canRequestFocus: false,
          excludeFromSemantics: true,
          customBorder: widget.shape == BoxShape.circle
              ? const CircleBorder()
              : null,
          borderRadius: resolvedRadius,
          splashColor: widget.splashColor,
          highlightColor: widget.highlightColor,
          onTapDown: effectiveOnTapDown,
          onTapUp: effectiveOnTapUp,
          onTapCancel: effectiveOnTapCancel,
          onTap: widget.onTap,
          onLongPress: widget.onLongPress,
          onDoubleTap: widget.onDoubleTap,
          child: innerChild,
        ),
      );
    } else {
      interactiveChild = GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTapDown: effectiveOnTapDown,
        onTapUp: effectiveOnTapUp,
        onTapCancel: effectiveOnTapCancel,
        onTap: widget.onTap,
        onLongPress: widget.onLongPress,
        onDoubleTap: widget.onDoubleTap,
        child: innerChild,
      );
    }

    Widget surface = FocusableActionDetector(
      enabled: _isInteractive,
      focusNode: widget.focusNode,
      autofocus: widget.autofocus,
      mouseCursor: SystemMouseCursors.click,
      shortcuts: _hasHold ? _holdShortcuts : _shortcuts,
      actions: actions,
      onShowFocusHighlight: (focused) {
        if (_focused != focused) {
          setState(() => _focused = focused);
        }
      },
      onFocusChange: (hasFocus) {
        if (!hasFocus && _holding) {
          _endHold();
        }
        widget.onFocusChange?.call(hasFocus);
      },
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minWidth: widget.minWidth,
          minHeight: widget.minHeight,
        ),
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: _focused
              ? _focusDecoration(context)
              : const BoxDecoration(),
          child: interactiveChild,
        ),
      ),
    );

    if (_hasHold) {
      surface = Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: _handleHoldKeyEvent,
        child: surface,
      );
    }

    final tooltipText = widget.tooltip?.trim();
    if (tooltipText != null && tooltipText.isNotEmpty) {
      surface = Tooltip(
        message: tooltipText,
        excludeFromSemantics: true,
        child: surface,
      );
    }

    final effectiveToggled = _hasHold
        ? ((widget.toggled ?? false) || _holding)
        : widget.toggled;

    return Semantics(
      container: true,
      button: widget.button,
      enabled: _isInteractive,
      label:
          widget.semanticLabel ??
          (tooltipText != null && tooltipText.isNotEmpty ? tooltipText : null),
      hint: _resolveSemanticHint(),
      onLongPressHint: widget.onLongPressHint,
      selected: widget.selected,
      toggled: effectiveToggled,
      onTap: widget.onTap ?? (_hasHold ? _toggleHoldForSemantics : null),
      onLongPress: widget.onLongPress,
      customSemanticsActions: customActions,
      child: surface,
    );
  }
}
