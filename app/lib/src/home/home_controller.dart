import 'dart:async';
import 'package:command/core/core.dart';
import 'package:command/src/home/home_android_media_bridge_coordinator.dart';
import 'package:command/src/home/home_audio_mixer_coordinator.dart';
import 'package:command/src/home/home_call_audio_coordinator.dart';
import 'package:command/src/home/home_media_session_coordinator.dart';
import 'package:command/src/services/android_media_session_bridge.dart';
import 'package:command/src/services/mobile_notification_service.dart';
import 'package:command/src/services/signalr_service.dart';

class HomeController {
  late final HomeAudioMixerCoordinator _mixer;
  late final HomeCallAudioCoordinator _callAudio;
  late final HomeMediaSessionCoordinator _media;
  late final HomeAndroidMediaBridgeCoordinator _androidBridge;

  final Signal<String?> commandError = signal<String?>(null);
  final Signal<bool> isFullscreen = signal(false);

  Timer? _pollingTimer;

  HomeController({
    CommandClient? client,
    SignalRService? signalR,
    MobileNotificationService? notificationService,
    AndroidMediaSessionBridge? mediaSessionBridge,
  }) {
    final resolvedClient = client ?? Injector.get<CommandClient>();
    final resolvedSignalR = signalR ?? Injector.get<SignalRService>();
    final resolvedNotifications =
        notificationService ?? MobileNotificationService.instance;
    final resolvedBridge =
        mediaSessionBridge ?? AndroidMediaSessionBridge.instance;

    _media = HomeMediaSessionCoordinator(
      client: resolvedClient,
      signalR: resolvedSignalR,
    );
    _mixer = HomeAudioMixerCoordinator(
      client: resolvedClient,
      signalR: resolvedSignalR,
      commandError: commandError,
    );
    _androidBridge = HomeAndroidMediaBridgeCoordinator(
      signalR: resolvedSignalR,
      notifications: resolvedNotifications,
      mediaSessionBridge: resolvedBridge,
      mediaSessions: _media.mediaSessions,
      pickActiveMediaSession: _media.pickActiveMediaSession,
      currentDefaultOutputVolume: _mixer.currentDefaultOutputVolume,
      sendMediaCommand: _media.sendMediaCommand,
      seekMediaSession: _media.seekMediaSession,
      setDefaultOutputVolume: _mixer.setDefaultOutputVolume,
      stepDefaultOutputVolume: _mixer.stepDefaultOutputVolume,
    );
    _callAudio = HomeCallAudioCoordinator(
      client: resolvedClient,
      signalR: resolvedSignalR,
      commandError: commandError,
    );
  }

  Signal<List<MixerEntity>> get outputs => _mixer.outputs;
  Signal<List<MixerEntity>> get inputs => _mixer.inputs;
  Signal<String?> get defaultOutputId => _mixer.defaultOutputId;
  Signal<String?> get defaultInputId => _mixer.defaultInputId;
  Signal<String?> get pendingDefaultDeviceId => _mixer.pendingDefaultDeviceId;
  Signal<bool> get isLoading => _mixer.isLoading;
  Signal<String?> get error => _mixer.error;

  Signal<CallAudioPolicyState?> get callAudioState => _callAudio.callAudioState;
  Signal<bool> get isUpdatingCallAudio => _callAudio.isUpdatingCallAudio;

  Signal<Map<String, MediaSession>> get mediaSessions => _media.mediaSessions;
  Signal<String?> get selectedMediaSessionId => _media.selectedMediaSessionId;
  MediaSession? get selectedMediaSession => _media.selectedMediaSession;

  void clearCommandError() => commandError.value = null;

  void toggleFullscreen() {
    isFullscreen.value = !isFullscreen.value;
  }

  Future<void> refreshAudio() => _mixer.refreshAudio();

  void startPolling() {
    fetchOutputs();
    fetchInputs();
    fetchDefaultDevices();
    fetchMediaSessions();
    fetchCallAudioState();

    _pollingTimer = Timer.periodic(const Duration(seconds: 60), (_) {
      fetchOutputs();
      fetchInputs();
      fetchDefaultDevices();
      fetchMediaSessions();
      fetchCallAudioState();
    });
  }

  void stopPolling() {
    _pollingTimer?.cancel();
    _pollingTimer = null;
  }

  Future<void> fetchCallAudioState() => _callAudio.fetchCallAudioState();

  Future<bool> resumeCallAudio() => _callAudio.resumeCallAudio(
    onResumed: () {
      unawaited(fetchMediaSessions());
      unawaited(fetchOutputs());
    },
  );

  Future<bool> dismissCallAudio() => _callAudio.dismissCallAudio();

  Future<void> fetchDefaultDevices() => _mixer.fetchDefaultDevices();

  Future<bool> setDefaultDevice(String id) => _mixer.setDefaultDevice(id);

  Future<bool> setAppOutputDevice(int pid, String? deviceId) =>
      _mixer.setAppOutputDevice(pid, deviceId);

  Future<void> fetchOutputs() => _mixer.fetchOutputs();

  Future<void> fetchInputs() => _mixer.fetchInputs();

  Future<void> setVolume(String id, int volume, {bool isInput = false}) =>
      _mixer.setVolume(id, volume, isInput: isInput);

  Future<void> stepDefaultOutputVolume(int delta) =>
      _mixer.stepDefaultOutputVolume(delta);

  Future<void> toggleMute(
    String id,
    bool currentMute, {
    bool isInput = false,
  }) => _mixer.toggleMute(id, currentMute, isInput: isInput);

  Future<void> setChannelVolume(
    String deviceId,
    int sessionId,
    int volume, {
    bool isInput = false,
  }) => _mixer.setChannelVolume(deviceId, sessionId, volume, isInput: isInput);

  Future<void> toggleChannelMute(
    String deviceId,
    int sessionId,
    bool currentMute, {
    bool isInput = false,
  }) => _mixer.toggleChannelMute(
    deviceId,
    sessionId,
    currentMute,
    isInput: isInput,
  );

  void selectMediaSession(String? sessionId) =>
      _media.selectMediaSession(sessionId);

  Future<void> fetchMediaSessions() => _media.fetchMediaSessions();

  Future<String?> seekMediaSession(String sessionId, double positionSeconds) =>
      _media.seekMediaSession(sessionId, positionSeconds);

  Future<String?> sendMediaCommand(String sessionId, String command) =>
      _media.sendMediaCommand(sessionId, command);

  Future<String?> setMediaShuffle(String sessionId, bool enabled) =>
      _media.setMediaShuffle(sessionId, enabled);

  Future<String?> setMediaRepeat(String sessionId, String mode) =>
      _media.setMediaRepeat(sessionId, mode);

  Future<String?> skipMediaSession(String sessionId, double deltaSeconds) =>
      _media.skipMediaSession(sessionId, deltaSeconds);

  void dispose() {
    stopPolling();
    _media.dispose();
    _mixer.dispose();
    _androidBridge.dispose();
    _callAudio.dispose();
  }
}
