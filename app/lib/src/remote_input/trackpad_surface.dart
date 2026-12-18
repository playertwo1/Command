import 'package:command/core/core.dart';
import 'package:command/src/desktop_stream/desktop_stream_controller.dart';
import 'package:command/src/remote_input/trackpad_gesture_controller.dart';
import 'package:command/src/remote_input/trackpad_header_widgets.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

class TrackpadSurface extends StatelessWidget {
  final DesktopStreamController streamController;
  final TrackpadGestureController gestureController;
  final bool streamEnabled;
  final bool Function() canMarkRendered;
  final void Function(int deltaX, int deltaY) onPointerScroll;
  final void Function(String button, {String action}) onMouseClick;

  const TrackpadSurface({
    super.key,
    required this.streamController,
    required this.gestureController,
    required this.streamEnabled,
    required this.canMarkRendered,
    required this.onPointerScroll,
    required this.onMouseClick,
  });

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
    final directTouchMode = gestureController.directTouchMode;
    final tapRipplePosition = gestureController.tapRipplePosition;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
      child: ListenableBuilder(
        listenable: streamController,
        builder: (context, _) {
          final preview = streamController.previewImage;
          final hasFrame = streamEnabled &&
              (streamController.decodePreview
                  ? preview != null
                  : streamController.latestFrame != null);
          if (hasFrame && preview != null) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (canMarkRendered()) {
                streamController.markRendered(preview);
              }
            });
          }

          return LayoutBuilder(
            builder: (context, constraints) {
              final containerSize = Size(constraints.maxWidth, constraints.maxHeight);

              return Listener(
                onPointerDown: gestureController.handlePointerDown,
                onPointerMove: gestureController.handlePointerMove,
                onPointerUp: gestureController.handlePointerUp,
                onPointerCancel: gestureController.handlePointerCancel,
                onPointerSignal: (signal) {
                  if (signal is PointerScrollEvent) {
                    onPointerScroll(
                      signal.scrollDelta.dx.round(),
                      signal.scrollDelta.dy.round(),
                    );
                  }
                },
                child: GestureDetector(
                  key: const Key('trackpad-gesture-area'),
                  behavior: HitTestBehavior.opaque,
                  onPanUpdate: directTouchMode
                      ? null
                      : (details) => gestureController.handlePanUpdate(details.delta),
                  onTapUp: directTouchMode
                      ? (details) => gestureController.handleDirectTapAt(
                            details.localPosition,
                            containerSize,
                            button: 'left',
                          )
                      : null,
                  onSecondaryTapUp: directTouchMode
                      ? (details) => gestureController.handleDirectTapAt(
                            details.localPosition,
                            containerSize,
                            button: 'right',
                          )
                      : null,
                  onLongPressStart: directTouchMode
                      ? (details) {
                          HapticFeedback.mediumImpact();
                          gestureController.handleDirectTapAt(
                            details.localPosition,
                            containerSize,
                            button: 'right',
                          );
                        }
                      : null,
                  onTap: directTouchMode ? null : gestureController.handleTrackpadTap,
                  onSecondaryTap: directTouchMode ? null : () => onMouseClick('right'),
                  onDoubleTap: directTouchMode
                      ? null
                      : () => onMouseClick('left', action: 'double_click'),
                  onLongPress: directTouchMode ? null : () => onMouseClick('right'),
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
                          if (preview != null)
                            RawImage(image: preview, fit: BoxFit.contain)
                          else
                            AccessibleImage.memory(
                              streamController.latestFrame!,
                              semanticLabel:
                                  tr('Transmissão ao vivo da tela do PC'),
                              fit: BoxFit.contain,
                              gaplessPlayback: true,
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
                                    if (streamEnabled && streamController.isPlaying) ...[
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
                                        tr('Arraste: mover · Toque: esquerdo · Duplo: abrir\n2 dedos: direito · Arraste 2 dedos: rolar'),
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          color: ensureMinContrast(
                                            Theme.of(context).colorScheme.onSurfaceVariant,
                                            TrackpadPalette.trackpadColor,
                                            minRatio: kWcagMinNormalTextContrast,
                                          ),
                                          fontSize: 11,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],

                        // Indicador de modo e FPS no canto superior direito
                        Positioned(
                          top: 8,
                          right: 8,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (hasFrame && streamController.fps > 0)
                                Container(
                                  margin: const EdgeInsets.only(right: 6),
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.6),
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                      color: successOnOverlay.withValues(alpha: 0.4),
                                    ),
                                  ),
                                  child: Text(
                                    streamController.decodePreview
                                        ? tr('{rendered} FPS exib. · {received} receb.', {
                                            'rendered': streamController.renderedFps,
                                            'received': streamController.fps,
                                          })
                                        : '${streamController.fps} FPS',
                                    style: TextStyle(
                                      color: successOnOverlay,
                                      fontSize: 10,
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
                                onTap: gestureController.toggleDirectTouchMode,
                                child: Container(
                                  constraints: const BoxConstraints(minHeight: 28),
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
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
                                          fontSize: 11,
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
                      ],
                    ),
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}
