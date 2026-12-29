import 'dart:async';
import 'dart:ui' as ui;

import 'package:command/core/command_client/command_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:http/http.dart' as http;

import '../home/friendly_pc_error.dart';
import 'desktop_stream_models.dart';
import 'mjpeg_frame_buffer.dart';
import 'screen_coordinate_mapper.dart';

/// Manages the HTTP MJPEG transport, 64 KiB chunked frame extraction via
/// [MjpegFrameBuffer], and single-slot latest-frame decoding into [ui.Image].
class MjpegStreamTransport {
  MjpegStreamTransport({
    required this.decodePreview,
    required this.isGenerationActive,
    required this.onRawFrame,
    required this.onRawChunkComplete,
    required this.onDecodedImage,
    required this.onError,
    required this.onDone,
    Future<ui.Image> Function(Uint8List bytes)? frameDecoderForTesting,
  }) : _frameDecoderForTesting = frameDecoderForTesting;

  static const int maxFrameBytes = 16 * 1024 * 1024;

  final bool decodePreview;
  final bool Function(int generation) isGenerationActive;
  final void Function(
    Uint8List frameBytes, {
    int? width,
    int? height,
    double? aspectRatio,
  })
  onRawFrame;
  final void Function(Uint8List latestFrame) onRawChunkComplete;
  final void Function(ui.Image decodedImage) onDecodedImage;
  final void Function(String errorMessage) onError;
  final VoidCallback onDone;
  final Future<ui.Image> Function(Uint8List bytes)? _frameDecoderForTesting;

  http.Client? _httpClient;
  StreamSubscription<List<int>>? _subscription;
  Uint8List? _latestFrame;
  ui.Image? _previewImage;
  bool _decoding = false;
  bool _isDisposed = false;

  Uint8List? get latestFrame => _latestFrame;
  ui.Image? get previewImage => _previewImage;

  http.Client createHttpClient({
    required String baseUrl,
    String? certificatePin,
    http.Client? clientOverride,
  }) {
    final pinnedConfig = !kIsWeb
        ? PinnedTlsConfig.tryFromBaseUrl(baseUrl, certificatePin)
        : null;
    final client =
        clientOverride ??
        (pinnedConfig != null
            ? createPinnedHttpClient(pinnedConfig)
            : http.Client());
    _httpClient = client;
    return client;
  }

  void closeHttpClientOnly() {
    _httpClient?.close();
    _httpClient = null;
  }

  Future<void> start({
    required int generation,
    required http.Client client,
    required String cleanBase,
    required StreamQualityPreset preset,
    String? displayId,
    String? apiKey,
    String? bearerToken,
  }) async {
    _httpClient = client;
    final mjpegFps = preset.fps.clamp(1, 20);
    final sizeLimit =
        (preset == StreamQualityPreset.fluid || preset.prefersH264)
        ? '&maxShortSide=${preset.maxShortSide}'
        : '';
    final displayQuery = (displayId != null && displayId.isNotEmpty)
        ? '&displayId=${Uri.encodeQueryComponent(displayId)}'
        : '';
    final uri = Uri.parse(
      '$cleanBase/api/stream/desktop?fps=$mjpegFps&quality=${preset.quality}&scale=${preset.scale}$sizeLimit$displayQuery',
    );

    try {
      final request = http.Request('GET', uri);
      if (bearerToken != null && bearerToken.isNotEmpty) {
        request.headers['Authorization'] = 'Bearer $bearerToken';
      } else if (apiKey != null && apiKey.isNotEmpty) {
        request.headers['X-API-KEY'] = apiKey;
      }
      request.headers['Accept'] = 'multipart/x-mixed-replace';

      final response = await client.send(request);
      if (_isDisposed || !isGenerationActive(generation)) {
        unawaited(response.stream.listen(null).cancel());
        return;
      }

      if (response.statusCode == 409) {
        onError('Ocupado: outro cliente já está conectado ao streaming.');
        return;
      }

      if (response.statusCode != 200) {
        onError('Falha ao iniciar streaming (HTTP ${response.statusCode}).');
        return;
      }

      final buffer = MjpegFrameBuffer(maxFrameBytes: maxFrameBytes);
      _subscription = response.stream.listen(
        (chunk) {
          if (!isGenerationActive(generation)) return;
          var changed = false;
          for (var offset = 0; offset < chunk.length; offset += 65536) {
            final end = (offset + 65536).clamp(0, chunk.length);
            buffer.appendRange(chunk, offset, end);
            if (_extractFrames(buffer)) changed = true;
          }
          if (changed) {
            if (decodePreview) {
              unawaited(_decodeLatest(generation));
            } else if (_latestFrame != null) {
              onRawChunkComplete(_latestFrame!);
            }
          }
        },
        onError: (e) {
          if (isGenerationActive(generation)) {
            onError(friendlyPcError(e));
          }
        },
        onDone: () {
          if (isGenerationActive(generation)) {
            onDone();
          }
        },
        cancelOnError: true,
      );
    } catch (e) {
      if (!isGenerationActive(generation)) return;
      onError(friendlyPcError(e));
    }
  }

