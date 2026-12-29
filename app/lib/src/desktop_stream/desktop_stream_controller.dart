import 'dart:async';
import 'dart:ui' as ui;

import 'package:command/core/command_client/command_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../home/friendly_pc_error.dart';
import 'desktop_stream_models.dart';
import 'desktop_stream_telemetry.dart';
import 'h264_video_stream_bridge.dart';
import 'mjpeg_stream_transport.dart';
import 'pc_audio_stream_bridge.dart';

export 'desktop_stream_models.dart';

class DesktopStreamController extends ChangeNotifier {
  DesktopStreamController({
    StreamQualityPreset initialPreset = StreamQualityPreset.medium,
    this.decodePreview = false,
    bool preferH264 = true,
    @visibleForTesting
    Future<ui.Image> Function(Uint8List bytes)? frameDecoderForTesting,
    @visibleForTesting bool? audioSupportedForTesting,
  }) : _preset = initialPreset,
       _preferH264 = preferH264,
       _targetBitrateKbps = initialPreset.bitrateKbps,
       _telemetry = DesktopStreamTelemetry(),
       _controlStateNotifier = ValueNotifier<DesktopStreamControlState>(
         DesktopStreamControlState(
           isPlaying: false,
           errorMessage: null,
           preset: initialPreset,
           displayId: null,
           displays: const [],
           hasFrame: false,
           preferH264: preferH264,
           bitrateKbps: initialPreset.bitrateKbps,
         ),
       ) {
    _audio = PcAudioStreamBridge(
      onStateChanged: notifyListeners,
      audioSupportedForTesting: audioSupportedForTesting,
    );
    _h264 = H264VideoStreamBridge(
      onVideoConfig: (w, h) {
        _videoWidth = w;
        _videoHeight = h;
        _telemetry.recordH264Config(w, h);
        _publishH264Frame();
        notifyListeners();
      },
      onVideoStats: ({required fps, bitrateKbps, frameIntervalMs}) =>
          _telemetry.recordH264Stats(
            reportedFps: fps,
            bitrateKbps: bitrateKbps ?? _targetBitrateKbps,
            frameIntervalMs: frameIntervalMs,
          ),
      onVideoState: (message) {
        _sessionStateMessage = message;
        _publishH264Frame();
        notifyListeners();
      },
      onVideoAdapt: (adaptedBitrate) {
        _targetBitrateKbps = adaptedBitrate;
        _telemetry.publishStats(
          bitrateKbps: adaptedBitrate,
          transport: 'H.264',
        );
        notifyListeners();
      },
      onVideoError: _handleH264Error,
      onVideoClosed: _handleH264Closed,
      onRecordingStateChanged: notifyListeners,
    );
    _mjpeg = MjpegStreamTransport(
      decodePreview: decodePreview,
      isGenerationActive: (gen) => !_isDisposed && gen == _generation,
      onRawFrame: (bytes, {width, height, aspectRatio}) =>
          _telemetry.recordMjpegFrame(
            frameBytes: bytes.length,
            decodePreview: decodePreview,
            width: width,
            height: height,
            aspectRatio: aspectRatio,
          ),
      onRawChunkComplete: (latestBytes) {
        _telemetry.publishFrame(rawBytes: latestBytes);
        _telemetry.setFps(_telemetry.fps);
        notifyListeners();
      },
      onDecodedImage: (img) {
        _telemetry.recordDecodedFrameDimensions(img.width, img.height);
        _telemetry.publishFrame(previewImage: img);
        notifyListeners();
      },
      onError: (message) {
        if (!_isPlaying) return;
        _errorMessage = message;
        _isPlaying = false;
        notifyListeners();
      },
      onDone: () {
        if (!_isPlaying) return;
        _isPlaying = false;
        notifyListeners();
      },
      frameDecoderForTesting: frameDecoderForTesting,
    );
  }

  final bool decodePreview;
  final DesktopStreamTelemetry _telemetry;
  late final PcAudioStreamBridge _audio;
  late final H264VideoStreamBridge _h264;
  late final MjpegStreamTransport _mjpeg;
  final ValueNotifier<DesktopStreamControlState> _controlStateNotifier;

  int _generation = 0;
  bool _isDisposed = false;
  bool _isPlaying = false;
  bool _isCapturingSnapshot = false;
  bool _preferH264;
  StreamTransport _activeTransport = StreamTransport.mjpeg;
  StreamProfileNegotiation? _lastNegotiation;
  int _targetBitrateKbps;
  int? _textureId;
  int? _videoWidth;
  int? _videoHeight;
  String? _sessionStateMessage;
  String? _lastBaseUrl;
  String? _lastApiKey;
  String? _lastBearerToken;
  String? _lastCertificatePin;
  String? _errorMessage;
  StreamQualityPreset _preset;
  String? _displayId;
  List<DisplayInfo> _displays = const [];

