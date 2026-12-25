import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';

/// Thin adapter that exposes programmatic centered zoom steps on top of
/// Flutter's [InteractiveViewer] [TransformationController].
class InteractiveViewerZoomAdapter {
  InteractiveViewerZoomAdapter({
    required this.controller,
    this.minScale = 0.5,
    this.maxScale = 5.0,
    this.step = 0.25,
  }) : assert(minScale > 0 && maxScale >= minScale),
       assert(step > 0);

  static const double _scaleEpsilon = 1e-3;
  static const double _resetThreshold = 0.01;

  final TransformationController controller;
  final double minScale;
  final double maxScale;
  final double step;

  double get scale => controller.value.storage[0];

  bool get canZoomIn => scale < maxScale - _scaleEpsilon;

  bool get canZoomOut => scale > minScale + _scaleEpsilon;

  bool get canReset => (scale - 1.0).abs() > _resetThreshold;

  void zoomIn(Size viewportSize) {
    if (!canZoomIn) return;
    setScaleCentered(
      scale: (scale + step).clamp(minScale, maxScale),
      viewportSize: viewportSize,
    );
  }

  void zoomOut(Size viewportSize) {
    if (!canZoomOut) return;
    setScaleCentered(
      scale: (scale - step).clamp(minScale, maxScale),
      viewportSize: viewportSize,
    );
  }

  void setScaleCentered({required double scale, required Size viewportSize}) {
    if (!scale.isFinite || scale <= 0) return;
    final targetScale = scale.clamp(minScale, maxScale);
    if ((targetScale - 1.0).abs() <= _scaleEpsilon) {
      reset();
      return;
    }

    final currentMatrix = controller.value;
    final currentScale = currentMatrix.storage[0];
    final scaleRatio = currentScale > 0
        ? targetScale / currentScale
        : targetScale;
    final focalPoint = viewportSize.isEmpty
        ? Offset.zero
        : Offset(viewportSize.width / 2.0, viewportSize.height / 2.0);
    final currentTx = currentMatrix.storage[12];
    final currentTy = currentMatrix.storage[13];
    final nextTx = focalPoint.dx - scaleRatio * (focalPoint.dx - currentTx);
    final nextTy = focalPoint.dy - scaleRatio * (focalPoint.dy - currentTy);

    controller.value = Matrix4.identity()
      ..storage[0] = targetScale
      ..storage[5] = targetScale
      ..storage[12] = nextTx
      ..storage[13] = nextTy;
  }

  void reset() {
    if (controller.value != Matrix4.identity()) {
      controller.value = Matrix4.identity();
    }
  }
}

/// Shared single-pointer and keyboard-accessible viewport zoom bar.
///
/// Built on [AccessibleIconButton] and [AccessibleSurface] to satisfy WCAG 2.2
/// SC 2.5.1 (Pointer Gestures / G215), SC 2.1.1 (Keyboard), and SC 2.5.8
/// (Target Size Minimum), with polite screen-reader announcements via
/// [AccessibleStatusRegion].
class ViewportZoomControls extends StatelessWidget {
  static const double resetThreshold = 0.01;

  const ViewportZoomControls({
    super.key,
    required this.scale,
    required this.canZoomIn,
    required this.canZoomOut,
    required this.onZoomIn,
    required this.onZoomOut,
    required this.onReset,
    this.canReset,
    this.margin,
    this.backgroundColor,
    this.zoomOutKey,
    this.resetKey,
    this.zoomInKey,
  });

  final double scale;
  final bool canZoomIn;
  final bool canZoomOut;
  final bool? canReset;
  final VoidCallback onZoomIn;
  final VoidCallback onZoomOut;
  final VoidCallback onReset;
  final EdgeInsetsGeometry? margin;
  final Color? backgroundColor;
  final Key? zoomOutKey;
  final Key? resetKey;
  final Key? zoomInKey;

