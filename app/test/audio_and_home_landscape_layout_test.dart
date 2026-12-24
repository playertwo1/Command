import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/home/audio_page.dart';
import 'package:command/src/home/home_controller.dart';
import 'package:command/src/home/home_page.dart';
import 'package:command/src/home/mixer_page.dart';
import 'package:command/src/home/pc_overview_controller.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeSignalRService extends SignalRService {
  @override
  Future<void> updateUrl(
    String newBaseUrl, {
    String? apiKey,
    String? bearerToken,
    String? certificatePin,
  }) async {
    currentUrl.value = newBaseUrl;
    connectionStatus.value = 'Connected';
  }
}

class _FakeLandscapeCommandClient extends CommandClient {
  _FakeLandscapeCommandClient() : super(baseUrl: 'http://127.0.0.1:4787');

  int fetchOutputsCalls = 0;
  int fetchInputsCalls = 0;
  int fetchMediaSessionsCalls = 0;

  List<MixerEntity> outputs = const [];
  List<MixerEntity> inputs = const [];
  List<MediaSession> sessions = const [];

  @override
  Future<List<MixerEntity>> getOutputs() async {
    fetchOutputsCalls++;
    return outputs;
  }

  @override
  Future<List<MixerEntity>> getInputs() async {
    fetchInputsCalls++;
    return inputs;
  }

  @override
  Future<Map<String, String?>> getDefaultDevices() async => const {
        'output': 'spk-1',
        'input': 'mic-1',
      };

  @override
  Future<List<MediaSession>> getMediaSessions({
    bool includeThumbnails = true,
  }) async {
    fetchMediaSessionsCalls++;
    return sessions;
  }

  @override
  Future<CallAudioPolicyState> getCallAudioState() async =>
      CallAudioPolicyState.inactive;

  @override
  Future<List<CommandJob>> getJobs({String? deviceId, int limit = 20}) async =>
      const [];

  @override
  Future<List<TransferItem>> listOutboundTransfers({String? deviceId}) async =>
      const [];

  @override
  Future<TopProcessesData> getTopProcesses({int count = 5}) async =>
      const TopProcessesData(byMemory: [], byCpu: []);

  @override
  Future<PingResult> ping() async => PingResult(
        status: 'ok',
        hostName: 'TEST-PC',
        latencyMs: 12,
        serverTimeUtc: DateTime.utc(2026, 12, 24),
      );
}

List<MixerEntity> _sampleOutputs() => [
      MixerEntity(
        id: 'spk-1',
        volume: 72,
        mute: false,
        device: MixerMaster(
          id: 'spk-1',
          title: 'Headset HyperX',
          volume: 72,
          mute: false,
          channels: const [],
        ),
        config: MixerConfig(enabled: true),
      ),
      MixerEntity(
        id: 'spk-2',
        volume: 45,
        mute: false,
        device: MixerMaster(
          id: 'spk-2',
          title: 'Alto-falantes',
          volume: 45,
          mute: false,
          channels: const [],
        ),
        config: MixerConfig(enabled: true),
      ),
    ];

List<MixerEntity> _sampleInputs() => [
      MixerEntity(
        id: 'mic-1',
        volume: 88,
        mute: false,
        device: MixerMaster(
          id: 'mic-1',
          title: 'Microfone Fifine',
          volume: 88,
          mute: false,
          channels: const [],
        ),
        config: MixerConfig(enabled: true),
      ),
    ];

Map<String, MediaSession> _sampleMediaSessions() => {
      'Spotify.exe': MediaSession(
        id: 'Spotify.exe',
        title: 'Midnight City',
        artist: 'M83',
        playbackStatus: 'Playing',
        canPlayPause: true,
        canGoNext: true,
        canGoPrevious: true,
        canSeek: true,
        canShuffle: true,
        canRepeat: true,
        isShuffleActive: false,
        repeatMode: 'None',
        position: 102,
        duration: 243,
      ),
      'chrome.exe': MediaSession(
        id: 'chrome.exe',
        title: 'Lo-fi Beats',
        artist: 'YouTube',
        playbackStatus: 'Paused',
        canPlayPause: true,
        canGoNext: true,
        canGoPrevious: true,
        canSeek: true,
        position: 30,
        duration: 600,
      ),
    };

