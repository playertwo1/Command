import 'dart:typed_data';

/// Ring-like growable byte buffer that extracts JPEG frames delimited by
/// SOI (`0xFF 0xD8`) and EOI (`0xFF 0xD9`) markers from an MJPEG byte stream.
class MjpegFrameBuffer {
  MjpegFrameBuffer({
    required this.maxFrameBytes,
    int initialCapacity = _initialCapacity,
  }) : _data = Uint8List(initialCapacity);

  static const int _initialCapacity = 64 * 1024;

  final int maxFrameBytes;
  Uint8List _data;
  int _readOffset = 0;
  int _writeOffset = 0;
  int _scanOffset = 0;
  bool _inFrame = false;

  void appendRange(List<int> chunk, int start, int end) {
    final length = end - start;
    if (length <= 0) return;
    _ensureCapacity(length);
    _data.setRange(_writeOffset, _writeOffset + length, chunk, start);
    _writeOffset += length;
  }

  void extractFrames(void Function(Uint8List frame) onFrame) {
    while (_readOffset < _writeOffset) {
      if (!_inFrame) {
        var startIndex = -1;
        final limit = _writeOffset - 1;
        for (var i = _scanOffset; i < limit; i++) {
          if (_data[i] == 0xFF && _data[i + 1] == 0xD8) {
            startIndex = i;
            break;
          }
        }

        if (startIndex == -1) {
          // Nenhum início de JPEG encontrado; preserva apenas eventual 0xFF final.
          final last = _data[_writeOffset - 1];
          if (last == 0xFF) {
            _data[0] = 0xFF;
            _readOffset = 0;
            _writeOffset = 1;
            _scanOffset = 0;
          } else {
            _readOffset = 0;
            _writeOffset = 0;
            _scanOffset = 0;
          }
          break;
        }

        _readOffset = startIndex;
        _inFrame = true;
        _scanOffset = startIndex + 2;
      }

      var endIndex = -1;
      final limit = _writeOffset - 1;
      for (var i = _scanOffset; i < limit; i++) {
        if (_data[i] == 0xFF && _data[i + 1] == 0xD9) {
          endIndex = i + 1;
          break;
        }
      }

      if (endIndex == -1) {
        if (_writeOffset - _readOffset > maxFrameBytes) {
          reset();
          break;
        }
        final nextScan = _writeOffset - 1;
        _scanOffset = nextScan > _readOffset + 2 ? nextScan : _readOffset + 2;
        break;
      }

      final frameEnd = endIndex + 1;
      final frameLength = frameEnd - _readOffset;
      if (frameLength <= maxFrameBytes) {
        final frameBytes = Uint8List(frameLength);
        frameBytes.setRange(0, frameLength, _data, _readOffset);
        onFrame(frameBytes);
      }

      _readOffset = frameEnd;
      _inFrame = false;
      if (_readOffset == _writeOffset) {
        _readOffset = 0;
        _writeOffset = 0;
        _scanOffset = 0;
      } else {
        _scanOffset = _readOffset;
      }
    }
  }

  void reset() {
    _readOffset = 0;
    _writeOffset = 0;
    _scanOffset = 0;
    _inFrame = false;
    if (_data.length > maxFrameBytes) {
      _data = Uint8List(_initialCapacity);
    }
  }

  void _ensureCapacity(int additionalBytes) {
    if (_writeOffset + additionalBytes <= _data.length) return;

    final unread = _writeOffset - _readOffset;
    final required = unread + additionalBytes;
    if (required <= _data.length) {
      if (unread > 0 && _readOffset > 0) {
        _data.setRange(0, unread, _data, _readOffset);
      }
    } else {
      var newCapacity = _data.length;
      while (newCapacity < required) {
        newCapacity *= 2;
      }
      final grown = Uint8List(newCapacity);
      if (unread > 0) {
        grown.setRange(0, unread, _data, _readOffset);
      }
      _data = grown;
    }

    _scanOffset -= _readOffset;
    if (_scanOffset < 0) _scanOffset = 0;
    _readOffset = 0;
    _writeOffset = unread;
  }
}
