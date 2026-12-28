import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Wraps the Android `command/remote_keyboard_ime` MethodChannel so the Flutter
/// app can guide the user through enabling and selecting the Command Remote
/// Keyboard IME.
class RemoteKeyboardImeService {
  static const MethodChannel _channel = MethodChannel(
    'command/remote_keyboard_ime',
  );

  final MethodChannel channel;

  const RemoteKeyboardImeService({MethodChannel? channel})
    : channel = channel ?? _channel;

  bool get isSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<bool> isImeEnabled() async {
    if (!isSupported) return false;
    try {
      return await channel.invokeMethod<bool>('isImeEnabled') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<bool> isImeSelected() async {
    if (!isSupported) return false;
    try {
      return await channel.invokeMethod<bool>('isImeSelected') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<void> openImeSettings() async {
    if (!isSupported) return;
    try {
      await channel.invokeMethod<void>('openImeSettings');
    } on MissingPluginException {
      // No-op on unsupported platforms.
    }
  }

  Future<void> showImePicker() async {
    if (!isSupported) return;
    try {
      await channel.invokeMethod<void>('showImePicker');
    } on MissingPluginException {
      // No-op on unsupported platforms.
    }
  }
}
