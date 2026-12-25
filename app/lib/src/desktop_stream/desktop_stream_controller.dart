import 'dart:async';
import 'dart:ui' as ui;
import 'package:command/core/command_client/command_client.dart';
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

/// Explicit lifecycle state for the low-latency PC audio stream.
enum PcAudioStreamState { idle, connecting, playing, error }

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
    this.audioState = PcAudioStreamState.idle,
    this.audioErrorMessage,
    this.isCapturingSnapshot = false,
    this.isRecording = false,
    this.recordingDuration = Duration.zero,
    this.recordingErrorMessage,
  });

  final bool isPlaying;
  final String? errorMessage;
  final StreamQualityPreset preset;
  final String? displayId;
  final List<DisplayInfo> displays;
  final bool hasFrame;
  final bool audioEnabled;
  final PcAudioStreamState audioState;
  final String? audioErrorMessage;
  final bool isCapturingSnapshot;
  final bool isRecording;
  final Duration recordingDuration;
  final String? recordingErrorMessage;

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
        other.isCapturingSnapshot == isCapturingSnapshot &&
        other.isRecording == isRecording &&
        other.recordingDuration == recordingDuration &&
        other.recordingErrorMessage == recordingErrorMessage &&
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
    isCapturingSnapshot,
    isRecording,
    recordingDuration,
    recordingErrorMessage,
    Object.hashAll(displays),
  );
}

@immutable
class DesktopStreamStats {
  const DesktopStreamStats({
    this.width = 0,
    this.height = 0,
    this.bitrateKbps = 0,
    this.receivedFps = 0,
    this.renderedFps = 0,
    this.frameIntervalMs = 0,
    this.transport = 'MJPEG',
  });

  final int width;
  final int height;
  final int bitrateKbps;
  final int receivedFps;
  final int renderedFps;
  final int frameIntervalMs;
  final String transport;

  String get resolutionLabel =>
      width > 0 && height > 0 ? '${width}x$height' : '—';

  bool get hasResolution => width > 0 && height > 0;

  int get fps => receivedFps;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is DesktopStreamStats &&
        other.width == width &&
        other.height == height &&
        other.bitrateKbps == bitrateKbps &&
        other.receivedFps == receivedFps &&
        other.renderedFps == renderedFps &&
        other.frameIntervalMs == frameIntervalMs &&
        other.transport == transport;
  }

  @override
  int get hashCode => Object.hash(
    width,
    height,
    bitrateKbps,
    receivedFps,
    renderedFps,
    frameIntervalMs,
    transport,
  );
}

@immutable
class DesktopStreamFrame {
  const DesktopStreamFrame({this.previewImage, this.rawBytes, this.textureId});

  final ui.Image? previewImage;
  final Uint8List? rawBytes;
  final int? textureId;

  bool get hasFrame =>
      previewImage != null || rawBytes != null || textureId != null;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is DesktopStreamFrame &&
        identical(other.previewImage, previewImage) &&
        identical(other.rawBytes, rawBytes) &&
        other.textureId == textureId;
  }

  @override
  int get hashCode => Object.hash(previewImage, rawBytes, textureId);
}

class DesktopStreamController extends ChangeNotifier {
  DesktopStreamController({
    StreamQualityPreset initialPreset = StreamQualityPreset.medium,
    this.decodePreview = false,
    @visibleForTesting
    Future<ui.Image> Function(Uint8List bytes)? frameDecoderForTesting,
    @visibleForTesting bool? audioSupportedForTesting,
    @visibleForTesting bool? h264SupportedForTesting,
  }) : _preset = initialPreset,
       _frameDecoderForTesting = frameDecoderForTesting,
       _audioSupportedForTesting = audioSupportedForTesting,
       _h264SupportedForTesting = h264SupportedForTesting,
       _controlStateNotifier = ValueNotifier<DesktopStreamControlState>(
         DesktopStreamControlState(
           isPlaying: false,
           errorMessage: null,
           preset: initialPreset,
           displayId: null,
           displays: const [],
           hasFrame: false,
         ),
       );

