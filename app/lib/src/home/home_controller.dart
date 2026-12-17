import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:command/core/core.dart';
import 'package:command/src/home/friendly_pc_error.dart';
import 'package:command/src/home/media_command_error.dart';
import 'package:command/src/services/mobile_notification_service.dart';
import 'package:command/src/services/signalr_service.dart';

class HomeController {
  final CommandClient _client;
  final SignalRService _signalR;
  final MobileNotificationService _notifications;

  late final outputs = signal<List<MixerEntity>>([]);
  late final inputs = signal<List<MixerEntity>>([]);
  late final defaultOutputId = signal<String?>(null);
  late final defaultInputId = signal<String?>(null);
  late final isLoading = signal(false);
  late final error = signal<String?>(null);
  late final commandError = signal<String?>(null);
  late final isFullscreen = signal(false);

  int _pendingInitialLoads = 0;

  Timer? _pollingTimer;
  Timer? _signalRRefreshDebounce;
  Timer? _mediaRefreshDebounce;
  void Function()? _volumeSubDispose;
  void Function()? _mediaSubDispose;
  void Function()? _connectionSubDispose;
  void Function()? _mediaSessionsSubDispose;
  String? _activeMediaNotificationSessionId;
  void Function()? _windowsStateSubDispose;

  HomeController({
    CommandClient? client,
    SignalRService? signalR,
    MobileNotificationService? notificationService,
  })  : _client = client ?? Injector.get<CommandClient>(),
        _signalR = signalR ?? Injector.get<SignalRService>(),
        _notifications =
            notificationService ?? MobileNotificationService.instance {
    // Subscribe to SignalR volume updates and refresh when they arrive.
    // Guarda o dispose da assinatura pra cancelar no dispose() — senao o callback
    // continua vivo e dispara fetch num controller ja descartado (leak + erro).
    // Estado de midia mudou em OUTRO lugar (botao do deck, outro celular): recarrega
    // o card de midia. Sem isto, o app so descobria a troca no poll de 60s.
    _mediaSubDispose = _signalR.mediaStateUpdates.subscribe((update) {
      if (update == null) return;
      _mediaRefreshDebounce?.cancel();
      _mediaRefreshDebounce =
          Timer(const Duration(milliseconds: 400), fetchMediaSessions);
    });

    _volumeSubDispose = _signalR.volumeUpdates.subscribe((updates) {
      if (updates.isEmpty) return;

      // Debounce to avoid excessive refreshes during rapid slider changes
      _signalRRefreshDebounce?.cancel();
      _signalRRefreshDebounce = Timer(const Duration(milliseconds: 500), () {
        fetchOutputs();
        fetchInputs();
      });
    });

    _connectionSubDispose = _signalR.connectionStatus.subscribe((_) {
      _syncMediaControlsNotification();
    });

    _mediaSessionsSubDispose = mediaSessions.subscribe((_) {
      _syncMediaControlsNotification();
    });

    _notifications.onMediaAction = _handleMediaNotificationAction;

    _signalR.listenState('ReceiveWindowsState');
    _windowsStateSubDispose = _signalR.actionStates.subscribe((states) {
      final ws = states['ReceiveWindowsState'];
      if (ws == null) return;
      _applyDefaultDevices(ws);
    });
  }

  void _applyDefaultDevices(Map<String, dynamic> state) {
    if (state.containsKey('defaultOutput')) {
      defaultOutputId.value = state['defaultOutput'] as String?;
    }
    if (state.containsKey('defaultInput')) {
      defaultInputId.value = state['defaultInput'] as String?;
    }
  }

  void clearCommandError() {
    commandError.value = null;
  }

  Future<void> refreshAudio() async {
    await Future.wait([fetchOutputs(), fetchInputs()]);
  }

  void startPolling() {
    // Initial fetch
    fetchOutputs();
    fetchInputs();
    fetchDefaultDevices();
    fetchMediaSessions();

    // Poll every 60 seconds (SignalR handles real-time updates)
    _pollingTimer = Timer.periodic(const Duration(seconds: 60), (_) {
      fetchOutputs();
      fetchInputs();
      fetchDefaultDevices();
      fetchMediaSessions();
    });
  }

  void stopPolling() {
    _pollingTimer?.cancel();
    _pollingTimer = null;
  }

  Future<void> fetchDefaultDevices() async {
    try {
      final defaults = await _client.getDefaultDevices();
      _applyDefaultDevices(defaults);
    } catch (e) {
      debugPrint('DEBUG ERROR (default devices): $e');
    }
  }

