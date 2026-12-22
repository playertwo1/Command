import 'dart:async';
import 'package:flutter/foundation.dart';

/// Manages elapsed time for a presentation with start, pause, and reset
/// controls formatted as `MM:SS`.
class PresenterTimerController extends ChangeNotifier {
  static const Duration defaultTickInterval = Duration(milliseconds: 250);

  final DateTime Function() _now;
  final Duration _tickInterval;

  Duration _accumulated = Duration.zero;
  DateTime? _startedAt;
  Timer? _ticker;
  int _lastDisplayedSeconds = 0;
  bool _disposed = false;

  PresenterTimerController({
    DateTime Function()? now,
    Duration tickInterval = defaultTickInterval,
  })  : _now = now ?? DateTime.now,
        _tickInterval = tickInterval;

  bool get isRunning => _startedAt != null;

  Duration get elapsed {
    final startedAt = _startedAt;
    if (startedAt == null) return _accumulated;
    final runningDelta = _now().difference(startedAt);
    if (runningDelta.isNegative) return _accumulated;
    return _accumulated + runningDelta;
  }

  String get formattedTime => formatDuration(elapsed);

  static String formatDuration(Duration duration) {
    final totalSeconds = duration.isNegative ? 0 : duration.inSeconds;
    final minutes = totalSeconds ~/ 60;
    final seconds = totalSeconds % 60;
    final mm = minutes.toString().padLeft(2, '0');
    final ss = seconds.toString().padLeft(2, '0');
    return '$mm:$ss';
  }

  void start() {
    if (_disposed || isRunning) return;
    _startedAt = _now();
    _lastDisplayedSeconds = elapsed.inSeconds;
    _ticker?.cancel();
    _ticker = Timer.periodic(_tickInterval, (_) => _onTick());
    notifyListeners();
  }

  void pause() {
    if (_disposed || !isRunning) return;
    _accumulated = elapsed;
    _startedAt = null;
    _ticker?.cancel();
    _ticker = null;
    _lastDisplayedSeconds = _accumulated.inSeconds;
    notifyListeners();
  }

  void toggle() {
    if (isRunning) {
      pause();
    } else {
      start();
    }
  }

  void reset() {
    if (_disposed) return;
    final hadState = _accumulated != Duration.zero || isRunning;
    _accumulated = Duration.zero;
    _startedAt = null;
    _ticker?.cancel();
    _ticker = null;
    _lastDisplayedSeconds = 0;
    if (hadState) {
      notifyListeners();
    }
  }

  void _onTick() {
    if (_disposed || !isRunning) return;
    final currentSeconds = elapsed.inSeconds;
    if (currentSeconds != _lastDisplayedSeconds) {
      _lastDisplayedSeconds = currentSeconds;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _ticker?.cancel();
    _ticker = null;
    _startedAt = null;
    super.dispose();
  }
}
