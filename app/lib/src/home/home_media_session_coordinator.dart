import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:command/core/core.dart';
import 'package:command/src/home/media_command_error.dart';
import 'package:command/src/services/signalr_service.dart';

class HomeMediaSessionCoordinator {
  static const Duration _mediaRefreshCoalesceWindow = Duration(
    milliseconds: 400,
  );

  final CommandClient _client;
  final SignalRService _signalR;

  late final mediaSessions = signal<Map<String, MediaSession>>({});
  late final selectedMediaSessionId = signal<String?>(null);

  Timer? _mediaRefreshDebounce;
  Future<void>? _inFlightMediaRefresh;
  DateTime? _lastMediaRefreshAt;
  bool _disposed = false;
  final Map<String, ({String trackKey, String? thumbnailBase64})>
  _mediaThumbnailCache = {};
  final Set<String> _inFlightThumbnailKeys = {};
  void Function()? _mediaSubDispose;

  HomeMediaSessionCoordinator({
    required CommandClient client,
    required SignalRService signalR,
  }) : _client = client,
       _signalR = signalR {
    _mediaSubDispose = _signalR.mediaStateUpdates.subscribe((update) {
      if (update == null) return;
      _applyMediaStateUpdate(update);
      _scheduleCoalescedMediaRefresh();
    });
  }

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

