import 'dart:async';
import 'dart:ui' as ui;
import 'package:flutter/scheduler.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../home/friendly_pc_error.dart';
import 'screen_coordinate_mapper.dart';

enum StreamQualityPreset {
  low(fps: 5, quality: 50, scale: 0.5, label: 'Econômica (5 FPS)'),
  medium(fps: 10, quality: 70, scale: 0.67, label: 'Balanceada (10 FPS)'),
  high(fps: 15, quality: 85, scale: 1.0, label: 'Alta (15 FPS)'),
  fluid(fps: 20, quality: 70, scale: 1.0, label: 'Fluido (20 FPS)');

  final int fps;
  final int quality;
  final double scale;
  final String label;

  const StreamQualityPreset({
    required this.fps,
    required this.quality,
    required this.scale,
    required this.label,
  });
}

class DesktopStreamController extends ChangeNotifier {
  DesktopStreamController({
    StreamQualityPreset initialPreset = StreamQualityPreset.medium,
    this.decodePreview = false,
  }) : _preset = initialPreset;

  final bool decodePreview;
  static const _maxFrameBytes = 16 * 1024 * 1024;
  final _clock = Stopwatch()..start();
  final List<int> _receivedTimesMs = [];
  final List<int> _renderedTimesMs = [];
  int _renderedFps = 0;
  int _generation = 0;
  bool _decoding = false;
  ui.Image? _previewImage;
  ui.Image? _lastRenderedImage;

  ui.Image? get previewImage => _previewImage;
  int get renderedFps => _renderedFps;

  int _recordWindowSample(List<int> samples) {
    final now = _clock.elapsedMilliseconds;
    samples.add(now);
    final cutoff = now - 1000;
    while (samples.isNotEmpty && samples.first <= cutoff) {
      samples.removeAt(0);
    }
    return samples.length;
  }

  void markRendered(ui.Image image) {
    if (_previewImage != image || _lastRenderedImage == image) return;
    _lastRenderedImage = image;
    _renderedFps = _recordWindowSample(_renderedTimesMs);
  }

  http.Client? _httpClient;
  StreamSubscription<List<int>>? _subscription;
  bool _isPlaying = false;
  Uint8List? _latestFrame;
  String? _errorMessage;
  int _fps = 0;
  StreamQualityPreset _preset;
  double _aspectRatio = 16.0 / 9.0;

  bool get isPlaying => _isPlaying;
  Uint8List? get latestFrame => _latestFrame;
  String? get errorMessage => _errorMessage;
  int get fps => _fps;
  StreamQualityPreset get preset => _preset;
  double get aspectRatio => _aspectRatio;

  void setPreset(StreamQualityPreset newPreset) {
    if (_preset == newPreset) return;
    _preset = newPreset;
    notifyListeners();
  }

  @visibleForTesting
  void setStreamStateForTesting({
    bool? isPlaying,
    Uint8List? frame,
    int? fps,
    String? error,
    double? aspectRatio,
  }) {
    if (isPlaying != null) _isPlaying = isPlaying;
    if (frame != null) {
      _latestFrame = frame;
      final dims = ScreenCoordinateMapper.extractJpegDimensions(frame);
      if (dims != null && dims.aspectRatio > 0) {
        _aspectRatio = dims.aspectRatio;
      }
    }
    if (fps != null) _fps = fps;
    if (error != null) _errorMessage = error;
    if (aspectRatio != null) _aspectRatio = aspectRatio;
    notifyListeners();
  }

  Future<void> start({
    required String baseUrl,
    String? apiKey,
    http.Client? clientOverride,
  }) async {
    final stopping = stop();
    final generation = _generation;
    await stopping;
    if (_isDisposed || generation != _generation) return;

    _isPlaying = true;
    _errorMessage = null;
    _fps = 0;
    notifyListeners();

    _httpClient = clientOverride ?? http.Client();

    final cleanBase = baseUrl.replaceAll(RegExp(r'/+$'), '');
    final sizeLimit = _preset == StreamQualityPreset.fluid ? '&maxShortSide=720' : '';
    final uri = Uri.parse(
      '$cleanBase/api/stream/desktop?fps=${_preset.fps}&quality=${_preset.quality}&scale=${_preset.scale}$sizeLimit',
    );

    try {
      final request = http.Request('GET', uri);
      if (apiKey != null && apiKey.isNotEmpty) {
        request.headers['X-API-KEY'] = apiKey;
      }
      request.headers['Accept'] = 'multipart/x-mixed-replace';

      final response = await _httpClient!.send(request);
      if (_isDisposed || generation != _generation) {
        unawaited(response.stream.listen(null).cancel());
        return;
      }

      if (response.statusCode == 409) {
        _errorMessage = 'Ocupado: outro cliente já está conectado ao streaming.';
        _isPlaying = false;
        notifyListeners();
        return;
      }

      if (response.statusCode != 200) {
        _errorMessage = 'Falha ao iniciar streaming (HTTP ${response.statusCode}).';
        _isPlaying = false;
        notifyListeners();
        return;
      }

      final buffer = <int>[];

      _subscription = response.stream.listen(
        (chunk) {
          if (generation != _generation) return;
          var changed = false;
          for (var offset = 0; offset < chunk.length; offset += 65536) {
            final end = (offset + 65536).clamp(0, chunk.length);
            buffer.addAll(chunk.getRange(offset, end));
            if (_extractFrames(buffer)) changed = true;
          }
          if (changed) {
            if (decodePreview) {
              unawaited(_decodeLatest());
            } else {
              notifyListeners();
            }
          }
        },
        onError: (e) {
          if (generation == _generation && _isPlaying) {
            _errorMessage = friendlyPcError(e);
            _isPlaying = false;
            notifyListeners();
          }
        },
        onDone: () {
          if (generation == _generation && _isPlaying) {
            _isPlaying = false;
            notifyListeners();
          }
        },
        cancelOnError: true,
      );
    } catch (e) {
      if (generation != _generation) return;
      _errorMessage = friendlyPcError(e);
      _isPlaying = false;
      notifyListeners();
    }
  }

