import 'dart:async';

import 'package:command/core/core.dart';
import 'package:command/src/services/signalr/signalr_provider_state_registry.dart';
import 'package:command/src/services/signalr/signalr_tuya_state_merger.dart';
import 'package:logging/logging.dart';
import 'package:signalr_netcore/signalr_client.dart';

/// Binds all explicit SignalR hub event handlers and dynamic provider state
/// events onto a [HubConnection] (or any test event registrar).
class SignalRHubEventBinder {
  SignalRHubEventBinder({
    required void Function(List<Object?>? arguments) onReceiveSystemStats,
    required void Function(List<Object?>? arguments)
    onReceiveSystemStatsHistory,
    required Signal<Map<String, dynamic>> volumeUpdates,
    Signal<Map<String, SliderValue>>? sliderValues,
    required Signal<Map<String, dynamic>?> mediaStateUpdates,
    required Signal<CallAudioPolicyState?> callAudioState,
    Signal<DisplayControlState?>? displayState,
    Signal<ScheduledPowerAction?>? powerSchedule,
    required Signal<int> deckUpdated,
    Signal<int>? iconPacksUpdated,
    required Signal<Map<String, bool>> muteStates,
    required Signal<Map<String, dynamic>> discordState,
    required Signal<Map<String, int>> deckLayout,
    required Signal<bool> mediaPlaying,
    required Signal<Map<String, dynamic>> obsState,
    required SignalRTuyaStateMerger tuyaStateMerger,
    required SignalRProviderStateRegistry providerStateRegistry,
    required Signal<Map<String, dynamic>> autoProfile,
    required Future<void> Function(List<Object?>? arguments) onRingDevice,
    required void Function(List<Object?>? arguments) onReceiveSharePush,
    required Future<bool> Function(List<Object?>? arguments)
    onReceiveClipboardUpdate,
    Future<bool> Function(List<Object?>? arguments)?
    onReceiveClipboardImageUpdate,
    Future<void> Function(List<Object?>? arguments)?
    onReceiveNotificationAction,
    void Function(List<Object?>? arguments)? onReceivePhoneMediaState,
    Future<void> Function(List<Object?>? arguments)? onPhoneMediaCommand,
    int Function()? nowMs,
    Logger? logger,
  }) : _onReceiveSystemStats = onReceiveSystemStats,
       _onReceiveSystemStatsHistory = onReceiveSystemStatsHistory,
       _volumeUpdates = volumeUpdates,
       _sliderValues = sliderValues,
       _mediaStateUpdates = mediaStateUpdates,
       _callAudioState = callAudioState,
       _displayState = displayState,
       _powerSchedule = powerSchedule,
       _deckUpdated = deckUpdated,
       _iconPacksUpdated = iconPacksUpdated,
       _muteStates = muteStates,
       _discordState = discordState,
       _deckLayout = deckLayout,
       _mediaPlaying = mediaPlaying,
       _obsState = obsState,
       _tuyaStateMerger = tuyaStateMerger,
       _providerStateRegistry = providerStateRegistry,
       _autoProfile = autoProfile,
       _onRingDevice = onRingDevice,
       _onReceiveSharePush = onReceiveSharePush,
       _onReceiveClipboardUpdate = onReceiveClipboardUpdate,
       _onReceiveClipboardImageUpdate = onReceiveClipboardImageUpdate,
       _onReceiveNotificationAction = onReceiveNotificationAction,
       _onReceivePhoneMediaState = onReceivePhoneMediaState,
       _onPhoneMediaCommand = onPhoneMediaCommand,
       _nowMs = nowMs ?? _defaultNowMs,
       _logger = logger ?? Logger('SignalRHubEventBinder');

  static int _defaultNowMs() => DateTime.now().millisecondsSinceEpoch;

  final void Function(List<Object?>? arguments) _onReceiveSystemStats;
  final void Function(List<Object?>? arguments) _onReceiveSystemStatsHistory;
  final Signal<Map<String, dynamic>> _volumeUpdates;
  final Signal<Map<String, SliderValue>>? _sliderValues;
  final Signal<Map<String, dynamic>?> _mediaStateUpdates;
  final Signal<CallAudioPolicyState?> _callAudioState;
  final Signal<DisplayControlState?>? _displayState;
  final Signal<ScheduledPowerAction?>? _powerSchedule;
  final Signal<int> _deckUpdated;
  final Signal<int>? _iconPacksUpdated;
  final Signal<Map<String, bool>> _muteStates;
  final Signal<Map<String, dynamic>> _discordState;
  final Signal<Map<String, int>> _deckLayout;
  final Signal<bool> _mediaPlaying;
  final Signal<Map<String, dynamic>> _obsState;
  final SignalRTuyaStateMerger _tuyaStateMerger;
  final SignalRProviderStateRegistry _providerStateRegistry;
  final Signal<Map<String, dynamic>> _autoProfile;
  final Future<void> Function(List<Object?>? arguments) _onRingDevice;
  final void Function(List<Object?>? arguments) _onReceiveSharePush;
  final Future<bool> Function(List<Object?>? arguments)
  _onReceiveClipboardUpdate;
  final Future<bool> Function(List<Object?>? arguments)?
  _onReceiveClipboardImageUpdate;
  final Future<void> Function(List<Object?>? arguments)?
  _onReceiveNotificationAction;
  final void Function(List<Object?>? arguments)? _onReceivePhoneMediaState;
  final Future<void> Function(List<Object?>? arguments)? _onPhoneMediaCommand;
  final int Function() _nowMs;
  final Logger _logger;

