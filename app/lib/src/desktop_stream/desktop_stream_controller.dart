import 'dart:async';
import 'dart:ui' as ui;
import 'package:command/core/command_client/models/display_models.dart';
import 'package:command/core/command_client/pinned_tls_client.dart';
import 'package:command/core/i18n/i18n.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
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

enum PcAudioPlaybackState {
  idle,
  connecting,
  playing,
  error,
}

@immutable
class DesktopStreamControlState {
  const DesktopStreamControlState({
    required this.isPlaying,
    required this.errorMessage,
    required this.preset,
    required this.displayId,
    required this.displays,
    required this.hasFrame,
    this.audioEnabled = false,
    this.audioState = PcAudioPlaybackState.idle,
    this.audioErrorMessage,
  });

  final bool isPlaying;
  final String? errorMessage;
  final StreamQualityPreset preset;
  final String? displayId;
  final List<DisplayInfo> displays;
  final bool hasFrame;
  final bool audioEnabled;
  final PcAudioPlaybackState audioState;
  final String? audioErrorMessage;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is DesktopStreamControlState &&
        other.isPlaying == isPlaying &&
        other.errorMessage == errorMessage &&
        other.preset == preset &&
        other.displayId == displayId &&
        other.hasFrame == hasFrame &&
        other.audioEnabled == audioEnabled &&
        other.audioState == audioState &&
        other.audioErrorMessage == audioErrorMessage &&
        listEquals(other.displays, displays);
  }

  @override
  int get hashCode => Object.hash(
    isPlaying,
    errorMessage,
    preset,
    displayId,
    hasFrame,
    audioEnabled,
    audioState,
    audioErrorMessage,
    Object.hashAll(displays),
  );
}

@immutable
class DesktopStreamFrame {
  const DesktopStreamFrame({
    this.previewImage,
    this.rawBytes,
  });

  final ui.Image? previewImage;
  final Uint8List? rawBytes;

  bool get hasFrame => previewImage != null || rawBytes != null;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is DesktopStreamFrame &&
        identical(other.previewImage, previewImage) &&
        identical(other.rawBytes, rawBytes);
  }

  @override
  int get hashCode => Object.hash(previewImage, rawBytes);
}

class DesktopStreamController extends ChangeNotifier {
  DesktopStreamController({
    StreamQualityPreset initialPreset = StreamQualityPreset.medium,
    this.decodePreview = false,
    @visibleForTesting
    Future<ui.Image> Function(Uint8List bytes)? frameDecoderForTesting,
  }) : _preset = initialPreset,
       _frameDecoderForTesting = frameDecoderForTesting,
       _controlStateNotifier = ValueNotifier<DesktopStreamControlState>(
         DesktopStreamControlState(
           isPlaying: false,
           errorMessage: null,
           preset: initialPreset,
           displayId: null,
           displays: const [],
           hasFrame: false,
         ),
       ) {
    _registerAudioChannelHandler();
  }

  final bool decodePreview;
  final Future<ui.Image> Function(Uint8List bytes)? _frameDecoderForTesting;
  static const _maxFrameBytes = 16 * 1024 * 1024;
  final _clock = Stopwatch()..start();
  final List<int> _receivedTimesMs = [];
  final List<int> _renderedTimesMs = [];
  int _renderedFps = 0;
  int _generation = 0;
  bool _decoding = false;
  ui.Image? _previewImage;
  ui.Image? _lastRenderedImage;

  final ValueNotifier<ui.Image?> _previewImageNotifier =
      ValueNotifier<ui.Image?>(null);
  final ValueNotifier<DesktopStreamFrame> _frameNotifier =
      ValueNotifier<DesktopStreamFrame>(const DesktopStreamFrame());
  final ValueNotifier<int> _fpsNotifier = ValueNotifier<int>(0);
  final ValueNotifier<DesktopStreamControlState> _controlStateNotifier;

  ui.Image? get previewImage => _previewImage;
  int get renderedFps => _renderedFps;
  bool get hasFrame => _frameNotifier.value.hasFrame;

