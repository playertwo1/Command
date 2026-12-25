import 'dart:math' as math;
import 'package:flutter/widgets.dart';

/// Shared viewport transform controller for interactive Live Screen surfaces.
///
/// Manages focal-point pinch-zoom (clamped to [minScale]..[maxScale]),
/// panning clamped to the `BoxFit.contain` rendered frame bounds, and automatic
/// resets when layout dimensions, stream aspect ratio, orientation, or target PC
/// change.
class LiveScreenViewportController extends ChangeNotifier {
  static const double minScale = 1.0;
  static const double maxScale = 6.0;
  static const double defaultZoomStep = 0.25;
  static const double zoomedThreshold = 1.01;
  static const double _scaleEpsilon = 1e-3;
  static const double _sizeEpsilon = 0.5;
  static const double _aspectRatioEpsilon = 0.001;

  Matrix4 _transform = Matrix4.identity();
  Size _viewportSize = Size.zero;
  double _aspectRatio = 16.0 / 9.0;
  Orientation? _orientation;
  String? _targetId;
  bool _hasLayout = false;

  double _gestureStartScale = minScale;
  Offset _lastFocalPoint = Offset.zero;
  bool _disposed = false;

  /// Defensive copy of the current 2D scale/translation transform.
  Matrix4 get transform => Matrix4.copy(_transform);

  /// Current uniform zoom scale in [minScale, maxScale].
  double get scale => _transform.storage[0];

  /// Current screen-space translation offset.
  Offset get translation =>
      Offset(_transform.storage[12], _transform.storage[13]);

  /// Whether the viewport is zoomed beyond [zoomedThreshold].
  bool get isZoomed => scale > zoomedThreshold;

  /// Whether programmatic zoom-in can increase scale further.
  bool get canZoomIn => scale < maxScale - _scaleEpsilon;

  /// Whether programmatic zoom-out can decrease scale further.
  bool get canZoomOut => scale > minScale + _scaleEpsilon;

  Offset get _viewportCenter => _viewportSize.isEmpty
      ? Offset.zero
      : Offset(_viewportSize.width / 2.0, _viewportSize.height / 2.0);

  Size get viewportSize => _viewportSize;
  double get aspectRatio => _aspectRatio;

  /// Computes the unzoomed `BoxFit.contain` rendered frame rect inside [viewportSize].
  static Rect computeContainedFrameRect({
    required Size viewportSize,
    required double aspectRatio,
  }) {
    if (viewportSize.width <= 0 ||
        viewportSize.height <= 0 ||
        aspectRatio <= 0) {
      return Rect.zero;
    }

    final containerAspect = viewportSize.width / viewportSize.height;
    final double renderWidth;
    final double renderHeight;
    final double offsetX;
    final double offsetY;

    if (containerAspect > aspectRatio) {
      renderHeight = viewportSize.height;
      renderWidth = viewportSize.height * aspectRatio;
      offsetX = (viewportSize.width - renderWidth) / 2.0;
      offsetY = 0.0;
    } else {
      renderWidth = viewportSize.width;
      renderHeight = viewportSize.width / aspectRatio;
      offsetX = 0.0;
      offsetY = (viewportSize.height - renderHeight) / 2.0;
    }

    return Rect.fromLTWH(offsetX, offsetY, renderWidth, renderHeight);
  }

  /// Synchronizes layout metadata and resets the transform to identity if
  /// container size, stream aspect ratio, device orientation, or target PC changed.
  ///
  /// Pass `notify: false` when calling synchronously from `LayoutBuilder.builder`.
  bool syncLayout({
    required Size viewportSize,
    required double aspectRatio,
    Orientation? orientation,
    String? targetId,
    bool notify = true,
  }) {
    final validSize = viewportSize.width > 0 && viewportSize.height > 0;
    final validAspect = aspectRatio > 0 && aspectRatio.isFinite;

    if (!_hasLayout) {
      if (validSize) {
        _viewportSize = viewportSize;
      }
      if (validAspect) {
        _aspectRatio = aspectRatio;
      }
      _orientation = orientation;
      _targetId = targetId;
      if (validSize) {
        _hasLayout = true;
      }
      return false;
    }

    final sizeChanged =
        validSize &&
        ((viewportSize.width - _viewportSize.width).abs() > _sizeEpsilon ||
            (viewportSize.height - _viewportSize.height).abs() > _sizeEpsilon);
    final aspectChanged =
        validAspect && (aspectRatio - _aspectRatio).abs() > _aspectRatioEpsilon;
    final orientationChanged =
        orientation != null &&
        _orientation != null &&
        orientation != _orientation;
    final targetChanged = targetId != _targetId;

    if (validSize) {
      _viewportSize = viewportSize;
    }
    if (validAspect) {
      _aspectRatio = aspectRatio;
    }
    if (orientation != null) {
      _orientation = orientation;
    }
    _targetId = targetId;

    if (sizeChanged || aspectChanged || orientationChanged || targetChanged) {
      return _resetInternal(notify: notify);
    }

    return false;
  }

  /// Captures the starting scale and focal point for a scale/pan gesture.
  void beginGesture(Offset focalPoint) {
    _gestureStartScale = scale;
    _lastFocalPoint = focalPoint;
  }

