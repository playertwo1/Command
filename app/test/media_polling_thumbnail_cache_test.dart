import 'dart:async';

import 'package:command/core/core.dart';
import 'package:command/src/home/home_controller.dart';
import 'package:command/src/services/mobile_notification_service.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeSignalRService extends Fake implements SignalRService {
  @override
  final volumeUpdates = signal<Map<String, dynamic>>({});

  @override
  final mediaStateUpdates = signal<Map<String, dynamic>?>(null);

  @override
  final connectionStatus = signal<String>('Connected');

  @override
  final actionStates = signal<Map<String, Map<String, dynamic>>>({});

  @override
  final callAudioState = signal<CallAudioPolicyState?>(null);

  @override
  void listenState(String eventName) {}
}

class _FakeNotificationService extends Fake
    implements MobileNotificationService {
  @override
  void Function(String command)? onMediaAction;

  @override
  Future<void> cancelMediaControlsNotification() async {}

  @override
  Future<void> showMediaControlsNotification({
    required String title,
    String? artist,
    required bool isPlaying,
    bool canGoPrevious = true,
    bool canPlayPause = true,
    bool canGoNext = true,
  }) async {}
}

class _FakeMediaClient extends Fake implements CommandClient {
  final List<bool> getSessionsIncludeThumbnailsArgs = [];
  final List<(String id, bool includeThumbnails)> getSessionCalls = [];

  List<MediaSession> sessionsToReturn = [];
  Map<String, MediaSession> detailedSessions = {};
  Completer<List<MediaSession>>? pendingSessionsCompleter;

  @override
  Future<List<MediaSession>> getMediaSessions({
    bool includeThumbnails = true,
  }) async {
    getSessionsIncludeThumbnailsArgs.add(includeThumbnails);
    if (pendingSessionsCompleter != null) {
      return pendingSessionsCompleter!.future;
    }
    return sessionsToReturn;
  }

  @override
  Future<MediaSession> getMediaSession(
    String id, {
    bool includeThumbnails = true,
  }) async {
    getSessionCalls.add((id, includeThumbnails));
    return detailedSessions[id] ??
        MediaSession(id: id, title: 'Fallback', hasThumbnail: false);
  }

  @override
  Future<Map<String, dynamic>> sendMediaCommand(
    String id,
    String command,
  ) async {
    return {'sessionId': id, 'playing': command == 'play'};
  }

  @override
  Future<Map<String, dynamic>> seekMediaSession(
    String id,
    double positionSeconds,
  ) async {
    return {'sessionId': id, 'position': positionSeconds, 'playing': true};
  }
}

void main() {
  group('HomeController media polling & thumbnail caching', () {
    test(
      'polls metadata-only, fetches thumbnail once on new track, preserves cached cover on unchanged track, and refetches on track change',
      () async {
        final client = _FakeMediaClient();
        final signalR = _FakeSignalRService();
        final notifications = _FakeNotificationService();
        final controller = HomeController(
          client: client,
          signalR: signalR,
          notificationService: notifications,
        );
        addTearDown(controller.dispose);

        client.sessionsToReturn = [
          MediaSession(
            id: 'spotify',
            title: 'Song A',
            artist: 'Artist 1',
            albumTitle: 'Album 1',
            hasThumbnail: true,
            playbackStatus: 'Playing',
          ),
        ];
        client.detailedSessions['spotify'] = MediaSession(
          id: 'spotify',
          title: 'Song A',
          artist: 'Artist 1',
          albumTitle: 'Album 1',
          hasThumbnail: true,
          thumbnailBase64: 'COVER_A_BASE64',
          playbackStatus: 'Playing',
        );

        await controller.fetchMediaSessions();
        await Future<void>.delayed(Duration.zero);

        expect(client.getSessionsIncludeThumbnailsArgs, [false]);
        expect(client.getSessionCalls, [('spotify', true)]);
        expect(
          controller.mediaSessions.value['spotify']?.thumbnailBase64,
          'COVER_A_BASE64',
        );

        // Second poll with same track metadata and no inline thumbnail:
        // must NOT refetch single-session thumbnail and must keep COVER_A_BASE64.
        await controller.fetchMediaSessions();
        await Future<void>.delayed(Duration.zero);

        expect(client.getSessionsIncludeThumbnailsArgs, [false, false]);
        expect(client.getSessionCalls.length, 1);
        expect(
          controller.mediaSessions.value['spotify']?.thumbnailBase64,
          'COVER_A_BASE64',
        );

        // Third poll with new track metadata: must fetch new thumbnail once.
        client.sessionsToReturn = [
          MediaSession(
            id: 'spotify',
            title: 'Song B',
            artist: 'Artist 1',
            albumTitle: 'Album 2',
            hasThumbnail: true,
            playbackStatus: 'Playing',
          ),
        ];
        client.detailedSessions['spotify'] = MediaSession(
          id: 'spotify',
          title: 'Song B',
          artist: 'Artist 1',
          albumTitle: 'Album 2',
          hasThumbnail: true,
          thumbnailBase64: 'COVER_B_BASE64',
          playbackStatus: 'Playing',
        );

        await controller.fetchMediaSessions();
        await Future<void>.delayed(Duration.zero);

        expect(client.getSessionCalls.length, 2);
        expect(
          controller.mediaSessions.value['spotify']?.thumbnailBase64,
          'COVER_B_BASE64',
        );
      },
    );

    test(
      'coalesces overlapping media refreshes and SignalR updates within 400ms',
      () async {
        final client = _FakeMediaClient();
        final signalR = _FakeSignalRService();
        final notifications = _FakeNotificationService();
        final controller = HomeController(
          client: client,
          signalR: signalR,
          notificationService: notifications,
        );
        addTearDown(controller.dispose);

        final completer = Completer<List<MediaSession>>();
        client.pendingSessionsCompleter = completer;

        // Overlapping direct refreshes coalesce into one HTTP request.
        final f1 = controller.fetchMediaSessions();
        final f2 = controller.fetchMediaSessions();
        completer.complete([
          MediaSession(
            id: 'spotify',
            title: 'Song A',
            playbackStatus: 'Playing',
          ),
        ]);
        await Future.wait([f1, f2]);
        expect(client.getSessionsIncludeThumbnailsArgs.length, 1);

        // SignalR update immediately after a command/fetch does not trigger a duplicate poll within 400ms.
        client.pendingSessionsCompleter = null;
        client.sessionsToReturn = [
          MediaSession(
            id: 'spotify',
            title: 'Song A',
            playbackStatus: 'Paused',
          ),
        ];
        await controller.sendMediaCommand('spotify', 'pause');
        signalR.mediaStateUpdates.value = {
          'sessionId': 'spotify',
          'playing': false,
        };
        await Future<void>.delayed(const Duration(milliseconds: 500));

        // 1 from initial coalesced fetch + 1 from sendMediaCommand (SignalR within 400ms was coalesced).
        expect(client.getSessionsIncludeThumbnailsArgs.length, 2);
      },
    );
  });
}