  bool _extractFrames(List<int> buffer) {
    var changed = false;
    // Procura por delimitações de frame JPEG: SOI (0xFF, 0xD8) e EOI (0xFF, 0xD9)
    while (buffer.length >= 4) {
      int startIndex = -1;
      for (int i = 0; i < buffer.length - 1; i++) {
        if (buffer[i] == 0xFF && buffer[i + 1] == 0xD8) {
          startIndex = i;
          break;
        }
      }

      if (startIndex == -1) {
        // Nenhum início de JPEG encontrado, descarta bytes órfãos
        final last = buffer.last;
        buffer.clear();
        if (last == 0xFF) buffer.add(last);
        break;
      }

      int endIndex = -1;
      for (int i = startIndex + 2; i < buffer.length - 1; i++) {
        if (buffer[i] == 0xFF && buffer[i + 1] == 0xD9) {
          endIndex = i + 1;
          break;
        }
      }

      if (endIndex == -1) {
        // Frame incompleto, aguarda mais chunks
        if (startIndex > 0) {
          buffer.removeRange(0, startIndex);
        }
        if (buffer.length > _maxFrameBytes) buffer.clear();
        break;
      }

      // Frame JPEG completo localizado
      if (endIndex + 1 - startIndex > _maxFrameBytes) {
        buffer.removeRange(0, endIndex + 1);
        continue;
      }
      final frameBytes = Uint8List.fromList(buffer.sublist(startIndex, endIndex + 1));
      buffer.removeRange(0, endIndex + 1);

      _latestFrame = frameBytes;
      if (!decodePreview) {
        final dims = ScreenCoordinateMapper.extractJpegDimensions(frameBytes);
        if (dims != null && dims.aspectRatio > 0) _aspectRatio = dims.aspectRatio;
      }
      _fps = _recordWindowSample(_receivedTimesMs);
      changed = true;
    }
    return changed;
  }

  Future<void> _decodeLatest() async {
    final bytes = _latestFrame;
    if (_decoding || bytes == null || _isDisposed) return;
    _decoding = true;
    final generation = _generation;
    try {
      final codec = await ui.instantiateImageCodec(bytes);
      try {
        final frame = await codec.getNextFrame();
        if (generation != _generation || _isDisposed) {
          frame.image.dispose();
          return;
        }

        _replacePreview(frame.image);
        _aspectRatio = frame.image.width / frame.image.height;
        notifyListeners();
      } finally {
        codec.dispose();
      }
    } on Exception {
      // A malformed JPEG must not stop the stream or displace the last good frame.
    } finally {
      _decoding = false;
      // Keep one active decode and use only the newest waiting frame.
      if (_latestFrame != bytes) unawaited(_decodeLatest());
    }
  }

  void _replacePreview(ui.Image? image) {
    final old = _previewImage;
    _previewImage = image;
    if (old != null) {
      SchedulerBinding.instance.addPostFrameCallback((_) => old.dispose());
      SchedulerBinding.instance.ensureVisualUpdate();
    }
  }

  bool _isDisposed = false;

  @override
  void notifyListeners() {
    if (!_isDisposed) {
      super.notifyListeners();
    }
  }

  Future<void> stop() async {
    _generation++;
    _isPlaying = false;
    _latestFrame = null;
    _lastRenderedImage = null;
    _fps = 0;
    _renderedFps = 0;
    _receivedTimesMs.clear();
    _renderedTimesMs.clear();
    _aspectRatio = 16.0 / 9.0;
    _replacePreview(null);
    final subscription = _subscription;
    final client = _httpClient;
    _subscription = null;
    _httpClient = null;
    final cancelling = subscription?.cancel();
    client?.close();
    notifyListeners();
    await cancelling;
  }

  @override
  void dispose() {
    _isDisposed = true;
    unawaited(stop());
    super.dispose();
  }
}
