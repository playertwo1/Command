import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Snapshot of media currently playing on the paired Android phone.
class PhoneMediaState {
  final String? deviceId;
  final String? appName;
  final String? packageName;
  final String? title;
  final String? artist;
  final String? album;
  final bool playing;
  final int positionMs;
  final int durationMs;

  const PhoneMediaState({
    this.deviceId,
    this.appName,
    this.packageName,
    this.title,
    this.artist,
    this.album,
    required this.playing,
    this.positionMs = 0,
    this.durationMs = 0,
  });

  factory PhoneMediaState.fromJson(Map<String, dynamic> json) {
    return PhoneMediaState(
      deviceId: json['deviceId']?.toString(),
      appName: json['appName']?.toString(),
      packageName: json['packageName']?.toString(),
      title: json['title']?.toString(),
      artist: json['artist']?.toString(),
      album: json['album']?.toString(),
      playing: json['playing'] == true,
      positionMs: (json['positionMs'] as num?)?.toInt() ?? 0,
      durationMs: (json['durationMs'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, dynamic> toJson() => {
    if (deviceId != null) 'deviceId': deviceId,
    if (appName != null) 'appName': appName,
    if (packageName != null) 'packageName': packageName,
    if (title != null) 'title': title,
    if (artist != null) 'artist': artist,
    if (album != null) 'album': album,
    'playing': playing,
    'positionMs': positionMs,
    'durationMs': durationMs,
  };

  @override
  bool operator ==(Object other) =>
      other is PhoneMediaState &&
      other.deviceId == deviceId &&
      other.appName == appName &&
      other.packageName == packageName &&
      other.title == title &&
      other.artist == artist &&
      other.album == album &&
      other.playing == playing &&
      other.positionMs == positionMs &&
      other.durationMs == durationMs;

  @override
  int get hashCode => Object.hash(
    deviceId,
    appName,
    packageName,
    title,
    artist,
    album,
    playing,
    positionMs,
    durationMs,
  );
}

/// Wraps the Android `command/phone_media_bridge` MethodChannel to observe local
/// phone media sessions and dispatch playback commands requested by the PC.
class PhoneMediaBridgeService {
  static const MethodChannel _defaultChannel = MethodChannel(
    'command/phone_media_bridge',
  );

  static final PhoneMediaBridgeService instance = PhoneMediaBridgeService();

  final MethodChannel _channel;
  final StreamController<PhoneMediaState?> _stateController =
      StreamController<PhoneMediaState?>.broadcast();
  bool _initialized = false;

  PhoneMediaBridgeService({MethodChannel? channel})
    : _channel = channel ?? _defaultChannel;

  bool get isSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Stream<PhoneMediaState?> get stateStream => _stateController.stream;

  void _ensureHandler() {
    if (_initialized || !isSupported) return;
    _initialized = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onMediaStateChanged') {
        final raw = call.arguments;
        if (raw is Map) {
          _stateController.add(
            PhoneMediaState.fromJson(Map<String, dynamic>.from(raw)),
          );
        } else {
          _stateController.add(null);
        }
      }
    });
  }

  Future<bool> start() async {
    if (!isSupported) return false;
    _ensureHandler();
    try {
      return await _channel.invokeMethod<bool>('start') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<void> stop() async {
    if (!_initialized || !isSupported) return;
    try {
      await _channel.invokeMethod<void>('stop');
    } on MissingPluginException {
      // No-op.
    }
  }

  Future<PhoneMediaState?> getCurrentMedia() async {
    if (!isSupported) return null;
    _ensureHandler();
    try {
      final raw = await _channel.invokeMethod<dynamic>('getCurrentMedia');
      if (raw is Map) {
        return PhoneMediaState.fromJson(Map<String, dynamic>.from(raw));
      }
      return null;
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  Future<bool> sendMediaCommand(String command) async {
    if (!isSupported) return false;
    try {
      return await _channel.invokeMethod<bool>('sendMediaCommand', {
            'command': command,
          }) ??
          false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }
}