  /// Binds all hub handlers onto [connection].
  void bindConnection(HubConnection connection) {
    bind(connection.on);
  }

  /// Registers all 18 explicit hub events and the dynamic `_stateEvents` loop
  /// using [onEvent].
  void bind(SignalREventRegistrar onEvent) {
    onEvent('ReceiveSystemStats', _onReceiveSystemStats);
    onEvent('ReceiveSystemStatsHistory', _onReceiveSystemStatsHistory);

    // NEW: Listen for Volume updates
    onEvent('ReceiveVolumeChange', (arguments) {
      if (arguments != null && arguments.isNotEmpty) {
        try {
          final update = arguments[0] as Map<String, dynamic>;
          final deviceId = update['deviceId'] as String;
          final type = update['type'] as String;
          final data = update['data'] as Map<String, dynamic>;

          final current = Map<String, dynamic>.from(_volumeUpdates.value);
          final now = _nowMs();
          final prevEntry = current[deviceId];
          final prevTs = prevEntry is Map ? prevEntry['timestamp'] : null;
          final timestamp = (prevTs is int && now <= prevTs) ? prevTs + 1 : now;
          current[deviceId] = {
            'type': type,
            'data': data,
            'timestamp': timestamp,
          };
          _volumeUpdates.value = current;

          _logger.info('Volume update: $deviceId ($type)');
        } catch (e) {
          _logger.warning('Error parsing ReceiveVolumeChange: $e');
        }
      }
    });

    // NEW: Listen for unified Slider value updates
    onEvent('ReceiveSliderValue', (arguments) {
      if (_sliderValues == null || arguments == null || arguments.isEmpty) {
        return;
      }
      try {
        final raw = arguments[0];
        if (raw is! Map) return;
        final value = SliderValue.fromJson(Map<String, dynamic>.from(raw));
        if (value.target.isEmpty || value.entityId.isEmpty) return;
        final next = Map<String, SliderValue>.from(_sliderValues.value);
        next[value.key] = value;
        _sliderValues.value = next;
      } catch (e) {
        _logger.warning('Error parsing ReceiveSliderValue: $e');
      }
    });

    // NEW: Listen for Media State updates
    onEvent('ReceiveMediaState', (arguments) {
      if (arguments != null && arguments.isNotEmpty) {
        try {
          final update = arguments[0] as Map<String, dynamic>;
          _mediaStateUpdates.value = update;
          _logger.info('Media update: ${update['sessionId']}');
        } catch (e) {
          _logger.warning('Error parsing ReceiveMediaState: $e');
        }
      }
    });

    // Política de áudio durante ligação (banner ativo / retomado no PC).
    onEvent('ReceiveCallAudioState', (arguments) {
      if (arguments != null && arguments.isNotEmpty && arguments[0] is Map) {
        try {
          final map = Map<String, dynamic>.from(arguments[0] as Map);
          _callAudioState.value = CallAudioPolicyState.fromJson(map);
        } catch (e) {
          _logger.warning('Error parsing ReceiveCallAudioState: $e');
        }
      }
    });

    // Estado de brilho e modo de projeção dos monitores.
    onEvent('ReceiveDisplayState', (arguments) {
      final target = _displayState;
      if (target != null &&
          arguments != null &&
          arguments.isNotEmpty &&
          arguments[0] is Map) {
        try {
          final map = Map<String, dynamic>.from(arguments[0] as Map);
          target.value = DisplayControlState.fromJson(map);
        } catch (e) {
          _logger.warning('Error parsing ReceiveDisplayState: $e');
        }
      }
    });

    // Agendamento de ação de energia (timer de desligamento/suspensão/reinício).
    onEvent('ReceivePowerSchedule', (arguments) {
      final target = _powerSchedule;
      if (target != null &&
          arguments != null &&
          arguments.isNotEmpty &&
          arguments[0] is Map) {
        try {
          final map = Map<String, dynamic>.from(arguments[0] as Map);
          target.value = ScheduledPowerAction.fromJson(map);
        } catch (e) {
          _logger.warning('Error parsing ReceivePowerSchedule: $e');
        }
      }
    });

    // Deck mudou em outro cliente (ex.: editor no PC) → sinaliza para recarregar.
    onEvent('ReceiveDeckUpdate', (arguments) {
      _deckUpdated.value = _deckUpdated.value + 1;
      _logger.info('Deck update recebido');
    });

    // Pacotes de ícones mudaram no host → recarrega biblioteca nos clientes conectados.
    onEvent('ReceiveIconPacksUpdate', (arguments) {
      final sig = _iconPacksUpdated;
      if (sig != null) {
        sig.value = sig.value + 1;
      }
      _logger.info('Icon packs update recebido');
    });

    // Estado de mute de um processo mudou → atualiza para os botões toggle.
    onEvent('ReceiveMuteState', (arguments) {
      if (arguments != null && arguments.isNotEmpty) {
        try {
          final u = arguments[0] as Map<String, dynamic>;
          final pn = u['processName'] as String?;
          final muted = u['muted'];
          if (pn != null && muted is bool) {
            final cur = Map<String, bool>.from(_muteStates.value);
            cur[pn] = muted;
            _muteStates.value = cur;
          }
        } catch (e) {
          _logger.warning('Error parsing ReceiveMuteState: $e');
        }
      }
    });

    // Estado do Discord mudou (mute/deaf) → atualiza para os botões de Discord.
    onEvent('ReceiveDiscordState', (arguments) {
      if (arguments != null && arguments.isNotEmpty) {
        try {
          _discordState.value = Map<String, dynamic>.from(arguments[0] as Map);
        } catch (e) {
          _logger.warning('Error parsing ReceiveDiscordState: $e');
        }
      }
    });

    // Grade física mudou (o celular reportou) → o configurador web reage.
    onEvent('ReceiveLayoutUpdate', (arguments) {
      if (arguments != null && arguments.isNotEmpty) {
        try {
          final m = arguments[0] as Map;
          _deckLayout.value = {
            'rows': (m['rows'] as num).toInt(),
            'columns': (m['columns'] as num).toInt(),
          };
        } catch (e) {
          _logger.warning('Error parsing ReceiveLayoutUpdate: $e');
        }
      }
    });

    // Estado de reprodução de mídia (tocando?) → botões play/pause do deck refletem.
    onEvent('ReceiveMediaStatus', (arguments) {
      if (arguments != null && arguments.isNotEmpty) {
        try {
          final m = arguments[0] as Map;
          _mediaPlaying.value = m['playing'] == true;
        } catch (e) {
          _logger.warning('Error parsing ReceiveMediaStatus: $e');
        }
      }
    });

    // Estado do OBS mudou (cena/gravando/transmitindo) → botões do deck refletem.
    onEvent('ReceiveObsState', (arguments) {
      if (arguments != null && arguments.isNotEmpty) {
        try {
          _obsState.value = Map<String, dynamic>.from(arguments[0] as Map);
        } catch (e) {
          _logger.warning('Error parsing ReceiveObsState: $e');
        }
      }
    });

    // Snapshot completo do plugin Tuya (conectou, reenumerou dispositivos).
    onEvent('ReceiveTuyaState', _tuyaStateMerger.handleReceiveTuyaState);

    // Fase de um botão (enviando/confirmado/falha/offline/desatualizado), publicada pelo
    // TuyaService a partir do push real. Fundida em snapshot['buttons'] por "id/code".
    onEvent(
      'ReceiveTuyaButtonState',
      _tuyaStateMerger.handleReceiveTuyaButtonState,
    );

    // Um aparelho mudou de estado (push MQTT). Chega só o que mudou; fundimos no
    // snapshot pra que o botão do deck repinte sem uma nova ida ao servidor.
    onEvent(
      'ReceiveTuyaDeviceState',
      _tuyaStateMerger.handleReceiveTuyaDeviceState,
    );

    _providerStateRegistry.bindAll(onEvent);

    onEvent('ReceiveAutoProfile', (arguments) {
      if (arguments == null || arguments.isEmpty) return;
      try {
        _autoProfile.value = Map<String, dynamic>.from(arguments[0] as Map);
      } catch (e) {
        _logger.warning('Error parsing ReceiveAutoProfile: $e');
      }
    });

    onEvent('RingDevice', (arguments) {
      unawaited(_onRingDevice(arguments));
    });

    onEvent('ReceiveSharePush', _onReceiveSharePush);
    onEvent('ReceiveClipboardUpdate', (arguments) {
      unawaited(_onReceiveClipboardUpdate(arguments));
    });
    if (_onReceiveClipboardImageUpdate != null) {
      onEvent('ReceiveClipboardImageUpdate', (arguments) {
        unawaited(_onReceiveClipboardImageUpdate(arguments));
      });
    }
    if (_onReceiveNotificationAction != null) {
      onEvent('ReceiveNotificationAction', (arguments) {
        unawaited(_onReceiveNotificationAction(arguments));
      });
    }
    if (_onReceivePhoneMediaState != null) {
      onEvent('ReceivePhoneMediaState', _onReceivePhoneMediaState);
    }
    if (_onPhoneMediaCommand != null) {
      onEvent('PhoneMediaCommand', (arguments) {
        unawaited(_onPhoneMediaCommand(arguments));
      });
    }
  }
}
