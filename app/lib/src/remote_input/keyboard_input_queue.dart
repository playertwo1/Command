import 'dart:async';

enum _KeyboardOpKind { text, key }

class _KeyboardOp {
  final _KeyboardOpKind kind;
  String value;

  _KeyboardOp(this.kind, this.value);
}

/// Single-flight ordered FIFO queue for remote keyboard text and discrete key
/// inputs.
///
/// Preserves strict FIFO ordering across printable text chunks and discrete
/// key events (such as Backspace, Enter, and modified shortcuts), coalesces
/// adjacent pending printable text deltas while a request is in flight, and
/// splits text payloads at the 500-character server limit.
class KeyboardInputQueue {
  static const int maxTextLengthPerRequest = 500;
  static const Duration defaultMinDispatchInterval = Duration.zero;

  final Future<void> Function(String text) _onSendText;
  final Future<void> Function(String key) _onSendKey;
  final void Function(Object error)? _onError;
  final Duration minDispatchInterval;

  final List<_KeyboardOp> _pending = <_KeyboardOp>[];

  Timer? _cadenceTimer;
  bool _cadenceGateOpen = true;
  bool _draining = false;
  int _generation = 0;
  bool _disposed = false;

  KeyboardInputQueue({
    required Future<void> Function(String text) onSendText,
    required Future<void> Function(String key) onSendKey,
    void Function(Object error)? onError,
    this.minDispatchInterval = defaultMinDispatchInterval,
  })  : _onSendText = onSendText,
        _onSendKey = onSendKey,
        _onError = onError;

  bool get hasPending => _pending.isNotEmpty;
  bool get isDraining => _draining;

  /// Returns true if [ch] is a single character accepted by `CommandPC`'s
  /// `KeyAllowlist` for `POST /api/v1/input/key` (ASCII letter/digit or safe
  /// punctuation, excluding shell-blocked characters).
  static bool isAllowlistedSingleKeyChar(String ch) {
    if (ch.length != 1) return false;
    final code = ch.codeUnitAt(0);
    final isUpper = code >= 0x41 && code <= 0x5A;
    final isLower = code >= 0x61 && code <= 0x7A;
    final isDigit = code >= 0x30 && code <= 0x39;
    if (isUpper || isLower || isDigit) return true;
    return ch == '-' ||
        ch == '=' ||
        ch == '[' ||
        ch == ']' ||
        ch == '\\' ||
        ch == '/' ||
        ch == ',' ||
        ch == '.';
  }

  /// Returns true if [key] contains any ASCII control character (`0x00..0x1F`
  /// or `0x7F`).
  static bool containsControlCharacter(String key) {
    for (var i = 0; i < key.length; i++) {
      final code = key.codeUnitAt(i);
      if (code <= 0x1F || code == 0x7F) {
        return true;
      }
    }
    return false;
  }

  void enqueueText(String text) {
    if (_disposed || text.isEmpty) return;

    if (_pending.isNotEmpty && _pending.last.kind == _KeyboardOpKind.text) {
      _pending.last.value += text;
    } else {
      _pending.add(_KeyboardOp(_KeyboardOpKind.text, text));
    }

    _scheduleOrStartDrain();
  }

  void enqueueKey(String key) {
    if (_disposed) return;
    final trimmed = key.trim();
    if (trimmed.isEmpty || containsControlCharacter(trimmed)) return;

    _pending.add(_KeyboardOp(_KeyboardOpKind.key, trimmed));
    _scheduleOrStartDrain();
  }

  /// Discards all buffered keyboard operations, cancels pending cadence timers,
  /// and invalidates any in-flight request continuation from the current session.
  void reset() {
    _generation++;
    _cadenceTimer?.cancel();
    _cadenceTimer = null;
    _cadenceGateOpen = true;
    _draining = false;
    _pending.clear();
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    reset();
  }

  void _scheduleOrStartDrain() {
    if (_draining || _disposed || _pending.isEmpty) return;
    if (_cadenceGateOpen) {
      _startDrain();
    }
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
      if (!_draining && _pending.isNotEmpty) {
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

  static int _chunkEndIndex(String text) {
    if (text.length <= maxTextLengthPerRequest) {
      return text.length;
    }
    var splitAt = maxTextLengthPerRequest;
    // Avoid splitting a UTF-16 surrogate pair across chunk boundaries.
    final lastCodeUnit = text.codeUnitAt(splitAt - 1);
    if (lastCodeUnit >= 0xD800 && lastCodeUnit <= 0xDBFF && splitAt > 1) {
      splitAt--;
    }
    return splitAt;
  }

  Future<void> _drain(int generation) async {
    while (!_disposed && generation == _generation) {
      if (_pending.isEmpty || !_cadenceGateOpen) {
        break;
      }

      final head = _pending.first;
      if (head.kind == _KeyboardOpKind.text) {
        if (head.value.isEmpty) {
          _pending.removeAt(0);
          continue;
        }

        final splitAt = _chunkEndIndex(head.value);
        final chunk = head.value.substring(0, splitAt);
        if (splitAt >= head.value.length) {
          _pending.removeAt(0);
        } else {
          head.value = head.value.substring(splitAt);
        }

        _armCadenceTimer(generation);
        try {
          await _onSendText(chunk);
        } catch (e) {
          if (!_disposed && generation == _generation) {
            _onError?.call(e);
          }
        }
        if (_disposed || generation != _generation) {
          return;
        }
      } else {
        _pending.removeAt(0);
        final key = head.value;
        _armCadenceTimer(generation);
        try {
          await _onSendKey(key);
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
    }
  }
}