  MediaSession? pickActiveMediaSession() {
    final sessions = mediaSessions.value.values
        .where((s) => s.id != null && (!s.ambiguous || s.resolvedByPlaying))
        .toList();
    if (sessions.isEmpty) return null;
    for (final s in sessions) {
      if (s.isPlaying) return s;
    }
    return sessions.first;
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
    final shuffle = update['shuffle'];
    final repeatMode = update['repeatMode'];
    if (playing is! bool &&
        position is! num &&
        shuffle is! bool &&
        repeatMode is! String) {
      return;
    }

    mediaSessions.value = {
      ...mediaSessions.value,
      sid: known.copyWith(
        playbackStatus: playing is bool
            ? (playing ? 'Playing' : 'Paused')
            : null,
        position: position is num ? position.toDouble() : null,
        positionUpdatedAtUtc: position is num ? DateTime.now().toUtc() : null,
        isShuffleActive: shuffle is bool ? shuffle : null,
        repeatMode: repeatMode is String ? repeatMode : null,
      ),
    };
  }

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
          'DEBUG: Media session ID: ${session.id} - Title: ${session.title}',
        );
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

  Future<String?> seekMediaSession(
    String sessionId,
    double positionSeconds,
  ) async {
    final previous = mediaSessions.value[sessionId];
    var clamped = positionSeconds.isFinite ? positionSeconds : 0.0;
    if (clamped < 0) clamped = 0.0;
    if (previous != null &&
        previous.duration > 0 &&
        clamped > previous.duration) {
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
      final appliedPosition = result['position'] is num
          ? (result['position'] as num).toDouble()
          : clamped;
      final playing = result['playing'];
      final known = mediaSessions.value[applied];
      if (known != null) {
        mediaSessions.value = {
          ...mediaSessions.value,
          applied: known.copyWith(
            position: appliedPosition,
            positionUpdatedAtUtc: DateTime.now().toUtc(),
            playbackStatus: playing is bool
                ? (playing ? 'Playing' : 'Paused')
                : null,
          ),
        };
      }
      unawaited(fetchMediaSessions());
      return null;
    } catch (e) {
      debugPrint('DEBUG ERROR (seek media session): $e');
      if (previous != null && mediaSessions.value.containsKey(sessionId)) {
        mediaSessions.value = {...mediaSessions.value, sessionId: previous};
      }
      unawaited(fetchMediaSessions());
      return describeMediaCommandError(e);
    }
  }

  Future<String?> sendMediaCommand(String sessionId, String command) async {
    try {
      final result = await _client.sendMediaCommand(sessionId, command);

      final playing = result['playing'];
      final applied = result['sessionId'] as String? ?? sessionId;

      if (playing is bool) {
        final known = mediaSessions.value[applied];
        if (known != null) {
          mediaSessions.value = {
            ...mediaSessions.value,
            applied: known.copyWith(
              playbackStatus: playing ? 'Playing' : 'Paused',
            ),
          };
        }
      }

      unawaited(fetchMediaSessions());
      return null;
    } catch (e) {
      debugPrint('DEBUG ERROR (send media command): $e');
      unawaited(fetchMediaSessions());
      return describeMediaCommandError(e);
    }
  }

  Future<String?> setMediaShuffle(String sessionId, bool enabled) async {
    final previous = mediaSessions.value[sessionId];
    if (previous != null) {
      mediaSessions.value = {
        ...mediaSessions.value,
        sessionId: previous.copyWith(isShuffleActive: enabled),
      };
    }
    try {
      final result = await _client.setMediaShuffle(sessionId, enabled);
      final applied = result['sessionId'] as String? ?? sessionId;
      final shuffle = result['shuffle'] is bool
          ? result['shuffle'] as bool
          : enabled;
      final known = mediaSessions.value[applied];
      if (known != null) {
        mediaSessions.value = {
          ...mediaSessions.value,
          applied: known.copyWith(isShuffleActive: shuffle),
        };
      }
      unawaited(fetchMediaSessions());
      return null;
    } catch (e) {
      debugPrint('DEBUG ERROR (set media shuffle): $e');
      if (previous != null && mediaSessions.value.containsKey(sessionId)) {
        mediaSessions.value = {...mediaSessions.value, sessionId: previous};
      }
      unawaited(fetchMediaSessions());
      return describeMediaCommandError(e);
    }
  }

  Future<String?> setMediaRepeat(String sessionId, String mode) async {
    final previous = mediaSessions.value[sessionId];
    if (previous != null) {
      mediaSessions.value = {
        ...mediaSessions.value,
        sessionId: previous.copyWith(repeatMode: mode),
      };
    }
    try {
      final result = await _client.setMediaRepeat(sessionId, mode);
      final applied = result['sessionId'] as String? ?? sessionId;
      final repeatMode = result['repeatMode']?.toString() ?? mode;
      final known = mediaSessions.value[applied];
      if (known != null) {
        mediaSessions.value = {
          ...mediaSessions.value,
          applied: known.copyWith(repeatMode: repeatMode),
        };
      }
      unawaited(fetchMediaSessions());
      return null;
    } catch (e) {
      debugPrint('DEBUG ERROR (set media repeat): $e');
      if (previous != null && mediaSessions.value.containsKey(sessionId)) {
        mediaSessions.value = {...mediaSessions.value, sessionId: previous};
      }
      unawaited(fetchMediaSessions());
      return describeMediaCommandError(e);
    }
  }

  Future<String?> skipMediaSession(
    String sessionId,
    double deltaSeconds,
  ) async {
    final previous = mediaSessions.value[sessionId];
    try {
      final result = await _client.skipMediaSession(sessionId, deltaSeconds);
      final applied = result['sessionId'] as String? ?? sessionId;
      final appliedPosition = result['position'] is num
          ? (result['position'] as num).toDouble()
          : null;
      final known = mediaSessions.value[applied];
      if (known != null && appliedPosition != null) {
        mediaSessions.value = {
          ...mediaSessions.value,
          applied: known.copyWith(
            position: appliedPosition,
            positionUpdatedAtUtc: DateTime.now().toUtc(),
          ),
        };
      }
      unawaited(fetchMediaSessions());
      return null;
    } catch (e) {
      debugPrint('DEBUG ERROR (skip media session): $e');
      if (previous != null && mediaSessions.value.containsKey(sessionId)) {
        mediaSessions.value = {...mediaSessions.value, sessionId: previous};
      }
      unawaited(fetchMediaSessions());
      return describeMediaCommandError(e);
    }
  }

  void dispose() {
    _disposed = true;
    _mediaRefreshDebounce?.cancel();
    _mediaRefreshDebounce = null;
    _mediaThumbnailCache.clear();
    _inFlightThumbnailKeys.clear();
    _mediaSubDispose?.call();
    _mediaSubDispose = null;
  }
}
