import 'dart:async';

import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_client_config.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Contrato nativo (`command/call_audio`) para isolar chamadas de plataforma em testes
/// e degradar com segurança fora do Android ou quando `READ_PHONE_STATE` for revogada.
abstract class CallAudioPlatformAdapter {
  Future<bool> isPermissionGranted();
  Future<bool> requestPermission();
  Future<bool> openAppSettings();
  Future<void> syncConfig({
    required bool enabled,
    required CallAudioTrigger trigger,
    required bool pauseMedia,
    required bool muteSystemAudio,
    required bool autoResume,
  });
  void setCallStateHandler(void Function(Map<String, dynamic> args)? handler);
}

class MethodChannelCallAudioAdapter implements CallAudioPlatformAdapter {
  MethodChannelCallAudioAdapter();

  static const MethodChannel _channel = MethodChannel('command/call_audio');

  bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  Future<bool> isPermissionGranted() async {
    if (!_isAndroid) return false;
    try {
      final granted = await _channel.invokeMethod<bool>('isPermissionGranted');
      return granted == true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> requestPermission() async {
    if (!_isAndroid) return false;
    try {
      final granted = await _channel.invokeMethod<bool>('requestPermission');
      return granted == true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> openAppSettings() async {
    if (!_isAndroid) return false;
    try {
      final opened = await _channel.invokeMethod<bool>('openAppSettings');
      return opened == true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> syncConfig({
    required bool enabled,
    required CallAudioTrigger trigger,
    required bool pauseMedia,
    required bool muteSystemAudio,
    required bool autoResume,
  }) async {
    if (!_isAndroid) return;
    try {
      await _channel.invokeMethod<void>('setConfig', {
        'enabled': enabled,
        'trigger': trigger.wireValue,
        'pauseMedia': pauseMedia,
        'muteSystemAudio': muteSystemAudio,
        'autoResume': autoResume,
      });
    } catch (_) {
      // Degradação graciosa se o canal nativo não estiver disponível.
    }
  }

  @override
  void setCallStateHandler(void Function(Map<String, dynamic> args)? handler) {
    if (!_isAndroid) return;
    if (handler == null) {
      _channel.setMethodCallHandler(null);
      return;
    }
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onCallStateChanged' && call.arguments is Map) {
        handler(Map<String, dynamic>.from(call.arguments as Map));
      }
      return null;
    });
  }
}

/// Resultado tipado da verificação de suporte a `/api/v1/call-state` no PC pareado.
enum CallAudioPcSupportStatus {
  supported,
  updateRequired,
  noPairedPc,
  unreachable,
}

class CallAudioPcSupportProbeResult {
  const CallAudioPcSupportProbeResult({
    required this.status,
    this.error,
  });

  final CallAudioPcSupportStatus status;
  final Object? error;

  bool get isSupported => status == CallAudioPcSupportStatus.supported;
  bool get isUpdateRequired =>
      status == CallAudioPcSupportStatus.updateRequired;
  bool get isNoPairedPc => status == CallAudioPcSupportStatus.noPairedPc;
  bool get isUnreachable => status == CallAudioPcSupportStatus.unreachable;
}

/// Gerencia preferências opt-in de pausa de áudio do PC durante ligações no Android,
/// permissão `READ_PHONE_STATE`, encaminhamento em primeiro plano e detecção de PC desatualizado.
class CallAudioService {
  static final CallAudioService instance = CallAudioService();

  static const String enabledPrefKey = 'call_audio_enabled';
  static const String triggerPrefKey = 'call_audio_trigger';
  static const String pauseMediaPrefKey = 'call_audio_pause_media';
  static const String muteSystemAudioPrefKey = 'call_audio_mute_system_audio';
  static const String autoResumePrefKey = 'call_audio_auto_resume';
  static const String pcUpdateRequiredPrefKey = 'call_audio_pc_update_required';

  CallAudioService({
    CallAudioPlatformAdapter? adapter,
    Future<SavedPc?> Function()? loadCurrentPc,
    CommandClient Function(SavedPc pc)? clientFactory,
  })  : _adapter = adapter ?? MethodChannelCallAudioAdapter(),
        _loadCurrentPc = loadCurrentPc ?? PcStore.current,
        _clientFactory = clientFactory ?? createCommandClientForPc;

  final CallAudioPlatformAdapter _adapter;
  final Future<SavedPc?> Function() _loadCurrentPc;
  final CommandClient Function(SavedPc pc) _clientFactory;

  bool _enabled = false;
  CallAudioTrigger _trigger = CallAudioTrigger.ringing;
  bool _pauseMedia = true;
  bool _muteSystemAudio = false;
  bool _autoResume = true;
  bool _pcUpdateRequired = false;

  bool get isEnabled => _enabled;
  CallAudioTrigger get trigger => _trigger;
  bool get pauseMedia => _pauseMedia;
  bool get muteSystemAudio => _muteSystemAudio;
  bool get autoResume => _autoResume;
  bool get pcUpdateRequired => _pcUpdateRequired;

  /// Carrega preferências salvas (opt-in: false por padrão), registra o listener de
  /// primeiro plano e sincroniza com a camada nativa Android sem pedir permissão.
  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _enabled = prefs.getBool(enabledPrefKey) ?? false;
      _trigger = CallAudioTrigger.fromWire(prefs.getString(triggerPrefKey));
      _pauseMedia = prefs.getBool(pauseMediaPrefKey) ?? true;
      _muteSystemAudio = prefs.getBool(muteSystemAudioPrefKey) ?? false;
      _autoResume = prefs.getBool(autoResumePrefKey) ?? true;
      _pcUpdateRequired = prefs.getBool(pcUpdateRequiredPrefKey) ?? false;
    } catch (_) {
      _enabled = false;
      _trigger = CallAudioTrigger.ringing;
      _pauseMedia = true;
      _muteSystemAudio = false;
      _autoResume = true;
      _pcUpdateRequired = false;
    }

    _adapter.setCallStateHandler(_handleNativeForegroundCallState);
    await _syncNative();
  }

  Future<bool> isPermissionGranted() => _adapter.isPermissionGranted();

  Future<bool> requestPermission() => _adapter.requestPermission();

  Future<bool> openAppSettings() => _adapter.openAppSettings();

  Future<void> setEnabled(bool enabled) async {
    _enabled = enabled;
    await _persistAndSync();
  }

  Future<void> setTrigger(CallAudioTrigger trigger) async {
    _trigger = trigger;
    await _persistAndSync();
  }

  Future<void> setPauseMedia(bool pauseMedia) async {
    _pauseMedia = pauseMedia;
    await _persistAndSync();
  }

  Future<void> setMuteSystemAudio(bool muteSystemAudio) async {
    _muteSystemAudio = muteSystemAudio;
    await _persistAndSync();
  }

  Future<void> setAutoResume(bool autoResume) async {
    _autoResume = autoResume;
    await _persistAndSync();
  }

  /// Verifica se o PC pareado atual suporta `/api/v1/call-state` e distingue
  /// suporte confirmado, PC desatualizado, ausência de PC pareado e falha de rede.
  Future<CallAudioPcSupportProbeResult> probePcSupport() async {
    final pc = await _loadCurrentPc();
    if (pc == null) {
      return const CallAudioPcSupportProbeResult(
        status: CallAudioPcSupportStatus.noPairedPc,
      );
    }

    final client = _clientFactory(pc);
    try {
      await client.getCallAudioState();
      await _setPcUpdateRequired(false);
      return const CallAudioPcSupportProbeResult(
        status: CallAudioPcSupportStatus.supported,
      );
    } on CallAudioUnsupportedException catch (e) {
      await _setPcUpdateRequired(true);
      return CallAudioPcSupportProbeResult(
        status: CallAudioPcSupportStatus.updateRequired,
        error: e,
      );
    } catch (e) {
      // PC offline ou erro transitório de rede: não marca como desatualizado.
      return CallAudioPcSupportProbeResult(
        status: CallAudioPcSupportStatus.unreachable,
        error: e,
      );
    } finally {
      client.close();
    }
  }

  /// Verifica se o PC pareado atual suporta `/api/v1/call-state`.
  /// Em caso de 404/405/501, marca `pcUpdateRequired = true` para orientar o usuário nas Configurações.
  Future<bool> checkPcSupport() async {
    final result = await probePcSupport();
    return switch (result.status) {
      CallAudioPcSupportStatus.supported => true,
      CallAudioPcSupportStatus.updateRequired => false,
      CallAudioPcSupportStatus.noPairedPc ||
      CallAudioPcSupportStatus.unreachable =>
        !_pcUpdateRequired,
    };
  }

  /// Encaminha um evento sanitizado de estado de ligação ao PC pareado.
  Future<CallStateEventResult?> forwardCallStatePayload(
    CallStateEventPayload payload,
  ) async {
    final pc = await _loadCurrentPc();
    if (pc == null) return null;

    final client = _clientFactory(pc);
    try {
      final result = await client.sendCallState(payload);
      if (_pcUpdateRequired) {
        await _setPcUpdateRequired(false);
      }
      return result;
    } on CallAudioUnsupportedException {
      await _setPcUpdateRequired(true);
      return null;
    } catch (_) {
      return null;
    } finally {
      client.close();
    }
  }

  void _handleNativeForegroundCallState(Map<String, dynamic> args) {
    final payload = prepareCallStatePayload(args);
    if (payload == null) return;
    unawaited(forwardCallStatePayload(payload));
  }

  /// Sanitiza e valida o payload recebido da camada nativa (`ringing`, `offhook`, `idle`).
  /// Nunca aceita números de telefone, contatos ou metadados privados.
  static CallStateEventPayload? prepareCallStatePayload(
    Map<String, dynamic> args,
  ) {
    final rawState = args['state']?.toString().trim().toLowerCase() ?? '';
    final normalizedState = switch (rawState) {
      'ringing' => 'ringing',
      'offhook' || 'talking' || 'answered' => 'offhook',
      'idle' => 'idle',
      _ => null,
    };
    if (normalizedState == null) return null;

    final rawTimestamp = args['timestamp']?.toString() ?? '';
    final parsedTimestamp = DateTime.tryParse(rawTimestamp) ??
        (args['eventTimeMs'] is num
            ? DateTime.fromMillisecondsSinceEpoch(
                (args['eventTimeMs'] as num).toInt(),
                isUtc: true,
              )
            : DateTime.now().toUtc());

    return CallStateEventPayload(
      state: normalizedState,
      trigger: CallAudioTrigger.fromWire(args['trigger']?.toString()),
      pauseMedia: args['pauseMedia'] != false,
      muteSystemAudio: args['muteSystemAudio'] == true,
      autoResume: args['autoResume'] != false,
      timestamp: parsedTimestamp,
    );
  }

  Future<void> _setPcUpdateRequired(bool required) async {
    _pcUpdateRequired = required;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(pcUpdateRequiredPrefKey, required);
    } catch (_) {}
  }

  Future<void> _persistAndSync() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(enabledPrefKey, _enabled);
      await prefs.setString(triggerPrefKey, _trigger.wireValue);
      await prefs.setBool(pauseMediaPrefKey, _pauseMedia);
      await prefs.setBool(muteSystemAudioPrefKey, _muteSystemAudio);
      await prefs.setBool(autoResumePrefKey, _autoResume);
    } catch (_) {
      // Não falhar a UI se SharedPreferences estiver indisponível.
    }
    await _syncNative();
  }

  Future<void> _syncNative() => _adapter.syncConfig(
        enabled: _enabled,
        trigger: _trigger,
        pauseMedia: _pauseMedia,
        muteSystemAudio: _muteSystemAudio,
        autoResume: _autoResume,
      );
}