  ui.Image? get previewImage => _mjpeg.previewImage;
  int get renderedFps => _telemetry.renderedFps;
  DesktopStreamStats get stats => _telemetry.stats;
  DesktopStreamControlState get controlState => _controlStateNotifier.value;
  bool get hasFrame => _telemetry.hasFrame;
  ValueListenable<ui.Image?> get previewImageListenable =>
      _telemetry.previewImageListenable;
  ValueListenable<DesktopStreamFrame> get frameListenable =>
      _telemetry.frameListenable;
  ValueListenable<int> get fpsListenable => _telemetry.fpsListenable;
  ValueListenable<DesktopStreamStats> get statsListenable =>
      _telemetry.statsListenable;
  ValueListenable<DesktopStreamControlState> get controlStateListenable =>
      _controlStateNotifier;
  ValueListenable<double> get aspectRatioListenable =>
      _telemetry.aspectRatioListenable;
  bool get supportsPcAudio => isAudioSupported;
  bool get isPlaying => _isPlaying;
  bool get audioEnabled => _audio.enabled;
  PcAudioStreamState get audioState => _audio.state;
  String? get audioErrorMessage => _audio.errorMessage;
  bool get isAudioSupported => _audio.isSupported;
  bool get preferH264 => _preferH264;
  StreamTransport get activeTransport => _activeTransport;
  bool get isH264Active =>
      _isPlaying && _activeTransport == StreamTransport.wsH264;
  StreamProfileNegotiation? get lastNegotiation => _lastNegotiation;
  int get targetBitrateKbps => _targetBitrateKbps;
  int? get textureId => _textureId;
  String? get sessionStateMessage => _sessionStateMessage;
  bool get isCapturingSnapshot => _isCapturingSnapshot;
  bool get isRecording => _h264.isRecording;
  Duration get recordingDuration => _h264.recordingDuration;
  String? get recordingErrorMessage => _h264.recordingErrorMessage;
  bool get canRecord => isH264Active && H264VideoStreamBridge.isAndroidPlatform;
  Uint8List? get latestFrame => _mjpeg.latestFrame;
  String? get errorMessage => _errorMessage;
  int get fps => _telemetry.fps;
  StreamQualityPreset get preset => _preset;
  double get aspectRatio => _telemetry.aspectRatio;
  String? get displayId => _displayId;
  List<DisplayInfo> get displays => _displays;
  DisplayInfo? get activeDisplay =>
      DisplayInfo.resolveActive(_displays, _displayId);

  static String buildAudioWebSocketUrl(String baseUrl) =>
      PcAudioStreamBridge.buildWebSocketUrl(baseUrl);

  static String buildH264WebSocketUrl(
    String baseUrl, {
    required int fps,
    required int bitrateKbps,
    required int maxShortSide,
    String? displayId,
    String endpointPath = '/api/v1/stream/h264',
  }) => H264VideoStreamBridge.buildWebSocketUrl(
    baseUrl,
    fps: fps,
    bitrateKbps: bitrateKbps,
    maxShortSide: maxShortSide,
    displayId: displayId,
    endpointPath: endpointPath,
  );

  void markRendered(ui.Image image) =>
      _telemetry.markRendered(image, _mjpeg.previewImage);

  void clearAudioError() => _audio.clearError();

  void setPreferH264(bool enabled) {
    if (_preferH264 == enabled) return;
    _preferH264 = enabled;
    notifyListeners();
  }

  void setBitrateKbps(int bitrateKbps) {
    final clamped = bitrateKbps.clamp(500, 25000);
    if (_targetBitrateKbps == clamped) return;
    _targetBitrateKbps = clamped;
    if (isH264Active) unawaited(reconfigureActiveH264(bitrateKbps: clamped));
    notifyListeners();
  }

  void setPreset(StreamQualityPreset newPreset) {
    if (_preset == newPreset) return;
    _preset = newPreset;
    _targetBitrateKbps = newPreset.bitrateKbps;
    if (isH264Active) {
      unawaited(
        reconfigureActiveH264(
          fps: newPreset.fps,
          bitrateKbps: newPreset.bitrateKbps,
          maxShortSide: newPreset.maxShortSide,
        ),
      );
    }
    notifyListeners();
  }

