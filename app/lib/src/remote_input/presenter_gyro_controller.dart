import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:sensors_plus/sensors_plus.dart';

/// Hold-to-point gyroscope controller that converts angular velocity samples
/// into clamped relative `(dx, dy)` cursor deltas for `PointerInputQueue`.
class PresenterGyroController extends ChangeNotifier {
  static const double maxAxisDelta = 1000.0;
  static const double defaultDeadbandRadPerSec = 0.08;
  static const double defaultSensitivity = 600.0;
  static const double defaultSampleDtSeconds = 0.02;
  static const double minDtSeconds = 0.001;
  static const double maxDtSeconds = 0.1;

  final void Function(double dx, double dy) _onMove;
  final bool Function() _isInputBlocked;
  final Stream<GyroscopeEvent> Function() _gyroStreamFactory;
  final Future<bool?> Function()? _checkHardwareGyroscope;
  final double deadbandRadPerSec;
  double _sensitivity;

  StreamSubscription<GyroscopeEvent>? _subscription;
  DateTime? _lastTimestamp;
  bool _isAvailable;
  bool _motionEnabled;
  bool _isPointing = false;
  bool _disposed = false;

  PresenterGyroController({
    required void Function(double dx, double dy) onMove,
    required bool Function() isInputBlocked,
    Stream<GyroscopeEvent> Function()? gyroStreamFactory,
    Future<bool?> Function()? checkHardwareGyroscope,
    bool? initialAvailability,
    bool initialMotionEnabled = true,
    this.deadbandRadPerSec = defaultDeadbandRadPerSec,
    double sensitivity = defaultSensitivity,
  }) : _onMove = onMove,
       _isInputBlocked = isInputBlocked,
       _gyroStreamFactory =
           gyroStreamFactory ??
           (() => gyroscopeEventStream(
             samplingPeriod: SensorInterval.gameInterval,
           )),
       _checkHardwareGyroscope = checkHardwareGyroscope,
       _isAvailable = initialAvailability ?? _defaultPlatformHasGyroSupport(),
       _motionEnabled = initialMotionEnabled,
       _sensitivity = sensitivity.isFinite && sensitivity > 0
           ? sensitivity
           : defaultSensitivity;

  static bool _defaultPlatformHasGyroSupport() {
    if (kIsWeb) return false;
    return defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS;
  }

  bool get isAvailable => _isAvailable;
  bool get isMotionEnabled => _motionEnabled;
  bool get isPointing => _isPointing;
  double get sensitivity => _sensitivity;

  /// Updates gyroscope pointing sensitivity dynamically. Ignores non-finite or
  /// non-positive values so cursor math stays well-defined.
  void setSensitivity(double value) {
    if (_disposed || !value.isFinite || value <= 0 || _sensitivity == value) {
      return;
    }
    _sensitivity = value;
    notifyListeners();
  }

  /// Enables or disables motion-based gyroscope pointing. When disabled, any
  /// active stream is stopped immediately and future [startPointing] calls are
  /// ignored until re-enabled (WCAG 2.2 SC 2.5.4).
  void setMotionEnabled(bool enabled) {
    if (_disposed || _motionEnabled == enabled) return;
    _motionEnabled = enabled;
    if (!_motionEnabled) {
      final sub = _subscription;
      _subscription = null;
      _lastTimestamp = null;
      _isPointing = false;
      if (sub != null) {
        unawaited(sub.cancel());
      }
    }
    notifyListeners();
  }

  /// Probes hardware gyroscope availability at runtime so devices without a
  /// gyroscope hide the Pointer button cleanly.
  Future<void> probeAvailability() async {
    if (_disposed) return;
    final checker = _checkHardwareGyroscope;
    if (checker == null) return;
    try {
      final result = await checker();
      if (_disposed || result == null) return;
      if (_isAvailable != result) {
        _isAvailable = result;
        if (!_isAvailable) {
          stopPointing();
        }
        notifyListeners();
      }
    } catch (_) {
      // Keep current availability on probe failure; stream error handling also guards runtime.
    }
  }

