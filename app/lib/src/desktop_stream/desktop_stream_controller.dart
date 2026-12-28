import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;
import 'package:command/core/command_client/command_client.dart';
import 'package:command/core/i18n/i18n.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import '../home/friendly_pc_error.dart';
import 'screen_coordinate_mapper.dart';

enum StreamTransport { mjpeg, wsH264 }

enum StreamQualityPreset {
  low(
    fps: 5,
    quality: 50,
    scale: 0.5,
    bitrateKbps: 1200,
    maxShortSide: 540,
    label: 'Econômica (5 FPS)',
  ),
  medium(
    fps: 10,
    quality: 70,
    scale: 0.67,
    bitrateKbps: 2500,
    maxShortSide: 720,
    label: 'Balanceada (10 FPS)',
  ),
  high(
    fps: 15,
    quality: 85,
    scale: 1.0,
    bitrateKbps: 4000,
    maxShortSide: 1080,
    label: 'Alta (15 FPS)',
  ),
  fluid(
    fps: 20,
    quality: 70,
    scale: 1.0,
    bitrateKbps: 3500,
    maxShortSide: 720,
    label: 'Fluido (20 FPS)',
  ),
  smooth30(
    fps: 30,
    quality: 80,
    scale: 1.0,
    bitrateKbps: 4500,
    maxShortSide: 720,
    prefersH264: true,
    label: 'Suave H.264 (30 FPS)',
  ),
  fluid60(
    fps: 60,
    quality: 80,
    scale: 1.0,
    bitrateKbps: 8000,
    maxShortSide: 1080,
    prefersH264: true,
    label: 'Ultra H.264 (60 FPS)',
  );

  final int fps;
  final int quality;
  final double scale;
  final int bitrateKbps;
  final int maxShortSide;
  final bool prefersH264;
  final String label;

  const StreamQualityPreset({
    required this.fps,
    required this.quality,
    required this.scale,
    required this.bitrateKbps,
    required this.maxShortSide,
    this.prefersH264 = false,
    required this.label,
  });

  String get serverProfileName => switch (this) {
    StreamQualityPreset.low => 'Economy',
    StreamQualityPreset.medium => 'Balanced',
    StreamQualityPreset.high => 'Crisp',
    StreamQualityPreset.fluid => 'Crisp',
    StreamQualityPreset.smooth30 => 'Smooth30',
    StreamQualityPreset.fluid60 => 'Fluid60',
  };
}

@immutable
class StreamProfileNegotiation {
  const StreamProfileNegotiation({
    required this.selectedTransport,
    required this.h264Enabled,
    required this.supportedTransports,
    this.h264Endpoint,
    this.fallbackReason,
  });

  final StreamTransport selectedTransport;
  final bool h264Enabled;
  final List<String> supportedTransports;
  final String? h264Endpoint;
  final String? fallbackReason;

  factory StreamProfileNegotiation.fromJson(Map<String, dynamic> json) {
    final transportStr =
        (json['selectedTransport'] ?? json['SelectedTransport'] ?? 'mjpeg')
            .toString()
            .toLowerCase();
    final h264Enabled =
        (json['h264Enabled'] ?? json['H264Enabled']) == true ||
        transportStr == 'ws-h264';
    final rawTransports =
        json['supportedTransports'] ?? json['SupportedTransports'];
    final transports = rawTransports is List
        ? rawTransports.map((e) => e.toString()).toList(growable: false)
        : <String>[if (h264Enabled) 'ws-h264', 'mjpeg'];
    final endpoint = (json['h264Endpoint'] ?? json['H264Endpoint'])?.toString();
    final reason = (json['fallbackReason'] ?? json['FallbackReason'])
        ?.toString();
    return StreamProfileNegotiation(
      selectedTransport: transportStr == 'ws-h264'
          ? StreamTransport.wsH264
          : StreamTransport.mjpeg,
      h264Enabled: h264Enabled,
      supportedTransports: transports,
      h264Endpoint: endpoint,
      fallbackReason: reason,
    );
  }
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
    this.activeTransport = StreamTransport.mjpeg,
    this.preferH264 = true,
    this.bitrateKbps = 2500,
    this.sessionStateMessage,
    this.showCursor = true,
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
  final StreamTransport activeTransport;
  final bool preferH264;
  final int bitrateKbps;
  final String? sessionStateMessage;
  final bool showCursor;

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
        other.activeTransport == activeTransport &&
        other.preferH264 == preferH264 &&
        other.bitrateKbps == bitrateKbps &&
        other.sessionStateMessage == sessionStateMessage &&
        other.showCursor == showCursor &&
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
    activeTransport,
    preferH264,
    bitrateKbps,
    sessionStateMessage,
    showCursor,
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
  const DesktopStreamFrame({
    this.previewImage,
    this.rawBytes,
    this.textureId,
    this.videoWidth,
    this.videoHeight,
    this.sessionStateMessage,
  });