  void setDisplayId(String? displayId) {
    final normalized = (displayId != null && displayId.trim().isNotEmpty)
        ? displayId.trim()
        : null;
    if (_displayId == normalized) return;
    _displayId = normalized;
    if (isH264Active) {
      unawaited(reconfigureActiveH264(displayId: normalized ?? ''));
    }
    notifyListeners();
  }

  void setDisplays(List<DisplayInfo> displays) {
    _displays = List<DisplayInfo>.unmodifiable(displays);
    if (_displayId != null && !_displays.any((d) => d.id == _displayId)) {
      _displayId = DisplayInfo.resolveActive(_displays, null)?.id;
    }
    notifyListeners();
  }

  Future<bool> reconfigureActiveH264({
    int? fps,
    int? bitrateKbps,
    int? maxShortSide,
    String? displayId,
  }) async => isH264Active
      ? _h264.reconfigure(
          fps: fps,
          bitrateKbps: bitrateKbps,
          maxShortSide: maxShortSide,
          displayId: displayId,
        )
      : false;

  @visibleForTesting
  Future<void> handleAudioMethodCall(MethodCall call) =>
      _audio.handleMethodCall(call);

  Future<void> setAudioEnabled(
    bool enabled, {
    String? baseUrl,
    String? apiKey,
    String? bearerToken,
    String? certificatePin,
  }) => _audio.setEnabled(
    enabled,
    baseUrl: baseUrl ?? _lastBaseUrl,
    apiKey: apiKey ?? _lastApiKey,
    bearerToken: bearerToken ?? _lastBearerToken,
    certificatePin: certificatePin ?? _lastCertificatePin,
  );

  Future<Uint8List?> captureSnapshot({
    CommandClient? client,
    String? displayId,
  }) async {
    if (_isDisposed || _isCapturingSnapshot) return null;
    _isCapturingSnapshot = true;
    notifyListeners();
    try {
      return await _mjpeg.captureSnapshot(
        client: client,
        isH264Active: isH264Active,
        displayId: displayId ?? _displayId,
      );
    } finally {
      _isCapturingSnapshot = false;
      notifyListeners();
    }
  }

  Future<String?> startRecording({required String outputPath}) =>
      _h264.startRecording(outputPath: outputPath, canRecord: canRecord);

  Future<String?> stopRecording() => _h264.stopRecording();

  void _publishH264Frame() => _telemetry.publishFrame(
    textureId: _textureId,
    videoWidth: _videoWidth,
    videoHeight: _videoHeight,
    sessionStateMessage: _sessionStateMessage,
  );

  void _handleH264Error({String? code, String? message}) {
    if (code == 'H264_ENCODER_UNAVAILABLE' && _lastBaseUrl != null) {
      _preferH264 = false;
      unawaited(
        start(
          baseUrl: _lastBaseUrl!,
          apiKey: _lastApiKey,
          bearerToken: _lastBearerToken,
          certificatePin: _lastCertificatePin,
          displayId: _displayId,
        ),
      );
      return;
    }
    if (code != 'STREAM_BUSY' && !_isPlaying) return;
    _errorMessage = code == 'STREAM_BUSY'
        ? 'Ocupado: outro cliente já está conectado ao streaming.'
        : friendlyPcError(message ?? 'Falha no stream H.264.');
    _isPlaying = false;
    _textureId = null;
    _activeTransport = StreamTransport.mjpeg;
    _telemetry.publishFrame();
    notifyListeners();
  }

  void _handleH264Closed() {
    if (!_isPlaying || _activeTransport != StreamTransport.wsH264) return;
    _h264.clearRecordingStateOnly();
    _isPlaying = false;
    _textureId = null;
    _telemetry.publishFrame();
    notifyListeners();
  }