  Future<void> setDefaultDevice(String id) async {
    try {
      final defaults = await _client.setDefaultDevice(id);
      _applyDefaultDevices(defaults);
    } catch (e) {
      error.value = e.toString();
      debugPrint('DEBUG ERROR (set default device): $e');
    }
  }

  Future<void> fetchOutputs() async {
    // Don't show loading on periodic refresh
    final isInitialLoad = outputs.value.isEmpty;
    if (isInitialLoad) {
      _pendingInitialLoads++;
      isLoading.value = true;
    }

    try {
      final res = await _client.getOutputs();
      outputs.value = res;
      error.value = null;
    } catch (e) {
      error.value = e.toString();
      debugPrint('DEBUG ERROR (outputs): $e');
    } finally {
      if (isInitialLoad) {
        _pendingInitialLoads = (_pendingInitialLoads - 1).clamp(0, 999);
        isLoading.value = _pendingInitialLoads > 0;
      }
    }
  }

  Future<void> fetchInputs() async {
    // Don't show loading on periodic refresh
    final isInitialLoad = inputs.value.isEmpty;
    if (isInitialLoad) {
      _pendingInitialLoads++;
      isLoading.value = true;
    }

    try {
      debugPrint('DEBUG: Fetching inputs...');
      final res = await _client.getInputs();
      debugPrint('DEBUG: Got ${res.length} input devices');
      inputs.value = res;
      error.value = null;

      // Debug: Print first input device
      if (res.isNotEmpty) {
        debugPrint('DEBUG: First input device title: ${res.first.device.title}');
      } else {
        debugPrint('DEBUG: No input devices found');
      }
    } catch (e) {
      error.value = e.toString();
      debugPrint('DEBUG ERROR (inputs): $e');
    } finally {
      if (isInitialLoad) {
        _pendingInitialLoads = (_pendingInitialLoads - 1).clamp(0, 999);
        isLoading.value = _pendingInitialLoads > 0;
      }
    }
  }

  // Send volume change and refresh immediately
  Future<void> setVolume(String id, int volume, {bool isInput = false}) async {
    try {
      final data = MixerData(volume: volume);
      if (isInput) {
        await _client.setInput(id, data);
        commandError.value = null;
        unawaited(fetchInputs());
      } else {
        await _client.setOutput(id, data);
        commandError.value = null;
        // Refresh immediately - slider won't jump because of _isDragging flag
        unawaited(fetchOutputs());
      }
    } catch (e) {
      commandError.value = friendlyPcError(e);
    }
  }

  Future<void> toggleMute(String id, bool currentMute,
      {bool isInput = false}) async {
    try {
      final data = MixerData(mute: !currentMute);
      if (isInput) {
        await _client.setInput(id, data);
        commandError.value = null;
        unawaited(fetchInputs());
      } else {
        await _client.setOutput(id, data);
        commandError.value = null;
        // Refresh immediately on mute for instant feedback
        unawaited(fetchOutputs());
      }
    } catch (e) {
      commandError.value = friendlyPcError(e);
    }
  }

  Future<void> setChannelVolume(
      String deviceId, int sessionId, int volume,
      {bool isInput = false}) async {
    try {
      final data = MixerData(session: sessionId, volume: volume);
      if (isInput) {
        await _client.setInput(deviceId, data);
        commandError.value = null;
        unawaited(fetchInputs());
      } else {
        await _client.setOutput(deviceId, data);
        commandError.value = null;
        // Refresh immediately - slider won't jump because of _isDragging flag
        unawaited(fetchOutputs());
      }
    } catch (e) {
      commandError.value = friendlyPcError(e);
    }
  }

  Future<void> toggleChannelMute(
      String deviceId, int sessionId, bool currentMute,
      {bool isInput = false}) async {
    try {
      final data = MixerData(session: sessionId, mute: !currentMute);
      if (isInput) {
        await _client.setInput(deviceId, data);
        commandError.value = null;
        unawaited(fetchInputs());
      } else {
        await _client.setOutput(deviceId, data);
        commandError.value = null;
        unawaited(fetchOutputs());
      }
    } catch (e) {
      commandError.value = friendlyPcError(e);
    }
  }

