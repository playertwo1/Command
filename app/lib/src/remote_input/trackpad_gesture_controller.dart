import 'dart:async';
import 'dart:ui' show Size;
import 'package:command/src/desktop_stream/live_screen_viewport_controller.dart';
import 'package:command/src/desktop_stream/screen_coordinate_mapper.dart';
import 'package:command/src/remote_input/trackpad_settings.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';

enum _TwoFingerMode { undecided, scroll, zoom }

/// Manages multi-touch pointer tracking, two- and three-finger tap recognition,
/// pinch-zoom vs two-finger scroll disambiguation, drag-lock state,
/// direct-touch coordinate mapping, and tap ripple feedback for the trackpad.
class TrackpadGestureController extends ChangeNotifier {
  static const Duration defaultTwoFingerTapTimeout = Duration(
    milliseconds: 300,
  );
  static const Duration defaultTapRippleDuration = Duration(milliseconds: 350);
  static const double defaultPinchScaleThreshold = 0.08;
  static const double defaultScrollLockDistance = 12.0;

  final void Function(double dx, double dy) _onMouseMove;
  final void Function(int deltaX, int deltaY) _onMouseScroll;
  final Future<void> Function(String button, {String action}) _onMouseClick;
  final Future<void> Function(
    String button, {
    required double normalizedX,
    required double normalizedY,
  })
  _onDirectTap;
  final bool Function() _isInputBlocked;
  final double Function() _getAspectRatio;
  final LiveScreenViewportController? _viewportController;
  final Duration twoFingerTapTimeout;
  final Duration tapRippleDuration;
  final double touchSlop;
  final double pinchScaleThreshold;
  final double scrollLockDistance;

  bool _directTouchMode;
  TrackpadSettings _settings;
  bool _isDragLocked = false;
  Offset? _tapRipplePosition;
  Timer? _rippleTimer;
  bool _disposed = false;

  double _scrollRemainderX = 0.0;
  double _scrollRemainderY = 0.0;

  int _pointerCount = 0;
  final Map<int, Offset> _pointerDownPositions = <int, Offset>{};
  final Map<int, Offset> _pointerPositions = <int, Offset>{};
  final Set<int> _movedPointers = <int>{};
  int _maxPointerCountInGesture = 0;
  bool _multiFingerTapCandidate = false;
  bool _pointerMovedBeyondSlop = false;
  Duration? _gestureStartTimestamp;
  bool _suppressNextSingleTap = false;
  bool _multiFingerGestureUsed = false;

  _TwoFingerMode _twoFingerMode = _TwoFingerMode.undecided;
  Offset _scaleStartFocalPoint = Offset.zero;
  Offset _pendingScrollDelta = Offset.zero;
  int _twoFingerUpdateCount = 0;

  TrackpadGestureController({
    required void Function(double dx, double dy) onMouseMove,
    required void Function(int deltaX, int deltaY) onMouseScroll,
    required Future<void> Function(String button, {String action}) onMouseClick,
    required Future<void> Function(
      String button, {
      required double normalizedX,
      required double normalizedY,
    })
    onDirectTap,
    required bool Function() isInputBlocked,
    required double Function() getAspectRatio,
    LiveScreenViewportController? viewportController,
    bool initialDirectTouchMode = false,
    TrackpadSettings initialSettings = TrackpadSettings.defaults,
    this.twoFingerTapTimeout = defaultTwoFingerTapTimeout,
    this.tapRippleDuration = defaultTapRippleDuration,
    this.touchSlop = kTouchSlop,
    this.pinchScaleThreshold = defaultPinchScaleThreshold,
    this.scrollLockDistance = defaultScrollLockDistance,
  }) : _onMouseMove = onMouseMove,
       _onMouseScroll = onMouseScroll,
       _onMouseClick = onMouseClick,
       _onDirectTap = onDirectTap,
       _isInputBlocked = isInputBlocked,
       _getAspectRatio = getAspectRatio,
       _viewportController = viewportController,
       _directTouchMode = initialDirectTouchMode,
       _settings = TrackpadSettings.sanitized(
         pointerSensitivity: initialSettings.pointerSensitivity,
         scrollSpeed: initialSettings.scrollSpeed,
         invertScroll: initialSettings.invertScroll,
         gyroMouseEnabled: initialSettings.gyroMouseEnabled,
         gyroSensitivity: initialSettings.gyroSensitivity,
       );

  bool get directTouchMode => _directTouchMode;
  TrackpadSettings get settings => _settings;
  bool get isDragLocked => _isDragLocked;
  int get pointerCount => _pointerCount;
  Offset? get tapRipplePosition => _tapRipplePosition;

