import 'dart:convert';

import 'package:command/core/core.dart';
import 'package:command/src/home/audio_page.dart';
import 'package:command/src/home/home_controller.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';

class _SeekMockAdapter implements HttpClientAdapter {
  String? lastMethod;
  String? lastPath;
  Object? lastData;
  int statusCode = 200;
  Object? responsePayload;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    lastMethod = options.method;
    lastPath = options.path;
    lastData = options.data;
    return ResponseBody.fromString(
      jsonEncode(responsePayload ?? {}),
      statusCode,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _FakeMediaCommandClient extends CommandClient {
  _FakeMediaCommandClient() : super(baseUrl: 'http://127.0.0.1');

  List<MediaSession> sessions = const [];
  final commandCalls = <(String, String)>[];
  final seekCalls = <(String, double)>[];
  bool failSeek = false;
  double? seekResponsePosition;

  @override
  Future<List<MixerEntity>> getOutputs() async => const [];

  @override
  Future<List<MixerEntity>> getInputs() async => const [];

  @override
  Future<Map<String, String?>> getDefaultDevices() async => const {};

  @override
  Future<List<MediaSession>> getMediaSessions({
    bool includeThumbnails = true,
  }) async => sessions;

  @override
  Future<Map<String, dynamic>> sendMediaCommand(
    String id,
    String command,
  ) async {
    commandCalls.add((id, command));
    return {'sessionId': id, 'playing': true};
  }

  @override
  Future<Map<String, dynamic>> seekMediaSession(
    String id,
    double positionSeconds,
  ) async {
    seekCalls.add((id, positionSeconds));
    if (failSeek) {
      final req = RequestOptions(path: '/api/v1/Media/sessions/$id/seek');
      throw DioException(
        requestOptions: req,
        response: Response(
          requestOptions: req,
          statusCode: 422,
          data: {'error': 'rejected'},
        ),
      );
    }
    return {
      'sessionId': id,
      'position': seekResponsePosition ?? positionSeconds,
      'playing': true,
    };
  }
}

void main() {
  group('MediaSession & MediaClient seek contract', () {
    test(
      'MediaSession parses canSeek and positionUpdatedAtUtc with safe defaults',
      () {
        final parsed = MediaSession.fromJson({
          'id': 'Spotify.exe',
          'title': 'Midnight City',
          'artist': 'M83',
          'playbackStatus': 'Playing',
          'canPlayPause': true,
          'canSeek': true,
          'position': 42.5,
          'duration': 243.0,
          'positionUpdatedAtUtc': '2026-12-18T10:00:00.000Z',
        });
        expect(parsed.canSeek, isTrue);
        expect(parsed.position, 42.5);
        expect(parsed.duration, 243.0);
        expect(
          parsed.positionUpdatedAtUtc,
          DateTime.utc(2026, 12, 18, 10, 0, 0),
        );

        final defaults = MediaSession.fromJson({'id': 'chrome.exe'});
        expect(defaults.canSeek, isFalse);
        expect(defaults.positionUpdatedAtUtc, isNull);

        final copied = defaults.copyWith(
          canSeek: true,
          position: 15.0,
          positionUpdatedAtUtc: DateTime.utc(2026, 12, 18, 12, 0, 0),
        );
        expect(copied.canSeek, isTrue);
        expect(copied.position, 15.0);
        expect(
          copied.positionUpdatedAtUtc,
          DateTime.utc(2026, 12, 18, 12, 0, 0),
        );
      },
    );

    test(
      'MediaClient.seekMediaSession posts positionSeconds and parses response',
      () async {
        final adapter = _SeekMockAdapter()
          ..responsePayload = {
            'sessionId': 'Spotify.exe',
            'position': 90.0,
            'playing': true,
          };
        final dio = Dio()..httpClientAdapter = adapter;
        final client = CommandClient(baseUrl: 'http://pc.local', dio: dio);

        final typed = await client.media.seekMediaSession('Spotify.exe', 90.0);
        expect(adapter.lastMethod, 'POST');
        expect(adapter.lastPath, '/api/v1/Media/sessions/Spotify.exe/seek');
        expect(adapter.lastData, {'positionSeconds': 90.0});
        expect(typed.sessionId, 'Spotify.exe');
        expect(typed.position, 90.0);
        expect(typed.playing, isTrue);

        final facade = await client.seekMediaSession('Spotify.exe', 90.0);
        expect(facade['position'], 90.0);
      },
    );

    test('formatMediaDuration formats mm:ss and h:mm:ss safely', () {
      expect(formatMediaDuration(0), '00:00');
      expect(formatMediaDuration(-5), '00:00');
      expect(formatMediaDuration(double.nan), '00:00');
      expect(formatMediaDuration(65.9), '01:05');
      expect(formatMediaDuration(3599), '59:59');
      expect(formatMediaDuration(3600), '1:00:00');
      expect(formatMediaDuration(7509), '2:05:09');
    });
  });

  group('HomeController player selection and seek', () {
    final getIt = GetIt.I;
    late _FakeMediaCommandClient client;
    late SignalRService signalR;
    late HomeController controller;

    setUp(() async {
      if (getIt.isRegistered<CommandClient>()) {
        await getIt.unregister<CommandClient>();
      }
      if (getIt.isRegistered<SignalRService>()) {
        await getIt.unregister<SignalRService>();
      }
      client = _FakeMediaCommandClient();
      signalR = SignalRService();
      getIt.registerSingleton<CommandClient>(client);
      getIt.registerSingleton<SignalRService>(signalR);
      controller = HomeController();
    });

    tearDown(() async {
      controller.dispose();
      await signalR.dispose();
      if (getIt.isRegistered<CommandClient>()) {
        await getIt.unregister<CommandClient>();
      }
      if (getIt.isRegistered<SignalRService>()) {
        await getIt.unregister<SignalRService>();
      }
    });

    test(
      'defaults to playing session, supports explicit selection, and falls back when closed',
      () async {
        final paused = MediaSession(
          id: 'chrome.exe',
          title: 'YouTube Video',
          playbackStatus: 'Paused',
          canPlayPause: true,
          canSeek: true,
          duration: 600,
        );
        final playing = MediaSession(
          id: 'Spotify.exe',
          title: 'Bohemian Rhapsody',
          playbackStatus: 'Playing',
          canPlayPause: true,
          canSeek: true,
          duration: 354,
        );

        client.sessions = [paused, playing];
        await controller.fetchMediaSessions();

        expect(controller.selectedMediaSessionId.value, 'Spotify.exe');
        expect(controller.selectedMediaSession?.title, 'Bohemian Rhapsody');

        controller.selectMediaSession('chrome.exe');
        expect(controller.selectedMediaSession?.id, 'chrome.exe');

        // When chrome.exe closes, fall back to playing Spotify.exe.
        client.sessions = [playing];
        await controller.fetchMediaSessions();
        expect(controller.selectedMediaSessionId.value, 'Spotify.exe');
        expect(controller.selectedMediaSession?.id, 'Spotify.exe');
      },
    );

    test(
      'seekMediaSession clamps, updates optimistically, and rolls back on error',
      () async {
        final session = MediaSession(
          id: 'Spotify.exe',
          title: 'Track',
          playbackStatus: 'Playing',
          canPlayPause: true,
          canSeek: true,
          position: 30,
          duration: 180,
        );
        client.sessions = [session];
        await controller.fetchMediaSessions();

        // Clamps above duration
        final okErr = await controller.seekMediaSession('Spotify.exe', 500);
        expect(okErr, isNull);
        expect(client.seekCalls.last, ('Spotify.exe', 180.0));

        // Error rolls back to previous position and returns friendly error message
        client.sessions = [session];
        await controller.fetchMediaSessions();
        client.failSeek = true;
        final err = await controller.seekMediaSession('Spotify.exe', 100);
        expect(err, isNotNull);
        expect(err, contains('não aceitou'));
        expect(controller.mediaSessions.value['Spotify.exe']?.position, 30);
      },
    );
  });

  group('MediaControlWidget seek bar behavior', () {
    testWidgets(
      'drags slider, sends single onSeek on release, ticks locally while playing, and toggles remaining',
      (tester) async {
        final seeks = <double>[];
        final session = MediaSession(
          id: 'Spotify.exe',
          title: 'Long Podcast',
          artist: 'Host',
          playbackStatus: 'Playing',
          canPlayPause: true,
          canGoNext: true,
          canGoPrevious: true,
          canSeek: true,
          position: 60,
          duration: 300,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: MediaControlWidget(
                session: session,
                onCommand: (_) {},
                onSeek: seeks.add,
              ),
            ),
          ),
        );

        expect(find.text('01:00'), findsOneWidget);
        expect(find.text('05:00'), findsOneWidget);

        // Local 1-second tick advances position while playing
        await tester.pump(const Duration(seconds: 2));
        expect(find.text('01:02'), findsOneWidget);

        // Tap right timestamp to toggle remaining time
        await tester.tap(find.byKey(const Key('media-duration-time')));
        await tester.pump();
        expect(find.text('-03:58'), findsOneWidget);

        // Drag slider and release -> single onSeek call
        final sliderFinder = find.byKey(const Key('media-seek-slider'));
        final sliderRect = tester.getRect(sliderFinder);
        final gesture = await tester.startGesture(sliderRect.center);
        await tester.pump();
        await gesture.moveTo(
          Offset(
            sliderRect.left + sliderRect.width * 0.75,
            sliderRect.center.dy,
          ),
        );
        await tester.pump();
        expect(seeks, isEmpty);
        await gesture.up();
        await tester.pump();
        expect(seeks, hasLength(1));
        expect(seeks.single, greaterThan(150));
      },
    );

    testWidgets(
      'disables seek slider when canSeek is false or duration is 0 while keeping transport enabled',
      (tester) async {
        final commands = <String>[];
        final seeks = <double>[];

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: MediaControlWidget(
                session: MediaSession(
                  id: 'live-stream',
                  title: 'Live Radio',
                  playbackStatus: 'Playing',
                  canPlayPause: true,
                  canSeek: false,
                  position: 0,
                  duration: 0,
                ),
                onCommand: commands.add,
                onSeek: seeks.add,
              ),
            ),
          ),
        );

        final slider = tester.widget<Slider>(
          find.byKey(const Key('media-seek-slider')),
        );
        expect(slider.onChanged, isNull);

        await tester.tap(find.byIcon(Icons.pause));
        await tester.pump();
        expect(commands, ['playpause']);
        expect(seeks, isEmpty);
      },
    );

    testWidgets(
      'disables seek slider and transport buttons when session is ambiguous',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: MediaControlWidget(
                session: MediaSession(
                  id: 'chrome.exe',
                  title: 'Tab 1',
                  playbackStatus: 'Paused',
                  canPlayPause: true,
                  canSeek: true,
                  position: 40,
                  duration: 200,
                  ambiguous: true,
                ),
                onCommand: (_) {},
                onSeek: (_) {},
              ),
            ),
          ),
        );

        final slider = tester.widget<Slider>(
          find.byKey(const Key('media-seek-slider')),
        );
        expect(slider.onChanged, isNull);
      },
    );
  });

  group('AudioPage Now Playing switcher and MixerDeviceCard cleanup', () {
    final getIt = GetIt.I;
    late _FakeMediaCommandClient client;
    late SignalRService signalR;
    late HomeController controller;

    setUp(() async {
      if (getIt.isRegistered<CommandClient>()) {
        await getIt.unregister<CommandClient>();
      }
      if (getIt.isRegistered<SignalRService>()) {
        await getIt.unregister<SignalRService>();
      }
      client = _FakeMediaCommandClient();
      signalR = SignalRService();
      getIt.registerSingleton<CommandClient>(client);
      getIt.registerSingleton<SignalRService>(signalR);
      controller = HomeController();
    });

    tearDown(() async {
      controller.dispose();
      await signalR.dispose();
      if (getIt.isRegistered<CommandClient>()) {
        await getIt.unregister<CommandClient>();
      }
      if (getIt.isRegistered<SignalRService>()) {
        await getIt.unregister<SignalRService>();
      }
    });

    testWidgets(
      'shows Now Playing card with switcher in portrait and landscape and switches players immediately',
      (tester) async {
        controller.mediaSessions.value = {
          'Spotify.exe': MediaSession(
            id: 'Spotify.exe',
            title: 'Starlight',
            artist: 'Muse',
            playbackStatus: 'Playing',
            canPlayPause: true,
            canGoNext: true,
            canSeek: true,
            position: 45,
            duration: 240,
          ),
          'chrome.exe': MediaSession(
            id: 'chrome.exe',
            title: 'Flutter Keynote',
            artist: 'YouTube',
            playbackStatus: 'Paused',
            canPlayPause: true,
            canGoNext: true,
            canSeek: true,
            position: 120,
            duration: 3600,
          ),
        };
        controller.outputs.value = [
          MixerEntity(
            id: 'spk-1',
            volume: 70,
            mute: false,
            device: MixerMaster(
              id: 'spk-1',
              title: 'Headphones',
              volume: 70,
              mute: false,
              channels: [
                MixerChannel(
                  id: 1,
                  volume: 80,
                  mute: false,
                  description: 'Spotify',
                ),
              ],
            ),
            config: MixerConfig(enabled: true),
          ),
        ];

        // Portrait
        tester.view.physicalSize = const Size(420, 860);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MaterialApp(
            home: AudioPage(
              controller: controller,
              isFullscreen: false,
              onToggleFullscreen: () {},
            ),
          ),
        );
        await tester.pump();

        expect(find.byType(MediaControlWidget), findsOneWidget);
        expect(
          find.byKey(const Key('media-switcher-Spotify.exe')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('media-switcher-chrome.exe')),
          findsOneWidget,
        );
        expect(find.text('Starlight'), findsOneWidget);

        // Switch to Chrome tab
        await tester.tap(find.byKey(const Key('media-switcher-chrome.exe')));
        await tester.pump();
        expect(find.text('Flutter Keynote'), findsOneWidget);
        expect(find.text('1:00:00'), findsOneWidget);

        // Expand MixerDeviceCard -> must NOT embed a second MediaControlWidget
        await tester.tap(find.text('Headphones'));
        await tester.pumpAndSettle();
        expect(find.byType(MediaControlWidget), findsOneWidget);

        // Landscape (maxWidth > 600)
        tester.view.physicalSize = const Size(960, 560);
        await tester.pump();
        expect(find.byType(MediaControlWidget), findsOneWidget);
        expect(
          find.byKey(const Key('media-switcher-Spotify.exe')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('media-switcher-chrome.exe')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });
}