  final bool decodePreview;
  final Future<ui.Image> Function(Uint8List bytes)? _frameDecoderForTesting;
  final bool? _audioSupportedForTesting;
  final bool? _h264SupportedForTesting;
  static const _maxFrameBytes = 16 * 1024 * 1024;
  final _clock = Stopwatch()..start();
  final List<int> _receivedTimesMs = [];
  final List<int> _renderedTimesMs = [];
  final List<({int timeMs, int bytes})> _receivedByteSamples = [];
  int? _lastFrameTimeMs;
  int _lastFrameIntervalMs = 0;
  int _frameWidth = 0;
  int _frameHeight = 0;
  int _renderedFps = 0;
  int _generation = 0;
  bool _decoding = false;
  bool _h264Active = false;
  int? _h264TextureId;
  ui.Image? _previewImage;
  ui.Image? _lastRenderedImage;

  final ValueNotifier<ui.Image?> _previewImageNotifier =
      ValueNotifier<ui.Image?>(null);
  final ValueNotifier<DesktopStreamFrame> _frameNotifier =
      ValueNotifier<DesktopStreamFrame>(const DesktopStreamFrame());
  final ValueNotifier<int> _fpsNotifier = ValueNotifier<int>(0);
  final ValueNotifier<DesktopStreamStats> _statsNotifier =
      ValueNotifier<DesktopStreamStats>(const DesktopStreamStats());
  final ValueNotifier<DesktopStreamControlState> _controlStateNotifier;

  ui.Image? get previewImage => _previewImage;
  int get renderedFps => _renderedFps;
  DesktopStreamStats get stats => _statsNotifier.value;
  bool get hasFrame => _frameNotifier.value.hasFrame;

  ValueListenable<ui.Image?> get previewImageListenable =>
      _previewImageNotifier;
  ValueListenable<DesktopStreamFrame> get frameListenable => _frameNotifier;
  ValueListenable<int> get fpsListenable => _fpsNotifier;
  ValueListenable<DesktopStreamStats> get statsListenable => _statsNotifier;
  ValueListenable<DesktopStreamControlState> get controlStateListenable =>
      _controlStateNotifier;

  static const _h264Channel = MethodChannel('command/h264_stream');
  static DesktopStreamController? _activeH264Controller;
  static bool _h264ChannelHandlerRegistered = false;

  static void _ensureH264ChannelHandler(DesktopStreamController controller) {
    _activeH264Controller = controller;
    if (!_h264ChannelHandlerRegistered) {
      _h264ChannelHandlerRegistered = true;
      _h264Channel.setMethodCallHandler((call) async {
        final active = _activeH264Controller;
        if (active == null || active._isDisposed) return;
        await active.handleH264MethodCall(call);
      });
    }
  }

