import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import 'desktop_stream_models.dart';

/// Rolling 1-second FPS, bitrate, frame-interval, resolution, and aspect-ratio
/// telemetry for a desktop stream session.
class DesktopStreamTelemetry {
  DesktopStreamTelemetry({int Function()? nowMs})
    : _nowMs = nowMs ?? _defaultClock();

  static int Function() _defaultClock() {
    final stopwatch = Stopwatch()..start();
    return () => stopwatch.elapsedMilliseconds;
  }

  final int Function() _nowMs;
  final List<int> _receivedTimesMs = [];
  final List<int> _renderedTimesMs = [];
  final List<({int timeMs, int bytes})> _receivedByteSamples = [];

  int? _lastFrameTimeMs;
  int _lastFrameIntervalMs = 0;
  int _frameWidth = 0;
  int _frameHeight = 0;
  int _fps = 0;
  int _renderedFps = 0;
  double _aspectRatio = 16.0 / 9.0;
  ui.Image? _lastRenderedImage;
  bool _isDisposed = false;

  final ValueNotifier<ui.Image?> _previewImageNotifier =
      ValueNotifier<ui.Image?>(null);
  final ValueNotifier<DesktopStreamFrame> _frameNotifier =
      ValueNotifier<DesktopStreamFrame>(const DesktopStreamFrame());
  final ValueNotifier<int> _fpsNotifier = ValueNotifier<int>(0);
  final ValueNotifier<DesktopStreamStats> _statsNotifier =
      ValueNotifier<DesktopStreamStats>(const DesktopStreamStats());
  final ValueNotifier<double> _aspectRatioNotifier = ValueNotifier<double>(
    16.0 / 9.0,
  );

  int get fps => _fps;
  int get renderedFps => _renderedFps;
  int get frameWidth => _frameWidth;
  int get frameHeight => _frameHeight;
  double get aspectRatio => _aspectRatio;
  bool get hasFrame => _frameNotifier.value.hasFrame;
  DesktopStreamStats get stats => _statsNotifier.value;

  ValueListenable<ui.Image?> get previewImageListenable =>
      _previewImageNotifier;
  ValueListenable<DesktopStreamFrame> get frameListenable => _frameNotifier;
  ValueListenable<int> get fpsListenable => _fpsNotifier;
  ValueListenable<DesktopStreamStats> get statsListenable => _statsNotifier;
  ValueListenable<double> get aspectRatioListenable => _aspectRatioNotifier;

  void publishFrame({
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

  int recordBitrateKbps(int frameBytes) {
    final now = _nowMs();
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

  int _recordWindowSample(List<int> samples) {
    final now = _nowMs();
    samples.add(now);
    final cutoff = now - 1000;
    while (samples.isNotEmpty && samples.first <= cutoff) {
      samples.removeAt(0);
    }
    return samples.length;
  }

  void recordMjpegFrame({
    required int frameBytes,
    required bool decodePreview,
    int? width,
    int? height,
    double? aspectRatio,
  }) {
    final bitrateKbps = recordBitrateKbps(frameBytes);
    if (width != null &&
        height != null &&
        aspectRatio != null &&
        aspectRatio > 0) {
      _frameWidth = width;
      _frameHeight = height;
      _aspectRatio = aspectRatio;
    }
    _fps = _recordWindowSample(_receivedTimesMs);
    publishStats(
      width: _frameWidth,
      height: _frameHeight,
      bitrateKbps: bitrateKbps,
      receivedFps: _fps,
      renderedFps: decodePreview ? _renderedFps : _fps,
      frameIntervalMs: _lastFrameIntervalMs,
      transport: 'MJPEG',
    );
  }

  void recordDecodedFrameDimensions(int width, int height) {
    _frameWidth = width;
    _frameHeight = height;
    if (height > 0) {
      _aspectRatio = width / height;
    }
    setFps(_fps);
    publishStats(
      width: _frameWidth,
      height: _frameHeight,
      receivedFps: _fps,
      renderedFps: _renderedFps,
    );
  }

  void recordH264Config(int width, int height) {
    _frameWidth = width;
    _frameHeight = height;
    if (height > 0) {
      _aspectRatio = width / height;
    }
    publishStats(width: width, height: height, transport: 'H.264');
  }

  void recordH264Stats({
    required int reportedFps,
    required int bitrateKbps,
    int? frameIntervalMs,
  }) {
    _fps = reportedFps;
    _renderedFps = reportedFps;
    setFps(reportedFps);
    publishStats(
      receivedFps: reportedFps,
      renderedFps: reportedFps,
      bitrateKbps: bitrateKbps,
      frameIntervalMs: frameIntervalMs,
      transport: 'H.264',
    );
  }

  void markRendered(ui.Image image, ui.Image? currentPreview) {
    if (_isDisposed || currentPreview != image || _lastRenderedImage == image) {
      return;
    }
    _lastRenderedImage = image;
    _renderedFps = _recordWindowSample(_renderedTimesMs);
    publishStats(renderedFps: _renderedFps);
  }

  void setFps(int value) {
    if (_isDisposed) return;
    _fpsNotifier.value = value;
  }

  void syncAspectRatio() {
    if (_isDisposed) return;
    if (_aspectRatioNotifier.value != _aspectRatio) {
      _aspectRatioNotifier.value = _aspectRatio;
    }
  }

  void publishStats({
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

  void applyTestingState({
    int? frameWidth,
    int? frameHeight,
    double? aspectRatio,
    int? fps,
    int? renderedFps,
    int? bitrateKbps,
    int? frameIntervalMs,
    String? transport,
  }) {
    if (frameWidth != null) _frameWidth = frameWidth;
    if (frameHeight != null) _frameHeight = frameHeight;
    if (aspectRatio != null) _aspectRatio = aspectRatio;
    if (fps != null) _fps = fps;
    if (renderedFps != null) _renderedFps = renderedFps;
    setFps(_fps);
    publishStats(
      width: _frameWidth,
      height: _frameHeight,
      bitrateKbps: bitrateKbps,
      receivedFps: _fps,
      renderedFps: _renderedFps,
      frameIntervalMs: frameIntervalMs,
      transport: transport,
    );
  }

  void resetForStart() {
    _fps = 0;
    setFps(0);
    publishStats(
      width: 0,
      height: 0,
      bitrateKbps: 0,
      receivedFps: 0,
      renderedFps: 0,
      frameIntervalMs: 0,
      transport: 'MJPEG',
    );
  }

  void reset() {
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
    setFps(0);
    publishStats(
      width: 0,
      height: 0,
      bitrateKbps: 0,
      receivedFps: 0,
      renderedFps: 0,
      frameIntervalMs: 0,
      transport: 'MJPEG',
    );
  }

  void dispose() {
    _isDisposed = true;
    _previewImageNotifier.dispose();
    _frameNotifier.dispose();
    _fpsNotifier.dispose();
    _statsNotifier.dispose();
    _aspectRatioNotifier.dispose();
  }
}
