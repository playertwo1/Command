import 'dart:async';

import 'package:command/core/core.dart';
import 'package:command/src/services/phone_companion_service.dart';
import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';

/// Bridges Phone Finder ringing alarms and phone battery synchronization
/// between [PhoneCompanionService] and the SignalR DeckHub.
class SignalRPhoneCompanionBridge {
  SignalRPhoneCompanionBridge({
    required PhoneCompanionService phoneCompanion,
    required Signal<bool> isPhoneRinging,
    required Signal<PhoneBatteryState?> phoneBattery,
    required bool Function() isHubConnected,
    required Future<void> Function(String method, List<Object> args) invokeHub,
    bool isWeb = kIsWeb,
    Logger? logger,
  }) : _phoneCompanion = phoneCompanion,
       _isPhoneRinging = isPhoneRinging,
       _phoneBattery = phoneBattery,
       _isHubConnected = isHubConnected,
       _invokeHub = invokeHub,
       _isWeb = isWeb,
       _logger = logger ?? Logger('SignalRPhoneCompanionBridge') {
    _phoneCompanion.onRingStateChanged = handleNativeRingStateChanged;
  }

  final PhoneCompanionService _phoneCompanion;
  final Signal<bool> _isPhoneRinging;
  final Signal<PhoneBatteryState?> _phoneBattery;
  final bool Function() _isHubConnected;
  final Future<void> Function(String method, List<Object> args) _invokeHub;
  final bool _isWeb;
  final Logger _logger;

  StreamSubscription<PhoneBatteryState>? _batterySub;
  PhoneBatteryState? _lastReportedBattery;

  void handleNativeRingStateChanged(bool ringing) {
    _isPhoneRinging.value = ringing;
  }

  /// Aciona o alarme sonoro nativo quando o PC envia `RingDevice` pelo DeckHub.
  Future<void> handleRingDevice(List<Object?>? arguments) async {
    _isPhoneRinging.value = true;
    await _phoneCompanion.startRing();
  }

  /// Interrompe o alarme sonoro disparado pelo PC.
  Future<void> stopPhoneRing() async {
    _isPhoneRinging.value = false;
    await _phoneCompanion.stopRing();
  }

  void _ensureBatteryStreamSubscribed() {
    if (_isWeb || _batterySub != null) return;
    _batterySub = _phoneCompanion.batteryStream.listen(
      (state) {
        unawaited(handlePhoneBatteryUpdate(state));
      },
      onError: (Object error) {
        _logger.fine('Erro no stream de bateria do celular: $error');
      },
    );
  }

  /// Reporta a bateria do celular ao DeckHub quando o valor muda (ou quando `force` é true).
  Future<void> handlePhoneBatteryUpdate(
    PhoneBatteryState state, {
    bool force = false,
  }) async {
    _phoneBattery.value = state;
    if (!_isHubConnected()) return;
    if (!force && _lastReportedBattery == state) return;
    try {
      await _invokeHub('ReportPhoneBattery', [state.percent, state.isCharging]);
      _lastReportedBattery = state;
    } catch (e) {
      _logger.fine('Falha ao reportar bateria do celular: $e');
    }
  }

  /// Sincroniza a bateria atual do celular com o DeckHub (ao conectar e reconectar).
  Future<void> syncPhoneBattery({bool force = true}) async {
    if (_isWeb) return;
    _ensureBatteryStreamSubscribed();
    final current = _phoneBattery.value ?? await _phoneCompanion.getBattery();
    if (current != null) {
      await handlePhoneBatteryUpdate(current, force: force);
    }
  }

  /// Cancela a assinatura de bateria e limpa o cache de último envio.
  Future<void> dispose() async {
    final batterySub = _batterySub;
    _batterySub = null;
    _lastReportedBattery = null;
    if (batterySub != null) {
      await batterySub.cancel();
    }
  }
}