  bool get isH264Supported {
    final override = _h264SupportedForTesting;
    if (override != null) return override;
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return false;
    }
    // Under flutter_test, unmocked MethodChannel.invokeMethod completes outside
    // FakeAsync and stalls pumpAndSettle while the stream loading spinner runs.
    // Tests that exercise the H.264 channel pass h264SupportedForTesting: true.
    if (ServicesBinding.instance.runtimeType.toString().contains('Test')) {
      return false;
    }
    return true;
  }

  static String buildH264WebSocketUrl(
    String baseUrl, {
    required int fps,
    required int bitrateKbps,
    int maxShortSide = 720,
    String? displayId,
  }) {
    final cleanBase = baseUrl.replaceAll(RegExp(r'/+$'), '');
    final wsBase = cleanBase
        .replaceFirst(RegExp(r'^https://', caseSensitive: false), 'wss://')
        .replaceFirst(RegExp(r'^http://', caseSensitive: false), 'ws://');
    final displayQuery = (displayId != null && displayId.isNotEmpty)
        ? '&displayId=${Uri.encodeQueryComponent(displayId)}'
        : '';
    return '$wsBase/api/stream/h264?fps=$fps&bitrateKbps=$bitrateKbps&maxShortSide=$maxShortSide$displayQuery';
  }

  int _recordBitrateKbps(int frameBytes) {
    final now = _clock.elapsedMilliseconds;
    final previousFrameTimeMs = _lastFrameTimeMs;
    if (previousFrameTimeMs != null) {
      _lastFrameIntervalMs = (now - previousFrameTimeMs).clamp(0, 60000);
    }
    _lastFrameTimeMs = now;
    _receivedByteSamples.add((timeMs: now, bytes: frameBytes));
    final cutoff = now - 1000;
    while (_receivedByteSamples.isNotEmpty &&
        _receivedByteSamples.first.timeMs <= cutoff) {
      _receivedByteSamples.removeAt(0);
    }
    var totalBytes = 0;
    for (final s in _receivedByteSamples) {
      totalBytes += s.bytes;
    }
    return (totalBytes * 8) ~/ 1000;
  }

  void _publishStats({
    int? width,
    int? height,
    int? bitrateKbps,
    int? receivedFps,
    int? renderedFps,
    int? frameIntervalMs,
    String? transport,
  }) {
    if (_isDisposed) return;
    final current = _statsNotifier.value;
    _statsNotifier.value = DesktopStreamStats(
      width: width ?? current.width,
      height: height ?? current.height,
      bitrateKbps: bitrateKbps ?? current.bitrateKbps,
      receivedFps: receivedFps ?? current.receivedFps,
      renderedFps: renderedFps ?? current.renderedFps,
      frameIntervalMs: frameIntervalMs ?? current.frameIntervalMs,
      transport: transport ?? current.transport,
    );
  }

  @visibleForTesting
  Future<void> handleH264MethodCall(MethodCall call) async {
    if (_isDisposed || !_h264Active) return;
    switch (call.method) {
      case 'onVideoReady':
        final args = call.arguments is Map ? call.arguments as Map : const {};
        final textureId = (args['textureId'] as num?)?.toInt();
        final width = (args['width'] as num?)?.toInt() ?? 0;
        final height = (args['height'] as num?)?.toInt() ?? 0;
        if (textureId != null) {
          _h264TextureId = textureId;
          if (width > 0 && height > 0) {
            _frameWidth = width;
            _frameHeight = height;
            _aspectRatio = width / height;
          }
          _publishFrame(textureId: textureId);
          _publishStats(
            width: _frameWidth,
            height: _frameHeight,
            transport: 'H.264',
          );
          notifyListeners();
        }
      case 'onVideoStats':
        final args = call.arguments is Map ? call.arguments as Map : const {};
        final width = (args['width'] as num?)?.toInt() ?? _frameWidth;
        final height = (args['height'] as num?)?.toInt() ?? _frameHeight;
        final bitrateKbps = (args['bitrateKbps'] as num?)?.toInt() ?? 0;
        final fps = (args['fps'] as num?)?.toInt() ?? 0;
        final intervalMs = (args['frameIntervalMs'] as num?)?.toInt() ?? 0;
        _fps = fps;
        _renderedFps = fps;
        _setFps(fps);
        _publishStats(
          width: width,
          height: height,
          bitrateKbps: bitrateKbps,
          receivedFps: fps,
          renderedFps: fps,
          frameIntervalMs: intervalMs,
          transport: 'H.264',
        );
      case 'onVideoFallback':
        final baseUrl = _lastBaseUrl;
        _clearRecordingStateOnly();
        _h264Active = false;
        _h264TextureId = null;
        if (baseUrl != null && _isPlaying) {
          final gen = _generation;
          unawaited(
            _startMjpeg(
              generation: gen,
              baseUrl: baseUrl,
              apiKey: _lastApiKey,
              bearerToken: _lastBearerToken,
              certificatePin: _lastCertificatePin,
            ),
          );
        }
      case 'onVideoClosed':
        if (_h264Active && _isPlaying) {
          _clearRecordingStateOnly();
          _h264Active = false;
          _h264TextureId = null;
          _isPlaying = false;
          notifyListeners();
        }
      case 'onRecordingError':
        final args = call.arguments is Map ? call.arguments as Map : const {};
        _clearRecordingStateOnly();
        _recordingErrorMessage =
            args['message']?.toString() ?? tr('Falha ao gravar transmissão.');
        notifyListeners();
    }
  }

  Future<void> _stopH264Native() async {
    if (!isH264Supported) return;
    try {
      await _h264Channel.invokeMethod('stop');
    } on MissingPluginException {
      // Ignored in tests.
    } catch (_) {}
  }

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
    _publishStats(renderedFps: _renderedFps);
  }

  static const _audioChannel = MethodChannel('command/pc_audio_stream');
  static DesktopStreamController? _activeAudioController;
  static bool _audioChannelHandlerRegistered = false;

  static void _ensureAudioChannelHandler(DesktopStreamController controller) {
    _activeAudioController = controller;
    if (!_audioChannelHandlerRegistered) {
      _audioChannelHandlerRegistered = true;
      _audioChannel.setMethodCallHandler((call) async {
        final active = _activeAudioController;
        if (active == null || active._isDisposed) return;
        await active.handleAudioMethodCall(call);
      });
    }
  }

  http.Client? _httpClient;
  StreamSubscription<List<int>>? _subscription;
  bool _isPlaying = false;
  bool _audioEnabled = false;
  PcAudioStreamState _audioState = PcAudioStreamState.idle;
  String? _audioErrorMessage;
  bool _isCapturingSnapshot = false;
  bool _isRecording = false;
  Duration _recordingDuration = Duration.zero;
  String? _recordingErrorMessage;
  String? _recordingFilePath;
  Timer? _recordingTimer;
  Stopwatch? _recordingStopwatch;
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

  bool get supportsPcAudio => isAudioSupported;
  bool get isPlaying => _isPlaying;
  bool get audioEnabled => _audioEnabled;
  PcAudioStreamState get audioState => _audioState;
  String? get audioErrorMessage => _audioErrorMessage;
  bool get isAudioSupported =>
      _audioSupportedForTesting ??
      (!kIsWeb && defaultTargetPlatform == TargetPlatform.android);
  bool get isH264Active => _h264Active;
  bool get isCapturingSnapshot => _isCapturingSnapshot;
  bool get isRecording => _isRecording;
  Duration get recordingDuration => _recordingDuration;
  String? get recordingErrorMessage => _recordingErrorMessage;
  bool get canRecord => _isPlaying && _h264Active && isH264Supported;
  Uint8List? get latestFrame => _latestFrame;
  String? get errorMessage => _errorMessage;
  int get fps => _fps;
  StreamQualityPreset get preset => _preset;
  double get aspectRatio => _aspectRatio;
  String? get displayId => _displayId;
  List<DisplayInfo> get displays => List<DisplayInfo>.unmodifiable(_displays);

  void clearAudioError() {
    if (_isDisposed) return;
    if (_audioErrorMessage == null && _audioState != PcAudioStreamState.error) {
      return;
    }
    _audioErrorMessage = null;
    if (_audioState == PcAudioStreamState.error) {
      _audioState = PcAudioStreamState.idle;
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

  static String _localizedAudioErrorForCode(
    String? code, {
    Object? statusCode,
  }) {
    if (code == 'STREAM_BUSY') {
      return tr('O áudio do PC já está em uso por outro dispositivo.');
    }
    if (code == 'AUDIO_UNAVAILABLE' ||
        code == 'AUDIO_STREAM_UNAVAILABLE' ||
        statusCode == 503) {
      return tr(
        'Captura de áudio indisponível no PC no momento. Verifique o dispositivo de saída.',
      );
    }
    return tr('Falha ao conectar ao áudio do PC.');
  }

  @visibleForTesting
  Future<void> handleAudioMethodCall(MethodCall call) async {
    if (_isDisposed) return;
    switch (call.method) {
      case 'onAudioConnected':
        if (_audioState == PcAudioStreamState.connecting ||
            _audioState == PcAudioStreamState.playing) {
          _audioState = PcAudioStreamState.playing;
          _audioEnabled = true;
          _audioErrorMessage = null;
          notifyListeners();
        }
      case 'onAudioError':
        final args = call.arguments is Map ? call.arguments as Map : const {};
        final code = args['code']?.toString();
        final statusCode = args['statusCode'];
        _audioEnabled = false;
        _audioState = PcAudioStreamState.error;
        _audioErrorMessage = _localizedAudioErrorForCode(
          code,
          statusCode: statusCode,
        );
        notifyListeners();
      case 'onAudioClosed':
        if (_audioState == PcAudioStreamState.connecting ||
            _audioState == PcAudioStreamState.playing) {
          _audioEnabled = false;
          _audioState = PcAudioStreamState.idle;
          _audioErrorMessage = tr('A conexão de áudio do PC foi encerrada.');
          notifyListeners();
        } else if (_audioState != PcAudioStreamState.error) {
          _audioEnabled = false;
          _audioState = PcAudioStreamState.idle;
          notifyListeners();
        }
    }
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
      final wasActive =
          _audioEnabled ||
          _audioState == PcAudioStreamState.connecting ||
          _audioState == PcAudioStreamState.playing;
      final hadError =
          _audioErrorMessage != null || _audioState == PcAudioStreamState.error;
      _audioEnabled = false;
      _audioState = PcAudioStreamState.idle;
      _audioErrorMessage = null;
      if (wasActive || hadError) {
        notifyListeners();
      }
      if (wasActive) {
        await _stopAudioNative();
      }
      return;
    }
    if (!isAudioSupported) {
      return;
    }
    if (effectiveBaseUrl == null || effectiveBaseUrl.isEmpty) {
      return;
    }
    _ensureAudioChannelHandler(this);
    _audioEnabled = true;
    _audioState = PcAudioStreamState.connecting;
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
      _audioEnabled = false;
      _audioState = PcAudioStreamState.error;
      _audioErrorMessage = tr('Áudio do PC não suportado neste dispositivo.');
      notifyListeners();
    } on PlatformException catch (e) {
      if (_isDisposed) return;
      _audioEnabled = false;
      _audioState = PcAudioStreamState.error;
      _audioErrorMessage = _localizedAudioErrorForCode(e.code);
      notifyListeners();
    } catch (e) {
      if (_isDisposed) return;
      _audioEnabled = false;
      _audioState = PcAudioStreamState.error;
      _audioErrorMessage = friendlyPcError(e);
      notifyListeners();
    }
  }

  Future<void> _stopAudioNative() async {
    if (!isAudioSupported) return;
    try {
      await _audioChannel.invokeMethod('stop');
    } on MissingPluginException {
      // Ignored in tests.
    } catch (_) {}
  }

  /// Captura um snapshot da transmissão atual (frame MJPEG local ou captura remota para H.264).
  Future<Uint8List?> captureSnapshot({
    CommandClient? client,
    String? displayId,
  }) async {
    if (_isDisposed || _isCapturingSnapshot) return null;
    _isCapturingSnapshot = true;
    notifyListeners();
    try {
      if (_latestFrame != null && !_h264Active) {
        return Uint8List.fromList(_latestFrame!);
      }
      if (client != null) {
        final requestId = 'snap_${DateTime.now().microsecondsSinceEpoch}';
        final info = await client.screenshots.captureScreenshot(
          requestId: requestId,
          displayId: displayId ?? _displayId,
        );
        return await client.screenshots.getScreenshotBytes(info.id);
      }
      if (_latestFrame != null) {
        return Uint8List.fromList(_latestFrame!);
      }
      return null;
    } finally {
      _isCapturingSnapshot = false;
      notifyListeners();
    }
  }

  /// Inicia a gravação MP4 da transmissão H.264 no Android via MediaMuxer.
  Future<String?> startRecording({required String outputPath}) async {
    if (_isDisposed) return null;
    if (!canRecord) {
      _recordingErrorMessage = tr(
        'Gravação disponível apenas durante transmissão H.264.',
      );
      notifyListeners();
      return null;
    }
    if (_isRecording) {
      return _recordingFilePath;
    }
    _recordingErrorMessage = null;
    try {
      final path = await _h264Channel.invokeMethod<String>('startRecording', {
        'path': outputPath,
      });
      if (_isDisposed) return null;
      _isRecording = true;
      _recordingFilePath = path ?? outputPath;
      _recordingDuration = Duration.zero;
      _recordingStopwatch = Stopwatch()..start();
      _recordingTimer?.cancel();
      _recordingTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (_isDisposed || !_isRecording) return;
        _recordingDuration = _recordingStopwatch?.elapsed ?? Duration.zero;
        notifyListeners();
      });
      notifyListeners();
      return _recordingFilePath;
    } on MissingPluginException {
      _recordingErrorMessage = tr('Gravação não suportada neste dispositivo.');
      notifyListeners();
      return null;
    } catch (e) {
      _recordingErrorMessage = friendlyPcError(e);
      notifyListeners();
      return null;
    }
  }

  /// Finaliza a gravação H.264 atual e retorna o caminho do MP4 salvo, se houver.
  Future<String?> stopRecording() async {
    final wasRecording = _isRecording;
    final fallbackPath = _recordingFilePath;
    _clearRecordingStateOnly();
    notifyListeners();
    if (!wasRecording || !isH264Supported) {
      return null;
    }
    try {
      final savedPath = await _h264Channel.invokeMethod<String>(
        'stopRecording',
      );
      return savedPath ?? fallbackPath;
    } on MissingPluginException {
      return null;
    } catch (_) {
      return null;
    }
  }

  void _clearRecordingStateOnly() {
    _recordingTimer?.cancel();
    _recordingTimer = null;
    _recordingStopwatch?.stop();
    _recordingStopwatch = null;
    _isRecording = false;
    _recordingDuration = Duration.zero;
    _recordingFilePath = null;
  }

  @visibleForTesting
  void setStreamStateForTesting({
    bool? isPlaying,
    Uint8List? frame,
    ui.Image? previewImage,
    int? fps,
    int? renderedFps,
    int? bitrateKbps,
    int? frameIntervalMs,
    String? transport,
    String? error,
    double? aspectRatio,
    PcAudioStreamState? audioState,
    String? audioErrorMessage,
  }) {
    if (isPlaying != null) _isPlaying = isPlaying;
    if (frame != null) {
      _latestFrame = frame;
      final dims = ScreenCoordinateMapper.extractJpegDimensions(frame);
      if (dims != null && dims.aspectRatio > 0) {
        _frameWidth = dims.width;
        _frameHeight = dims.height;
        _aspectRatio = dims.aspectRatio;
      }
    }
    if (previewImage != null) {
      _replacePreview(previewImage);
      _frameWidth = previewImage.width;
      _frameHeight = previewImage.height;
      if (aspectRatio == null && previewImage.height > 0) {
        _aspectRatio = previewImage.width / previewImage.height;
      }
    }
    if (fps != null) _fps = fps;
    if (renderedFps != null) _renderedFps = renderedFps;
    if (error != null) _errorMessage = error;
    if (aspectRatio != null) _aspectRatio = aspectRatio;
    if (audioState != null) {
      _audioState = audioState;
      _audioEnabled =
          audioState == PcAudioStreamState.connecting ||
          audioState == PcAudioStreamState.playing;
    }
    if (audioErrorMessage != null) _audioErrorMessage = audioErrorMessage;
    _publishFrame(
      previewImage: _previewImage,
      rawBytes: _previewImage == null ? _latestFrame : null,
    );
    _setFps(_fps);
    _publishStats(
      width: _frameWidth,
      height: _frameHeight,
      bitrateKbps: bitrateKbps,
      receivedFps: _fps,
      renderedFps: _renderedFps,
      frameIntervalMs: frameIntervalMs,
      transport: transport,
    );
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
    _publishStats(
      width: 0,
      height: 0,
      bitrateKbps: 0,
      receivedFps: 0,
      renderedFps: 0,
      frameIntervalMs: 0,
      transport: 'MJPEG',
    );
    notifyListeners();

    // On Android (when no test HTTP clientOverride is supplied), attempt low-latency
    // hardware H.264 over WebSocket first and automatically fall back to MJPEG on
    // MissingPluginException, 503 H264_UNAVAILABLE, or decoder error.
    if (clientOverride == null && isH264Supported) {
      final startedH264 = await _tryStartH264(
        generation: generation,
        baseUrl: baseUrl,
        apiKey: apiKey,
        bearerToken: bearerToken,
        certificatePin: certificatePin,
      );
      if (startedH264 || _isDisposed || generation != _generation) {
        return;
      }
    }

    await _startMjpeg(
      generation: generation,
      baseUrl: baseUrl,
      apiKey: apiKey,
      bearerToken: bearerToken,
      certificatePin: certificatePin,
      clientOverride: clientOverride,
    );
  }

  Future<bool> _tryStartH264({
    required int generation,
    required String baseUrl,
    String? apiKey,
    String? bearerToken,
    String? certificatePin,
  }) async {
    _ensureH264ChannelHandler(this);
    final targetFps = switch (_preset) {
      StreamQualityPreset.low => 15,
      StreamQualityPreset.medium => 30,
      StreamQualityPreset.high => 30,
      StreamQualityPreset.fluid => 60,
    };
    final bitrateKbps = switch (_preset) {
      StreamQualityPreset.low => 1500,
      StreamQualityPreset.medium => 3000,
      StreamQualityPreset.high => 6000,
      StreamQualityPreset.fluid => 8000,
    };
    final maxShortSide = _preset == StreamQualityPreset.high ? 1080 : 720;
    final wsUrl = buildH264WebSocketUrl(
      baseUrl,
      fps: targetFps,
      bitrateKbps: bitrateKbps,
      maxShortSide: maxShortSide,
      displayId: _displayId,
    );
    try {
      _h264Active = true;
      final textureId = await _h264Channel.invokeMethod<int>('start', {
        'url': wsUrl,
        'apiKey': apiKey,
        'bearerToken': bearerToken,
        'certificatePin': certificatePin,
      });
      if (_isDisposed || generation != _generation) {
        _h264Active = false;
        unawaited(_stopH264Native());
        return true;
      }
      if (textureId == null) {
        _h264Active = false;
        return false;
      }
      _h264TextureId = textureId;
      _publishStats(transport: 'H.264');
      return true;
    } on MissingPluginException {
      _h264Active = false;
      return false;
    } catch (_) {
      _h264Active = false;
      return false;
    }
  }

  Future<void> _startMjpeg({
    required int generation,
    required String baseUrl,
    String? apiKey,
    String? bearerToken,
    String? certificatePin,
    http.Client? clientOverride,
  }) async {
    if (_isDisposed || generation != _generation) return;
    final pinnedConfig = !kIsWeb
        ? PinnedTlsConfig.tryFromBaseUrl(baseUrl, certificatePin)
        : null;
    _httpClient =
        clientOverride ??
        (pinnedConfig != null
            ? createPinnedHttpClient(pinnedConfig)
            : http.Client());

    final cleanBase = baseUrl.replaceAll(RegExp(r'/+$'), '');
    final sizeLimit = _preset == StreamQualityPreset.fluid
        ? '&maxShortSide=720'
        : '';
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
        _errorMessage =
            'Ocupado: outro cliente já está conectado ao streaming.';
        _isPlaying = false;
        notifyListeners();
        return;
      }

      if (response.statusCode != 200) {
        _errorMessage =
            'Falha ao iniciar streaming (HTTP ${response.statusCode}).';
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
      final bitrateKbps = _recordBitrateKbps(frameBytes.length);
      if (!decodePreview) {
        final dims = ScreenCoordinateMapper.extractJpegDimensions(frameBytes);
        if (dims != null && dims.aspectRatio > 0) {
          _aspectRatio = dims.aspectRatio;
          _frameWidth = dims.width;
          _frameHeight = dims.height;
        }
      }
      _fps = _recordWindowSample(_receivedTimesMs);
      _publishStats(
        width: _frameWidth,
        height: _frameHeight,
        bitrateKbps: bitrateKbps,
        receivedFps: _fps,
        renderedFps: decodePreview ? _renderedFps : _fps,
        frameIntervalMs: _lastFrameIntervalMs,
        transport: 'MJPEG',
      );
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
      _frameWidth = decodedImage.width;
      _frameHeight = decodedImage.height;
      _aspectRatio = decodedImage.width / decodedImage.height;
      _publishFrame(previewImage: decodedImage, rawBytes: null);
      _setFps(_fps);
      _publishStats(
        width: _frameWidth,
        height: _frameHeight,
        receivedFps: _fps,
        renderedFps: _renderedFps,
      );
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

  void _publishFrame({
    ui.Image? previewImage,
    Uint8List? rawBytes,
    int? textureId,
  }) {
    if (_isDisposed) return;
    _previewImageNotifier.value = previewImage;
    _frameNotifier.value = DesktopStreamFrame(
      previewImage: previewImage,
      rawBytes: rawBytes,
      textureId: textureId,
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
      audioEnabled: _audioEnabled,
      audioState: _audioState,
      audioErrorMessage: _audioErrorMessage,
      isCapturingSnapshot: _isCapturingSnapshot,
      isRecording: _isRecording,
      recordingDuration: _recordingDuration,
      recordingErrorMessage: _recordingErrorMessage,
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
    _clearRecordingStateOnly();
    final wasAudioActive =
        _audioEnabled || _audioState != PcAudioStreamState.idle;
    final wasH264Active = _h264Active || _h264TextureId != null;
    _h264Active = false;
    _h264TextureId = null;
    _audioEnabled = false;
    _audioState = PcAudioStreamState.idle;
    _audioErrorMessage = null;
    _latestFrame = null;
    _lastRenderedImage = null;
    _fps = 0;
    _renderedFps = 0;
    _frameWidth = 0;
    _frameHeight = 0;
    _lastFrameTimeMs = null;
    _lastFrameIntervalMs = 0;
    _receivedTimesMs.clear();
    _renderedTimesMs.clear();
    _receivedByteSamples.clear();
    _aspectRatio = 16.0 / 9.0;
    _replacePreview(null);
    _publishFrame(previewImage: null, rawBytes: null, textureId: null);
    _setFps(0);
    _publishStats(
      width: 0,
      height: 0,
      bitrateKbps: 0,
      receivedFps: 0,
      renderedFps: 0,
      frameIntervalMs: 0,
      transport: 'MJPEG',
    );
    final subscription = _subscription;
    final client = _httpClient;
    _subscription = null;
    _httpClient = null;
    final cancelling = subscription?.cancel();
    client?.close();
    if (wasAudioActive) {
      unawaited(_stopAudioNative());
    }
    if (wasH264Active) {
      unawaited(_stopH264Native());
    }
    notifyListeners();
    await cancelling;
  }

  @override
  void dispose() {
    _isDisposed = true;
    if (identical(_activeAudioController, this)) {
      _activeAudioController = null;
      _audioChannelHandlerRegistered = false;
      try {
        _audioChannel.setMethodCallHandler(null);
      } catch (_) {}
    }
    if (identical(_activeH264Controller, this)) {
      _activeH264Controller = null;
    }
    unawaited(stop());
    _previewImageNotifier.dispose();
    _frameNotifier.dispose();
    _fpsNotifier.dispose();
    _statsNotifier.dispose();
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