  set settings(TrackpadSettings value) => setSettings(value);

  void setSettings(TrackpadSettings value) {
    final sanitized = TrackpadSettings.sanitized(
      pointerSensitivity: value.pointerSensitivity,
      scrollSpeed: value.scrollSpeed,
      invertScroll: value.invertScroll,
      gyroMouseEnabled: value.gyroMouseEnabled,
      gyroSensitivity: value.gyroSensitivity,
    );
    if (_settings == sanitized) return;
    _settings = sanitized;
    _resetScrollRemainder();
    _notify();
  }

  void _resetScrollRemainder() {
    _scrollRemainderX = 0.0;
    _scrollRemainderY = 0.0;
  }

  void _emitScaledMove(Offset delta) {
    final sensitivity = _settings.pointerSensitivity;
    _onMouseMove(delta.dx * sensitivity, delta.dy * sensitivity);
  }

  void _emitScaledScroll(Offset delta) {
    final factor =
        _settings.scrollSpeed * (_settings.invertScroll ? -1.0 : 1.0);
    _scrollRemainderX += delta.dx * factor;
    _scrollRemainderY += delta.dy * factor;

    final intDx = _scrollRemainderX.round();
    final intDy = _scrollRemainderY.round();
    _scrollRemainderX -= intDx;
    _scrollRemainderY -= intDy;

    if (intDx != 0 || intDy != 0) {
      _onMouseScroll(intDx, intDy);
    }
  }

  void toggleDirectTouchMode() {
    setDirectTouchMode(!_directTouchMode);
  }

  void setDirectTouchMode(bool enabled) {
    if (_directTouchMode == enabled) return;
    if (enabled && _isDragLocked) {
      unawaited(releaseDragLockIfActive());
    }
    _directTouchMode = enabled;
    _notify();
  }

  Future<void> toggleDragLock() => setDragLock(!_isDragLocked);

  Future<void> setDragLock(bool locked) async {
    if (locked == _isDragLocked) return;
    if (locked) {
      if (_isInputBlocked() || _directTouchMode) return;
      _isDragLocked = true;
      _notify();
      await _onMouseClick('left', action: 'down');
    } else {
      _isDragLocked = false;
      _notify();
      await _onMouseClick('left', action: 'up');
    }
  }

  Future<void> releaseDragLockIfActive() async {
    if (!_isDragLocked) return;
    await setDragLock(false);
  }

  void clearDragLockState() {
    if (!_isDragLocked) return;
    _isDragLocked = false;
    _notify();
  }

  void handleLeftButtonTap() {
    if (_isDragLocked) {
      unawaited(releaseDragLockIfActive());
      return;
    }
    unawaited(_onMouseClick('left'));
  }

  void handlePointerDown(PointerDownEvent event) {
    if (_pointerDownPositions.isEmpty) {
      _maxPointerCountInGesture = 0;
      _multiFingerTapCandidate = false;
      _pointerMovedBeyondSlop = false;
      _gestureStartTimestamp = event.timeStamp;
      _suppressNextSingleTap = false;
      _multiFingerGestureUsed = false;
      _twoFingerMode = _TwoFingerMode.undecided;
      _pendingScrollDelta = Offset.zero;
      _twoFingerUpdateCount = 0;
      _resetScrollRemainder();
      _movedPointers.clear();
    }

    _pointerDownPositions[event.pointer] = event.position;
    _pointerPositions[event.pointer] = event.position;
    final count = _pointerDownPositions.length;
    if (count > _maxPointerCountInGesture) {
      _maxPointerCountInGesture = count;
    }

    if (!_directTouchMode &&
        (_maxPointerCountInGesture == 2 || _maxPointerCountInGesture == 3) &&
        !_pointerMovedBeyondSlop) {
      _multiFingerTapCandidate = true;
    } else if (_maxPointerCountInGesture > 3) {
      _multiFingerTapCandidate = false;
    }

    _pointerCount = count;
    _notify();
  }

  void handlePointerMove(PointerMoveEvent event) {
    _pointerPositions[event.pointer] = event.position;
    final start = _pointerDownPositions[event.pointer];
    if (start != null) {
      final distance = (event.position - start).distance;
      if (distance > 1.0) {
        _movedPointers.add(event.pointer);
      }
      if (distance > touchSlop) {
        _pointerMovedBeyondSlop = true;
        _multiFingerTapCandidate = false;
      }
    }
  }