  void dispose() {
    stopPolling();
    _signalRRefreshDebounce?.cancel();
    _mediaRefreshDebounce?.cancel();
    _volumeSubDispose?.call();
    _volumeSubDispose = null;
    _mediaSubDispose?.call();
    _mediaSubDispose = null;
    _connectionSubDispose?.call();
    _connectionSubDispose = null;
    _mediaSessionsSubDispose?.call();
    _mediaSessionsSubDispose = null;
    if (_notifications.onMediaAction == _handleMediaNotificationAction) {
      _notifications.onMediaAction = null;
    }
    _activeMediaNotificationSessionId = null;
    unawaited(_notifications.cancelMediaControlsNotification());
    _windowsStateSubDispose?.call();
    _windowsStateSubDispose = null;
  }

  MediaSession? _pickActiveMediaSession() {
    final sessions = mediaSessions.value.values
        .where((s) => s.id != null && (!s.ambiguous || s.resolvedByPlaying))
        .toList();
    if (sessions.isEmpty) return null;
    for (final s in sessions) {
      if (s.isPlaying) return s;
    }
    return sessions.first;
  }

  void _syncMediaControlsNotification() {
    final connected = _signalR.connectionStatus.value == 'Connected';
    if (!connected) {
      if (_activeMediaNotificationSessionId != null) {
        _activeMediaNotificationSessionId = null;
        unawaited(_notifications.cancelMediaControlsNotification());
      }
      return;
    }

    final active = _pickActiveMediaSession();
    if (active == null || active.id == null) {
      if (_activeMediaNotificationSessionId != null) {
        _activeMediaNotificationSessionId = null;
        unawaited(_notifications.cancelMediaControlsNotification());
      }
      return;
    }

    _activeMediaNotificationSessionId = active.id;
    unawaited(
      _notifications.showMediaControlsNotification(
        title: active.title ?? 'Mídia no PC',
        artist: active.artist,
        isPlaying: active.isPlaying,
        canGoPrevious: active.canGoPrevious,
        canPlayPause: active.canPlayPause,
        canGoNext: active.canGoNext,
      ),
    );
  }

  void _handleMediaNotificationAction(String command) {
    final sessionId =
        _activeMediaNotificationSessionId ?? _pickActiveMediaSession()?.id;
    if (sessionId == null) return;
    unawaited(sendMediaCommand(sessionId, command));
  }

  void toggleFullscreen() {
    isFullscreen.value = !isFullscreen.value;
  }

  // Media Control methods
  late final mediaSessions = signal<Map<String, MediaSession>>({});

  Future<void> fetchMediaSessions() async {
    try {
      final sessions = await _client.getMediaSessions();
      debugPrint('DEBUG: Fetched ${sessions.length} media sessions');
      // Convert list to map by ID for easy lookup
      final sessionMap = <String, MediaSession>{};
      for (final session in sessions) {
        if (session.id != null) {
          sessionMap[session.id!] = session;
          debugPrint(
              'DEBUG: Media session ID: ${session.id} - Title: ${session.title}');
        }
      }
      mediaSessions.value = sessionMap;
    } catch (e) {
      debugPrint('DEBUG ERROR (media sessions): $e');
    }
  }

  /// Devolve null se o PC aplicou o comando, ou o texto do motivo da recusa. O backend
  /// nunca manda o comando para outra sessão; quem chama deve mostrar o texto.
  Future<String?> sendMediaCommand(String sessionId, String command) async {
    try {
      // A resposta ja traz o estado logo apos o comando — antes havia um
      // Future.delayed(500ms) as cegas antes de recarregar tudo, que tanto podia
      // ser cedo demais (voltava o estado velho) quanto atraso puro na UI.
      final result = await _client.sendMediaCommand(sessionId, command);

      final playing = result['playing'];
      // O backend redireciona o comando quando o id salvo nao existe mais, entao
      // o estado tem que ser aplicado na sessao que REALMENTE recebeu.
      final applied = result['sessionId'] as String? ?? sessionId;

      if (playing is bool) {
        final known = mediaSessions.value[applied];
        if (known != null) {
          mediaSessions.value = {
            ...mediaSessions.value,
            applied: known.copyWith(
                playbackStatus: playing ? 'Playing' : 'Paused'),
          };
        }
      }

      // Recarrega para pegar faixa/capa novas (next/previous trocam a musica).
      unawaited(fetchMediaSessions());
      return null;
    } catch (e) {
      debugPrint('DEBUG ERROR (send media command): $e');
      // A lista pode estar velha (sessão fechada, aba nova): recarrega.
      unawaited(fetchMediaSessions());
      return describeMediaCommandError(e);
    }
  }
}
