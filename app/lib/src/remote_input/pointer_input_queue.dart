import 'dart:async';

enum _PendingKind { move, scroll }

/// Single-flight coalescing queue for continuous pointer move and scroll deltas.
///
/// Ensures at most one move or scroll HTTP request is in flight at any time,
/// enforces a minimum dispatch cadence to stay well below the server's
/// 120 events/sec rate limit, preserves fractional double move deltas, and
/// splits oversized coalesced deltas so payloads stay within server bounds.
class PointerInputQueue {
  static const Duration defaultMinDispatchInterval = Duration(milliseconds: 17);
  static const double maxMoveDeltaPerRequest = 1000.0;
  static const int maxScrollDeltaPerRequest = 10000;

  final Future<void> Function(double dx, double dy) _onSendMove;
  final Future<void> Function(int deltaX, int deltaY) _onSendScroll;
  final void Function(Object error)? _onError;
  final Duration minDispatchInterval;

  double _pendingMoveDx = 0.0;
  double _pendingMoveDy = 0.0;
  int _pendingScrollDx = 0;
  int _pendingScrollDy = 0;

  final List<_PendingKind> _pendingOrder = [];
  final List<Completer<void>> _moveFlushCompleters = [];

  Timer? _cadenceTimer;
  bool _cadenceGateOpen = true;
  bool _draining = false;
  bool _moveInFlight = false;
  int _generation = 0;
  bool _disposed = false;

  PointerInputQueue({
    required Future<void> Function(double dx, double dy) onSendMove,
    required Future<void> Function(int deltaX, int deltaY) onSendScroll,
    void Function(Object error)? onError,
    this.minDispatchInterval = defaultMinDispatchInterval,
  }) : _onSendMove = onSendMove,
       _onSendScroll = onSendScroll,
       _onError = onError;

  bool get _hasPendingMove => _pendingMoveDx != 0.0 || _pendingMoveDy != 0.0;
  bool get _hasPendingScroll => _pendingScrollDx != 0 || _pendingScrollDy != 0;
  bool get hasPending => _hasPendingMove || _hasPendingScroll;
  bool get isDraining => _draining;

  void enqueueMove(double dx, double dy) {
    if (_disposed) return;
    if (!dx.isFinite || !dy.isFinite) return;
    if (dx == 0.0 && dy == 0.0) return;

    _pendingMoveDx += dx;
    _pendingMoveDy += dy;

    if (_hasPendingMove) {
      if (!_pendingOrder.contains(_PendingKind.move)) {
        _pendingOrder.add(_PendingKind.move);
      }
      _scheduleOrStartDrain();
    } else {
      _pendingOrder.remove(_PendingKind.move);
    }
  }

  void enqueueScroll(int deltaX, int deltaY) {
    if (_disposed) return;
    if (deltaX == 0 && deltaY == 0) return;

    _pendingScrollDx += deltaX;
    _pendingScrollDy += deltaY;

    if (_hasPendingScroll) {
      if (!_pendingOrder.contains(_PendingKind.scroll)) {
        _pendingOrder.add(_PendingKind.scroll);
      }
      _scheduleOrStartDrain();
    } else {
      _pendingOrder.remove(_PendingKind.scroll);
    }
  }

  /// Flushes any in-flight or buffered relative mouse move deltas before
  /// dispatching a discrete action (such as a relative click).
  Future<void> flushMoves() {
    if (_disposed || (!_hasPendingMove && !_moveInFlight)) {
      return Future<void>.value();
    }

    final completer = Completer<void>();
    _moveFlushCompleters.add(completer);

    // Bypass any remaining cadence wait so discrete clicks feel immediate.
    if (_hasPendingMove && !_cadenceGateOpen) {
      _cadenceTimer?.cancel();
      _cadenceTimer = null;
      _cadenceGateOpen = true;
    }

    if (!_draining && _hasPendingMove) {
      _startDrain();
    }

    return completer.future;
  }

  /// Discards all buffered deltas, cancels pending cadence timers, and
  /// invalidates any in-flight request continuation from the current session.
  void reset() {
    _generation++;
    _cadenceTimer?.cancel();
    _cadenceTimer = null;
    _cadenceGateOpen = true;
    _draining = false;
    _moveInFlight = false;
    _pendingMoveDx = 0.0;
    _pendingMoveDy = 0.0;
    _pendingScrollDx = 0;
    _pendingScrollDy = 0;
    _pendingOrder.clear();
    _completeMoveFlushWaiters();
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    reset();
  }

  void _scheduleOrStartDrain() {
    if (_draining || _disposed || !hasPending) return;
    if (_cadenceGateOpen) {
      _startDrain();
    }
    // Otherwise _cadenceTimer is already running and will invoke _onCadenceElapsed.
  }

