import 'dart:async';
import 'dart:convert';

import 'package:command/core/i18n/i18n.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../home/friendly_pc_error.dart';
import 'desktop_stream_models.dart';

/// Manages the native `command/pc_video_stream` MethodChannel lifecycle,
/// H.264 capability probing, profile negotiation, live reconfiguration, and
/// Android MediaMuxer MP4 recording state.
class H264VideoStreamBridge {
  H264VideoStreamBridge({
    required this.onVideoConfig,
    required this.onVideoStats,
    required this.onVideoState,
    required this.onVideoAdapt,
    required this.onVideoError,
    required this.onVideoClosed,
    required this.onRecordingStateChanged,
    MethodChannel? channel,
    Duration probeTimeout = const Duration(milliseconds: 150),
  }) : _channel = channel ?? _defaultChannel,
       _probeTimeout = probeTimeout;

  static const MethodChannel _defaultChannel = MethodChannel(
    'command/pc_video_stream',
  );

  final MethodChannel _channel;
  final Duration _probeTimeout;

  final void Function(int width, int height) onVideoConfig;
  final void Function({
    required int fps,
    int? bitrateKbps,
    int? frameIntervalMs,
  })
  onVideoStats;
  final void Function(String? sessionStateMessage) onVideoState;
  final void Function(int adaptedBitrateKbps) onVideoAdapt;
  final void Function({String? code, String? message}) onVideoError;
  final VoidCallback onVideoClosed;
  final VoidCallback onRecordingStateChanged;

  bool _handlerRegistered = false;
  bool _isDisposed = false;
  Timer? _probeTimer;
  Completer<bool>? _probeCompleter;

  bool _isRecording = false;
  Duration _recordingDuration = Duration.zero;
  String? _recordingErrorMessage;
  String? _recordingFilePath;
  Timer? _recordingTimer;
  Stopwatch? _recordingStopwatch;

  bool get isRecording => _isRecording;
  Duration get recordingDuration => _recordingDuration;
  String? get recordingErrorMessage => _recordingErrorMessage;

