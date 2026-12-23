import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Bridge between Flutter's active PC media session and Android's native
/// `MediaSessionCompat` + `NotificationCompat.MediaStyle` foreground service.
class AndroidMediaSessionBridge {
  AndroidMediaSessionBridge._();

  static final AndroidMediaSessionBridge instance =
      AndroidMediaSessionBridge._();

  static const MethodChannel _channel = MethodChannel('command/media_session');

  bool _initialized = false;
  void Function(String command)? onMediaCommand;
  void Function(double positionSeconds)? onMediaSeek;
  void Function(int volume)? onRemoteVolumeSet;
  void Function(int delta)? onRemoteVolumeStep;

  bool get isSupported => !kIsWeb && Platform.isAndroid;

  void ensureInitialized() {
    if (_initialized || !isSupported) return;
    _initialized = true;
    _channel.setMethodCallHandler(_handleCall);
  }

  Future<dynamic> _handleCall(MethodCall call) async {
    final args = call.arguments is Map
        ? Map<String, dynamic>.from(call.arguments as Map)
        : const <String, dynamic>{};
    switch (call.method) {
      case 'onMediaCommand':
        final cmd = args['command']?.toString();
        if (cmd != null && cmd.isNotEmpty) {
          onMediaCommand?.call(cmd);
        }
        break;
      case 'onMediaSeek':
        final pos = args['positionSeconds'];
        if (pos is num && pos.isFinite) {
          onMediaSeek?.call(pos.toDouble());
        }
        break;
      case 'onRemoteVolumeSet':
        final vol = args['volume'];
        if (vol is num) {
          onRemoteVolumeSet?.call(vol.toInt().clamp(0, 100));
        }
        break;
      case 'onRemoteVolumeStep':
        final delta = args['delta'];
        if (delta is num) {
          onRemoteVolumeStep?.call(delta.toInt());
        }
        break;
    }
    return null;
  }

  Future<void> updateSession({
    required String title,
    String? artist,
    String? album,
    String? thumbnailBase64,
    required bool isPlaying,
    required int positionMs,
    required int durationMs,
    required bool canGoPrevious,
    required bool canPlayPause,
    required bool canGoNext,
    required bool canSeek,
    int pcVolume = 50,
  }) async {
    if (!isSupported) return;
    ensureInitialized();
    try {
      await _channel.invokeMethod('updateSession', {
        'title': title,
        'artist': artist ?? '',
        'album': album ?? '',
        'thumbnailBase64': thumbnailBase64,
        'isPlaying': isPlaying,
        'positionMs': positionMs,
        'durationMs': durationMs,
        'canGoPrevious': canGoPrevious,
        'canPlayPause': canPlayPause,
        'canGoNext': canGoNext,
        'canSeek': canSeek,
        'pcVolume': pcVolume.clamp(0, 100),
      });
    } on MissingPluginException {
      // Running in unit tests or without native Android engine.
    } catch (e) {
      debugPrint('[AndroidMediaSessionBridge] updateSession failed: $e');
    }
  }

  Future<void> updateVolume(int volume) async {
    if (!isSupported) return;
    ensureInitialized();
    try {
      await _channel.invokeMethod('updateVolume', {
        'volume': volume.clamp(0, 100),
      });
    } on MissingPluginException {
      // Ignore in tests.
    } catch (_) {}
  }

  Future<void> clearSession() async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod('clearSession');
    } on MissingPluginException {
      // Ignore in tests.
    } catch (_) {}
  }
}
