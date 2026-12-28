import 'dart:async';

import 'package:command/core/core.dart';
import 'package:command/src/services/phone_companion_service.dart';
import 'package:command/src/services/phone_media_bridge_service.dart';
import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';

/// Bridges Phone Finder ringing alarms and phone battery synchronization
/// between [PhoneCompanionService] and the SignalR DeckHub.
class SignalRPhoneCompanionBridge {
  SignalRPhoneCompanionBridge({
    required PhoneCompanionService phoneCompanion,
    required Signal<bool> isPhoneRinging,
    required Signal<PhoneBatteryState?> phoneBattery,
    Signal<PhoneMediaState?>? phoneMediaState,
    PhoneMediaBridgeService? phoneMediaBridge,
    required bool Function() isHubConnected,
    required Future<void> Function(String method, List<Object> args) invokeHub,
    bool isWeb = kIsWeb,
    Logger? logger,
  }) : _phoneCompanion = phoneCompanion,
       _isPhoneRinging = isPhoneRinging,
       _phoneBattery = phoneBattery,
       _phoneMediaState = phoneMediaState,
       _phoneMediaBridge = phoneMediaBridge ?? PhoneMediaBridgeService.instance,
       _isHubConnected = isHubConnected,
       _invokeHub = invokeHub,
       _isWeb = isWeb,
       _logger = logger ?? Logger('SignalRPhoneCompanionBridge') {
    _phoneCompanion.onRingStateChanged = handleNativeRingStateChanged;
  }

  final PhoneCompanionService _phoneCompanion;
  final Signal<bool> _isPhoneRinging;
  final Signal<PhoneBatteryState?> _phoneBattery;
  final Signal<PhoneMediaState?>? _phoneMediaState;
  final PhoneMediaBridgeService _phoneMediaBridge;
  final bool Function() _isHubConnected;
  final Future<void> Function(String method, List<Object> args) _invokeHub;
  final bool _isWeb;
  final Logger _logger;

  StreamSubscription<PhoneBatteryState>? _batterySub;
  StreamSubscription<PhoneMediaState?>? _mediaSub;
  PhoneBatteryState? _lastReportedBattery;
  PhoneMediaState? _lastReportedMedia;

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

  /// Atualiza o sinal de mídia do celular ao receber `ReceivePhoneMediaState` do PC.
  void handleReceivePhoneMediaState(List<Object?>? arguments) {
    if (_phoneMediaState == null) return;
    if (arguments == null || arguments.isEmpty || arguments[0] == null) {
      _phoneMediaState.value = null;
      return;
    }
    final raw = arguments[0];
    if (raw is Map) {
      _phoneMediaState.value = PhoneMediaState.fromJson(
        Map<String, dynamic>.from(raw),
      );
    }
  }

  /// Executa comando de mídia (`PhoneMediaCommand`) enviado pelo PC no player do celular.
  Future<void> handlePhoneMediaCommand(List<Object?>? arguments) async {
    if (_isWeb || arguments == null || arguments.isEmpty) return;
    final raw = arguments[0];
    final command = raw is Map ? raw['command']?.toString() : raw?.toString();
    if (command == null || command.trim().isEmpty) return;
    await _phoneMediaBridge.sendMediaCommand(command.trim());
  }

  void _ensureMediaStreamSubscribed() {
    if (_isWeb || _mediaSub != null || !_phoneMediaBridge.isSupported) return;
    _mediaSub = _phoneMediaBridge.stateStream.listen(
      (state) {
        unawaited(reportPhoneMediaState(state));
      },
      onError: (Object error) {
        _logger.fine('Erro no stream de mídia do celular: $error');
      },
    );
  }

  /// Reporta o estado atual de mídia do celular para o DeckHub.
  Future<void> reportPhoneMediaState(
    PhoneMediaState? state, {
    bool force = false,
  }) async {
    if (!_isHubConnected()) return;
    if (!force && _lastReportedMedia == state) return;
    try {
      await _invokeHub('ReportPhoneMediaState', [
        if (state != null) state.toJson(),
      ]);
      _lastReportedMedia = state;
    } catch (e) {
      _logger.fine('Falha ao reportar mídia do celular: $e');
    }
  }

  /// Inicia observação da mídia do celular (Android) e envia o estado inicial ao PC.
  Future<void> syncPhoneMedia({bool force = true}) async {
    if (_isWeb || !_phoneMediaBridge.isSupported) return;
    _ensureMediaStreamSubscribed();
    final started = await _phoneMediaBridge.start();
    if (!started) return;
    final current = await _phoneMediaBridge.getCurrentMedia();
    if (current != null) {
      await reportPhoneMediaState(current, force: force);
    }
  }

  /// Cancela assinaturas e limpa caches de último envio.
  Future<void> dispose() async {
    final batterySub = _batterySub;
    _batterySub = null;
    _lastReportedBattery = null;
    if (batterySub != null) {
      await batterySub.cancel();
    }
    final mediaSub = _mediaSub;
    _mediaSub = null;
    _lastReportedMedia = null;
    if (mediaSub != null) {
      await mediaSub.cancel();
    }
    await _phoneMediaBridge.stop();
  }
}
