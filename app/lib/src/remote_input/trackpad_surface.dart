import 'dart:async';
import 'package:command/core/core.dart';
import 'package:command/src/desktop_stream/desktop_stream_controller.dart';
import 'package:command/src/desktop_stream/desktop_stream_video_surface.dart';
import 'package:command/src/desktop_stream/live_screen_viewport_controller.dart';
import 'package:command/src/remote_input/trackpad_gesture_controller.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

class _TrackpadScrollUpIntent extends Intent {
  const _TrackpadScrollUpIntent();
}

class _TrackpadScrollDownIntent extends Intent {
  const _TrackpadScrollDownIntent();
}

class TrackpadSurface extends StatefulWidget {
  static const int _scrollStepDelta = 120;
  static const Map<ShortcutActivator, Intent> _trackpadShortcuts = {
    SingleActivator(LogicalKeyboardKey.pageUp): _TrackpadScrollUpIntent(),
    SingleActivator(LogicalKeyboardKey.pageDown): _TrackpadScrollDownIntent(),
  };

  final DesktopStreamController streamController;
  final TrackpadGestureController gestureController;
  final LiveScreenViewportController viewportController;
  final bool streamEnabled;
  final String? targetId;
  final bool Function() canMarkRendered;
  final void Function(int deltaX, int deltaY) onPointerScroll;
  final void Function(String button, {String action}) onMouseClick;

  const TrackpadSurface({
    super.key,
    required this.streamController,
    required this.gestureController,
    required this.viewportController,
    required this.streamEnabled,
    this.targetId,
    required this.canMarkRendered,
    required this.onPointerScroll,
    required this.onMouseClick,
  });

  @override
  State<TrackpadSurface> createState() => _TrackpadSurfaceState();
}

class _TrackpadSurfaceState extends State<TrackpadSurface> {
  final FocusNode _trackpadFocusNode = FocusNode();
  bool _trackpadFocused = false;
  late Listenable _surfaceListenable;
  Size? _lastContainerSize;
  Orientation? _lastOrientation;

  @override
  void initState() {
    super.initState();
    _surfaceListenable = Listenable.merge([
      widget.streamController.controlStateListenable,
      widget.viewportController,
    ]);
    widget.streamController.aspectRatioListenable.addListener(
      _handleAspectRatioChanged,
    );
  }

