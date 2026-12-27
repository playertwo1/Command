import 'dart:async';
import 'package:command/core/core.dart';
import 'package:command/src/services/android_media_session_bridge.dart';
import 'package:command/src/services/mobile_notification_service.dart';
import 'package:command/src/services/signalr_service.dart';

class HomeAndroidMediaBridgeCoordinator {
  final SignalRService _signalR;
  final MobileNotificationService _notifications;
  final AndroidMediaSessionBridge _mediaSessionBridge;
  final Signal<Map<String, MediaSession>> _mediaSessions;
  final MediaSession? Function() _pickActiveMediaSession;
  final int Function() _currentDefaultOutputVolume;
  final Future<String?> Function(String sessionId, String command)
  _sendMediaCommand;
  final Future<String?> Function(String sessionId, double positionSeconds)
  _seekMediaSession;
  final void Function(int volume) _setDefaultOutputVolume;
  final Future<void> Function(int delta) _stepDefaultOutputVolume;

  String? _activeMediaNotificationSessionId;
  void Function()? _connectionSubDispose;
  void Function()? _mediaSessionsSubDispose;

  HomeAndroidMediaBridgeCoordinator({
    required SignalRService signalR,
    required MobileNotificationService notifications,
    required AndroidMediaSessionBridge mediaSessionBridge,
    required Signal<Map<String, MediaSession>> mediaSessions,
    required MediaSession? Function() pickActiveMediaSession,
    required int Function() currentDefaultOutputVolume,
    required Future<String?> Function(String sessionId, String command)
    sendMediaCommand,
    required Future<String?> Function(String sessionId, double positionSeconds)
    seekMediaSession,
    required void Function(int volume) setDefaultOutputVolume,
    required Future<void> Function(int delta) stepDefaultOutputVolume,
  }) : _signalR = signalR,
       _notifications = notifications,
       _mediaSessionBridge = mediaSessionBridge,
       _mediaSessions = mediaSessions,
       _pickActiveMediaSession = pickActiveMediaSession,
       _currentDefaultOutputVolume = currentDefaultOutputVolume,
       _sendMediaCommand = sendMediaCommand,
       _seekMediaSession = seekMediaSession,
       _setDefaultOutputVolume = setDefaultOutputVolume,
       _stepDefaultOutputVolume = stepDefaultOutputVolume {
    _connectionSubDispose = _signalR.connectionStatus.subscribe((_) {
      _syncMediaControlsNotification();
    });

    _mediaSessionsSubDispose = _mediaSessions.subscribe((_) {
      _syncMediaControlsNotification();
    });

    _notifications.onMediaAction = _handleMediaNotificationAction;
    if (_mediaSessionBridge.isSupported) {
      _mediaSessionBridge.ensureInitialized();
      _mediaSessionBridge.onMediaCommand = _handleMediaNotificationAction;
      _mediaSessionBridge.onMediaSeek = _handleMediaNotificationSeek;
      _mediaSessionBridge.onRemoteVolumeSet = _handleRemoteVolumeSet;
      _mediaSessionBridge.onRemoteVolumeStep = _handleRemoteVolumeStep;
    }
  }

  void _syncMediaControlsNotification() {
    final connected = _signalR.connectionStatus.value == 'Connected';
    if (!connected) {
      if (_activeMediaNotificationSessionId != null) {
        _activeMediaNotificationSessionId = null;
        if (_mediaSessionBridge.isSupported) {
          unawaited(_mediaSessionBridge.clearSession());
        } else {
          unawaited(_notifications.cancelMediaControlsNotification());
        }
      }
      return;
    }

    final active = _pickActiveMediaSession();
    if (active == null || active.id == null) {
      if (_activeMediaNotificationSessionId != null) {
        _activeMediaNotificationSessionId = null;
        if (_mediaSessionBridge.isSupported) {
          unawaited(_mediaSessionBridge.clearSession());
        } else {
          unawaited(_notifications.cancelMediaControlsNotification());
        }
      }
      return;
    }

    _activeMediaNotificationSessionId = active.id;
    if (_mediaSessionBridge.isSupported) {
      unawaited(
        _mediaSessionBridge.updateSession(
          title: active.title ?? 'Mídia no PC',
          artist: active.artist,
          album: active.albumTitle,
          thumbnailBase64: active.thumbnailBase64,
          isPlaying: active.isPlaying,
          positionMs: (active.position * 1000).round(),
          durationMs: (active.duration * 1000).round(),
          canGoPrevious: active.canGoPrevious,
          canPlayPause: active.canPlayPause,
          canGoNext: active.canGoNext,
          canSeek: active.canSeek,
          pcVolume: _currentDefaultOutputVolume(),
        ),
      );
      return;
    }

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
    unawaited(_sendMediaCommand(sessionId, command));
  }

  void _handleMediaNotificationSeek(double positionSeconds) {
    final sessionId =
        _activeMediaNotificationSessionId ?? _pickActiveMediaSession()?.id;
    if (sessionId == null) return;
    unawaited(_seekMediaSession(sessionId, positionSeconds));
  }

  void _handleRemoteVolumeSet(int volume) {
    _setDefaultOutputVolume(volume);
  }

  void _handleRemoteVolumeStep(int delta) {
    if (delta == 0) return;
    unawaited(_stepDefaultOutputVolume(delta));
  }

  void dispose() {
    _connectionSubDispose?.call();
    _connectionSubDispose = null;
    _mediaSessionsSubDispose?.call();
    _mediaSessionsSubDispose = null;
    if (_notifications.onMediaAction == _handleMediaNotificationAction) {
      _notifications.onMediaAction = null;
    }
    if (_mediaSessionBridge.onMediaCommand == _handleMediaNotificationAction) {
      _mediaSessionBridge.onMediaCommand = null;
    }
    if (_mediaSessionBridge.onMediaSeek == _handleMediaNotificationSeek) {
      _mediaSessionBridge.onMediaSeek = null;
    }
    if (_mediaSessionBridge.onRemoteVolumeSet == _handleRemoteVolumeSet) {
      _mediaSessionBridge.onRemoteVolumeSet = null;
    }
    if (_mediaSessionBridge.onRemoteVolumeStep == _handleRemoteVolumeStep) {
      _mediaSessionBridge.onRemoteVolumeStep = null;
    }
    _activeMediaNotificationSessionId = null;
    unawaited(_notifications.cancelMediaControlsNotification());
    unawaited(_mediaSessionBridge.clearSession());
  }
}