  void handlePointerUp(PointerUpEvent event) {
    _pointerDownPositions.remove(event.pointer);
    _pointerPositions.remove(event.pointer);
    _movedPointers.remove(event.pointer);
    final count = _pointerDownPositions.length;
    if (count < 2) {
      _resetScrollRemainder();
    }

    String? multiFingerTapButton;
    if (count == 0) {
      final elapsed = _gestureStartTimestamp != null
          ? event.timeStamp - _gestureStartTimestamp!
          : Duration.zero;
      if (!_directTouchMode &&
          _multiFingerTapCandidate &&
          !_pointerMovedBeyondSlop &&
          !_multiFingerGestureUsed &&
          elapsed <= twoFingerTapTimeout) {
        if (_maxPointerCountInGesture == 2) {
          multiFingerTapButton = 'right';
          _suppressNextSingleTap = true;
        } else if (_maxPointerCountInGesture == 3) {
          multiFingerTapButton = 'middle';
          _suppressNextSingleTap = true;
        }
      } else if (_multiFingerGestureUsed || _maxPointerCountInGesture >= 2) {
        _suppressNextSingleTap = true;
      }
      _maxPointerCountInGesture = 0;
      _multiFingerTapCandidate = false;
      _pointerMovedBeyondSlop = false;
      _gestureStartTimestamp = null;
      _multiFingerGestureUsed = false;
      _twoFingerMode = _TwoFingerMode.undecided;
      _pendingScrollDelta = Offset.zero;
      _twoFingerUpdateCount = 0;
    }

    _pointerCount = count;
    _notify();

    if (multiFingerTapButton != null) {
      unawaited(_onMouseClick(multiFingerTapButton));
    }
  }

  void handlePointerCancel(PointerCancelEvent event) {
    _pointerDownPositions.remove(event.pointer);
    _pointerPositions.remove(event.pointer);
    _movedPointers.remove(event.pointer);
    _multiFingerTapCandidate = false;
    final count = _pointerDownPositions.length;
    if (count < 2) {
      _resetScrollRemainder();
    }
    if (count == 0) {
      if (_multiFingerGestureUsed || _maxPointerCountInGesture >= 2) {
        _suppressNextSingleTap = true;
      }
      _maxPointerCountInGesture = 0;
      _pointerMovedBeyondSlop = false;
      _gestureStartTimestamp = null;
      _multiFingerGestureUsed = false;
      _twoFingerMode = _TwoFingerMode.undecided;
      _pendingScrollDelta = Offset.zero;
      _twoFingerUpdateCount = 0;
    }
    _pointerCount = count;
    _notify();
  }

  void handleTrackpadTap() {
    if (_suppressNextSingleTap) {
      _suppressNextSingleTap = false;
      return;
    }
    if (_pointerCount >= 2 || _multiFingerGestureUsed) {
      return;
    }
    if (_isDragLocked) {
      unawaited(releaseDragLockIfActive());
      return;
    }
    unawaited(_onMouseClick('left'));
  }

  void handleTrackpadDoubleTap() {
    if (_suppressNextSingleTap) {
      _suppressNextSingleTap = false;
      return;
    }
    if (_pointerCount >= 2 || _multiFingerGestureUsed) {
      return;
    }
    unawaited(_onMouseClick('left', action: 'double_click'));
  }

  void handleTrackpadLongPress() {
    if (_suppressNextSingleTap) {
      _suppressNextSingleTap = false;
      return;
    }
    if (_pointerCount >= 2 || _multiFingerGestureUsed) {
      return;
    }
    unawaited(_onMouseClick('right'));
  }

  void handlePanUpdate(Offset delta) {
    if (_pointerCount >= 2) {
      _emitScaledScroll(delta);
    } else {
      _emitScaledMove(delta);
    }
  }

  void handleScaleStart(ScaleStartDetails details) {
    _scaleStartFocalPoint = details.localFocalPoint;
    _pendingScrollDelta = Offset.zero;
    _twoFingerUpdateCount = 0;
    _resetScrollRemainder();

    if (details.pointerCount >= 2) {
      _twoFingerMode = _directTouchMode
          ? _TwoFingerMode.zoom
          : _TwoFingerMode.undecided;
      _viewportController?.beginGesture(details.localFocalPoint);
    } else if (_directTouchMode &&
        (_viewportController?.isZoomed ?? false) &&
        _maxPointerCountInGesture <= 1) {
      _viewportController?.beginGesture(details.localFocalPoint);
    }
  }

