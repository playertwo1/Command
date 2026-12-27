import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Platform bridge to Android `PcMicUplinkPlugin` (`command/pc_mic_uplink`) for
/// forwarding 48 kHz 16-bit mono PCM microphone audio over authenticated WebSocket
/// to a Windows virtual audio cable (e.g. VB-Cable).
class PcMicUplinkBridge {
  PcMicUplinkBridge({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('command/pc_mic_uplink');

  final MethodChannel _channel;

  bool get isSupportedPlatform =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<bool> hasPermission() async {
    if (!isSupportedPlatform) return false;
    try {
      return await _channel.invokeMethod<bool>('hasPermission') ?? false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<bool> requestPermission() async {
    if (!isSupportedPlatform) return false;
    try {
      return await _channel.invokeMethod<bool>('requestPermission') ?? false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<void> start({
    required String url,
    String? apiKey,
    String? bearerToken,
    String? certificatePin,
  }) async {
    if (!isSupportedPlatform) return;
    await _channel.invokeMethod<void>('start', {
      'url': url,
      if (apiKey != null && apiKey.isNotEmpty) 'apiKey': apiKey,
      if (bearerToken != null && bearerToken.isNotEmpty)
        'bearerToken': bearerToken,
      if (certificatePin != null && certificatePin.isNotEmpty)
        'certificatePin': certificatePin,
    });
  }

  Future<void> setMuted(bool muted) async {
    if (!isSupportedPlatform) return;
    await _channel.invokeMethod<void>('setMuted', {'muted': muted});
  }

  Future<void> stop() async {
    if (!isSupportedPlatform) return;
    try {
      await _channel.invokeMethod<void>('stop');
    } on MissingPluginException {
      // No-op on unsupported platforms/tests.
    }
  }
}