  ValueListenable<ui.Image?> get previewImageListenable =>
      _previewImageNotifier;
  ValueListenable<DesktopStreamFrame> get frameListenable => _frameNotifier;
  ValueListenable<int> get fpsListenable => _fpsNotifier;
  ValueListenable<DesktopStreamControlState> get controlStateListenable =>
      _controlStateNotifier;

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
    if (_isDisposed || _previewImage != image || _lastRenderedImage == image) {
      return;
    }
    _lastRenderedImage = image;
    _renderedFps = _recordWindowSample(_renderedTimesMs);
  }

  static const _audioChannel = MethodChannel('command/pc_audio_stream');
  static DesktopStreamController? _activeAudioController;

  http.Client? _httpClient;
  StreamSubscription<List<int>>? _subscription;
  bool _isPlaying = false;
  PcAudioPlaybackState _audioState = PcAudioPlaybackState.idle;
  String? _audioErrorMessage;
  String? _lastBaseUrl;
  String? _lastApiKey;
  String? _lastBearerToken;
  String? _lastCertificatePin;
  Uint8List? _latestFrame;
  String? _errorMessage;
  int _fps = 0;
  StreamQualityPreset _preset;
  double _aspectRatio = 16.0 / 9.0;
  String? _displayId;
  List<DisplayInfo> _displays = const [];

  bool get supportsPcAudio =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  bool get isPlaying => _isPlaying;
  bool get audioEnabled => _audioState == PcAudioPlaybackState.playing;
  PcAudioPlaybackState get audioState => _audioState;
  String? get audioErrorMessage => _audioErrorMessage;
  Uint8List? get latestFrame => _latestFrame;
  String? get errorMessage => _errorMessage;
  int get fps => _fps;
  StreamQualityPreset get preset => _preset;
  double get aspectRatio => _aspectRatio;
  String? get displayId => _displayId;
  List<DisplayInfo> get displays => List<DisplayInfo>.unmodifiable(_displays);

  void _registerAudioChannelHandler() {
    if (_isDisposed) return;
    try {
      _audioChannel.setMethodCallHandler(_handleAudioMethodCall);
      _activeAudioController = this;
    } catch (_) {
      // Ignored when ServicesBinding is not initialized (e.g. pure unit tests).
    }
  }

  Future<dynamic> _handleAudioMethodCall(MethodCall call) async {
    if (_isDisposed) return;
    switch (call.method) {
      case 'onAudioConnected':
        if (_audioState == PcAudioPlaybackState.connecting ||
            _audioState == PcAudioPlaybackState.playing) {
          _audioState = PcAudioPlaybackState.playing;
          _audioErrorMessage = null;
          notifyListeners();
        }
      case 'onAudioError':
        String? code;
        final args = call.arguments;
        if (args is Map) {
          code = args['code']?.toString();
        }
        _audioState = PcAudioPlaybackState.error;
        _audioErrorMessage = _localizedAudioErrorForCode(code);
        notifyListeners();
      case 'onAudioClosed':
        if (_audioState == PcAudioPlaybackState.connecting ||
            _audioState == PcAudioPlaybackState.playing) {
          _audioState = PcAudioPlaybackState.idle;
          _audioErrorMessage = tr('A conexão de áudio do PC foi encerrada.');
          notifyListeners();
        }
    }
  }

  static String _localizedAudioErrorForCode(String? code) {
    switch (code) {
      case 'STREAM_BUSY':
        return tr('Áudio do PC ocupado por outro dispositivo.');
      case 'AUDIO_STREAM_UNAVAILABLE':
        return tr('Serviço de áudio do PC indisponível no momento.');
      default:
        return tr('Não foi possível reproduzir o áudio do PC.');
    }
  }

  void clearAudioError() {
    if (_isDisposed) return;
    if (_audioErrorMessage == null &&
        _audioState != PcAudioPlaybackState.error) {
      return;
    }
    _audioErrorMessage = null;
    if (_audioState == PcAudioPlaybackState.error) {
      _audioState = PcAudioPlaybackState.idle;
    }
    notifyListeners();
  }

  DisplayInfo? get activeDisplay =>
      DisplayInfo.resolveActive(_displays, _displayId);

  void setPreset(StreamQualityPreset newPreset) {
    if (_preset == newPreset) return;
    _preset = newPreset;
    notifyListeners();
  }

  void setDisplayId(String? displayId) {
    final normalized = (displayId != null && displayId.trim().isNotEmpty)
        ? displayId.trim()
        : null;
    if (_displayId == normalized) return;
    _displayId = normalized;
    notifyListeners();
  }

  void setDisplays(List<DisplayInfo> displays) {
    _displays = List<DisplayInfo>.from(displays);
    if (_displayId != null && !_displays.any((d) => d.id == _displayId)) {
      _displayId = DisplayInfo.resolveActive(_displays, null)?.id;
    }
    notifyListeners();
  }

  static String buildAudioWebSocketUrl(String baseUrl) {
    final cleanBase = baseUrl.replaceAll(RegExp(r'/+$'), '');
    final wsBase = cleanBase
        .replaceFirst(RegExp(r'^https://', caseSensitive: false), 'wss://')
        .replaceFirst(RegExp(r'^http://', caseSensitive: false), 'ws://');
    return '$wsBase/api/stream/audio';
  }

  Future<void> setAudioEnabled(
    bool enabled, {
    String? baseUrl,
    String? apiKey,
    String? bearerToken,
    String? certificatePin,
  }) async {
    if (_isDisposed) return;
    final effectiveBaseUrl = baseUrl ?? _lastBaseUrl;
    if (!enabled) {
      final wasActive = _audioState == PcAudioPlaybackState.connecting ||
          _audioState == PcAudioPlaybackState.playing;
      final hadError = _audioErrorMessage != null ||
          _audioState == PcAudioPlaybackState.error;
      _audioState = PcAudioPlaybackState.idle;
      _audioErrorMessage = null;
      if (wasActive || hadError) {
        notifyListeners();
      }
      if (wasActive && supportsPcAudio) {
        await _stopAudioNative();
      }
      return;
    }
    if (!supportsPcAudio) {
      return;
    }
    if (effectiveBaseUrl == null || effectiveBaseUrl.isEmpty) {
      return;
    }
    _registerAudioChannelHandler();
    _audioState = PcAudioPlaybackState.connecting;
    _audioErrorMessage = null;
    notifyListeners();
    try {
      await _audioChannel.invokeMethod('start', {
        'url': buildAudioWebSocketUrl(effectiveBaseUrl),
        'apiKey': apiKey ?? _lastApiKey,
        'bearerToken': bearerToken ?? _lastBearerToken,
        'certificatePin': certificatePin ?? _lastCertificatePin,
      });
    } on MissingPluginException {
      if (_isDisposed) return;
      _audioState = PcAudioPlaybackState.error;
      _audioErrorMessage = tr('Serviço de áudio do PC indisponível no momento.');
      notifyListeners();
    } on PlatformException catch (e) {
      if (_isDisposed) return;
      _audioState = PcAudioPlaybackState.error;
      _audioErrorMessage = _localizedAudioErrorForCode(e.code);
      notifyListeners();
    } catch (_) {
      if (_isDisposed) return;
      _audioState = PcAudioPlaybackState.error;
      _audioErrorMessage = tr('Não foi possível reproduzir o áudio do PC.');
      notifyListeners();
    }
  }

  Future<void> _stopAudioNative() async {
    if (!supportsPcAudio) return;
    try {
      await _audioChannel.invokeMethod('stop');
    } on MissingPluginException {
      // Ignored in tests.
    } catch (_) {}
  }

  @visibleForTesting
  void setStreamStateForTesting({
    bool? isPlaying,
    Uint8List? frame,
    ui.Image? previewImage,
    int? fps,
    String? error,
    double? aspectRatio,
    PcAudioPlaybackState? audioState,
    String? audioErrorMessage,
  }) {
    if (isPlaying != null) _isPlaying = isPlaying;
    if (frame != null) {
      _latestFrame = frame;
      final dims = ScreenCoordinateMapper.extractJpegDimensions(frame);
      if (dims != null && dims.aspectRatio > 0) {
        _aspectRatio = dims.aspectRatio;
      }
    }
    if (previewImage != null) {
      _replacePreview(previewImage);
      if (aspectRatio == null && previewImage.height > 0) {
        _aspectRatio = previewImage.width / previewImage.height;
      }
    }
    if (fps != null) _fps = fps;
    if (error != null) _errorMessage = error;
    if (aspectRatio != null) _aspectRatio = aspectRatio;
    if (audioState != null) _audioState = audioState;
    if (audioErrorMessage != null) _audioErrorMessage = audioErrorMessage;
    _publishFrame(
      previewImage: _previewImage,
      rawBytes: _previewImage == null ? _latestFrame : null,
    );
    _setFps(_fps);
    notifyListeners();
  }

  Future<void> start({
    required String baseUrl,
    String? apiKey,
    String? bearerToken,
    String? certificatePin,
    String? displayId,
    http.Client? clientOverride,
  }) async {
    if (displayId != null) {
      _displayId = displayId.trim().isEmpty ? null : displayId.trim();
    }
    final stopping = stop();
    final generation = _generation;
    await stopping;
    if (_isDisposed || generation != _generation) return;

    _isPlaying = true;
    _lastBaseUrl = baseUrl;
    _lastApiKey = apiKey;
    _lastBearerToken = bearerToken;
    _lastCertificatePin = certificatePin;
    _errorMessage = null;
    _fps = 0;
    _setFps(0);
    notifyListeners();

    final pinnedConfig = !kIsWeb
        ? PinnedTlsConfig.tryFromBaseUrl(baseUrl, certificatePin)
        : null;
    _httpClient = clientOverride ??
        (pinnedConfig != null
            ? createPinnedHttpClient(pinnedConfig)
            : http.Client());

    final cleanBase = baseUrl.replaceAll(RegExp(r'/+$'), '');
    final sizeLimit = _preset == StreamQualityPreset.fluid ? '&maxShortSide=720' : '';
    final activeDisplayId = _displayId;
    final displayQuery = (activeDisplayId != null && activeDisplayId.isNotEmpty)
        ? '&displayId=${Uri.encodeQueryComponent(activeDisplayId)}'
        : '';
    final uri = Uri.parse(
      '$cleanBase/api/stream/desktop?fps=${_preset.fps}&quality=${_preset.quality}&scale=${_preset.scale}$sizeLimit$displayQuery',
    );

    try {
      final request = http.Request('GET', uri);
      if (bearerToken != null && bearerToken.isNotEmpty) {
        request.headers['Authorization'] = 'Bearer $bearerToken';
      } else if (apiKey != null && apiKey.isNotEmpty) {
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

      final buffer = _MjpegFrameBuffer(maxFrameBytes: _maxFrameBytes);

      _subscription = response.stream.listen(
        (chunk) {
          if (generation != _generation) return;
          var changed = false;
          for (var offset = 0; offset < chunk.length; offset += 65536) {
            final end = (offset + 65536).clamp(0, chunk.length);
            buffer.appendRange(chunk, offset, end);
            if (_extractFrames(buffer)) changed = true;
          }
          if (changed) {
            if (decodePreview) {
              unawaited(_decodeLatest());
            } else {
              _publishFrame(previewImage: null, rawBytes: _latestFrame);
              _setFps(_fps);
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

  bool _extractFrames(_MjpegFrameBuffer buffer) {
    var changed = false;
    buffer.extractFrames((frameBytes) {
      _latestFrame = frameBytes;
      if (!decodePreview) {
        final dims = ScreenCoordinateMapper.extractJpegDimensions(frameBytes);
        if (dims != null && dims.aspectRatio > 0) _aspectRatio = dims.aspectRatio;
      }
      _fps = _recordWindowSample(_receivedTimesMs);
      changed = true;
    });
    return changed;
  }

  Future<void> _decodeLatest() async {
    final bytes = _latestFrame;
    if (_decoding || bytes == null || _isDisposed) return;
    _decoding = true;
    final generation = _generation;
    try {
      final ui.Image decodedImage;
      if (_frameDecoderForTesting != null) {
        decodedImage = await _frameDecoderForTesting(bytes);
      } else {
        final codec = await ui.instantiateImageCodec(bytes);
        try {
          final frame = await codec.getNextFrame();
          decodedImage = frame.image;
        } finally {
          codec.dispose();
        }
      }
      if (generation != _generation || _isDisposed) {
        decodedImage.dispose();
        return;
      }

      _replacePreview(decodedImage);
      _aspectRatio = decodedImage.width / decodedImage.height;
      _publishFrame(previewImage: decodedImage, rawBytes: null);
      _setFps(_fps);
      notifyListeners();
    } on Exception {
      // A malformed JPEG must not stop the stream or displace the last good frame.
    } finally {
      _decoding = false;
      // Keep one active decode and use only the newest waiting frame.
      if (_latestFrame != bytes && !_isDisposed) unawaited(_decodeLatest());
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

  void _publishFrame({ui.Image? previewImage, Uint8List? rawBytes}) {
    if (_isDisposed) return;
    _previewImageNotifier.value = previewImage;
    _frameNotifier.value = DesktopStreamFrame(
      previewImage: previewImage,
      rawBytes: rawBytes,
    );
  }

  void _setFps(int value) {
    if (_isDisposed) return;
    _fpsNotifier.value = value;
  }

  void _syncControlState() {
    if (_isDisposed) return;
    _controlStateNotifier.value = DesktopStreamControlState(
      isPlaying: isPlaying,
      errorMessage: _errorMessage,
      preset: _preset,
      displayId: _displayId,
      displays: List<DisplayInfo>.unmodifiable(_displays),
      hasFrame: _frameNotifier.value.hasFrame,
      audioEnabled: audioEnabled,
      audioState: _audioState,
      audioErrorMessage: _audioErrorMessage,
    );
  }

  bool _isDisposed = false;

  @override
  void notifyListeners() {
    if (!_isDisposed) {
      _syncControlState();
      super.notifyListeners();
    }
  }

  Future<void> stop() async {
    _generation++;
    _isPlaying = false;
    final wasAudioActive = _audioState == PcAudioPlaybackState.connecting ||
        _audioState == PcAudioPlaybackState.playing;
    _audioState = PcAudioPlaybackState.idle;
    _audioErrorMessage = null;
    _latestFrame = null;
    _lastRenderedImage = null;
    _fps = 0;
    _renderedFps = 0;
    _receivedTimesMs.clear();
    _renderedTimesMs.clear();
    _aspectRatio = 16.0 / 9.0;
    _replacePreview(null);
    _publishFrame(previewImage: null, rawBytes: null);
    _setFps(0);
    final subscription = _subscription;
    final client = _httpClient;
    _subscription = null;
    _httpClient = null;
    final cancelling = subscription?.cancel();
    client?.close();
    if (wasAudioActive) {
      unawaited(_stopAudioNative());
    }
    notifyListeners();
    await cancelling;
  }

  @override
  void dispose() {
    _isDisposed = true;
    if (identical(_activeAudioController, this)) {
      _activeAudioController = null;
      try {
        _audioChannel.setMethodCallHandler(null);
      } catch (_) {}
    }
    unawaited(stop());
    _previewImageNotifier.dispose();
    _frameNotifier.dispose();
    _fpsNotifier.dispose();
    _controlStateNotifier.dispose();
    super.dispose();
  }
}

class _MjpegFrameBuffer {
  _MjpegFrameBuffer({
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