  /// Updates scale and pan around [focalPoint] for an ongoing gesture.
  ///
  /// [scale] is the cumulative gesture scale reported by `ScaleUpdateDetails.scale`
  /// relative to [beginGesture].
  void updateGesture({required double scale, required Offset focalPoint}) {
    if (!scale.isFinite || scale <= 0) return;

    final currentScale = this.scale;
    final targetScale = (_gestureStartScale * scale).clamp(minScale, maxScale);

    if (targetScale <= minScale) {
      _lastFocalPoint = focalPoint;
      _resetInternal(notify: true);
      return;
    }

    final scaleRatio = currentScale > 0 ? targetScale / currentScale : 1.0;
    final currentTx = _transform.storage[12];
    final currentTy = _transform.storage[13];

    final nextTx =
        focalPoint.dx - scaleRatio * (_lastFocalPoint.dx - currentTx);
    final nextTy =
        focalPoint.dy - scaleRatio * (_lastFocalPoint.dy - currentTy);
    _lastFocalPoint = focalPoint;

    _applyTransform(targetScale, Offset(nextTx, nextTy));
  }

  /// Sets an absolute [scale] centered around [focalPoint].
  void setScaleAt({required double scale, required Offset focalPoint}) {
    if (!scale.isFinite || scale <= 0) return;
    final targetScale = scale.clamp(minScale, maxScale);
    if (targetScale <= minScale) {
      _resetInternal(notify: true);
      return;
    }

    final currentScale = this.scale;
    final scaleRatio = currentScale > 0
        ? targetScale / currentScale
        : targetScale;
    final currentTx = _transform.storage[12];
    final currentTy = _transform.storage[13];

    final nextTx = focalPoint.dx - scaleRatio * (focalPoint.dx - currentTx);
    final nextTy = focalPoint.dy - scaleRatio * (focalPoint.dy - currentTy);

    _applyTransform(targetScale, Offset(nextTx, nextTy));
  }

  /// Pans the zoomed viewport by [delta] in screen coordinates, clamped to frame bounds.
  void panBy(Offset delta) {
    if (!isZoomed || delta == Offset.zero) return;
    final currentTx = _transform.storage[12];
    final currentTy = _transform.storage[13];
    _applyTransform(scale, Offset(currentTx + delta.dx, currentTy + delta.dy));
  }

  /// Zooms in by [step] centered on the current viewport bounds.
  void zoomIn({double step = defaultZoomStep}) {
    if (!step.isFinite || step <= 0 || !canZoomIn) return;
    setScaleAt(
      scale: (scale + step).clamp(minScale, maxScale),
      focalPoint: _viewportCenter,
    );
  }

  /// Zooms out by [step] centered on the current viewport bounds.
  void zoomOut({double step = defaultZoomStep}) {
    if (!step.isFinite || step <= 0 || !canZoomOut) return;
    final nextScale = scale - step;
    if (nextScale <= minScale + _scaleEpsilon) {
      reset();
      return;
    }
    setScaleAt(
      scale: nextScale.clamp(minScale, maxScale),
      focalPoint: _viewportCenter,
    );
  }

  /// Restores the viewport to 1.0x fit-to-screen.
  void reset() {
    _resetInternal(notify: true);
  }

  bool _resetInternal({required bool notify}) {
    final wasIdentity = _isIdentity(_transform);
    _transform = Matrix4.identity();
    _gestureStartScale = minScale;
    if (!wasIdentity && notify) {
      _notify();
    }
    return !wasIdentity;
  }

  void _applyTransform(double targetScale, Offset rawTranslation) {
    final clampedTranslation = _clampTranslation(targetScale, rawTranslation);
    final next = Matrix4.identity()
      ..storage[0] = targetScale
      ..storage[5] = targetScale
      ..storage[12] = clampedTranslation.dx
      ..storage[13] = clampedTranslation.dy;

    if (_matricesClose(_transform, next)) {
      return;
    }

    _transform = next;
    _notify();
  }

  Offset _clampTranslation(double targetScale, Offset raw) {
    if (targetScale <= minScale) {
      return Offset.zero;
    }

    final frameRect = computeContainedFrameRect(
      viewportSize: _viewportSize,
      aspectRatio: _aspectRatio,
    );
    if (frameRect.isEmpty) {
      return raw;
    }

    final boundX1 = -targetScale * frameRect.left;
    final boundX2 = _viewportSize.width - targetScale * frameRect.right;
    final minTx = math.min(boundX1, boundX2);
    final maxTx = math.max(boundX1, boundX2);

    final boundY1 = -targetScale * frameRect.top;
    final boundY2 = _viewportSize.height - targetScale * frameRect.bottom;
    final minTy = math.min(boundY1, boundY2);
    final maxTy = math.max(boundY1, boundY2);

    return Offset(raw.dx.clamp(minTx, maxTx), raw.dy.clamp(minTy, maxTy));
  }

  static bool _isIdentity(Matrix4 m) {
    const eps = 1e-6;
    return (m.storage[0] - 1.0).abs() < eps &&
        (m.storage[5] - 1.0).abs() < eps &&
        m.storage[12].abs() < eps &&
        m.storage[13].abs() < eps;
  }

  static bool _matricesClose(Matrix4 a, Matrix4 b) {
    const eps = 1e-4;
    return (a.storage[0] - b.storage[0]).abs() < eps &&
        (a.storage[5] - b.storage[5]).abs() < eps &&
        (a.storage[12] - b.storage[12]).abs() < eps &&
        (a.storage[13] - b.storage[13]).abs() < eps;
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
