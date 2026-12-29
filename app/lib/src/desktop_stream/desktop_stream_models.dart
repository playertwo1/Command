import 'dart:ui' as ui;

import 'package:command/core/command_client/command_client.dart';
import 'package:flutter/foundation.dart';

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