  /// Starts streaming gyroscope events while the user holds the Pointer button.
  void startPointing() {
    if (_disposed ||
        !_isAvailable ||
        !_motionEnabled ||
        _isPointing ||
        _isInputBlocked()) {
      return;
    }
    _lastTimestamp = null;

    try {
      final stream = _gyroStreamFactory();
      _isPointing = true;
      _subscription = stream.listen(
        _handleEvent,
        onError: _handleSensorError,
        onDone: _handleStreamDone,
        cancelOnError: true,
      );
      notifyListeners();
    } catch (_) {
      _markUnavailable();
    }
  }

  /// Stops streaming gyroscope events immediately when the Pointer button is
  /// released or the screen backgrounds/disposes.
  void stopPointing() {
    final hadStream = _subscription != null || _isPointing;
    final sub = _subscription;
    _subscription = null;
    _lastTimestamp = null;
    _isPointing = false;
    if (sub != null) {
      unawaited(sub.cancel());
    }
    if (hadStream && !_disposed) {
      notifyListeners();
    }
  }

  /// Converts angular velocity (`rad/s`) and elapsed time (`seconds`) into
  /// clamped relative `(dx, dy)` cursor deltas within `[-1000, 1000]`.
  static ({double dx, double dy}) computeCursorDelta({
    required double x,
    required double y,
    required double z,
    required double dtSeconds,
    double deadbandRadPerSec = defaultDeadbandRadPerSec,
    double sensitivity = defaultSensitivity,
  }) {
    if (!x.isFinite || !y.isFinite || !z.isFinite || !dtSeconds.isFinite) {
      return (dx: 0.0, dy: 0.0);
    }

    final clampedDt = dtSeconds.clamp(minDtSeconds, maxDtSeconds).toDouble();
    // Combine Y (upright portrait yaw) and Z (tilted/flat yaw) so horizontal
    // aiming feels natural across typical hand angles; X is always pitch.
    final rawYaw = -(y + z);
    final rawPitch = -x;

    final filteredYaw = rawYaw.abs() < deadbandRadPerSec ? 0.0 : rawYaw;
    final filteredPitch = rawPitch.abs() < deadbandRadPerSec ? 0.0 : rawPitch;

    final dx = (filteredYaw * sensitivity * clampedDt)
        .clamp(-maxAxisDelta, maxAxisDelta)
        .toDouble();
    final dy = (filteredPitch * sensitivity * clampedDt)
        .clamp(-maxAxisDelta, maxAxisDelta)
        .toDouble();

    return (dx: dx, dy: dy);
  }

  void _handleEvent(GyroscopeEvent event) {
    if (_disposed || !_isPointing || !_motionEnabled) return;
    if (_isInputBlocked()) {
      stopPointing();
      return;
    }

    final previous = _lastTimestamp;
    _lastTimestamp = event.timestamp;
    final dtSeconds = previous == null
        ? defaultSampleDtSeconds
        : event.timestamp.difference(previous).inMicroseconds / 1000000.0;

    final delta = computeCursorDelta(
      x: event.x,
      y: event.y,
      z: event.z,
      dtSeconds: dtSeconds,
      deadbandRadPerSec: deadbandRadPerSec,
      sensitivity: sensitivity,
    );

    if (delta.dx == 0.0 && delta.dy == 0.0) return;
    _onMove(delta.dx, delta.dy);
  }

  void _handleSensorError(Object error, StackTrace stackTrace) {
    _markUnavailable();
  }

  void _handleStreamDone() {
    if (_disposed) return;
    if (_isPointing) {
      _subscription = null;
      _lastTimestamp = null;
      _isPointing = false;
      notifyListeners();
    }
  }

  void _markUnavailable() {
    final sub = _subscription;
    _subscription = null;
    _lastTimestamp = null;
    _isPointing = false;
    _isAvailable = false;
    if (sub != null) {
      unawaited(sub.cancel());
    }
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    final sub = _subscription;
    _subscription = null;
    _lastTimestamp = null;
    _isPointing = false;
    if (sub != null) {
      unawaited(sub.cancel());
    }
    super.dispose();
  }
}
