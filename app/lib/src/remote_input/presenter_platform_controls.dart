import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

enum PresenterVolumeKey { up, down }

/// Platform channel bridge for Android presenter controls:
/// - `FLAG_KEEP_SCREEN_ON` toggling
/// - Hardware `KEYCODE_VOLUME_UP` / `KEYCODE_VOLUME_DOWN` interception
/// - Gyroscope hardware presence probe
class PresenterPlatformControls {
  static const String channelName = 'command/presenter_controls';

  final MethodChannel _channel;
  final bool _supportedPlatform;

  void Function(PresenterVolumeKey key)? _onVolumeKey;
  bool _disposed = false;

  PresenterPlatformControls({MethodChannel? channel, bool? supportedPlatform})
    : _channel = channel ?? const MethodChannel(channelName),
      _supportedPlatform =
          supportedPlatform ??
          (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    if (_supportedPlatform) {
      _channel.setMethodCallHandler(_handleMethodCall);
    }
  }

  void setVolumeKeyHandler(void Function(PresenterVolumeKey key)? handler) {
    _onVolumeKey = handler;
  }

  Future<dynamic> _handleMethodCall(MethodCall call) async {
    if (_disposed) return null;
    if (call.method == 'onVolumeKey') {
      final direction = call.arguments;
      if (direction == 'up') {
        _onVolumeKey?.call(PresenterVolumeKey.up);
      } else if (direction == 'down') {
        _onVolumeKey?.call(PresenterVolumeKey.down);
      }
    }
    return null;
  }

  Future<void> setKeepScreenOn(bool enabled) async {
    if (_disposed || !_supportedPlatform) return;
    try {
      await _channel.invokeMethod<void>('setKeepScreenOn', {
        'enabled': enabled,
      });
    } on MissingPluginException {
      // Ignored on platforms/tests without Android presenter channel.
    } on PlatformException {
      // Keep UI resilient if window flags cannot be modified.
    }
  }

  Future<void> setVolumeKeyIntercept(bool enabled) async {
    if (_disposed || !_supportedPlatform) return;
    try {
      await _channel.invokeMethod<void>('setVolumeKeyIntercept', {
        'enabled': enabled,
      });
    } on MissingPluginException {
      // Ignored on platforms/tests without Android presenter channel.
    } on PlatformException {
      // Keep UI resilient if interception toggle fails.
    }
  }

  /// Returns `true`/`false` on Android when the native sensor check responds,
  /// or `null` if the platform channel is unavailable.
  Future<bool?> hasGyroscope() async {
    if (_disposed || !_supportedPlatform) return null;
    try {
      return await _channel.invokeMethod<bool>('hasGyroscope');
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _onVolumeKey = null;
    if (_supportedPlatform) {
      _channel.setMethodCallHandler(null);
    }
  }
}