  bool _extractFrames(MjpegFrameBuffer buffer) {
    var changed = false;
    buffer.extractFrames((frameBytes) {
      _latestFrame = frameBytes;
      int? width;
      int? height;
      double? aspectRatio;
      if (!decodePreview) {
        final dims = ScreenCoordinateMapper.extractJpegDimensions(frameBytes);
        if (dims != null && dims.aspectRatio > 0) {
          width = dims.width;
          height = dims.height;
          aspectRatio = dims.aspectRatio;
        }
      }
      onRawFrame(
        frameBytes,
        width: width,
        height: height,
        aspectRatio: aspectRatio,
      );
      changed = true;
    });
    return changed;
  }

  Future<void> _decodeLatest(int generation) async {
    final bytes = _latestFrame;
    if (_decoding || bytes == null || _isDisposed) return;
    _decoding = true;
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
      if (!isGenerationActive(generation) || _isDisposed) {
        decodedImage.dispose();
        return;
      }

      replacePreview(decodedImage);
      onDecodedImage(decodedImage);
    } on Exception {
      // A malformed JPEG must not stop the stream or displace the last good frame.
    } finally {
      _decoding = false;
      // Keep one active decode and use only the newest waiting frame.
      if (_latestFrame != bytes && !_isDisposed) {
        unawaited(_decodeLatest(generation));
      }
    }
  }

  ({int? width, int? height, double? aspectRatio}) applyTestingFrame({
    Uint8List? frame,
    ui.Image? previewImage,
  }) {
    int? width;
    int? height;
    double? aspectRatio;
    if (frame != null) {
      _latestFrame = frame;
      final dims = ScreenCoordinateMapper.extractJpegDimensions(frame);
      if (dims != null && dims.aspectRatio > 0) {
        width = dims.width;
        height = dims.height;
        aspectRatio = dims.aspectRatio;
      }
    }
    if (previewImage != null) {
      replacePreview(previewImage);
      width = previewImage.width;
      height = previewImage.height;
      if (previewImage.height > 0) {
        aspectRatio = previewImage.width / previewImage.height;
      }
    }
    return (width: width, height: height, aspectRatio: aspectRatio);
  }

  Future<Uint8List?> captureSnapshot({
    CommandClient? client,
    required bool isH264Active,
    String? displayId,
  }) async {
    if (_latestFrame != null && !isH264Active) {
      return Uint8List.fromList(_latestFrame!);
    }
    if (client != null) {
      final info = await client.screenshots.captureScreenshot(
        requestId: 'snap_${DateTime.now().microsecondsSinceEpoch}',
        displayId: displayId,
      );
      return await client.screenshots.getScreenshotBytes(info.id);
    }
    return _latestFrame != null ? Uint8List.fromList(_latestFrame!) : null;
  }

  void setLatestFrameForTesting(Uint8List frame) {
    _latestFrame = frame;
  }

  void replacePreview(ui.Image? image) {
    final old = _previewImage;
    _previewImage = image;
    if (old != null) {
      SchedulerBinding.instance.addPostFrameCallback((_) => old.dispose());
      SchedulerBinding.instance.ensureVisualUpdate();
    }
  }

  Future<void>? stop() {
    _latestFrame = null;
    replacePreview(null);
    final subscription = _subscription;
    final client = _httpClient;
    _subscription = null;
    _httpClient = null;
    final cancelling = subscription?.cancel();
    client?.close();
    return cancelling;
  }

  void dispose() {
    _isDisposed = true;
  }
}