  static bool get isAndroidPlatform =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static String buildWebSocketUrl(
    String baseUrl, {
    required int fps,
    required int bitrateKbps,
    required int maxShortSide,
    String? displayId,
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
    return '$wsBase$normalizedPath?fps=$fps&bitrateKbps=$bitrateKbps&maxShortSide=$maxShortSide$displayQuery';
  }

  void cancelProbe() {
    _probeTimer?.cancel();
    _probeTimer = null;
    final completer = _probeCompleter;
    _probeCompleter = null;
    if (completer != null && !completer.isCompleted) {
      completer.complete(false);
    }
  }

  Future<bool> isNativeH264Supported({bool? platformOverride}) async {
    if (!(platformOverride ?? isAndroidPlatform)) {
      return false;
    }
    cancelProbe();
    final completer = Completer<bool>();
    _probeCompleter = completer;
    final timer = Timer(_probeTimeout, () {
      if (identical(_probeCompleter, completer)) {
        _probeTimer = null;
        _probeCompleter = null;
      }
      if (!completer.isCompleted) {
        completer.complete(false);
      }
    });
    _probeTimer = timer;

    unawaited(
      _channel
          .invokeMethod<bool>('isHardwareH264Supported')
          .then<void>(
            (supported) {
              timer.cancel();
              if (identical(_probeCompleter, completer)) {
                _probeTimer = null;
                _probeCompleter = null;
              }
              if (!completer.isCompleted) {
                completer.complete(supported ?? false);
              }
            },
            onError: (Object _, StackTrace _) {
              timer.cancel();
              if (identical(_probeCompleter, completer)) {
                _probeTimer = null;
                _probeCompleter = null;
              }
              if (!completer.isCompleted) {
                completer.complete(false);
              }
            },
          ),
    );
    return completer.future;
  }

  Future<StreamProfileNegotiation?> negotiateProfiles({
    required http.Client client,
    required String cleanBase,
    required StreamQualityPreset preset,
    required bool preferH264,
    String? apiKey,
    String? bearerToken,
  }) async {
    try {
      final uri = Uri.parse(
        '$cleanBase/api/v1/stream/profiles?profile=${preset.serverProfileName}&preferH264=$preferH264',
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

  Future<({StreamProfileNegotiation? negotiation, int? textureId})>
  tryNegotiateAndStart({
    required http.Client client,
    required String cleanBase,
    required StreamQualityPreset preset,
    required bool preferH264,
    required int bitrateKbps,
    required bool Function() isActive,
    String? displayId,
    String? apiKey,
    String? bearerToken,
    String? certificatePin,
  }) async {
    if (!preferH264 || !await isNativeH264Supported() || !isActive()) {
      return (negotiation: null, textureId: null);
    }
    final negotiation = await negotiateProfiles(
      client: client,
      cleanBase: cleanBase,
      preset: preset,
      preferH264: preferH264,
      apiKey: apiKey,
      bearerToken: bearerToken,
    );
    if (!isActive() ||
        negotiation == null ||
        negotiation.selectedTransport != StreamTransport.wsH264) {
      return (negotiation: negotiation, textureId: null);
    }
    final wsUrl = buildWebSocketUrl(
      cleanBase,
      fps: preset.fps,
      bitrateKbps: bitrateKbps,
      maxShortSide: preset.maxShortSide,
      displayId: displayId,
      endpointPath: negotiation.h264Endpoint ?? '/api/v1/stream/h264',
    );
    final textureId = await startNative(
      wsUrl: wsUrl,
      fps: preset.fps,
      bitrateKbps: bitrateKbps,
      maxShortSide: preset.maxShortSide,
      apiKey: apiKey,
      bearerToken: bearerToken,
      certificatePin: certificatePin,
      displayId: displayId,
    );
    if (!isActive()) {
      unawaited(stopNative());
      return (negotiation: negotiation, textureId: null);
    }
    return (negotiation: negotiation, textureId: textureId);
  }

  Future<int?> startNative({
    required String wsUrl,
    required int fps,
    required int bitrateKbps,
    required int maxShortSide,
    String? apiKey,
    String? bearerToken,
    String? certificatePin,
    String? displayId,
  }) async {
    try {
      if (!_handlerRegistered) {
        _channel.setMethodCallHandler(handleMethodCall);
        _handlerRegistered = true;
      }
      return await _channel.invokeMethod<int>('start', {
        'url': wsUrl,
        'apiKey': apiKey,
        'bearerToken': bearerToken,
        'certificatePin': certificatePin,
        'fps': fps,
        'bitrateKbps': bitrateKbps,
        'maxShortSide': maxShortSide,
        if (displayId != null) 'displayId': displayId,
      });
    } on MissingPluginException {
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<bool> reconfigure({
    int? fps,
    int? bitrateKbps,
    int? maxShortSide,
    String? displayId,
  }) async {
    try {
      final result = await _channel.invokeMethod<bool>('reconfigure', {
        if (fps != null) 'fps': fps,
        if (bitrateKbps != null) 'bitrateKbps': bitrateKbps,
        if (maxShortSide != null) 'maxShortSide': maxShortSide,
        if (displayId != null) 'displayId': displayId,
      });
      return result ?? false;
    } on MissingPluginException {
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<void> stopNative() async {
    if (!isAndroidPlatform) return;
    try {
      await _channel.invokeMethod('stop');
    } on MissingPluginException {
      // Ignored in tests.
    } catch (_) {}
  }

  Future<String?> startRecording({
    required String outputPath,
    required bool canRecord,
  }) async {
    if (_isDisposed) return null;
    if (!canRecord) {
      _recordingErrorMessage = tr(
        'Gravação disponível apenas durante transmissão H.264.',
      );
      onRecordingStateChanged();
      return null;
    }
    if (_isRecording) {
      return _recordingFilePath;
    }
    _recordingErrorMessage = null;
    try {
      final path = await _channel.invokeMethod<String>('startRecording', {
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
        onRecordingStateChanged();
      });
      onRecordingStateChanged();
      return _recordingFilePath;
    } on MissingPluginException {
      _recordingErrorMessage = tr('Gravação não suportada neste dispositivo.');
      onRecordingStateChanged();
      return null;
    } catch (e) {
      _recordingErrorMessage = friendlyPcError(e);
      onRecordingStateChanged();
      return null;
    }
  }

  Future<String?> stopRecording() async {
    final wasRecording = _isRecording;
    final fallbackPath = _recordingFilePath;
    clearRecordingStateOnly();
    onRecordingStateChanged();
    if (!wasRecording || !isAndroidPlatform) {
      return null;
    }
    try {
      final savedPath = await _channel.invokeMethod<String>('stopRecording');
      return savedPath ?? fallbackPath;
    } on MissingPluginException {
      return null;
    } catch (_) {
      return null;
    }
  }

  void clearRecordingStateOnly() {
    _recordingTimer?.cancel();
    _recordingTimer = null;
    _recordingStopwatch?.stop();
    _recordingStopwatch = null;
    _isRecording = false;
    _recordingDuration = Duration.zero;
    _recordingFilePath = null;
  }

  @visibleForTesting
  Future<dynamic> handleMethodCall(MethodCall call) async {
    if (_isDisposed) return null;
    switch (call.method) {
      case 'onVideoConfig':
        final args = call.arguments as Map?;
        if (args != null) {
          final width = (args['width'] as num?)?.toInt();
          final height = (args['height'] as num?)?.toInt();
          if (width != null && height != null && width > 0 && height > 0) {
            onVideoConfig(width, height);
          }
        }
        return null;
      case 'onVideoStats':
        final args = call.arguments as Map?;
        final reportedFps = (args?['fps'] as num?)?.toInt();
        final reportedBitrate = (args?['bitrateKbps'] as num?)?.toInt();
        final reportedInterval = (args?['frameIntervalMs'] as num?)?.toInt();
        if (reportedFps != null) {
          onVideoStats(
            fps: reportedFps,
            bitrateKbps: reportedBitrate,
            frameIntervalMs: reportedInterval,
          );
        }
        return null;
      case 'onVideoState':
        final args = call.arguments as Map?;
        final state = args?['state']?.toString() ?? 'Ready';
        final message = args?['message']?.toString() ?? '';
        final sessionMsg = state == 'Ready'
            ? null
            : (message.isNotEmpty ? message : state);
        onVideoState(sessionMsg);
        return null;
      case 'onVideoAdapt':
        final args = call.arguments as Map?;
        final adaptedBitrate = (args?['bitrateKbps'] as num?)?.toInt();
        if (adaptedBitrate != null && adaptedBitrate > 0) {
          onVideoAdapt(adaptedBitrate);
        }
        return null;
      case 'onVideoError':
        final args = call.arguments as Map?;
        final code = args?['code']?.toString();
        final message = args?['message']?.toString();
        clearRecordingStateOnly();
        onVideoError(code: code, message: message);
        return null;
      case 'onVideoClosed':
        onVideoClosed();
        return null;
      case 'onRecordingError':
        final args = call.arguments is Map ? call.arguments as Map : const {};
        clearRecordingStateOnly();
        _recordingErrorMessage =
            args['message']?.toString() ?? tr('Falha ao gravar transmissão.');
        onRecordingStateChanged();
        return null;
    }
    return null;
  }

  void dispose() {
    _isDisposed = true;
    cancelProbe();
    clearRecordingStateOnly();
    if (_handlerRegistered) {
      _channel.setMethodCallHandler(null);
      _handlerRegistered = false;
    }
  }
}