  @override
  void didUpdateWidget(covariant TrackpadSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.streamController != widget.streamController) {
      oldWidget.streamController.aspectRatioListenable.removeListener(
        _handleAspectRatioChanged,
      );
      widget.streamController.aspectRatioListenable.addListener(
        _handleAspectRatioChanged,
      );
    }
    if (oldWidget.streamController != widget.streamController ||
        oldWidget.viewportController != widget.viewportController) {
      _surfaceListenable = Listenable.merge([
        widget.streamController.controlStateListenable,
        widget.viewportController,
      ]);
    }
  }

  void _handleAspectRatioChanged() {
    final size = _lastContainerSize;
    if (size == null) return;
    widget.viewportController.syncLayout(
      viewportSize: size,
      aspectRatio: widget.streamController.aspectRatio,
      orientation: _lastOrientation,
      targetId: widget.targetId,
      notify: true,
    );
  }

  @override
  void dispose() {
    widget.streamController.aspectRatioListenable.removeListener(
      _handleAspectRatioChanged,
    );
    _trackpadFocusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final cmd = CommandTheme.of(context);
    final touchIconColor = ensureMinContrast(
      scheme.primary,
      cmd.surface,
      minRatio: kWcagMinNonTextContrast,
    );
    final directTouchMode = widget.gestureController.directTouchMode;
    final isDragLocked = widget.gestureController.isDragLocked;
    final tapRipplePosition = widget.gestureController.tapRipplePosition;
    final orientation = MediaQuery.maybeOrientationOf(context);
    final colors = CommandColors.of(context);
    final warningOnOverlay = ensureMinContrast(
      cmd.warning,
      colors.mediaCanvas,
      minRatio: kWcagMinNormalTextContrast,
    );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
      child: ListenableBuilder(
        listenable: _surfaceListenable,
        builder: (context, _) {
          final controlState = widget.streamController.controlState;
          final hasFrame = widget.streamEnabled && controlState.hasFrame;

          return LayoutBuilder(
            builder: (context, constraints) {
              final containerSize = Size(
                constraints.maxWidth,
                constraints.maxHeight,
              );
              _lastContainerSize = containerSize;
              _lastOrientation = orientation;
              widget.viewportController.syncLayout(
                viewportSize: containerSize,
                aspectRatio: widget.streamController.aspectRatio,
                orientation: orientation,
                targetId: widget.targetId,
                notify: false,
              );
              final focusRingColor = AccessibleSurface.resolveFocusColor(
                context,
                backgroundColor: theme.scaffoldBackgroundColor,
              );

              final showZoomControls =
                  hasFrame || widget.viewportController.isZoomed;

              return ViewportZoomShortcuts(
                enabled: showZoomControls,
                wrapWithFocus: false,
                onZoomIn: widget.viewportController.zoomIn,
                onZoomOut: widget.viewportController.zoomOut,
                onZoomReset: widget.viewportController.reset,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Semantics(
                      container: true,
                      label: tr('Superfície do trackpad'),
                      hint: tr('Use PageUp e PageDown para rolar'),
                      child: FocusableActionDetector(
                        key: const Key('trackpad-focus-surface'),
                        focusNode: _trackpadFocusNode,
                        shortcuts: TrackpadSurface._trackpadShortcuts,
                        actions: <Type, Action<Intent>>{
                          _TrackpadScrollUpIntent:
                              CallbackAction<_TrackpadScrollUpIntent>(
                                onInvoke: (_) {
                                  widget.onPointerScroll(
                                    0,
                                    TrackpadSurface._scrollStepDelta,
                                  );
                                  return null;
                                },
                              ),
                          _TrackpadScrollDownIntent:
                              CallbackAction<_TrackpadScrollDownIntent>(
                                onInvoke: (_) {
                                  widget.onPointerScroll(
                                    0,
                                    -TrackpadSurface._scrollStepDelta,
                                  );
                                  return null;
                                },
                              ),
                        },
                        onShowFocusHighlight: (focused) {
                          if (_trackpadFocused != focused) {
                            setState(() => _trackpadFocused = focused);
                          }
                        },
                        child: DecoratedBox(
                          position: DecorationPosition.foreground,
                          decoration: _trackpadFocused
                              ? BoxDecoration(
                                  borderRadius: BorderRadius.circular(16),
                                  border: Border.all(
                                    color: focusRingColor,
                                    width: 2.5,
                                    strokeAlign: BorderSide.strokeAlignOutside,
                                  ),
                                )
                              : const BoxDecoration(),
                          child: Listener(
                            onPointerDown:
                                widget.gestureController.handlePointerDown,
                            onPointerMove:
                                widget.gestureController.handlePointerMove,
                            onPointerUp:
                                widget.gestureController.handlePointerUp,
                            onPointerCancel:
                                widget.gestureController.handlePointerCancel,
                            onPointerSignal: (signal) {
                              if (signal is PointerScrollEvent) {
                                widget.onPointerScroll(
                                  signal.scrollDelta.dx.round(),
                                  signal.scrollDelta.dy.round(),
                                );
                              }
                            },
                            child: GestureDetector(
                              key: const Key('trackpad-gesture-area'),
                              behavior: HitTestBehavior.opaque,
                              onScaleStart:
                                  widget.gestureController.handleScaleStart,
                              onScaleUpdate:
                                  widget.gestureController.handleScaleUpdate,
                              onScaleEnd:
                                  widget.gestureController.handleScaleEnd,
                              onTapUp: directTouchMode
                                  ? (details) => widget.gestureController
                                        .handleDirectTapAt(
                                          details.localPosition,
                                          containerSize,
                                          button: 'left',
                                        )
                                  : null,
                              onSecondaryTapUp: directTouchMode
                                  ? (details) => widget.gestureController
                                        .handleDirectTapAt(
                                          details.localPosition,
                                          containerSize,
                                          button: 'right',
                                        )
                                  : null,
                              onLongPressStart: directTouchMode
                                  ? (details) {
                                      HapticFeedback.mediumImpact();
                                      widget.gestureController
                                          .handleDirectTapAt(
                                            details.localPosition,
                                            containerSize,
                                            button: 'right',
                                          );
                                    }
                                  : null,
                              onTap: directTouchMode
                                  ? null
                                  : widget.gestureController.handleTrackpadTap,
                              onSecondaryTap: directTouchMode
                                  ? null
                                  : () => widget.onMouseClick('right'),
                              onDoubleTap: directTouchMode
                                  ? null
                                  : widget
                                        .gestureController
                                        .handleTrackpadDoubleTap,
                              onLongPress: directTouchMode
                                  ? null
                                  : widget
                                        .gestureController
                                        .handleTrackpadLongPress,
                              child: Container(
                                clipBehavior: Clip.antiAlias,
                                decoration: BoxDecoration(
                                  color: cmd.surface,
                                  borderRadius: BorderRadius.circular(16),
                                  border: Border.all(color: cmd.border),
                                ),
                                child: Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    if (hasFrame) ...[
                                      ClipRect(
                                        child: Transform(
                                          key: const Key(
                                            'trackpad-viewport-transform',
                                          ),
                                          transform: widget
                                              .viewportController
                                              .transform,
                                          child: DesktopStreamVideoSurface(
                                            controller: widget.streamController,
                                            canMarkRendered:
                                                widget.canMarkRendered,
                                          ),
                                        ),
                                      ),
                                      if (tapRipplePosition != null)
                                        Positioned(
                                          left: tapRipplePosition.dx - 18,
                                          top: tapRipplePosition.dy - 18,
                                          child: IgnorePointer(
                                            child: Container(
                                              width: 36,
                                              height: 36,
                                              decoration: BoxDecoration(
                                                shape: BoxShape.circle,
                                                color: scheme.primary
                                                    .withValues(alpha: 0.4),
                                                border: Border.all(
                                                  color: scheme.primary,
                                                  width: 2,
                                                ),
                                                boxShadow: [
                                                  BoxShadow(
                                                    color: scheme.primary
                                                        .withValues(alpha: 0.6),
                                                    blurRadius: 10,
                                                    spreadRadius: 2,
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ),
                                        ),
                                    ] else ...[
                                      Center(
                                        child: FittedBox(
                                          fit: BoxFit.scaleDown,
                                          child: Padding(
                                            padding: const EdgeInsets.all(8),
                                            child: Column(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                if (widget.streamEnabled &&
                                                    controlState.isPlaying) ...[
                                                  SizedBox(
                                                    width: 28,
                                                    height: 28,
                                                    child:
                                                        CircularProgressIndicator(
                                                          strokeWidth: 2.5,
                                                          color: scheme.primary,
                                                          semanticsLabel: tr(
                                                            'Carregando...',
                                                          ),
                                                        ),
                                                  ),
                                                  const SizedBox(height: 12),
                                                  Text(
                                                    tr(
                                                      'Aguardando transmissão da tela...',
                                                    ),
                                                    style: TextStyle(
                                                      color: cmd.muted,
                                                      fontSize: 13,
                                                    ),
                                                  ),
                                                ] else ...[
                                                  Icon(
                                                    Icons.touch_app,
                                                    size: 40,
                                                    color: touchIconColor,
                                                  ),
                                                  const SizedBox(height: 8),
                                                  Text(
                                                    tr('Trackpad Tátil'),
                                                    style: TextStyle(
                                                      color: cmd.muted,
                                                      fontSize: 14,
                                                      fontWeight:
                                                          FontWeight.w500,
                                                    ),
                                                  ),
                                                  const SizedBox(height: 4),
                                                  Text(
                                                    tr(
                                                      'Arraste: mover · Toque: esquerdo · Duplo: abrir\n2 dedos: direito · 3 dedos: meio · 2 dedos arraste: rolar\nSegure Esquerdo: travar arraste',
                                                    ),
                                                    textAlign: TextAlign.center,
                                                    style: TextStyle(
                                                      color: ensureMinContrast(
                                                        scheme.onSurfaceVariant,
                                                        cmd.surface,
                                                        minRatio:
                                                            kWcagMinNormalTextContrast,
                                                      ),
                                                      fontSize: 12,
                                                    ),
                                                  ),
                                                ],
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    // Indicador de arraste travado, zoom, modo e FPS na barra superior
                    Positioned(
                      top: 8,
                      left: 8,
                      right: 8,
                      child: Wrap(
                        alignment: isDragLocked
                            ? WrapAlignment.spaceBetween
                            : WrapAlignment.end,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          if (isDragLocked)
                            AccessibleSurface(
                              key: const Key('drag-lock-pill'),
                              minHeight: 28,
                              toggled: true,
                              semanticLabel: tr(
                                'Arraste travado. Toque para soltar o botão esquerdo',
                              ),
                              excludeSemantics: true,
                              borderRadius: BorderRadius.circular(10),
                              focusBackgroundColor: colors.mediaCanvas,
                              onTap: () => unawaited(
                                widget.gestureController
                                    .releaseDragLockIfActive(),
                              ),
                              child: Container(
                                constraints: const BoxConstraints(
                                  minHeight: 28,
                                ),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 6,
                                ),
                                decoration: BoxDecoration(
                                  color: colors.mediaCanvas.withValues(
                                    alpha: 0.78,
                                  ),
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: warningOnOverlay.withValues(
                                      alpha: 0.8,
                                    ),
                                  ),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.lock,
                                      size: 13,
                                      color: warningOnOverlay,
                                    ),
                                    const SizedBox(width: 4),
                                    Text(
                                      tr('Arraste travado'),
                                      style: TextStyle(
                                        color: warningOnOverlay,
                                        fontSize: 12,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              if (showZoomControls)
                                ViewportZoomControls(
                                  key: const Key(
                                    'trackpad-viewport-zoom-controls',
                                  ),
                                  zoomOutKey: const Key(
                                    'trackpad-zoom-out-button',
                                  ),
                                  resetKey: const Key(
                                    'trackpad-zoom-reset-chip',
                                  ),
                                  zoomInKey: const Key(
                                    'trackpad-zoom-in-button',
                                  ),
                                  scale: widget.viewportController.scale,
                                  canZoomIn:
                                      widget.viewportController.canZoomIn,
                                  canZoomOut:
                                      widget.viewportController.canZoomOut,
                                  canReset: widget.viewportController.isZoomed,
                                  onZoomIn: widget.viewportController.zoomIn,
                                  onZoomOut: widget.viewportController.zoomOut,
                                  onReset: widget.viewportController.reset,
                                ),
                              if (hasFrame)
                                ValueListenableBuilder<DesktopStreamStats>(
                                  valueListenable:
                                      widget.streamController.statsListenable,
                                  builder: (context, stats, _) {
                                    if (stats.fps <= 0) {
                                      return const SizedBox.shrink();
                                    }
                                    return Container(
                                      key: const Key('stream-fps-pill'),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: cmd.surface.withValues(
                                          alpha: 0.85,
                                        ),
                                        borderRadius: BorderRadius.circular(8),
                                        border: Border.all(
                                          color: cmd.success.withValues(
                                            alpha: 0.4,
                                          ),
                                        ),
                                      ),
                                      child: Text(
                                        widget.streamController.decodePreview
                                            ? (constraints.maxWidth < 440
                                                  ? '${stats.renderedFps} FPS'
                                                  : tr(
                                                      '{rendered} FPS exib. · {received} receb.',
                                                      {
                                                        'rendered':
                                                            stats.renderedFps,
                                                        'received': stats.fps,
                                                      },
                                                    ))
                                            : '${stats.fps} FPS',
                                        style: cmd.telemetryStyle.copyWith(
                                          color: cmd.success,
                                          fontSize: 12,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              AccessibleSurface(
                                key: const Key('mode-pill-toggle'),
                                minHeight: 28,
                                toggled: directTouchMode,
                                semanticLabel: directTouchMode
                                    ? tr(
                                        'Modo: Toque Direto. Alternar para Trackpad',
                                      )
                                    : tr(
                                        'Modo: Trackpad. Alternar para Toque Direto',
                                      ),
                                excludeSemantics: true,
                                borderRadius: BorderRadius.circular(10),
                                focusBackgroundColor: cmd.surface,
                                onTap: widget
                                    .gestureController
                                    .toggleDirectTouchMode,
                                child: Container(
                                  constraints: const BoxConstraints(
                                    minHeight: 28,
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 6,
                                  ),
                                  decoration: BoxDecoration(
                                    color: cmd.surface.withValues(alpha: 0.88),
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(
                                      color: directTouchMode
                                          ? cmd.success.withValues(alpha: 0.6)
                                          : scheme.primary.withValues(
                                              alpha: 0.6,
                                            ),
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        directTouchMode
                                            ? Icons.touch_app
                                            : Icons.mouse,
                                        size: 13,
                                        color: directTouchMode
                                            ? cmd.success
                                            : scheme.primary,
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        directTouchMode
                                            ? tr('Toque Direto')
                                            : 'Trackpad',
                                        style: TextStyle(
                                          color: directTouchMode
                                              ? cmd.success
                                              : scheme.primary,
                                          fontSize: 12,
                                          letterSpacing: 0,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            },
          );
        },
      ),
    );
  }
}
