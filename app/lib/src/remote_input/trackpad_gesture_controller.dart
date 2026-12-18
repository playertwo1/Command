import 'dart:async';
import 'dart:ui' show Size;
import 'package:command/src/desktop_stream/screen_coordinate_mapper.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';

/// Manages multi-touch pointer tracking, two-finger tap recognition,
/// direct-touch coordinate mapping, and tap ripple feedback for the trackpad.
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
  Offset? _tapRipplePosition;
  Timer? _rippleTimer;
  bool _disposed = false;

  int _pointerCount = 0;
  final Map<int, Offset> _pointerDownPositions = <int, Offset>{};
  int _maxPointerCountInGesture = 0;
  bool _twoFingerTapCandidate = false;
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
  int get pointerCount => _pointerCount;
  Offset? get tapRipplePosition => _tapRipplePosition;

  void toggleDirectTouchMode() {
    _directTouchMode = !_directTouchMode;
    _notify();
  }

  void setDirectTouchMode(bool enabled) {
    if (_directTouchMode == enabled) return;
    _directTouchMode = enabled;
    _notify();
  }

  void handlePointerDown(PointerDownEvent event) {
    if (_pointerDownPositions.isEmpty) {
      _maxPointerCountInGesture = 0;
      _twoFingerTapCandidate = false;
      _pointerMovedBeyondSlop = false;
      _gestureStartTimestamp = event.timeStamp;
      _suppressNextSingleTap = false;
    }

    _pointerDownPositions[event.pointer] = event.position;
    final count = _pointerDownPositions.length;
    if (count > _maxPointerCountInGesture) {
      _maxPointerCountInGesture = count;
    }

    if (!_directTouchMode && _maxPointerCountInGesture == 2 && !_pointerMovedBeyondSlop) {
      _twoFingerTapCandidate = true;
    } else if (_maxPointerCountInGesture > 2) {
      _twoFingerTapCandidate = false;
    }

    _pointerCount = count;
    _notify();
  }

  void handlePointerMove(PointerMoveEvent event) {
    final start = _pointerDownPositions[event.pointer];
    if (start != null && (event.position - start).distance > touchSlop) {
      _pointerMovedBeyondSlop = true;
      _twoFingerTapCandidate = false;
    }
  }

  void handlePointerUp(PointerUpEvent event) {
    _pointerDownPositions.remove(event.pointer);
    final count = _pointerDownPositions.length;

    bool shouldSendTwoFingerRightClick = false;
    if (count == 0) {
      final elapsed = _gestureStartTimestamp != null
          ? event.timeStamp - _gestureStartTimestamp!
          : Duration.zero;
      if (!_directTouchMode &&
          _twoFingerTapCandidate &&
          _maxPointerCountInGesture == 2 &&
          !_pointerMovedBeyondSlop &&
          elapsed <= twoFingerTapTimeout) {
        shouldSendTwoFingerRightClick = true;
        _suppressNextSingleTap = true;
      }
      _maxPointerCountInGesture = 0;
      _twoFingerTapCandidate = false;
      _pointerMovedBeyondSlop = false;
      _gestureStartTimestamp = null;
    }

    _pointerCount = count;
    _notify();

    if (shouldSendTwoFingerRightClick) {
      unawaited(_onMouseClick('right'));
    }
  }

  void handlePointerCancel(PointerCancelEvent event) {
    _pointerDownPositions.remove(event.pointer);
    _twoFingerTapCandidate = false;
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
