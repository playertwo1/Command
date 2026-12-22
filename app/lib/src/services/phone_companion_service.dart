import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Snapshot imutável da bateria do celular Android.
class PhoneBatteryState {
  const PhoneBatteryState({
    required this.percent,
    required this.isCharging,
  });

  final int percent;
  final bool isCharging;

  static PhoneBatteryState? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final percentRaw = raw['percent'];
    final chargingRaw = raw['isCharging'];
    if (percentRaw is! num || chargingRaw is! bool) return null;
    return PhoneBatteryState(
      percent: percentRaw.toInt().clamp(0, 100),
      isCharging: chargingRaw,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PhoneBatteryState &&
          other.percent == percent &&
          other.isCharging == isCharging;

  @override
  int get hashCode => Object.hash(percent, isCharging);

  @override
  String toString() =>
      'PhoneBatteryState(percent: $percent, isCharging: $isCharging)';
}

/// Ponte Flutter <-> Android (`command/phone_companion`) para bateria do celular
/// e alarme Find Phone.
class PhoneCompanionService {
  static const String methodChannelName = 'command/phone_companion';
  static const String batteryEventChannelName =
      'command/phone_companion/battery';

  static final PhoneCompanionService instance = PhoneCompanionService();

  PhoneCompanionService({
    MethodChannel? methodChannel,
    EventChannel? batteryEventChannel,
  }) : _methodChannel =
           methodChannel ?? const MethodChannel(methodChannelName),
       _batteryEventChannel =
           batteryEventChannel ?? const EventChannel(batteryEventChannelName);

  final MethodChannel _methodChannel;
  final EventChannel _batteryEventChannel;
  Stream<PhoneBatteryState>? _batteryStream;
  bool _handlerRegistered = false;

  /// Callback invocado quando o lado nativo altera o estado de toque
  /// (por exemplo, ao tocar em "Parar alarme" na notificação ou após timeout de 60s).
  void Function(bool isRinging)? onRingStateChanged;

  bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  void _ensureMethodHandlerRegistered() {
    if (!_isAndroid || _handlerRegistered) return;
    _handlerRegistered = true;
    _methodChannel.setMethodCallHandler(_handleNativeCall);
  }

  Stream<PhoneBatteryState> get batteryStream {
    if (!_isAndroid) {
      return const Stream<PhoneBatteryState>.empty();
    }
    _ensureMethodHandlerRegistered();
    return _batteryStream ??= _batteryEventChannel
        .receiveBroadcastStream()
        .map(PhoneBatteryState.tryParse)
        .where((state) => state != null)
        .cast<PhoneBatteryState>()
        .distinct();
  }

  Future<PhoneBatteryState?> getBattery() async {
    if (!_isAndroid) return null;
    _ensureMethodHandlerRegistered();
    try {
      final raw = await _methodChannel.invokeMethod<Object?>('getBattery');
      return PhoneBatteryState.tryParse(raw);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  Future<void> startRing() async {
    if (!_isAndroid) return;
    _ensureMethodHandlerRegistered();
    try {
      await _methodChannel.invokeMethod<Object?>('startRing');
    } on MissingPluginException {
      // Ambiente sem plugin nativo (ex.: testes ou desktop).
    } on PlatformException {
      // Best-effort; o dialog em foreground ainda permite silenciar.
    }
  }

  Future<void> stopRing() async {
    if (!_isAndroid) return;
    _ensureMethodHandlerRegistered();
    try {
      await _methodChannel.invokeMethod<Object?>('stopRing');
    } on MissingPluginException {
      // Ambiente sem plugin nativo.
    } on PlatformException {
      // Best-effort.
    }
  }

  Future<Object?> _handleNativeCall(MethodCall call) async {
    if (call.method == 'onRingStateChanged' && call.arguments is bool) {
      onRingStateChanged?.call(call.arguments as bool);
    }
    return null;
  }
}