void main() {
  final getIt = GetIt.I;

  setUp(() async {
    AppLanguage.choice.value = 'pt';
    SharedPreferences.setMockInitialValues({
      'pcs':
          '[{"id":"pc1","name":"Desktop Principal","ip":"192.168.1.42","port":"4787","apiKey":"k1"}]',
      'pc_current': 'pc1',
    });
    PcStore.currentId = 'pc1';

    if (getIt.isRegistered<CommandClient>()) {
      await getIt.unregister<CommandClient>();
    }
    if (getIt.isRegistered<SignalRService>()) {
      await getIt.unregister<SignalRService>();
    }
  });

  tearDown(() async {
    if (getIt.isRegistered<CommandClient>()) {
      await getIt.unregister<CommandClient>();
    }
    if (getIt.isRegistered<SignalRService>()) {
      await getIt.unregister<SignalRService>();
    }
  });

  group('AudioPage height-aware unified scroll layout', () {
    for (final viewport in [
      const Size(800, 360),
      const Size(844, 390),
    ]) {
      for (final textScale in [1.0, 1.3]) {
        testWidgets(
          'renders unified scrollable audio view without overflow at ${viewport.width.toInt()}x${viewport.height.toInt()} (${textScale}x text)',
          (tester) async {
            final errors = <FlutterErrorDetails>[];
            final prevOnError = FlutterError.onError;
            FlutterError.onError = (details) => errors.add(details);
            addTearDown(() => FlutterError.onError = prevOnError);

            tester.view.physicalSize = viewport;
            tester.view.devicePixelRatio = 1.0;
            addTearDown(() {
              tester.view.resetPhysicalSize();
              tester.view.resetDevicePixelRatio();
            });

            final client = _FakeLandscapeCommandClient()
              ..outputs = _sampleOutputs()
              ..inputs = _sampleInputs()
              ..sessions = _sampleMediaSessions().values.toList();
            final signalR = _FakeSignalRService()
              ..connectionStatus.value = 'Connected';
            getIt.registerSingleton<CommandClient>(client);
            getIt.registerSingleton<SignalRService>(signalR);

            final controller = HomeController()
              ..outputs.value = _sampleOutputs()
              ..inputs.value = _sampleInputs()
              ..mediaSessions.value = _sampleMediaSessions()
              ..defaultOutputId.value = 'spk-1'
              ..defaultInputId.value = 'mic-1'
              ..callAudioState.value = const CallAudioPolicyState(
                active: true,
                callState: 'offhook',
                pausedMediaCount: 1,
                mutedOutputCount: 1,
              );
            addTearDown(controller.dispose);
            addTearDown(signalR.dispose);

            await tester.pumpWidget(
              MaterialApp(
                theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    textScaler: TextScaler.linear(textScale),
                  ),
                  child: child!,
                ),
                home: AudioPage(
                  controller: controller,
                  isFullscreen: false,
                  onToggleFullscreen: () {},
                ),
              ),
            );
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 50));

            expect(errors, isEmpty, reason: 'Unexpected Flutter errors: $errors');
            expect(tester.takeException(), isNull);

            // Must use unified scroll layout instead of split columns.
            expect(find.byType(RefreshIndicator), findsOneWidget);
            expect(find.byType(VerticalDivider), findsNothing);
            expect(find.byType(MixerList), findsNothing);

            // Active call banner and Now Playing card are present.
            expect(
              find.byKey(const Key('active_call_audio_banner')),
              findsOneWidget,
            );
            expect(find.byType(MediaControlWidget), findsOneWidget);
            expect(find.text('TOCANDO AGORA'), findsOneWidget);

            // All 7 transport buttons stay on a single horizontal row.
            final shuffleDy = tester
                .getCenter(find.byKey(const Key('media-shuffle-button')))
                .dy;
            final playPauseDy = tester.getCenter(find.byIcon(Icons.pause)).dy;
            final repeatDy = tester
                .getCenter(find.byKey(const Key('media-repeat-button')))
                .dy;
            expect((shuffleDy - playPauseDy).abs(), lessThan(2.0));
            expect((repeatDy - playPauseDy).abs(), lessThan(2.0));

            // Scroll through unified ListView to reach Saídas and Entradas.
            final scrollable = find.byType(Scrollable).first;
            await tester.scrollUntilVisible(
              find.text('Headset HyperX'),
              150,
              scrollable: scrollable,
            );
            expect(find.text('SAÍDAS'), findsOneWidget);
            expect(find.text('Headset HyperX'), findsOneWidget);

            await tester.scrollUntilVisible(
              find.text('Microfone Fifine'),
              150,
              scrollable: scrollable,
            );
            expect(find.text('ENTRADAS'), findsOneWidget);
            expect(find.text('Microfone Fifine'), findsOneWidget);

            // Pull-to-refresh fetches media sessions, outputs, and inputs.
            final outputsBefore = client.fetchOutputsCalls;
            final inputsBefore = client.fetchInputsCalls;
            final mediaBefore = client.fetchMediaSessionsCalls;
            final refreshIndicator = tester.widget<RefreshIndicator>(
              find.byType(RefreshIndicator),
            );
            await refreshIndicator.onRefresh();
            await tester.pump();

            expect(client.fetchOutputsCalls, greaterThan(outputsBefore));
            expect(client.fetchInputsCalls, greaterThan(inputsBefore));
            expect(client.fetchMediaSessionsCalls, greaterThan(mediaBefore));
            expect(errors, isEmpty);
          },
        );
      }
    }

    testWidgets(
      'preserves side-by-side Saídas and Entradas split layout on tablet 1024x768',
      (tester) async {
        tester.view.physicalSize = const Size(1024, 768);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final client = _FakeLandscapeCommandClient();
        final signalR = _FakeSignalRService()
          ..connectionStatus.value = 'Connected';
        getIt.registerSingleton<CommandClient>(client);
        getIt.registerSingleton<SignalRService>(signalR);

        final controller = HomeController()
          ..outputs.value = _sampleOutputs()
          ..inputs.value = _sampleInputs()
          ..mediaSessions.value = _sampleMediaSessions();
        addTearDown(controller.dispose);
        addTearDown(signalR.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
            home: AudioPage(
              controller: controller,
              isFullscreen: false,
              onToggleFullscreen: () {},
            ),
          ),
        );
        await tester.pump();

        expect(tester.takeException(), isNull);
        expect(find.byType(VerticalDivider), findsOneWidget);
        expect(find.byType(MixerList), findsNWidgets(2));
        expect(find.text('SAÍDAS'), findsOneWidget);
        expect(find.text('ENTRADAS'), findsOneWidget);
        expect(find.text('Headset HyperX'), findsOneWidget);
        expect(find.text('Microfone Fifine'), findsOneWidget);
      },
    );
  });

  group('HomePage scrollable NavigationRail in compact landscape', () {
    for (final viewport in [
      const Size(800, 360),
      const Size(844, 390),
    ]) {
      for (final textScale in [1.0, 1.3]) {
        testWidgets(
          'renders all 5 NavigationRail destinations without overflow at ${viewport.width.toInt()}x${viewport.height.toInt()} (${textScale}x text)',
          (tester) async {
            final errors = <FlutterErrorDetails>[];
            final prevOnError = FlutterError.onError;
            FlutterError.onError = (details) => errors.add(details);
            addTearDown(() => FlutterError.onError = prevOnError);

            tester.view.physicalSize = viewport;
            tester.view.devicePixelRatio = 1.0;
            addTearDown(() {
              tester.view.resetPhysicalSize();
              tester.view.resetDevicePixelRatio();
            });

            final client = _FakeLandscapeCommandClient()
              ..outputs = _sampleOutputs()
              ..inputs = _sampleInputs()
              ..sessions = _sampleMediaSessions().values.toList();
            final signalR = _FakeSignalRService()
              ..connectionStatus.value = 'Connected';
            getIt.registerSingleton<CommandClient>(client);
            getIt.registerSingleton<SignalRService>(signalR);

            final overview = PcOverviewController(
              signalRServiceOverride: signalR,
              clientOverride: client,
            );
            addTearDown(overview.dispose);
            addTearDown(signalR.dispose);

            await tester.pumpWidget(
              MaterialApp(
                theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    textScaler: TextScaler.linear(textScale),
                  ),
                  child: child!,
                ),
                home: HomePage(
                  overviewController: overview,
                  signalRService: signalR,
                  client: client,
                ),
              ),
            );
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 50));

            expect(errors, isEmpty, reason: 'Unexpected Flutter errors: $errors');
            expect(tester.takeException(), isNull);

            expect(
              find.byKey(const Key('home_navigation_rail_scroll')),
              findsOneWidget,
            );
            expect(find.byType(BottomNavigationBar), findsNothing);

            final railFinder = find.byType(NavigationRail);
            expect(railFinder, findsOneWidget);
            final rail = tester.widget<NavigationRail>(railFinder);
            expect(rail.destinations, hasLength(5));
            expect(rail.labelType, NavigationRailLabelType.selected);

            for (final label in ['Início', 'Ações', 'Deck', 'Áudio', 'Atividade']) {
              expect(
                find.descendant(
                  of: railFinder,
                  matching: find.byTooltip(label),
                ),
                findsOneWidget,
              );
            }

            // Switch to Áudio and Atividade tabs via the scrollable rail.
            final audioTab = find.descendant(
              of: railFinder,
              matching: find.byTooltip('Áudio'),
            );
            await tester.ensureVisible(audioTab);
            await tester.tap(audioTab);
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 50));
            expect(errors, isEmpty);

            final activityTab = find.descendant(
              of: railFinder,
              matching: find.byTooltip('Atividade'),
            );
            await tester.ensureVisible(activityTab);
            await tester.tap(activityTab);
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 50));
            expect(errors, isEmpty);
          },
        );
      }
    }
  });

  group('MediaControlWidget compact & narrow transport controls', () {
    testWidgets(
      'keeps all 7 transport controls on a single row with accessible tap targets on narrow 360dp phone',
      (tester) async {
        final handle = tester.ensureSemantics();
        try {
          tester.view.physicalSize = const Size(360, 640);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(() {
            tester.view.resetPhysicalSize();
            tester.view.resetDevicePixelRatio();
          });

          await tester.pumpWidget(
            MaterialApp(
              theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
              home: Scaffold(
                body: Center(
                  child: MediaControlWidget(
                    session: _sampleMediaSessions()['Spotify.exe']!,
                    onCommand: (_) {},
                    onSeek: (_) {},
                    onToggleShuffle: (_) {},
                    onCycleRepeat: (_) {},
                    onSkipRelative: (_) {},
                  ),
                ),
              ),
            ),
          );
          await tester.pump();

          expect(tester.takeException(), isNull);
          final shuffleDy = tester
              .getCenter(find.byKey(const Key('media-shuffle-button')))
              .dy;
          final playDy = tester.getCenter(find.byIcon(Icons.pause)).dy;
          final repeatDy = tester
              .getCenter(find.byKey(const Key('media-repeat-button')))
              .dy;
          expect((shuffleDy - playDy).abs(), lessThan(2.0));
          expect((repeatDy - playDy).abs(), lessThan(2.0));

          for (final element in find.byType(AccessibleIconButton).evaluate()) {
            final renderBox = element.renderObject! as RenderBox;
            expect(renderBox.size.width, greaterThanOrEqualTo(48.0));
            expect(renderBox.size.height, greaterThanOrEqualTo(48.0));
          }
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        } finally {
          handle.dispose();
        }
      },
    );
  });
}
