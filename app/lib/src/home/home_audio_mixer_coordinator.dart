import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:command/core/core.dart';
import 'package:command/src/home/friendly_pc_error.dart';
import 'package:command/src/services/signalr_service.dart';

class HomeAudioMixerCoordinator {
  final CommandClient _client;
  final SignalRService _signalR;
  final Signal<String?> _commandError;

  late final outputs = signal<List<MixerEntity>>([]);
  late final inputs = signal<List<MixerEntity>>([]);
  late final defaultOutputId = signal<String?>(null);
  late final defaultInputId = signal<String?>(null);
  late final pendingDefaultDeviceId = signal<String?>(null);
  late final isLoading = signal(false);
  late final error = signal<String?>(null);

  int _pendingInitialLoads = 0;
  final Map<String, int> _lastVolumeUpdateTimestamps = {};
  void Function()? _volumeSubDispose;
  void Function()? _windowsStateSubDispose;

  HomeAudioMixerCoordinator({
    required CommandClient client,
    required SignalRService signalR,
    required Signal<String?> commandError,
  }) : _client = client,
       _signalR = signalR,
       _commandError = commandError {
    _volumeSubDispose = _signalR.volumeUpdates.subscribe(_handleVolumeUpdates);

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

  Future<void> refreshAudio() async {
    await Future.wait([fetchOutputs(), fetchInputs()]);
  }

  Future<void> fetchDefaultDevices() async {
    try {
      final defaults = await _client.getDefaultDevices();
      _applyDefaultDevices(defaults);
    } catch (e) {
      debugPrint('DEBUG ERROR (default devices): $e');
    }
  }

  Future<bool> setDefaultDevice(String id) async {
    if (pendingDefaultDeviceId.value != null) return false;
    pendingDefaultDeviceId.value = id;
    try {
      final defaults = await _client.setDefaultDevice(id);
      _applyDefaultDevices(defaults);
      _commandError.value = null;
      return true;
    } catch (e) {
      _commandError.value = friendlyPcError(e);
      debugPrint('DEBUG ERROR (set default device): $e');
      return false;
    } finally {
      pendingDefaultDeviceId.value = null;
    }
  }

  Future<bool> setAppOutputDevice(int pid, String? deviceId) async {
    try {
      await _client.setAppOutputDevice(pid, deviceId);
      _commandError.value = null;
      await fetchOutputs();
      return true;
    } catch (e) {
      _commandError.value = friendlyPcError(e);
      debugPrint('DEBUG ERROR (set app output device): $e');
      return false;
    }
  }

  Future<void> fetchOutputs() async {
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

      if (res.isNotEmpty) {
        debugPrint(
          'DEBUG: First input device title: ${res.first.device.title}',
        );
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
      id:
          existingDevice.id ??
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

  Future<void> setVolume(String id, int volume, {bool isInput = false}) async {
    try {
      final data = MixerData(volume: volume);
      final updated = isInput
          ? await _client.setInput(id, data)
          : await _client.setOutput(id, data);
      _commandError.value = null;
      if (!_applyMixerMaster(id, updated, isInput: isInput)) {
        unawaited(isInput ? fetchInputs() : fetchOutputs());
      }
    } catch (e) {
      _commandError.value = friendlyPcError(e);
    }
  }

  MixerEntity? _resolveDefaultOutput() {
    final list = outputs.value;
    if (list.isEmpty) return null;
    final preferredId = defaultOutputId.value;
    if (preferredId != null && preferredId.isNotEmpty) {
      for (final entity in list) {
        if (entity.id == preferredId || entity.device.id == preferredId) {
          return entity;
        }
      }
    }
    return list.first;
  }

  int currentDefaultOutputVolume() {
    final target = _resolveDefaultOutput();
    if (target == null) return 50;
    return target.volume.clamp(0, 100);
  }

  void setDefaultOutputVolume(int volume) {
    final target = _resolveDefaultOutput();
    final targetId = target?.id ?? target?.device.id;
    if (targetId == null || targetId.isEmpty) return;
    unawaited(setVolume(targetId, volume.clamp(0, 100)));
  }

  Future<void> stepDefaultOutputVolume(int delta) async {
    if (delta == 0) return;
    final target = _resolveDefaultOutput();
    if (target == null) return;

    final targetId = target.id ?? target.device.id;
    if (targetId == null || targetId.isEmpty) return;

    final currentVolume = target.volume;
    final nextVolume = (currentVolume + delta).clamp(0, 100);
    if (nextVolume == currentVolume) return;

    await setVolume(targetId, nextVolume);
  }

  Future<void> toggleMute(
    String id,
    bool currentMute, {
    bool isInput = false,
  }) async {
    try {
      final data = MixerData(mute: !currentMute);
      final updated = isInput
          ? await _client.setInput(id, data)
          : await _client.setOutput(id, data);
      _commandError.value = null;
      if (!_applyMixerMaster(id, updated, isInput: isInput)) {
        unawaited(isInput ? fetchInputs() : fetchOutputs());
      }
    } catch (e) {
      _commandError.value = friendlyPcError(e);
    }
  }

  Future<void> setChannelVolume(
    String deviceId,
    int sessionId,
    int volume, {
    bool isInput = false,
  }) async {
    try {
      final data = MixerData(session: sessionId, volume: volume);
      final updated = isInput
          ? await _client.setInput(deviceId, data)
          : await _client.setOutput(deviceId, data);
      _commandError.value = null;
      if (!_applyMixerMaster(deviceId, updated, isInput: isInput)) {
        unawaited(isInput ? fetchInputs() : fetchOutputs());
      }
    } catch (e) {
      _commandError.value = friendlyPcError(e);
    }
  }

  Future<void> toggleChannelMute(
    String deviceId,
    int sessionId,
    bool currentMute, {
    bool isInput = false,
  }) async {
    try {
      final data = MixerData(session: sessionId, mute: !currentMute);
      final updated = isInput
          ? await _client.setInput(deviceId, data)
          : await _client.setOutput(deviceId, data);
      _commandError.value = null;
      if (!_applyMixerMaster(deviceId, updated, isInput: isInput)) {
        unawaited(isInput ? fetchInputs() : fetchOutputs());
      }
    } catch (e) {
      _commandError.value = friendlyPcError(e);
    }
  }

  void dispose() {
    _lastVolumeUpdateTimestamps.clear();
    _volumeSubDispose?.call();
    _volumeSubDispose = null;
    _windowsStateSubDispose?.call();
    _windowsStateSubDispose = null;
  }
}