  void handleScaleUpdate(ScaleUpdateDetails details) {
    if (details.pointerCount >= 2) {
      if (_directTouchMode) {
        _multiFingerGestureUsed = true;
        _multiFingerTapCandidate = false;
        _viewportController?.updateGesture(
          scale: details.scale,
          focalPoint: details.localFocalPoint,
        );
        return;
      }

      if (_twoFingerMode == _TwoFingerMode.zoom) {
        _multiFingerGestureUsed = true;
        _multiFingerTapCandidate = false;
        _viewportController?.updateGesture(
          scale: _computeEffectiveScale(details.scale),
          focalPoint: details.localFocalPoint,
        );
        return;
      }

      if (_twoFingerMode == _TwoFingerMode.scroll) {
        _multiFingerGestureUsed = true;
        _multiFingerTapCandidate = false;
        _emitScaledScroll(details.focalPointDelta);
        return;
      }

      _twoFingerUpdateCount++;
      _pendingScrollDelta += details.focalPointDelta;

      // When raw pointer tracking is active, wait for the second pointer to report
      // its move (or a second update) so sequential parallel-drag move events do not
      // look like a transient pinch.
      if (_pointerDownPositions.length >= 2 &&
          _movedPointers.length < 2 &&
          _twoFingerUpdateCount < 2) {
        return;
      }

      final effectiveScale = _computeEffectiveScale(details.scale);
      final scaleDelta = (effectiveScale - 1.0).abs();
      final focalTravel =
          (details.localFocalPoint - _scaleStartFocalPoint).distance;

      if (scaleDelta >= pinchScaleThreshold && _viewportController != null) {
        _twoFingerMode = _TwoFingerMode.zoom;
        _multiFingerGestureUsed = true;
        _multiFingerTapCandidate = false;
        _viewportController.updateGesture(
          scale: effectiveScale,
          focalPoint: details.localFocalPoint,
        );
      } else if (focalTravel >= scrollLockDistance ||
          _pendingScrollDelta.distance >= scrollLockDistance) {
        _twoFingerMode = _TwoFingerMode.scroll;
        _multiFingerGestureUsed = true;
        _multiFingerTapCandidate = false;
        _emitScaledScroll(_pendingScrollDelta);
        _pendingScrollDelta = Offset.zero;
      }
      return;
    }

    // Ignore residual single-finger movement after a multi-finger gesture in the same touch sequence.
    if (_maxPointerCountInGesture >= 2 || _multiFingerGestureUsed) {
      return;
    }

    if (_directTouchMode) {
      if (_viewportController?.isZoomed ?? false) {
        _viewportController!.panBy(details.focalPointDelta);
      }
      return;
    }

    _emitScaledMove(details.focalPointDelta);
  }

  void handleScaleEnd(ScaleEndDetails details) {
    if (_twoFingerMode == _TwoFingerMode.zoom ||
        _twoFingerMode == _TwoFingerMode.scroll) {
      _suppressNextSingleTap = true;
    }
    _twoFingerMode = _TwoFingerMode.undecided;
    _pendingScrollDelta = Offset.zero;
    _twoFingerUpdateCount = 0;
    _resetScrollRemainder();
  }

  double _computeEffectiveScale(double detailsScale) {
    if (_pointerDownPositions.length == 2 && _pointerPositions.length == 2) {
      final keys = _pointerDownPositions.keys.toList(growable: false);
      final startA = _pointerDownPositions[keys[0]];
      final startB = _pointerDownPositions[keys[1]];
      final posA = _pointerPositions[keys[0]];
      final posB = _pointerPositions[keys[1]];
      if (startA != null && startB != null && posA != null && posB != null) {
        final initialSpan = (startB - startA).distance;
        final currentSpan = (posB - posA).distance;
        if (initialSpan > 1.0 && currentSpan.isFinite) {
          return currentSpan / initialSpan;
        }
      }
    }
    return detailsScale;
  }

  Future<void> handleDirectTapAt(
    Offset localPosition,
    Size containerSize, {
    String button = 'left',
  }) async {
    if (_isInputBlocked()) {
      return;
    }
    if (_suppressNextSingleTap) {
      _suppressNextSingleTap = false;
      return;
    }
    if (_pointerCount >= 2 || _multiFingerGestureUsed) {
      return;
    }

    final norm = ScreenCoordinateMapper.mapContainerToNormalized(
      localPosition: localPosition,
      containerSize: containerSize,
      imageAspectRatio: _getAspectRatio(),
      viewportTransform: _viewportController?.transform,
    );

    if (norm == null) {
      return;
    }

    _tapRipplePosition = localPosition;
    _notify();

    _rippleTimer?.cancel();
    _rippleTimer = Timer(tapRippleDuration, () {
      if (!_disposed) {
        _tapRipplePosition = null;
        _notify();
      }
    });

    await _onDirectTap(button, normalizedX: norm.dx, normalizedY: norm.dy);
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _rippleTimer?.cancel();
    _rippleTimer = null;
    super.dispose();
  }
}