  bool get _effectiveCanReset =>
      canReset ?? (scale - 1.0).abs() > resetThreshold;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final colors = CommandColors.of(context);
    final surfaceBg = backgroundColor ?? colors.scrim;
    final accentForeground = ensureMinContrast(
      scheme.primary,
      surfaceBg,
      minRatio: kWcagMinNormalTextContrast,
    );
    final normalForeground = ensureMinContrast(
      colors.onScrim,
      surfaceBg,
      minRatio: kWcagMinNormalTextContrast,
    );
    final disabledForeground = normalForeground.withValues(alpha: 0.45);
    final focusRingColor = AccessibleSurface.resolveFocusColor(
      context,
      backgroundColor: surfaceBg,
    );

    final percent = (scale * 100).round();
    final isResetEnabled = _effectiveCanReset;
    final percentText = '$percent%';
    final announcement = tr('Zoom {percent}%', {'percent': percent});
    final resetSemanticLabel = isResetEnabled
        ? tr('Zoom {percent}%. Redefinir para 100%', {'percent': percent})
        : tr('Zoom {percent}%', {'percent': percent});
    final resetTooltip = isResetEnabled
        ? tr('Redefinir zoom para 100%')
        : tr('Zoom em 100%');

    ButtonStyle iconButtonStyle({required bool enabled}) {
      return ButtonStyle(
        foregroundColor: WidgetStateProperty.all(
          enabled ? normalForeground : disabledForeground,
        ),
        overlayColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.focused)) {
            return focusRingColor.withValues(alpha: 0.22);
          }
          if (states.contains(WidgetState.hovered) ||
              states.contains(WidgetState.pressed)) {
            return normalForeground.withValues(alpha: 0.14);
          }
          return null;
        }),
        side: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.focused)) {
            return BorderSide(color: focusRingColor, width: 2.5);
          }
          return BorderSide.none;
        }),
        shape: WidgetStateProperty.all(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        ),
        padding: WidgetStateProperty.all(EdgeInsets.zero),
        minimumSize: WidgetStateProperty.all(
          const Size(kMinInteractiveDimension, kMinInteractiveDimension),
        ),
      );
    }

    final bar = AccessibleStatusRegion(
      announcement: announcement,
      announceOnMount: false,
      assertiveness: Assertiveness.polite,
      child: Container(
        decoration: BoxDecoration(
          color: surfaceBg,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: (isResetEnabled ? accentForeground : normalForeground)
                .withValues(alpha: isResetEnabled ? 0.65 : 0.28),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            AccessibleIconButton(
              key: zoomOutKey,
              icon: const Icon(Icons.zoom_out),
              iconSize: 20,
              tooltip: tr('Diminuir zoom'),
              onPressed: canZoomOut ? onZoomOut : null,
              constraints: const BoxConstraints(
                minWidth: kMinInteractiveDimension,
                minHeight: kMinInteractiveDimension,
              ),
              style: iconButtonStyle(enabled: canZoomOut),
            ),
            AccessibleSurface(
              key: resetKey,
              minWidth: kMinInteractiveDimension,
              minHeight: kMinInteractiveDimension,
              semanticLabel: resetSemanticLabel,
              tooltip: resetTooltip,
              excludeSemantics: true,
              borderRadius: BorderRadius.circular(10),
              focusBackgroundColor: surfaceBg,
              onTap: isResetEnabled ? onReset : null,
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  minWidth: kMinInteractiveDimension,
                  minHeight: kMinInteractiveDimension,
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Center(
                    child: Text(
                      percentText,
                      style: TextStyle(
                        color: isResetEnabled
                            ? accentForeground
                            : disabledForeground,
                        fontSize: 12,
                        letterSpacing: 0,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            AccessibleIconButton(
              key: zoomInKey,
              icon: const Icon(Icons.zoom_in),
              iconSize: 20,
              tooltip: tr('Aumentar zoom'),
              onPressed: canZoomIn ? onZoomIn : null,
              constraints: const BoxConstraints(
                minWidth: kMinInteractiveDimension,
                minHeight: kMinInteractiveDimension,
              ),
              style: iconButtonStyle(enabled: canZoomIn),
            ),
          ],
        ),
      ),
    );

    if (margin != null) {
      return Padding(padding: margin!, child: bar);
    }
    return bar;
  }
}