  final ui.Image? previewImage;
  final Uint8List? rawBytes;
  final int? textureId;
  final int? videoWidth;
  final int? videoHeight;
  final String? sessionStateMessage;

  bool get hasFrame =>
      textureId != null || previewImage != null || rawBytes != null;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is DesktopStreamFrame &&
        identical(other.previewImage, previewImage) &&
        identical(other.rawBytes, rawBytes) &&
        other.textureId == textureId &&
        other.videoWidth == videoWidth &&
        other.videoHeight == videoHeight &&
        other.sessionStateMessage == sessionStateMessage;
  }

  @override
  int get hashCode => Object.hash(
    previewImage,
    rawBytes,
    textureId,
    videoWidth,
    videoHeight,
    sessionStateMessage,
  );
}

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
       _frameDecoderForTesting = frameDecoderForTesting,
       _audioSupportedForTesting = audioSupportedForTesting,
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
       );

  final bool decodePreview;
  final Future<ui.Image> Function(Uint8List bytes)? _frameDecoderForTesting;
  final bool? _audioSupportedForTesting;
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
  final ValueNotifier<double> _aspectRatioNotifier = ValueNotifier<double>(
    16.0 / 9.0,
  );

  ui.Image? get previewImage => _previewImage;
  int get renderedFps => _renderedFps;
  DesktopStreamStats get stats => _statsNotifier.value;
  DesktopStreamControlState get controlState => _controlStateNotifier.value;
  bool get hasFrame => _frameNotifier.value.hasFrame;

  ValueListenable<ui.Image?> get previewImageListenable =>
      _previewImageNotifier;
  ValueListenable<DesktopStreamFrame> get frameListenable => _frameNotifier;
  ValueListenable<int> get fpsListenable => _fpsNotifier;
  ValueListenable<DesktopStreamStats> get statsListenable => _statsNotifier;
  ValueListenable<DesktopStreamControlState> get controlStateListenable =>
      _controlStateNotifier;
  ValueListenable<double> get aspectRatioListenable => _aspectRatioNotifier;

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
  static const _videoChannel = MethodChannel('command/pc_video_stream');
  bool _videoChannelHandlerRegistered = false;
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
  Timer? _h264ProbeTimer;
  Completer<bool>? _h264ProbeCompleter;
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
  Uint8List? _latestFrame;
  String? _errorMessage;
  int _fps = 0;
  StreamQualityPreset _preset;
  double _aspectRatio = 16.0 / 9.0;
  String? _displayId;
  List<DisplayInfo> _displays = const [];
  bool _showCursor = true;

  bool get supportsPcAudio => isAudioSupported;
  bool get isPlaying => _isPlaying;
  bool get audioEnabled => _audioEnabled;
  PcAudioStreamState get audioState => _audioState;
  String? get audioErrorMessage => _audioErrorMessage;
  bool get isAudioSupported =>
      _audioSupportedForTesting ??
      (!kIsWeb && defaultTargetPlatform == TargetPlatform.android);
  bool get preferH264 => _preferH264;
  StreamTransport get activeTransport => _activeTransport;
  bool get isH264Active =>
      _isPlaying && _activeTransport == StreamTransport.wsH264;
  StreamProfileNegotiation? get lastNegotiation => _lastNegotiation;
  int get targetBitrateKbps => _targetBitrateKbps;
  int? get textureId => _textureId;
  String? get sessionStateMessage => _sessionStateMessage;
  bool get isCapturingSnapshot => _isCapturingSnapshot;
  bool get isRecording => _isRecording;
  Duration get recordingDuration => _recordingDuration;
  String? get recordingErrorMessage => _recordingErrorMessage;
  bool get canRecord =>
      isH264Active &&
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.android;
  Uint8List? get latestFrame => _latestFrame;
  String? get errorMessage => _errorMessage;
  int get fps => _fps;
  StreamQualityPreset get preset => _preset;
  double get aspectRatio => _aspectRatio;
  String? get displayId => _displayId;
  List<DisplayInfo> get displays => _displays;
  bool get showCursor => _showCursor;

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

  void setPreferH264(bool enabled) {
    if (_preferH264 == enabled) return;
    _preferH264 = enabled;
    notifyListeners();
  }

  void setBitrateKbps(int bitrateKbps) {
    final clamped = bitrateKbps.clamp(500, 25000);
    if (_targetBitrateKbps == clamped) return;
    _targetBitrateKbps = clamped;
    if (isH264Active) {
      unawaited(reconfigureActiveH264(bitrateKbps: clamped));
    }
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

  void setShowCursor(bool enabled) {
    if (_showCursor == enabled) return;
    _showCursor = enabled;
    if (isH264Active) {
      unawaited(reconfigureActiveH264(showCursor: enabled));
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

  static String buildAudioWebSocketUrl(String baseUrl) {
    final cleanBase = baseUrl.replaceAll(RegExp(r'/+$'), '');
    final wsBase = cleanBase
        .replaceFirst(RegExp(r'^https://', caseSensitive: false), 'wss://')
        .replaceFirst(RegExp(r'^http://', caseSensitive: false), 'ws://');
    return '$wsBase/api/stream/audio';
  }

  static String buildH264WebSocketUrl(
    String baseUrl, {
    required int fps,
    required int bitrateKbps,
    required int maxShortSide,
    String? displayId,
    bool showCursor = true,
    String endpointPath = '/api/v1/stream/h264',
  }) {
    final cleanBase = baseUrl.replaceAll(RegExp(r'/+$'), '');
    final wsBase = cleanBase
        .replaceFirst(RegExp(r'^https://', caseSensitive: false), 'wss://')
        .replaceFirst(RegExp(r'^http://', caseSensitive: false), 'ws://');
    final normalizedPath = endpointPath.startsWith('/')
        ? endpointPath
        : '/$endpointPath';
    final displayQuery = (displayId != null && displayId.isNotEmpty)
        ? '&displayId=${Uri.encodeQueryComponent(displayId)}'
        : '';
    return '$wsBase$normalizedPath?fps=$fps&bitrateKbps=$bitrateKbps&maxShortSide=$maxShortSide$displayQuery&showCursor=$showCursor';
  }

  Future<bool> reconfigureActiveH264({
    int? fps,
    int? bitrateKbps,
    int? maxShortSide,
    String? displayId,
    bool? showCursor,
  }) async {
    if (!isH264Active) return false;
    try {
      final result = await _videoChannel.invokeMethod<bool>('reconfigure', {
        if (fps != null) 'fps': fps,
        if (bitrateKbps != null) 'bitrateKbps': bitrateKbps,
        if (maxShortSide != null) 'maxShortSide': maxShortSide,
        if (displayId != null) 'displayId': displayId,
        if (showCursor != null) 'showCursor': showCursor,
      });
      return result ?? false;
    } on MissingPluginException {
      return false;
    } catch (_) {
      return false;
    }
  }

  void _cancelH264Probe() {
    _h264ProbeTimer?.cancel();
    _h264ProbeTimer = null;
    final completer = _h264ProbeCompleter;
    _h264ProbeCompleter = null;
    if (completer != null && !completer.isCompleted) {
      completer.complete(false);
    }
  }

  Future<bool> _isNativeH264Supported() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return false;
    }
    _cancelH264Probe();
    final completer = Completer<bool>();
    _h264ProbeCompleter = completer;
    final timer = Timer(const Duration(milliseconds: 150), () {
      if (identical(_h264ProbeCompleter, completer)) {
        _h264ProbeTimer = null;
        _h264ProbeCompleter = null;
      }
      if (!completer.isCompleted) {
        completer.complete(false);
      }
    });
    _h264ProbeTimer = timer;

    unawaited(
      _videoChannel
          .invokeMethod<bool>('isHardwareH264Supported')
          .then<void>(
            (supported) {
              timer.cancel();
              if (identical(_h264ProbeCompleter, completer)) {
                _h264ProbeTimer = null;
                _h264ProbeCompleter = null;
              }
              if (!completer.isCompleted) {
                completer.complete(supported ?? false);
              }
            },
            onError: (Object _, StackTrace _) {
              timer.cancel();
              if (identical(_h264ProbeCompleter, completer)) {
                _h264ProbeTimer = null;
                _h264ProbeCompleter = null;
              }
              if (!completer.isCompleted) {
                completer.complete(false);
              }
            },
          ),
    );
    return completer.future;
  }

  Future<StreamProfileNegotiation?> _negotiateProfiles({
    required http.Client client,
    required String cleanBase,
    String? apiKey,
    String? bearerToken,
  }) async {
    try {
      final uri = Uri.parse(
        '$cleanBase/api/v1/stream/profiles?profile=${_preset.serverProfileName}&preferH264=$_preferH264',
      );
      final headers = <String, String>{'Accept': 'application/json'};
      if (bearerToken != null && bearerToken.isNotEmpty) {
        headers['Authorization'] = 'Bearer $bearerToken';
      } else if (apiKey != null && apiKey.isNotEmpty) {
        headers['X-API-KEY'] = apiKey;
      }
      final response = await client
          .get(uri, headers: headers)
          .timeout(const Duration(seconds: 3));
      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic>) {
          return StreamProfileNegotiation.fromJson(decoded);
        }
      }
    } catch (_) {
      // Fallback safely to MJPEG if profile negotiation fails or host is older.
    }
    return null;
  }

  Future<dynamic> _handleVideoChannelCallback(MethodCall call) async {
    if (_isDisposed) return null;
    switch (call.method) {
      case 'onVideoConfig':
        final args = call.arguments as Map?;
        if (args != null) {
          final width = (args['width'] as num?)?.toInt();
          final height = (args['height'] as num?)?.toInt();
          if (width != null && height != null && width > 0 && height > 0) {
            _videoWidth = width;
            _videoHeight = height;
            _frameWidth = width;
            _frameHeight = height;
            _aspectRatio = width / height;
            _publishFrame(
              textureId: _textureId,
              videoWidth: _videoWidth,
              videoHeight: _videoHeight,
              sessionStateMessage: _sessionStateMessage,
            );
            _publishStats(width: width, height: height, transport: 'H.264');
            notifyListeners();
          }
        }
        return null;
      case 'onVideoStats':
        final args = call.arguments as Map?;
        final reportedFps = (args?['fps'] as num?)?.toInt();
        final reportedBitrate = (args?['bitrateKbps'] as num?)?.toInt();
        final reportedInterval = (args?['frameIntervalMs'] as num?)?.toInt();
        if (reportedFps != null) {
          _fps = reportedFps;
          _renderedFps = reportedFps;
          _setFps(reportedFps);
          _publishStats(
            receivedFps: reportedFps,
            renderedFps: reportedFps,
            bitrateKbps: reportedBitrate ?? _targetBitrateKbps,
            frameIntervalMs: reportedInterval,
            transport: 'H.264',
          );
        }
        return null;
      case 'onVideoState':
        final args = call.arguments as Map?;
        final state = args?['state']?.toString() ?? 'Ready';
        final message = args?['message']?.toString() ?? '';
        _sessionStateMessage = state == 'Ready'
            ? null
            : (message.isNotEmpty ? message : state);
        _publishFrame(
          textureId: _textureId,
          videoWidth: _videoWidth,
          videoHeight: _videoHeight,
          sessionStateMessage: _sessionStateMessage,
        );
        notifyListeners();
        return null;
      case 'onVideoAdapt':
        final args = call.arguments as Map?;
        final adaptedBitrate = (args?['bitrateKbps'] as num?)?.toInt();
        if (adaptedBitrate != null && adaptedBitrate > 0) {
          _targetBitrateKbps = adaptedBitrate;
          _publishStats(bitrateKbps: adaptedBitrate, transport: 'H.264');
          notifyListeners();
        }
        return null;
      case 'onVideoError':
        final args = call.arguments as Map?;
        final code = args?['code']?.toString();
        final message = args?['message']?.toString();
        _clearRecordingStateOnly();
        if (code == 'STREAM_BUSY') {
          _errorMessage =
              'Ocupado: outro cliente já está conectado ao streaming.';
          _isPlaying = false;
          _textureId = null;
          _activeTransport = StreamTransport.mjpeg;
          _publishFrame();
          notifyListeners();
        } else if (code == 'H264_ENCODER_UNAVAILABLE' && _lastBaseUrl != null) {
          // Seamless fallback to MJPEG when host reports encoder unavailable.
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
        } else if (_isPlaying) {
          _errorMessage = friendlyPcError(message ?? 'Falha no stream H.264.');
          _isPlaying = false;
          _textureId = null;
          _activeTransport = StreamTransport.mjpeg;
          _publishFrame();
          notifyListeners();
        }
        return null;
      case 'onVideoClosed':
        if (_isPlaying && _activeTransport == StreamTransport.wsH264) {
          _clearRecordingStateOnly();
          _isPlaying = false;
          _textureId = null;
          _publishFrame();
          notifyListeners();
        }
        return null;
      case 'onRecordingError':
        final args = call.arguments is Map ? call.arguments as Map : const {};
        _clearRecordingStateOnly();
        _recordingErrorMessage =
            args['message']?.toString() ?? tr('Falha ao gravar transmissão.');
        notifyListeners();
        return null;
    }
    return null;
  }

  Future<void> _stopVideoNative() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await _videoChannel.invokeMethod('stop');
    } on MissingPluginException {
      // Ignored in tests.
    } catch (_) {}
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
      if (_latestFrame != null && !isH264Active) {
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
      final path = await _videoChannel.invokeMethod<String>('startRecording', {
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
    if (!wasRecording ||
        kIsWeb ||
        defaultTargetPlatform != TargetPlatform.android) {
      return null;
    }
    try {
      final savedPath = await _videoChannel.invokeMethod<String>(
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
    if (isPlaying != null) _isPlaying = isPlaying;
    if (activeTransport != null) _activeTransport = activeTransport;
    if (textureId != null) _textureId = textureId;
    if (videoWidth != null) _videoWidth = videoWidth;
    if (videoHeight != null) _videoHeight = videoHeight;
    if (sessionStateMessage != null) {
      _sessionStateMessage = sessionStateMessage.isEmpty
          ? null
          : sessionStateMessage;
    }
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
    if (aspectRatio == null &&
        _videoWidth != null &&
        _videoHeight != null &&
        _videoHeight! > 0) {
      _aspectRatio = _videoWidth! / _videoHeight!;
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
      rawBytes: _previewImage == null && _textureId == null
          ? _latestFrame
          : null,
      textureId: _textureId,
      videoWidth: _videoWidth,
      videoHeight: _videoHeight,
      sessionStateMessage: _sessionStateMessage,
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

    await _startStream(
      generation: generation,
      baseUrl: baseUrl,
      apiKey: apiKey,
      bearerToken: bearerToken,
      certificatePin: certificatePin,
      clientOverride: clientOverride,
    );
  }

  Future<void> _startStream({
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
    final activeDisplayId = _displayId;

    // Negotiate H.264 over WebSocket when client supports native decoding and H.264 is enabled.
    if (_preferH264 && await _isNativeH264Supported()) {
      if (_isDisposed || generation != _generation) return;
      final negotiation = await _negotiateProfiles(
        client: _httpClient!,
        cleanBase: cleanBase,
        apiKey: apiKey,
        bearerToken: bearerToken,
      );
      if (_isDisposed || generation != _generation) return;
      _lastNegotiation = negotiation;
      if (negotiation != null &&
          negotiation.selectedTransport == StreamTransport.wsH264) {
        final wsUrl = buildH264WebSocketUrl(
          cleanBase,
          fps: _preset.fps,
          bitrateKbps: _targetBitrateKbps,
          maxShortSide: _preset.maxShortSide,
          displayId: activeDisplayId,
          showCursor: _showCursor,
          endpointPath: negotiation.h264Endpoint ?? '/api/v1/stream/h264',
        );
        try {
          if (!_videoChannelHandlerRegistered) {
            _videoChannel.setMethodCallHandler(_handleVideoChannelCallback);
            _videoChannelHandlerRegistered = true;
          }
          final textureId = await _videoChannel.invokeMethod<int>('start', {
            'url': wsUrl,
            'apiKey': apiKey,
            'bearerToken': bearerToken,
            'certificatePin': certificatePin,
            'fps': _preset.fps,
            'bitrateKbps': _targetBitrateKbps,
            'maxShortSide': _preset.maxShortSide,
            if (activeDisplayId != null) 'displayId': activeDisplayId,
          });
          if (_isDisposed || generation != _generation) {
            unawaited(_stopVideoNative());
            return;
          }
          if (textureId != null) {
            _activeTransport = StreamTransport.wsH264;
            _textureId = textureId;
            _videoWidth = null;
            _videoHeight = null;
            _sessionStateMessage = null;
            _httpClient?.close();
            _httpClient = null;
            _publishFrame(textureId: textureId);
            _publishStats(bitrateKbps: _targetBitrateKbps, transport: 'H.264');
            notifyListeners();
            return;
          }
        } on MissingPluginException {
          // Fall back cleanly to MJPEG below.
        } catch (_) {
          // Fall back cleanly to MJPEG if native decoder fails to initialize.
        }
      }
    }

    _activeTransport = StreamTransport.mjpeg;
    final mjpegFps = _preset.fps.clamp(1, 20);
    final sizeLimit =
        (_preset == StreamQualityPreset.fluid || _preset.prefersH264)
        ? '&maxShortSide=${_preset.maxShortSide}'
        : '';
    final displayQuery = (activeDisplayId != null && activeDisplayId.isNotEmpty)
        ? '&displayId=${Uri.encodeQueryComponent(activeDisplayId)}'
        : '';
    final uri = Uri.parse(
      '$cleanBase/api/stream/desktop?fps=$mjpegFps&quality=${_preset.quality}&scale=${_preset.scale}$sizeLimit$displayQuery&showCursor=$_showCursor',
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
    int? videoWidth,
    int? videoHeight,
    String? sessionStateMessage,
  }) {
    if (_isDisposed) return;
    _previewImageNotifier.value = previewImage;
    _frameNotifier.value = DesktopStreamFrame(
      previewImage: previewImage,
      rawBytes: rawBytes,
      textureId: textureId,
      videoWidth: videoWidth,
      videoHeight: videoHeight,
      sessionStateMessage: sessionStateMessage,
    );
  }

  void _setFps(int value) {
    if (_isDisposed) return;
    _fpsNotifier.value = value;
  }

  void _syncControlState() {
    if (_isDisposed) return;
    if (_aspectRatioNotifier.value != _aspectRatio) {
      _aspectRatioNotifier.value = _aspectRatio;
    }
    final current = _controlStateNotifier.value;
    final playing = isPlaying;
    final hasFrame = _frameNotifier.value.hasFrame;
    if (current.isPlaying == playing &&
        current.errorMessage == _errorMessage &&
        current.preset == _preset &&
        current.displayId == _displayId &&
        identical(current.displays, _displays) &&
        current.hasFrame == hasFrame &&
        current.audioEnabled == _audioEnabled &&
        current.audioState == _audioState &&
        current.audioErrorMessage == _audioErrorMessage &&
        current.showCursor == _showCursor) {
      return;
    }
    _controlStateNotifier.value = DesktopStreamControlState(
      isPlaying: playing,
      errorMessage: _errorMessage,
      preset: _preset,
      displayId: _displayId,
      displays: _displays,
      hasFrame: hasFrame,
      audioEnabled: _audioEnabled,
      audioState: _audioState,
      audioErrorMessage: _audioErrorMessage,
      isCapturingSnapshot: _isCapturingSnapshot,
      isRecording: _isRecording,
      recordingDuration: _recordingDuration,
      recordingErrorMessage: _recordingErrorMessage,
      activeTransport: _activeTransport,
      preferH264: _preferH264,
      bitrateKbps: _targetBitrateKbps,
      sessionStateMessage: _sessionStateMessage,
      showCursor: _showCursor,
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
    _cancelH264Probe();
    _clearRecordingStateOnly();
    final wasH264 =
        _activeTransport == StreamTransport.wsH264 || _textureId != null;
    _activeTransport = StreamTransport.mjpeg;
    _textureId = null;
    _videoWidth = null;
    _videoHeight = null;
    _sessionStateMessage = null;
    final wasAudioActive =
        _audioEnabled || _audioState != PcAudioStreamState.idle;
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
    if (wasH264) {
      unawaited(_stopVideoNative());
    }
    if (wasAudioActive) {
      unawaited(_stopAudioNative());
    }
    notifyListeners();
    await cancelling;
  }

  @override
  void dispose() {
    _isDisposed = true;
    if (_videoChannelHandlerRegistered) {
      _videoChannel.setMethodCallHandler(null);
      _videoChannelHandlerRegistered = false;
    }
    if (identical(_activeAudioController, this)) {
      _activeAudioController = null;
      _audioChannelHandlerRegistered = false;
      try {
        _audioChannel.setMethodCallHandler(null);
      } catch (_) {}
    }
    unawaited(stop());
    _previewImageNotifier.dispose();
    _frameNotifier.dispose();
    _fpsNotifier.dispose();
    _statsNotifier.dispose();
    _controlStateNotifier.dispose();
    _aspectRatioNotifier.dispose();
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
