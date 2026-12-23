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
  late final callAudioState = signal<CallAudioPolicyState?>(null);
  late final isUpdatingCallAudio = signal(false);

  int _pendingInitialLoads = 0;

  Timer? _pollingTimer;
  Timer? _mediaRefreshDebounce;
  Future<void>? _inFlightMediaRefresh;
  DateTime? _lastMediaRefreshAt;
  bool _disposed = false;
  final Map<String, ({String trackKey, String? thumbnailBase64})>
      _mediaThumbnailCache = {};
  final Set<String> _inFlightThumbnailKeys = {};
  final Map<String, int> _lastVolumeUpdateTimestamps = {};
  void Function()? _volumeSubDispose;
  void Function()? _mediaSubDispose;
  void Function()? _connectionSubDispose;
  void Function()? _mediaSessionsSubDispose;
  void Function()? _callAudioSubDispose;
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
      _applyMediaStateUpdate(update);
      _scheduleCoalescedMediaRefresh();
    });

    _volumeSubDispose = _signalR.volumeUpdates.subscribe(_handleVolumeUpdates);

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

    callAudioState.value = _signalR.callAudioState.value;
    _callAudioSubDispose = _signalR.callAudioState.subscribe((state) {
      callAudioState.value = state;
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
    fetchCallAudioState();

    // Poll every 60 seconds (SignalR handles real-time updates)
    _pollingTimer = Timer.periodic(const Duration(seconds: 60), (_) {
      fetchOutputs();
      fetchInputs();
      fetchDefaultDevices();
      fetchMediaSessions();
      fetchCallAudioState();
    });
  }

  Future<void> fetchCallAudioState() async {
    try {
      callAudioState.value = await _client.getCallAudioState();
    } on CallAudioUnsupportedException {
      // Servidor PC anterior ao recurso de call-audio: degrada em silêncio na tela de áudio.
    } catch (e) {
      debugPrint('DEBUG ERROR (call audio state): $e');
    }
  }

  Future<bool> resumeCallAudio() async {
    if (isUpdatingCallAudio.value) return false;
    isUpdatingCallAudio.value = true;
    try {
      final result = await _client.resumeCallAudio();
      callAudioState.value = result.state;
      commandError.value = null;
      unawaited(fetchMediaSessions());
      unawaited(fetchOutputs());
      return true;
    } catch (e) {
      commandError.value = friendlyPcError(e);
      debugPrint('DEBUG ERROR (resume call audio): $e');
      return false;
    } finally {
      isUpdatingCallAudio.value = false;
    }
  }

  Future<bool> dismissCallAudio() async {
    if (isUpdatingCallAudio.value) return false;
    isUpdatingCallAudio.value = true;
    try {
      final result = await _client.dismissCallAudio();
      callAudioState.value = result.state;
      commandError.value = null;
      return true;
    } catch (e) {
      commandError.value = friendlyPcError(e);
      debugPrint('DEBUG ERROR (dismiss call audio): $e');
      return false;
    } finally {
      isUpdatingCallAudio.value = false;
    }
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

  void _handleVolumeUpdates(Map<String, dynamic> updates) {
    if (updates.isEmpty) return;

    var needsFetchOutputs = false;
    var needsFetchInputs = false;

    for (final entry in updates.entries) {
      final deviceId = entry.key;
      final rawPayload = entry.value;
      if (rawPayload is! Map) continue;

      final rawTimestamp = rawPayload['timestamp'];
      if (rawTimestamp is num) {
        final timestamp = rawTimestamp.toInt();
        final lastTimestamp = _lastVolumeUpdateTimestamps[deviceId];
        if (lastTimestamp != null && timestamp <= lastTimestamp) {
          continue;
        }
        _lastVolumeUpdateTimestamps[deviceId] = timestamp;
      }

      final type = rawPayload['type']?.toString().toLowerCase();
      if (type != 'output' && type != 'input') continue;
      final isInput = type == 'input';

      final rawData = rawPayload['data'];
      if (rawData is! Map) {
        if (isInput) {
          needsFetchInputs = true;
        } else {
          needsFetchOutputs = true;
        }
        continue;
      }

      try {
        final dataMap = Map<String, dynamic>.from(rawData);
        final applied = dataMap.containsKey('channels')
            ? _applyMixerMaster(
                deviceId,
                MixerMaster.fromJson(dataMap),
                isInput: isInput,
              )
            : _patchMixerDevice(deviceId, dataMap, isInput: isInput);

        if (!applied) {
          if (isInput) {
            needsFetchInputs = true;
          } else {
            needsFetchOutputs = true;
          }
        }
      } catch (e) {
        debugPrint('DEBUG ERROR (SignalR volume update for $deviceId): $e');
        if (isInput) {
          needsFetchInputs = true;
        } else {
          needsFetchOutputs = true;
        }
      }
    }

    if (needsFetchOutputs) {
      unawaited(fetchOutputs());
    }
    if (needsFetchInputs) {
      unawaited(fetchInputs());
    }
  }

  bool _applyMixerMaster(
    String deviceId,
    MixerMaster master, {
    required bool isInput,
  }) {
    final targetSignal = isInput ? inputs : outputs;
    final list = targetSignal.value;
    final index = list.indexWhere(
      (entity) => entity.id == deviceId || entity.device.id == deviceId,
    );
    if (index == -1) return false;

    final existing = list[index];
    final updatedList = List<MixerEntity>.of(list);
    updatedList[index] = MixerEntity(
      device: master,
      config: existing.config,
      id: existing.id ?? master.id ?? deviceId,
      volume: master.volume,
      mute: master.mute,
    );
    targetSignal.value = updatedList;
    return true;
  }

  bool _patchMixerDevice(
    String deviceId,
    Map<String, dynamic> data, {
    required bool isInput,
  }) {
    final targetSignal = isInput ? inputs : outputs;
    final list = targetSignal.value;
    final index = list.indexWhere(
      (entity) => entity.id == deviceId || entity.device.id == deviceId,
    );
    if (index == -1) return false;

    final rawVolume = data['volume'];
    final rawMute = data['mute'];
    final rawTitle = data['title'];

    if (rawVolume != null && rawVolume is! num) {
      throw const FormatException('Invalid volume in DeviceAudioState payload');
    }
    if (rawMute != null && rawMute is! bool) {
      throw const FormatException('Invalid mute in DeviceAudioState payload');
    }
    if (rawTitle != null && rawTitle is! String) {
      throw const FormatException('Invalid title in DeviceAudioState payload');
    }
    if (rawVolume == null && rawMute == null && rawTitle == null) {
      throw const FormatException('Empty DeviceAudioState payload');
    }

    final existingDevice = list[index].device;
    final patchedMaster = MixerMaster(
      id: existingDevice.id ??
          (data['id'] is String ? data['id'] as String : deviceId),
      title: rawTitle is String && rawTitle.isNotEmpty
          ? rawTitle
          : existingDevice.title,
      description: existingDevice.description,
      volume: rawVolume is num ? rawVolume.toInt() : existingDevice.volume,
      icon: existingDevice.icon,
      mute: rawMute is bool ? rawMute : existingDevice.mute,
      channels: existingDevice.channels,
    );

    return _applyMixerMaster(deviceId, patchedMaster, isInput: isInput);
  }

  // Send volume change and apply returned device state in place
  Future<void> setVolume(String id, int volume, {bool isInput = false}) async {
    try {
      final data = MixerData(volume: volume);
      final updated = isInput
          ? await _client.setInput(id, data)
          : await _client.setOutput(id, data);
      commandError.value = null;
      if (!_applyMixerMaster(id, updated, isInput: isInput)) {
        unawaited(isInput ? fetchInputs() : fetchOutputs());
      }
    } catch (e) {
      commandError.value = friendlyPcError(e);
    }
  }

  /// Ajusta o volume da saída padrão do PC em `delta` pontos percentuais (0..100).
  /// Faz fallback para a primeira saída disponível quando `defaultOutputId` não está definido
  /// ou não corresponde a nenhuma saída atual, e evita chamadas de rede em lista vazia ou nos limites.
  Future<void> stepDefaultOutputVolume(int delta) async {
    final list = outputs.value;
    if (list.isEmpty || delta == 0) return;

    final preferredId = defaultOutputId.value;
    var target = list.first;
    if (preferredId != null && preferredId.isNotEmpty) {
      for (final entity in list) {
        if (entity.id == preferredId || entity.device.id == preferredId) {
          target = entity;
          break;
        }
      }
    }

    final targetId = target.id ?? target.device.id;
    if (targetId == null || targetId.isEmpty) return;

    final currentVolume = target.volume;
    final nextVolume = (currentVolume + delta).clamp(0, 100);
    if (nextVolume == currentVolume) return;

    await setVolume(targetId, nextVolume);
  }

  Future<void> toggleMute(String id, bool currentMute,
      {bool isInput = false}) async {
    try {
      final data = MixerData(mute: !currentMute);
      final updated = isInput
          ? await _client.setInput(id, data)
          : await _client.setOutput(id, data);
      commandError.value = null;
      if (!_applyMixerMaster(id, updated, isInput: isInput)) {
        unawaited(isInput ? fetchInputs() : fetchOutputs());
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
      final updated = isInput
          ? await _client.setInput(deviceId, data)
          : await _client.setOutput(deviceId, data);
      commandError.value = null;
      if (!_applyMixerMaster(deviceId, updated, isInput: isInput)) {
        unawaited(isInput ? fetchInputs() : fetchOutputs());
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
      final updated = isInput
          ? await _client.setInput(deviceId, data)
          : await _client.setOutput(deviceId, data);
      commandError.value = null;
      if (!_applyMixerMaster(deviceId, updated, isInput: isInput)) {
        unawaited(isInput ? fetchInputs() : fetchOutputs());
      }
    } catch (e) {
      commandError.value = friendlyPcError(e);
    }
  }

  void dispose() {
    _disposed = true;
    stopPolling();
    _mediaRefreshDebounce?.cancel();
    _mediaRefreshDebounce = null;
    _mediaThumbnailCache.clear();
    _inFlightThumbnailKeys.clear();
    _lastVolumeUpdateTimestamps.clear();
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
    _callAudioSubDispose?.call();
    _callAudioSubDispose = null;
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
  late final selectedMediaSessionId = signal<String?>(null);

  void selectMediaSession(String? sessionId) {
    selectedMediaSessionId.value = sessionId;
  }

  MediaSession? get selectedMediaSession {
    final sessions = mediaSessions.value;
    if (sessions.isEmpty) return null;
    final selectedId = selectedMediaSessionId.value;
    if (selectedId != null && sessions.containsKey(selectedId)) {
      return sessions[selectedId];
    }
    final fallbackId = _defaultMediaSessionId(sessions);
    return fallbackId != null ? sessions[fallbackId] : null;
  }

  String? _defaultMediaSessionId(Map<String, MediaSession> sessions) {
    if (sessions.isEmpty) return null;
    for (final entry in sessions.entries) {
      if (entry.value.isPlaying) return entry.key;
    }
    return sessions.keys.first;
  }

  void _applyMediaStateUpdate(Map<String, dynamic> update) {
    final sid = update['sessionId']?.toString();
    if (sid == null) return;
    final known = mediaSessions.value[sid];
    if (known == null) return;

    final playing = update['playing'];
    final position = update['position'];
    if (playing is! bool && position is! num) return;

    mediaSessions.value = {
      ...mediaSessions.value,
      sid: known.copyWith(
        playbackStatus:
            playing is bool ? (playing ? 'Playing' : 'Paused') : null,
        position: position is num ? position.toDouble() : null,
        positionUpdatedAtUtc: position is num ? DateTime.now().toUtc() : null,
      ),
    };
  }

  static const Duration _mediaRefreshCoalesceWindow =
      Duration(milliseconds: 400);

  String _mediaTrackKey(MediaSession session) =>
      '${session.id ?? ''}\u0000${session.title ?? ''}\u0000${session.artist ?? ''}\u0000${session.albumTitle ?? ''}';

  void _scheduleCoalescedMediaRefresh() {
    if (_disposed) return;
    if (_inFlightMediaRefresh != null) return;
    final lastFetch = _lastMediaRefreshAt;
    if (lastFetch != null &&
        DateTime.now().difference(lastFetch) < _mediaRefreshCoalesceWindow) {
      return;
    }
    _mediaRefreshDebounce?.cancel();
    _mediaRefreshDebounce = Timer(_mediaRefreshCoalesceWindow, () {
      if (_disposed) return;
      unawaited(fetchMediaSessions());
    });
  }

  Future<void> fetchMediaSessions() {
    if (_disposed) return Future.value();
    final existing = _inFlightMediaRefresh;
    if (existing != null) return existing;

    _mediaRefreshDebounce?.cancel();
    _mediaRefreshDebounce = null;
    _lastMediaRefreshAt = DateTime.now();

    final future = _fetchMediaSessionsInternal();
    _inFlightMediaRefresh = future;
    return future.whenComplete(() {
      if (identical(_inFlightMediaRefresh, future)) {
        _inFlightMediaRefresh = null;
      }
      _lastMediaRefreshAt = DateTime.now();
    });
  }

  Future<void> _fetchMediaSessionsInternal() async {
    try {
      final sessions = await _client.getMediaSessions(includeThumbnails: false);
      if (_disposed) return;
      debugPrint('DEBUG: Fetched ${sessions.length} media sessions');
      // Convert list to map by ID for easy lookup and preserve cached thumbnails
      // for unchanged tracks while fetching covers only when track metadata changes.
      final sessionMap = <String, MediaSession>{};
      final thumbnailsToFetch = <({String id, String trackKey})>[];
      for (final session in sessions) {
        final id = session.id;
        if (id == null) continue;
        final trackKey = _mediaTrackKey(session);
        final cached = _mediaThumbnailCache[id];

        if (session.thumbnailBase64 != null &&
            session.thumbnailBase64!.isNotEmpty) {
          _mediaThumbnailCache[id] = (
            trackKey: trackKey,
            thumbnailBase64: session.thumbnailBase64,
          );
          sessionMap[id] = session;
        } else if (cached != null && cached.trackKey == trackKey) {
          sessionMap[id] = cached.thumbnailBase64 != null
              ? session.copyWith(thumbnailBase64: cached.thumbnailBase64)
              : session;
        } else {
          _mediaThumbnailCache.remove(id);
          sessionMap[id] = session;
          if (session.hasThumbnail) {
            thumbnailsToFetch.add((id: id, trackKey: trackKey));
          }
        }
        debugPrint(
            'DEBUG: Media session ID: ${session.id} - Title: ${session.title}');
      }

      _mediaThumbnailCache.removeWhere((id, _) => !sessionMap.containsKey(id));
      mediaSessions.value = sessionMap;
      final current = selectedMediaSessionId.value;
      if (current == null || !sessionMap.containsKey(current)) {
        selectedMediaSessionId.value = _defaultMediaSessionId(sessionMap);
      }

      for (final item in thumbnailsToFetch) {
        unawaited(_fetchSessionThumbnail(item.id, item.trackKey));
      }
    } catch (e) {
      debugPrint('DEBUG ERROR (media sessions): $e');
    }
  }

  Future<void> _fetchSessionThumbnail(String sessionId, String trackKey) async {
    if (_disposed) return;
    if (!_inFlightThumbnailKeys.add(trackKey)) return;
    try {
      final detailed = await _client.getMediaSession(
        sessionId,
        includeThumbnails: true,
      );
      if (_disposed) return;
      final current = mediaSessions.value[sessionId];
      if (current == null || _mediaTrackKey(current) != trackKey) {
        return;
      }
      final thumb = detailed.thumbnailBase64;
      _mediaThumbnailCache[sessionId] = (
        trackKey: trackKey,
        thumbnailBase64: (thumb != null && thumb.isNotEmpty) ? thumb : null,
      );
      if (thumb != null && thumb.isNotEmpty) {
        mediaSessions.value = {
          ...mediaSessions.value,
          sessionId: current.copyWith(
            thumbnailBase64: thumb,
            hasThumbnail: true,
          ),
        };
      }
    } catch (e) {
      debugPrint('DEBUG ERROR (media thumbnail): $e');
    } finally {
      _inFlightThumbnailKeys.remove(trackKey);
    }
  }

  /// Move a posição de reprodução da sessão. Aplica atualização otimista e
  /// desfaz em caso de erro devolvendo uma mensagem amigável.
  Future<String?> seekMediaSession(
    String sessionId,
    double positionSeconds,
  ) async {
    final previous = mediaSessions.value[sessionId];
    var clamped = positionSeconds.isFinite ? positionSeconds : 0.0;
    if (clamped < 0) clamped = 0.0;
    if (previous != null && previous.duration > 0 && clamped > previous.duration) {
      clamped = previous.duration;
    }

    if (previous != null) {
      mediaSessions.value = {
        ...mediaSessions.value,
        sessionId: previous.copyWith(
          position: clamped,
          positionUpdatedAtUtc: DateTime.now().toUtc(),
        ),
      };
    }

    try {
      final result = await _client.seekMediaSession(sessionId, clamped);
      final applied = result['sessionId'] as String? ?? sessionId;
      final appliedPosition =
          result['position'] is num ? (result['position'] as num).toDouble() : clamped;
      final playing = result['playing'];
      final known = mediaSessions.value[applied];
      if (known != null) {
        mediaSessions.value = {
          ...mediaSessions.value,
          applied: known.copyWith(
            position: appliedPosition,
            positionUpdatedAtUtc: DateTime.now().toUtc(),
            playbackStatus:
                playing is bool ? (playing ? 'Playing' : 'Paused') : null,
          ),
        };
      }
      unawaited(fetchMediaSessions());
      return null;
    } catch (e) {
      debugPrint('DEBUG ERROR (seek media session): $e');
      if (previous != null && mediaSessions.value.containsKey(sessionId)) {
        mediaSessions.value = {
          ...mediaSessions.value,
          sessionId: previous,
        };
      }
      unawaited(fetchMediaSessions());
      return describeMediaCommandError(e);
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