  void _armCadenceTimer(int generation) {
    _cadenceTimer?.cancel();
    if (minDispatchInterval <= Duration.zero) {
      _cadenceTimer = null;
      _cadenceGateOpen = true;
      return;
    }
    _cadenceGateOpen = false;
    _cadenceTimer = Timer(minDispatchInterval, () {
      if (_disposed || generation != _generation) return;
      _cadenceTimer = null;
      _cadenceGateOpen = true;
      if (!_draining && hasPending) {
        _startDrain();
      }
    });
  }

  void _startDrain() {
    if (_draining || _disposed) return;
    _draining = true;
    final generation = _generation;
    unawaited(_drain(generation));
  }

  _PendingKind? _nextPendingKind() {
    // Clean up any entries whose accumulated deltas cancelled out to zero.
    _pendingOrder.removeWhere(
      (kind) =>
          (kind == _PendingKind.move && !_hasPendingMove) ||
          (kind == _PendingKind.scroll && !_hasPendingScroll),
    );

    if (_pendingOrder.isEmpty) return null;

    // Prioritize moves when a discrete click is waiting on flushMoves().
    if (_moveFlushCompleters.isNotEmpty && _hasPendingMove) {
      return _PendingKind.move;
    }
    return _pendingOrder.first;
  }

  static double _takeMoveAxisChunk(double pending) {
    if (pending.abs() <= maxMoveDeltaPerRequest) {
      return pending;
    }
    return pending > 0 ? maxMoveDeltaPerRequest : -maxMoveDeltaPerRequest;
  }

  Future<void> _drain(int generation) async {
    while (!_disposed && generation == _generation) {
      final kind = _nextPendingKind();
      if (kind == null) {
        break;
      }

      if (!_cadenceGateOpen) {
        if (kind == _PendingKind.move && _moveFlushCompleters.isNotEmpty) {
          _cadenceTimer?.cancel();
          _cadenceTimer = null;
          _cadenceGateOpen = true;
        } else {
          break;
        }
      }

      if (kind == _PendingKind.move) {
        final sendDx = _takeMoveAxisChunk(_pendingMoveDx);
        final sendDy = _takeMoveAxisChunk(_pendingMoveDy);
        _pendingMoveDx = _pendingMoveDx.abs() <= maxMoveDeltaPerRequest
            ? 0.0
            : _pendingMoveDx - sendDx;
        _pendingMoveDy = _pendingMoveDy.abs() <= maxMoveDeltaPerRequest
            ? 0.0
            : _pendingMoveDy - sendDy;
        if (!_hasPendingMove) {
          _pendingOrder.remove(_PendingKind.move);
        }

        if (sendDx == 0.0 && sendDy == 0.0) {
          continue;
        }

        _armCadenceTimer(generation);
        _moveInFlight = true;
        try {
          await _onSendMove(sendDx, sendDy);
        } catch (e) {
          if (!_disposed && generation == _generation) {
            _onError?.call(e);
          }
        }
        if (_disposed || generation != _generation) {
          return;
        }
        _moveInFlight = false;
        if (!_hasPendingMove) {
          _completeMoveFlushWaiters();
        }
      } else {
        final sendDx = _pendingScrollDx.clamp(
          -maxScrollDeltaPerRequest,
          maxScrollDeltaPerRequest,
        );
        final sendDy = _pendingScrollDy.clamp(
          -maxScrollDeltaPerRequest,
          maxScrollDeltaPerRequest,
        );
        _pendingScrollDx -= sendDx;
        _pendingScrollDy -= sendDy;
        if (!_hasPendingScroll) {
          _pendingOrder.remove(_PendingKind.scroll);
        }

        if (sendDx == 0 && sendDy == 0) {
          continue;
        }

        _armCadenceTimer(generation);
        try {
          await _onSendScroll(sendDx, sendDy);
        } catch (e) {
          if (!_disposed && generation == _generation) {
            _onError?.call(e);
          }
        }
        if (_disposed || generation != _generation) {
          return;
        }
      }
    }

    if (!_disposed && generation == _generation) {
      _draining = false;
      if (!_hasPendingMove && !_moveInFlight) {
        _completeMoveFlushWaiters();
      }
    }
  }

  void _completeMoveFlushWaiters() {
    if (_moveFlushCompleters.isEmpty) return;
    final waiters = List<Completer<void>>.from(_moveFlushCompleters);
    _moveFlushCompleters.clear();
    for (final waiter in waiters) {
      if (!waiter.isCompleted) {
        waiter.complete();
      }
    }
  }
}