  @visibleForTesting
  void setStreamStateForTesting({
    bool? isPlaying,
    Uint8List? frame,
    ui.Image? previewImage,
    int? textureId,
    int? videoWidth,
    int? videoHeight,
    StreamTransport? activeTransport,
    String? sessionStateMessage,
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
    _isPlaying = isPlaying ?? _isPlaying;
    _activeTransport = activeTransport ?? _activeTransport;
    _textureId = textureId ?? _textureId;
    _videoWidth = videoWidth ?? _videoWidth;
    _videoHeight = videoHeight ?? _videoHeight;
    if (sessionStateMessage != null) {
      _sessionStateMessage = sessionStateMessage.isEmpty
          ? null
          : sessionStateMessage;
    }
    _errorMessage = error ?? _errorMessage;
    final dims = _mjpeg.applyTestingFrame(
      frame: frame,
      previewImage: previewImage,
    );
    final videoAspect =
        (_videoWidth != null && _videoHeight != null && _videoHeight! > 0)
        ? _videoWidth! / _videoHeight!
        : null;
    _audio.applyTestingState(
      audioState: audioState,
      audioErrorMessage: audioErrorMessage,
    );
    _telemetry.publishFrame(
      previewImage: _mjpeg.previewImage,
      rawBytes: _mjpeg.previewImage == null && _textureId == null
          ? _mjpeg.latestFrame
          : null,
      textureId: _textureId,
      videoWidth: _videoWidth,
      videoHeight: _videoHeight,
      sessionStateMessage: _sessionStateMessage,
    );
    _telemetry.applyTestingState(
      frameWidth: dims.width,
      frameHeight: dims.height,
      aspectRatio: aspectRatio ?? dims.aspectRatio ?? videoAspect,
      fps: fps,
      renderedFps: renderedFps,
      bitrateKbps: bitrateKbps,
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
    _telemetry.resetForStart();
    notifyListeners();

    final client = _mjpeg.createHttpClient(
      baseUrl: baseUrl,
      certificatePin: certificatePin,
      clientOverride: clientOverride,
    );
    final cleanBase = baseUrl.replaceAll(RegExp(r'/+$'), '');
    final h264Attempt = await _h264.tryNegotiateAndStart(
      client: client,
      cleanBase: cleanBase,
      preset: _preset,
      preferH264: _preferH264,
      bitrateKbps: _targetBitrateKbps,
      isActive: () => !_isDisposed && generation == _generation,
      displayId: _displayId,
      apiKey: apiKey,
      bearerToken: bearerToken,
      certificatePin: certificatePin,
    );
    if (_isDisposed || generation != _generation) return;
    if (h264Attempt.negotiation != null) {
      _lastNegotiation = h264Attempt.negotiation;
    }
    if (h264Attempt.textureId != null) {
      _activeTransport = StreamTransport.wsH264;
      _textureId = h264Attempt.textureId;
      _videoWidth = null;
      _videoHeight = null;
      _sessionStateMessage = null;
      _mjpeg.closeHttpClientOnly();
      _telemetry.publishFrame(textureId: _textureId);
      _telemetry.publishStats(
        bitrateKbps: _targetBitrateKbps,
        transport: 'H.264',
      );
      notifyListeners();
      return;
    }

    _activeTransport = StreamTransport.mjpeg;
    await _mjpeg.start(
      generation: generation,
      client: client,
      cleanBase: cleanBase,
      preset: _preset,
      displayId: _displayId,
      apiKey: apiKey,
      bearerToken: bearerToken,
    );
  }

  void _syncControlState() {
    if (_isDisposed) return;
    _telemetry.syncAspectRatio();
    final next = DesktopStreamControlState(
      isPlaying: isPlaying,
      errorMessage: _errorMessage,
      preset: _preset,
      displayId: _displayId,
      displays: _displays,
      hasFrame: _telemetry.hasFrame,
      audioEnabled: _audio.enabled,
      audioState: _audio.state,
      audioErrorMessage: _audio.errorMessage,
      isCapturingSnapshot: _isCapturingSnapshot,
      isRecording: _h264.isRecording,
      recordingDuration: _h264.recordingDuration,
      recordingErrorMessage: _h264.recordingErrorMessage,
      activeTransport: _activeTransport,
      preferH264: _preferH264,
      bitrateKbps: _targetBitrateKbps,
      sessionStateMessage: _sessionStateMessage,
    );
    if (_controlStateNotifier.value != next) _controlStateNotifier.value = next;
  }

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
    _h264.cancelProbe();
    _h264.clearRecordingStateOnly();
    final wasH264 =
        _activeTransport == StreamTransport.wsH264 || _textureId != null;
    _activeTransport = StreamTransport.mjpeg;
    _textureId = null;
    _videoWidth = null;
    _videoHeight = null;
    _sessionStateMessage = null;
    final wasAudioActive = _audio.resetForStop();
    final cancelling = _mjpeg.stop();
    _telemetry.reset();
    _telemetry.publishFrame();
    if (wasH264) unawaited(_h264.stopNative());
    if (wasAudioActive) unawaited(_audio.stopNative());
    notifyListeners();
    await cancelling;
  }

  @override
  void dispose() {
    _isDisposed = true;
    _mjpeg.dispose();
    _h264.dispose();
    _audio.dispose();
    unawaited(stop());
    _telemetry.dispose();
    _controlStateNotifier.dispose();
    super.dispose();
  }
}
