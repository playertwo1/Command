import 'dart:async';
import 'package:command/core/core.dart';
import 'package:command/src/desktop_stream/desktop_stream_controller.dart';
import 'package:command/src/desktop_stream/live_screen_viewport_controller.dart';
import 'package:command/src/desktop_stream/live_screen_zoom_reset_chip.dart';
import 'package:command/src/remote_input/trackpad_gesture_controller.dart';
import 'package:command/src/remote_input/trackpad_header_widgets.dart';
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

  @override
  void initState() {
    super.initState();
    _surfaceListenable = Listenable.merge([
      widget.streamController,
      widget.viewportController,
    ]);
  }

  @override
  void didUpdateWidget(covariant TrackpadSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.streamController != widget.streamController ||
        oldWidget.viewportController != widget.viewportController) {
      _surfaceListenable = Listenable.merge([
        widget.streamController,
        widget.viewportController,
      ]);
    }
  }

  @override
  void dispose() {
    _trackpadFocusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final status = StatusTheme.of(context);
    final accent = TrackpadPalette.onDark(
      status.accent,
      TrackpadPalette.trackpadColor,
    );
    final accentIcon = TrackpadPalette.onDark(
      status.accent,
      TrackpadPalette.trackpadColor,
      minRatio: kWcagMinNonTextContrast,
    );
    final successOnOverlay = TrackpadPalette.onDark(
      status.success,
      Colors.black,
    );
    final accentOnOverlay = TrackpadPalette.onDark(
      status.accent,
      Colors.black,
    );
    final directTouchMode = widget.gestureController.directTouchMode;
    final isDragLocked = widget.gestureController.isDragLocked;
    final tapRipplePosition = widget.gestureController.tapRipplePosition;
    final orientation = MediaQuery.maybeOrientationOf(context);
    final warningOnOverlay = TrackpadPalette.onDark(
      status.warning,
      Colors.black,
    );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
      child: ListenableBuilder(
        listenable: _surfaceListenable,
        builder: (context, _) {
          final preview = widget.streamController.previewImage;
          final hasFrame = widget.streamEnabled &&
              (widget.streamController.decodePreview
                  ? preview != null
                  : widget.streamController.latestFrame != null);
          if (hasFrame && preview != null) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (widget.canMarkRendered()) {
                widget.streamController.markRendered(preview);
              }
            });
          }

          return LayoutBuilder(
            builder: (context, constraints) {
              final containerSize = Size(constraints.maxWidth, constraints.maxHeight);
              widget.viewportController.syncLayout(
                viewportSize: containerSize,
                aspectRatio: widget.streamController.aspectRatio,
                orientation: orientation,
                targetId: widget.targetId,
                notify: false,
              );
              final focusRingColor = AccessibleSurface.resolveFocusColor(
                context,
                backgroundColor: TrackpadPalette.background,
              );

              return Stack(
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
                            widget.onPointerScroll(0, TrackpadSurface._scrollStepDelta);
                            return null;
                          },
                        ),
                        _TrackpadScrollDownIntent:
                            CallbackAction<_TrackpadScrollDownIntent>(
                          onInvoke: (_) {
                            widget.onPointerScroll(0, -TrackpadSurface._scrollStepDelta);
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
                          onPointerDown: widget.gestureController.handlePointerDown,
                          onPointerMove: widget.gestureController.handlePointerMove,
                          onPointerUp: widget.gestureController.handlePointerUp,
                          onPointerCancel: widget.gestureController.handlePointerCancel,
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
                            onScaleStart: widget.gestureController.handleScaleStart,
                            onScaleUpdate: widget.gestureController.handleScaleUpdate,
                            onScaleEnd: widget.gestureController.handleScaleEnd,
                            onTapUp: directTouchMode
                                ? (details) => widget.gestureController.handleDirectTapAt(
                                      details.localPosition,
                                      containerSize,
                                      button: 'left',
                                    )
                                : null,
                            onSecondaryTapUp: directTouchMode
                                ? (details) => widget.gestureController.handleDirectTapAt(
                                      details.localPosition,
                                      containerSize,
                                      button: 'right',
                                    )
                                : null,
                            onLongPressStart: directTouchMode
                                ? (details) {
                                    HapticFeedback.mediumImpact();
                                    widget.gestureController.handleDirectTapAt(
                                      details.localPosition,
                                      containerSize,
                                      button: 'right',
                                    );
                                  }
                                : null,
                            onTap: directTouchMode ? null : widget.gestureController.handleTrackpadTap,
                            onSecondaryTap: directTouchMode ? null : () => widget.onMouseClick('right'),
                            onDoubleTap: directTouchMode
                                ? null
                                : widget.gestureController.handleTrackpadDoubleTap,
                            onLongPress: directTouchMode
                                ? null
                                : widget.gestureController.handleTrackpadLongPress,
                            child: Container(
                              clipBehavior: Clip.antiAlias,
                              decoration: BoxDecoration(
                                color: TrackpadPalette.trackpadColor,
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(color: TrackpadPalette.borderColor),
                              ),
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  if (hasFrame) ...[
                                    ClipRect(
                                      child: Transform(
                                        key: const Key('trackpad-viewport-transform'),
                                        transform: widget.viewportController.transform,
                                        child: preview != null
                                            ? RawImage(image: preview, fit: BoxFit.contain)
                                            : AccessibleImage.memory(
                                                widget.streamController.latestFrame!,
                                                semanticLabel:
                                                    tr('Transmissão ao vivo da tela do PC'),
                                                fit: BoxFit.contain,
                                                gaplessPlayback: true,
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
                                              color: accent.withValues(alpha: 0.4),
                                              border: Border.all(
                                                color: accent,
                                                width: 2,
                                              ),
                                              boxShadow: [
                                                BoxShadow(
                                                  color: accent.withValues(alpha: 0.6),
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
                                              if (widget.streamEnabled && widget.streamController.isPlaying) ...[
                                                SizedBox(
                                                  width: 28,
                                                  height: 28,
                                                  child: CircularProgressIndicator(
                                                    strokeWidth: 2.5,
                                                    color: accentIcon,
                                                  ),
                                                ),
                                                const SizedBox(height: 12),
                                                Text(
                                                  tr('Aguardando transmissão da tela...'),
                                                  style: TextStyle(
                                                    color: Colors.white.withValues(alpha: 0.6),
                                                    fontSize: 13,
                                                  ),
                                                ),
                                              ] else ...[
                                                Icon(
                                                  Icons.touch_app,
                                                  size: 40,
                                                  color: accentIcon,
                                                ),
                                                const SizedBox(height: 8),
                                                Text(
                                                  tr('Trackpad Tátil'),
                                                  style: TextStyle(
                                                    color: Colors.white.withValues(alpha: 0.6),
                                                    fontSize: 14,
                                                    fontWeight: FontWeight.w500,
                                                  ),
                                                ),
                                                const SizedBox(height: 4),
                                                Text(
                                                  tr('Arraste: mover · Toque: esquerdo · Duplo: abrir\n2 dedos: direito · 3 dedos: meio · 2 dedos arraste: rolar\nSegure Esquerdo: travar arraste'),
                                                  textAlign: TextAlign.center,
                                                  style: TextStyle(
                                                    color: ensureMinContrast(
                                                      Theme.of(context).colorScheme.onSurfaceVariant,
                                                      TrackpadPalette.trackpadColor,
                                                      minRatio: kWcagMinNormalTextContrast,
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
                  if (isDragLocked)
                    Positioned(
                      top: 8,
                      left: 8,
                      child: AccessibleSurface(
                        key: const Key('drag-lock-pill'),
                        minHeight: 28,
                        toggled: true,
                        semanticLabel: tr(
                          'Arraste travado. Toque para soltar o botão esquerdo',
                        ),
                        excludeSemantics: true,
                        borderRadius: BorderRadius.circular(10),
                        focusBackgroundColor: Colors.black,
                        onTap: () => unawaited(
                          widget.gestureController.releaseDragLockIfActive(),
                        ),
                        child: Container(
                          constraints: const BoxConstraints(minHeight: 28),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.78),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: warningOnOverlay.withValues(alpha: 0.8),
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
                    ),
                  // Indicador de zoom, modo e FPS no canto superior direito
                  Positioned(
                    top: 8,
                    left: 8,
                    right: 8,
                    child: Align(
                      alignment: Alignment.topRight,
                      child: Wrap(
                        alignment: WrapAlignment.end,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          if (widget.viewportController.isZoomed)
                            LiveScreenZoomResetChip(
                              key: const Key('trackpad-zoom-reset-chip'),
                              scale: widget.viewportController.scale,
                              onReset: widget.viewportController.reset,
                            ),
                          if (hasFrame && widget.streamController.fps > 0)
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.6),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: successOnOverlay.withValues(alpha: 0.4),
                                ),
                              ),
                              child: Text(
                                widget.streamController.decodePreview
                                    ? tr('{rendered} FPS exib. · {received} receb.', {
                                        'rendered': widget.streamController.renderedFps,
                                        'received': widget.streamController.fps,
                                      })
                                    : '${widget.streamController.fps} FPS',
                                style: TextStyle(
                                  color: successOnOverlay,
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          AccessibleSurface(
                            key: const Key('mode-pill-toggle'),
                            minHeight: 28,
                            toggled: directTouchMode,
                            semanticLabel: directTouchMode
                                ? tr('Modo: Toque Direto. Alternar para Trackpad')
                                : tr('Modo: Trackpad. Alternar para Toque Direto'),
                            excludeSemantics: true,
                            borderRadius: BorderRadius.circular(10),
                            focusBackgroundColor: Colors.black,
                            onTap: widget.gestureController.toggleDirectTouchMode,
                            child: Container(
                              constraints: const BoxConstraints(minHeight: 28),
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.7),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: directTouchMode
                                      ? successOnOverlay.withValues(alpha: 0.6)
                                      : accentOnOverlay.withValues(alpha: 0.6),
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    directTouchMode ? Icons.touch_app : Icons.mouse,
                                    size: 13,
                                    color: directTouchMode
                                        ? successOnOverlay
                                        : accentOnOverlay,
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    directTouchMode ? tr('Toque Direto') : 'Trackpad',
                                    style: TextStyle(
                                      color: directTouchMode
                                          ? successOnOverlay
                                          : accentOnOverlay,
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
                    ),
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }
}
