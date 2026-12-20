import 'dart:async';
import 'dart:ui' show Size;
import 'package:command/src/desktop_stream/screen_coordinate_mapper.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';

/// Manages multi-touch pointer tracking, two- and three-finger tap recognition,
/// drag-lock state, direct-touch coordinate mapping, and tap ripple feedback for
/// the trackpad.
class TrackpadGestureController extends ChangeNotifier {
  static const Duration defaultTwoFingerTapTimeout = Duration(milliseconds: 300);
  static const Duration defaultTapRippleDuration = Duration(milliseconds: 350);

  final void Function(double dx, double dy) _onMouseMove;
  final void Function(int deltaX, int deltaY) _onMouseScroll;
  final Future<void> Function(String button, {String action}) _onMouseClick;
  final Future<void> Function(
    String button, {
    required double normalizedX,
    required double normalizedY,
  }) _onDirectTap;
  final bool Function() _isInputBlocked;
  final double Function() _getAspectRatio;
  final Duration twoFingerTapTimeout;
  final Duration tapRippleDuration;
  final double touchSlop;

  bool _directTouchMode;
  bool _isDragLocked = false;
  Offset? _tapRipplePosition;
  Timer? _rippleTimer;
  bool _disposed = false;

  int _pointerCount = 0;
  final Map<int, Offset> _pointerDownPositions = <int, Offset>{};
  int _maxPointerCountInGesture = 0;
  bool _multiFingerTapCandidate = false;
  bool _pointerMovedBeyondSlop = false;
  Duration? _gestureStartTimestamp;
  bool _suppressNextSingleTap = false;

  TrackpadGestureController({
    required void Function(double dx, double dy) onMouseMove,
    required void Function(int deltaX, int deltaY) onMouseScroll,
    required Future<void> Function(String button, {String action}) onMouseClick,
    required Future<void> Function(
      String button, {
      required double normalizedX,
      required double normalizedY,
    }) onDirectTap,
    required bool Function() isInputBlocked,
    required double Function() getAspectRatio,
    bool initialDirectTouchMode = false,
    this.twoFingerTapTimeout = defaultTwoFingerTapTimeout,
    this.tapRippleDuration = defaultTapRippleDuration,
    this.touchSlop = kTouchSlop,
  })  : _onMouseMove = onMouseMove,
        _onMouseScroll = onMouseScroll,
        _onMouseClick = onMouseClick,
        _onDirectTap = onDirectTap,
        _isInputBlocked = isInputBlocked,
        _getAspectRatio = getAspectRatio,
        _directTouchMode = initialDirectTouchMode;

  bool get directTouchMode => _directTouchMode;
  bool get isDragLocked => _isDragLocked;
  int get pointerCount => _pointerCount;
  Offset? get tapRipplePosition => _tapRipplePosition;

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
    }

    _pointerDownPositions[event.pointer] = event.position;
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
    final start = _pointerDownPositions[event.pointer];
    if (start != null && (event.position - start).distance > touchSlop) {
      _pointerMovedBeyondSlop = true;
      _multiFingerTapCandidate = false;
    }
  }

  void handlePointerUp(PointerUpEvent event) {
    _pointerDownPositions.remove(event.pointer);
    final count = _pointerDownPositions.length;

    String? multiFingerTapButton;
    if (count == 0) {
      final elapsed = _gestureStartTimestamp != null
          ? event.timeStamp - _gestureStartTimestamp!
          : Duration.zero;
      if (!_directTouchMode &&
          _multiFingerTapCandidate &&
          !_pointerMovedBeyondSlop &&
          elapsed <= twoFingerTapTimeout) {
        if (_maxPointerCountInGesture == 2) {
          multiFingerTapButton = 'right';
          _suppressNextSingleTap = true;
        } else if (_maxPointerCountInGesture == 3) {
          multiFingerTapButton = 'middle';
          _suppressNextSingleTap = true;
        }
      }
      _maxPointerCountInGesture = 0;
      _multiFingerTapCandidate = false;
      _pointerMovedBeyondSlop = false;
      _gestureStartTimestamp = null;
    }

    _pointerCount = count;
    _notify();

    if (multiFingerTapButton != null) {
      unawaited(_onMouseClick(multiFingerTapButton));
    }
  }

  void handlePointerCancel(PointerCancelEvent event) {
    _pointerDownPositions.remove(event.pointer);
    _multiFingerTapCandidate = false;
    final count = _pointerDownPositions.length;
    if (count == 0) {
      _maxPointerCountInGesture = 0;
      _pointerMovedBeyondSlop = false;
      _gestureStartTimestamp = null;
    }
    _pointerCount = count;
    _notify();
  }

  void handleTrackpadTap() {
    if (_suppressNextSingleTap) {
      _suppressNextSingleTap = false;
      return;
    }
    if (_isDragLocked) {
      unawaited(releaseDragLockIfActive());
      return;
    }
    unawaited(_onMouseClick('left'));
  }

  void handlePanUpdate(Offset delta) {
    if (_pointerCount >= 2) {
      _onMouseScroll(delta.dx.round(), delta.dy.round());
    } else {
      _onMouseMove(delta.dx, delta.dy);
    }
  }

  Future<void> handleDirectTapAt(
    Offset localPosition,
    Size containerSize, {
    String button = 'left',
  }) async {
    if (_isInputBlocked()) {
      return;
    }

    final norm = ScreenCoordinateMapper.mapContainerToNormalized(
      localPosition: localPosition,
      containerSize: containerSize,
      imageAspectRatio: _getAspectRatio(),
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

    await _onDirectTap(
      button,
      normalizedX: norm.dx,
      normalizedY: norm.dy,
    );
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
