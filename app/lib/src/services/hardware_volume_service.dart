import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Ponte de canal de plataforma (`command/hardware_volume`) entre `MainActivity.kt` e Flutter
/// para interceptar botões físicos de volume no Android quando a aba Áudio está ativa.
class HardwareVolumeService {
  HardwareVolumeService({
    MethodChannel? channel,
    bool? supportedPlatform,
  })  : _channel = channel ?? const MethodChannel(channelName),
        _supportedPlatformOverride = supportedPlatform;

  static const String channelName = 'command/hardware_volume';
  static final HardwareVolumeService instance = HardwareVolumeService();

  final MethodChannel _channel;
  final bool? _supportedPlatformOverride;
  void Function(String direction)? _onVolumeKey;
  bool _handlerRegistered = false;

  bool get _isSupported =>
      _supportedPlatformOverride ??
      (!kIsWeb && defaultTargetPlatform == TargetPlatform.android);

  /// Registra ou remove o callback para eventos `"up"` / `"down"` vindos do Android.
  void setVolumeKeyHandler(void Function(String direction)? handler) {
    _onVolumeKey = handler;
    if (!_isSupported) return;
    if (handler != null) {
      if (!_handlerRegistered) {
        _handlerRegistered = true;
        _channel.setMethodCallHandler(_handleMethodCall);
      }
    } else if (_handlerRegistered) {
      _handlerRegistered = false;
      _channel.setMethodCallHandler(null);
    }
  }

  Future<dynamic> _handleMethodCall(MethodCall call) async {
    if (call.method == 'onVolumeKey') {
      final direction = call.arguments;
      if (direction == 'up' || direction == 'down') {
        _onVolumeKey?.call(direction as String);
      }
    }
    return null;
  }

  /// Habilita ou desabilita a interceptação dos botões físicos de volume no Android.
  Future<void> setInterceptEnabled(bool enabled) async {
    if (!_isSupported) return;
    try {
      await _channel.invokeMethod<void>(
        'setVolumeKeyIntercept',
        {'enabled': enabled},
      );
    } on MissingPluginException {
      // Ignorado em plataformas/testes sem o canal nativo registrado.
    } on PlatformException {
      // Mantém a UI resiliente se a plataforma rejeitar a alteração.
    }
  }
}
