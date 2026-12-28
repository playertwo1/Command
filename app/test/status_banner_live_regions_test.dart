import 'package:command/core/core.dart';
import 'package:command/src/config/account_integration_page.dart';
import 'package:command/src/config/call_audio_settings_page.dart';
import 'package:command/src/config/discord_settings_page.dart';
import 'package:command/src/config/integration_settings_widgets.dart';
import 'package:command/src/config/obs_settings_page.dart';
import 'package:command/src/config/saved_pcs_section.dart';
import 'package:command/src/desktop_stream/desktop_stream_controller.dart';
import 'package:command/src/desktop_stream/desktop_stream_video_surface.dart';
import 'package:command/src/home/audio_page.dart';
import 'package:command/src/home/home_controller.dart';
import 'package:command/src/messages/sms_inbox_page.dart';
import 'package:command/src/routines/routine_builder_page.dart';
import 'package:command/src/security/paired_devices_sheet.dart';
import 'package:command/src/security/security_center_card.dart';
import 'package:command/src/services/call_audio_service.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:command/src/stream_deck/actions/action_picker.dart';
import 'package:command/src/stream_deck/actions/schema_action_form.dart';
import 'package:command/src/stream_deck/buttons/icon_pack_store.dart';
import 'package:command/src/stream_deck/widgets/editor/icon_library_picker.dart';
import 'package:command/src/stream_deck/widgets/editor/info_section.dart';
import 'package:command/src/transfers/share_receiver_sheet.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockCommandClient extends Mock implements CommandClient {}

class _MockIntegrationsClient extends Mock implements IntegrationsClient {}

class _FakeSecurityClient extends CommandClient {
  Exception? updateStatusError;

  _FakeSecurityClient({this.updateStatusError})
    : super(baseUrl: 'http://localhost:4787');

  @override
  Future<UpdateStatusModel> getUpdateStatus() async {
    if (updateStatusError != null) throw updateStatusError!;
    return const UpdateStatusModel(
      currentVersion: '1.15.1',
      channel: 'stable',
      updateAvailable: false,
      isVelopackReady: true,
      checkedAtUtc: '2026-10-18T16:00:00Z',
    );
  }

  @override
  Future<SystemStabilityModel> getSystemStability() async {
    return const SystemStabilityModel(
      workingSetMb: 128.5,
      handleCount: 1024,
      threadCount: 32,
      bridgeUptimeSeconds: 7200.0,
      healthStatus: 'Healthy',
      timestampUtc: '2026-10-18T16:00:00Z',
    );
  }
}

class _FakeCallAudioPlatformAdapter implements CallAudioPlatformAdapter {
  bool permissionGranted = false;
  bool requestPermissionResult = true;

  @override
  Future<bool> isPermissionGranted() async => permissionGranted;

  @override
  Future<bool> requestPermission() async {
    if (requestPermissionResult) {
      permissionGranted = true;
    }
    return requestPermissionResult;
  }

  @override
  Future<bool> openAppSettings() async => true;

  @override
  Future<void> syncConfig({
    required bool enabled,
    required CallAudioTrigger trigger,
    required bool pauseMedia,
    required bool muteSystemAudio,
    required bool autoResume,
  }) async {}

  @override
  void setCallStateHandler(void Function(Map<String, dynamic> args)? handler) {}
}

class _FakeAudioClient extends CommandClient {
  _FakeAudioClient() : super(baseUrl: 'http://localhost:4787');

  @override
  Future<List<MixerEntity>> getOutputs() async => [];

  @override
  Future<List<MixerEntity>> getInputs() async => [];

  @override
  Future<List<MediaSession>> getMediaSessions({
    bool includeThumbnails = true,
  }) async => [];
}

List<Map<String, dynamic>> _captureAnnouncements(WidgetTester tester) {
  final announcements = <Map<String, dynamic>>[];
  tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler<dynamic>(
    SystemChannels.accessibility,
    (dynamic message) async {
      if (message is Map && message['type'] == 'announce') {
        announcements.add(Map<String, dynamic>.from(message['data'] as Map));
      }
      return null;
    },
  );
  addTearDown(() {
    tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler<dynamic>(
      SystemChannels.accessibility,
      null,
    );
  });
  return announcements;
}

Widget _wrap(Widget child) => MaterialApp(
  theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
  home: Scaffold(body: child),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    AppLanguage.choice.value = 'pt';
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    PackageInfo.setMockInitialValues(
      appName: 'Command',
      packageName: 'com.command.app',
      version: '1.15.1',
      buildNumber: '1015001',
      buildSignature: '',
    );
    await GetIt.I.reset();
  });

  tearDown(() async {
    AppLanguage.choice.value = 'pt';
    await GetIt.I.reset();
  });

  group('AccessibleStatusRegion announceOnMount', () {
    testWidgets(
      'skips initial announcement when announceOnMount is false and announces deduplicated updates',
      (tester) async {
        final handle = tester.ensureSemantics();
        try {
          final announcements = _captureAnnouncements(tester);
          var status = 'Desconectado';
          var rebuilds = 0;
          late StateSetter updateState;

          await tester.pumpWidget(
            MaterialApp(
              home: StatefulBuilder(
                builder: (context, setState) {
                  updateState = setState;
                  return Scaffold(
                    body: AccessibleStatusRegion(
                      announcement: status,
                      announceOnMount: false,
                      child: Text('$status ($rebuilds)'),
                    ),
                  );
                },
              ),
            ),
          );
          await tester.pump();

          expect(
            tester.getSemantics(find.byType(AccessibleStatusRegion)),
            matchesSemantics(label: 'Desconectado (0)', isLiveRegion: true),
          );
          expect(announcements, isEmpty);

          // Identical text rebuilds and whitespace-only variations stay silent.
          updateState(() => rebuilds++);
          await tester.pump();
          expect(announcements, isEmpty);

          updateState(() => status = '  Desconectado  ');
          await tester.pump();
          expect(announcements, isEmpty);

          // Actual status transition announces once.
          updateState(() => status = 'Conectado');
          await tester.pump();
          expect(announcements, hasLength(1));
          expect(announcements.single['message'], 'Conectado');
          expect(announcements.single['assertiveness'], isNull);

          // Duplicate rebuild after transition stays deduplicated.
          updateState(() => rebuilds++);
          await tester.pump();
          expect(announcements, hasLength(1));
        } finally {
          handle.dispose();
        }
      },
    );
  });

  group('StatusBanner opt-in liveRegion', () {
    testWidgets('omits liveRegion semantics and announcements by default', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      try {
        final announcements = _captureAnnouncements(tester);

        await tester.pumpWidget(
          _wrap(
            const StatusBanner(
              key: Key('static_status_banner'),
              tone: StatusBannerTone.warning,
              icon: Icons.lock_outline,
              announcement: 'Aviso estático',
              child: Text('Aviso estático'),
            ),
          ),
        );
        await tester.pump();

        expect(find.byType(AccessibleStatusRegion), findsNothing);
        final data = tester
            .getSemantics(find.byKey(const Key('static_status_banner')))
            .getSemanticsData();
        expect(data.flagsCollection.isLiveRegion, isFalse);
        expect(announcements, isEmpty);
      } finally {
        handle.dispose();
      }
    });

    testWidgets(
      'static ActionPicker read-only notice emits zero unsolicited live announcements',
      (tester) async {
        final handle = tester.ensureSemantics();
        try {
          final announcements = _captureAnnouncements(tester);
          await tester.pumpWidget(
            _wrap(
              SingleChildScrollView(
                child: ActionPicker(
                  initial: DeckAction(
                    type: 'launch_app',
                    parameters: const {'path': r'C:\Windows\notepad.exe'},
                  ),
                  onChanged: (_) {},
                  remote: true,
                  suggestLabel: (_) {},
                  suggestIcon: (_) {},
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.byType(StatusBanner), findsOneWidget);
          expect(find.byType(AccessibleStatusRegion), findsNothing);
          expect(announcements, isEmpty);
        } finally {
          handle.dispose();
        }
      },
    );

    testWidgets(
      'exposes liveRegion with assertive default for error tone and polite default for other tones',
      (tester) async {
        final handle = tester.ensureSemantics();
        try {
          final announcements = _captureAnnouncements(tester);

          await tester.pumpWidget(
            _wrap(
              const Column(
                children: [
                  StatusBanner(
                    key: Key('error_live_banner'),
                    tone: StatusBannerTone.error,
                    icon: Icons.error_outline,
                    liveRegion: true,
                    announcement: 'Falha crítica',
                    child: Text('Falha crítica'),
                  ),
                  StatusBanner(
                    key: Key('warning_live_banner'),
                    tone: StatusBannerTone.warning,
                    icon: Icons.warning_amber_rounded,
                    liveRegion: true,
                    announcement: 'Atenção pendente',
                    child: Text('Atenção pendente'),
                  ),
                ],
              ),
            ),
          );
          await tester.pump();

          final errorData = tester
              .getSemantics(find.byKey(const Key('error_live_banner')))
              .getSemanticsData();
          final warningData = tester
              .getSemantics(find.byKey(const Key('warning_live_banner')))
              .getSemanticsData();
          expect(errorData.flagsCollection.isLiveRegion, isTrue);
          expect(warningData.flagsCollection.isLiveRegion, isTrue);

          expect(announcements, hasLength(2));
          final errorMsg = announcements.firstWhere(
            (a) => a['message'] == 'Falha crítica',
          );
          final warningMsg = announcements.firstWhere(
            (a) => a['message'] == 'Atenção pendente',
          );
          expect(errorMsg['assertiveness'], Assertiveness.assertive.index);
          expect(warningMsg['assertiveness'], isNull);
        } finally {
          handle.dispose();
        }
      },
    );
  });

  group('IntegrationStatusCard across OBS, Discord, and Account settings', () {
    testWidgets(
      'ObsSettingsPage mounts quietly and politely announces connection changes',
      (tester) async {
        final handle = tester.ensureSemantics();
        try {
          final announcements = _captureAnnouncements(tester);
          final client = _MockCommandClient();
          final signalR = SignalRService();
          GetIt.I.registerSingleton<CommandClient>(client);
          GetIt.I.registerSingleton<SignalRService>(signalR);

          when(() => client.getObsState(throwOnError: true)).thenAnswer(
            (_) async => {
              'host': '127.0.0.1',
              'port': 4455,
              'connected': false,
            },
          );

          await tester.pumpWidget(
            MaterialApp(
              theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
              home: const ObsSettingsPage(),
            ),
          );
          await tester.pumpAndSettle();

          final statusData = tester
              .getSemantics(find.byType(IntegrationStatusCard))
              .getSemanticsData();
          expect(statusData.flagsCollection.isLiveRegion, isTrue);
          expect(
            announcements.where(
              (a) => (a['message'] as String).contains('Desconectado'),
            ),
            isEmpty,
          );

          signalR.obsState.value = {
            'connected': true,
            'currentScene': 'Gaming',
          };
          await tester.pump();

          expect(
            announcements.any(
              (a) =>
                  (a['message'] as String).contains('Conectado') &&
                  (a['message'] as String).contains('Gaming') &&
                  a['assertiveness'] == null,
            ),
            isTrue,
          );
        } finally {
          handle.dispose();
        }
      },
    );

    testWidgets(
      'DiscordSettingsPage mounts quietly and politely announces connection changes',
      (tester) async {
        final handle = tester.ensureSemantics();
        try {
          final announcements = _captureAnnouncements(tester);
          final client = _MockCommandClient();
          final signalR = SignalRService();
          GetIt.I.registerSingleton<CommandClient>(client);
          GetIt.I.registerSingleton<SignalRService>(signalR);

          when(() => client.getDiscordState(throwOnError: true)).thenAnswer(
            (_) async => {
              'configured': true,
              'connected': false,
              'clientId': '123456',
            },
          );

          await tester.pumpWidget(
            MaterialApp(
              theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
              home: const DiscordSettingsPage(),
            ),
          );
          await tester.pumpAndSettle();

          final statusData = tester
              .getSemantics(find.byType(IntegrationStatusCard))
              .getSemanticsData();
          expect(statusData.flagsCollection.isLiveRegion, isTrue);
          expect(
            announcements.where(
              (a) => (a['message'] as String).contains('Configurado'),
            ),
            isEmpty,
          );

          signalR.discordState.value = {
            'configured': true,
            'connected': true,
            'channelName': 'Geral',
          };
          await tester.pump();

          expect(
            announcements.any(
              (a) =>
                  (a['message'] as String).contains('Conectado') &&
                  (a['message'] as String).contains('Geral') &&
                  a['assertiveness'] == null,
            ),
            isTrue,
          );
        } finally {
          handle.dispose();
        }
      },
    );

    testWidgets(
      'AccountIntegrationPage mounts quietly and politely announces connection changes',
      (tester) async {
        final handle = tester.ensureSemantics();
        try {
          final announcements = _captureAnnouncements(tester);
          final client = _MockCommandClient();
          final integrations = _MockIntegrationsClient();
          final signalR = SignalRService();
          GetIt.I.registerSingleton<CommandClient>(client);
          GetIt.I.registerSingleton<SignalRService>(signalR);

          when(() => client.integrations).thenReturn(integrations);
          when(
            () => integrations.getAccountIntegration('homeassistant'),
          ).thenAnswer(
            (_) async => const AccountIntegrationStatus(
              configured: true,
              connected: false,
            ),
          );

          await tester.pumpWidget(
            MaterialApp(
              theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
              home: const AccountIntegrationPage(spec: homeAssistantSpec),
            ),
          );
          await tester.pumpAndSettle();

          final statusData = tester
              .getSemantics(find.byType(IntegrationStatusCard))
              .getSemanticsData();
          expect(statusData.flagsCollection.isLiveRegion, isTrue);
          expect(
            announcements.where(
              (a) => (a['message'] as String).contains('Desconectado'),
            ),
            isEmpty,
          );

          signalR.actionStates.value = {
            homeAssistantSpec.stateEvent: {
              'connected': true,
              'account': 'Casa',
            },
          };
          await tester.pump();

          expect(
            announcements.any(
              (a) =>
                  (a['message'] as String).contains('Conectado') &&
                  (a['message'] as String).contains('Casa') &&
                  a['assertiveness'] == null,
            ),
            isTrue,
          );
        } finally {
          handle.dispose();
        }
      },
    );
  });

  group('AudioPage live regions and semantic section headers', () {
    testWidgets(
      'audio_command_error_banner and active_call_audio_banner expose liveRegion without stealing focus',
      (tester) async {
        final handle = tester.ensureSemantics();
        try {
          final announcements = _captureAnnouncements(tester);
          final client = _FakeAudioClient();
          final signalR = SignalRService();
          final controller = HomeController(client: client, signalR: signalR);
          addTearDown(controller.dispose);

          final focusNode = FocusNode();
          addTearDown(focusNode.dispose);

          await tester.pumpWidget(
            MaterialApp(
              theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
              home: Column(
                children: [
                  ElevatedButton(
                    focusNode: focusNode,
                    onPressed: () {},
                    child: const Text('Focus Anchor'),
                  ),
                  Expanded(
                    child: AudioPage(
                      controller: controller,
                      isFullscreen: false,
                      onToggleFullscreen: () {},
                    ),
                  ),
                ],
              ),
            ),
          );
          await tester.pumpAndSettle();

          focusNode.requestFocus();
          await tester.pump();
          expect(focusNode.hasFocus, isTrue);

          // Trigger command error banner -> assertive live region via StatusBanner.
          controller.commandError.value = 'Falha ao ajustar volume.';
          await tester.pump();

          final errorFinder = find.byKey(
            const Key('audio_command_error_banner'),
          );
          expect(errorFinder, findsOneWidget);
          expect(tester.widget(errorFinder), isA<StatusBanner>());
          expect(
            tester
                .getSemantics(errorFinder)
                .getSemanticsData()
                .flagsCollection
                .isLiveRegion,
            isTrue,
          );
          expect(focusNode.hasFocus, isTrue);
          expect(
            announcements.any(
              (a) =>
                  a['message'] == 'Falha ao ajustar volume.' &&
                  a['assertiveness'] == Assertiveness.assertive.index,
            ),
            isTrue,
          );

          // Trigger active call audio banner -> polite live region without focus theft.
          signalR.callAudioState.value = const CallAudioPolicyState(
            active: true,
            callState: 'offhook',
            pausedMediaCount: 1,
          );
          await tester.pump();

          final callFinder = find.byKey(const Key('active_call_audio_banner'));
          expect(callFinder, findsOneWidget);
          expect(
            tester
                .getSemantics(callFinder)
                .getSemanticsData()
                .flagsCollection
                .isLiveRegion,
            isTrue,
          );
          expect(focusNode.hasFocus, isTrue);
          expect(
            announcements.any(
              (a) =>
                  (a['message'] as String).contains(
                    'Áudio do PC pausado pela ligação',
                  ) &&
                  a['assertiveness'] == null,
            ),
            isTrue,
          );
        } finally {
          handle.dispose();
        }
      },
    );

    testWidgets(
      'Tocando agora, Saídas, and Entradas expose level-2 header semantics and exclude leading icons',
      (tester) async {
        final handle = tester.ensureSemantics();
        try {
          final client = _FakeAudioClient();
          final signalR = SignalRService();
          final controller = HomeController(client: client, signalR: signalR);
          addTearDown(controller.dispose);

          controller.mediaSessions.value = {
            'spotify': MediaSession(
              id: 'spotify',
              title: 'Track 1',
              artist: 'Artist 1',
              playbackStatus: 'Playing',
              canPlayPause: true,
            ),
          };

          await tester.binding.setSurfaceSize(const Size(400, 900));
          addTearDown(() => tester.binding.setSurfaceSize(null));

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
          await tester.pumpAndSettle();

          for (final title in ['TOCANDO AGORA', 'SAÍDAS', 'ENTRADAS']) {
            final textFinder = find.text(title);
            expect(textFinder, findsOneWidget);
            final headerFinder = find.ancestor(
              of: textFinder,
              matching: find.byType(AccessibleSectionHeader),
            );
            expect(headerFinder, findsOneWidget);

            // Leading icon is excluded from semantics.
            final excludeFinder = find.descendant(
              of: headerFinder,
              matching: find.byType(ExcludeSemantics),
            );
            expect(excludeFinder, findsWidgets);

            final data = tester.getSemantics(textFinder).getSemanticsData();
            expect(data.flagsCollection.isHeader, isTrue);
            expect(data.headingLevel, 2);
            expect(data.label, title);
          }
        } finally {
          handle.dispose();
        }
      },
    );
  });

  group('SecurityCenterCard live regions', () {
    testWidgets(
      'security_center_error_banner uses StatusBanner assertive liveRegion and results expose polite liveRegion without stealing focus',
      (tester) async {
        final handle = tester.ensureSemantics();
        try {
          final announcements = _captureAnnouncements(tester);
          final client = _FakeSecurityClient(
            updateStatusError: Exception('bridge offline'),
          );
          final focusNode = FocusNode();
          addTearDown(focusNode.dispose);

          await tester.pumpWidget(
            _wrap(
              SingleChildScrollView(
                child: Column(
                  children: [
                    ElevatedButton(
                      focusNode: focusNode,
                      onPressed: () {},
                      child: const Text('Focus Anchor'),
                    ),
                    SecurityCenterCard(client: client),
                  ],
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          await tester.tap(find.byKey(const Key('btn_check_system_stability')));
          await tester.pumpAndSettle();

          final errorFinder = find.byKey(
            const Key('security_center_error_banner'),
          );
          expect(errorFinder, findsOneWidget);
          expect(tester.widget(errorFinder), isA<StatusBanner>());
          expect(
            tester
                .getSemantics(errorFinder)
                .getSemanticsData()
                .flagsCollection
                .isLiveRegion,
            isTrue,
          );
          expect(
            announcements.any(
              (a) => a['assertiveness'] == Assertiveness.assertive.index,
            ),
            isTrue,
          );

          // Now clear error and verify update + stability results expose polite liveRegion.
          client.updateStatusError = null;
          focusNode.requestFocus();
          await tester.pump();
          expect(focusNode.hasFocus, isTrue);

          await tester.tap(find.byKey(const Key('btn_retry_system_stability')));
          await tester.pumpAndSettle();

          final resultsFinder = find.byKey(
            const Key('security_center_results_banner'),
          );
          expect(resultsFinder, findsOneWidget);
          expect(
            tester
                .getSemantics(resultsFinder)
                .getSemanticsData()
                .flagsCollection
                .isLiveRegion,
            isTrue,
          );
          expect(
            announcements.any(
              (a) =>
                  (a['message'] as String).contains('Bridge atualizada') &&
                  (a['message'] as String).contains('Healthy') &&
                  a['assertiveness'] == null,
            ),
            isTrue,
          );
        } finally {
          handle.dispose();
        }
      },
    );
  });

  group('CallAudioSettingsPage live regions and section header', () {
    testWidgets(
      'permission card announces only on change, pc update card announces on mount, and Quando pausar o áudio is level-2 header',
      (tester) async {
        final handle = tester.ensureSemantics();
        try {
          final announcements = _captureAnnouncements(tester);
          SharedPreferences.setMockInitialValues({
            CallAudioService.pcUpdateRequiredPrefKey: true,
          });
          final adapter = _FakeCallAudioPlatformAdapter()
            ..permissionGranted = false
            ..requestPermissionResult = true;
          final service = CallAudioService(
            adapter: adapter,
            loadCurrentPc: () async => null,
          );

          await tester.pumpWidget(
            MaterialApp(
              theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
              home: CallAudioSettingsPage(service: service),
            ),
          );
          await tester.pumpAndSettle();

          final permFinder = find.byKey(
            const Key('call_audio_permission_card'),
          );
          final pcUpdateFinder = find.byKey(
            const Key('call_audio_pc_update_card'),
          );
          expect(permFinder, findsOneWidget);
          expect(pcUpdateFinder, findsOneWidget);

          expect(
            tester
                .getSemantics(permFinder)
                .getSemanticsData()
                .flagsCollection
                .isLiveRegion,
            isTrue,
          );
          expect(
            tester
                .getSemantics(pcUpdateFinder)
                .getSemanticsData()
                .flagsCollection
                .isLiveRegion,
            isTrue,
          );

          // Permission card must stay quiet on initial mount (announceOnMount: false),
          // while conditional PC update card announces on mount.
          expect(
            announcements.where(
              (a) => (a['message'] as String).contains(
                'Permissão de estado do telefone',
              ),
            ),
            isEmpty,
          );
          expect(
            announcements.any(
              (a) => (a['message'] as String).contains(
                'Atualização do Command no PC necessária',
              ),
            ),
            isTrue,
          );

          // Granting permission changes the card state and triggers polite announcement.
          await tester.tap(
            find.byKey(const Key('btn_request_call_audio_permission')),
          );
          await tester.pumpAndSettle();

          expect(
            announcements.any(
              (a) =>
                  (a['message'] as String).contains(
                    'Permissão de estado do telefone concedida',
                  ) &&
                  a['assertiveness'] == null,
            ),
            isTrue,
          );

          // Verify 'Quando pausar o áudio' is a level-2 semantic heading.
          final headingText = tr('Quando pausar o áudio');
          final headingFinder = find.text(headingText);
          expect(headingFinder, findsOneWidget);
          final headingData = tester
              .getSemantics(headingFinder)
              .getSemanticsData();
          expect(headingData.flagsCollection.isHeader, isTrue);
          expect(headingData.headingLevel, 2);
          expect(headingData.label, headingText);
        } finally {
          handle.dispose();
        }
      },
    );
  });

  group('SchemaActionForm disconnected warning live region', () {
    testWidgets(
      'disconnected warning exposes liveRegion semantics and announces without stealing focus',
      (tester) async {
        final handle = tester.ensureSemantics();
        try {
          final announcements = _captureAnnouncements(tester);
          final signalR = SignalRService();
          signalR.obsState.value = {'connected': true};
          GetIt.I.registerSingleton<SignalRService>(signalR);

          final obsSchema = ActionSchema.fromJson({
            'type': 'obs',
            'title': 'OBS Studio',
            'icon': 'videocam',
            'category': 'Streaming',
            'stateful': true,
            'settings': 'obs',
            'stateEvent': 'ReceiveObsState',
            'fields': const [],
          });

          final focusNode = FocusNode();
          addTearDown(focusNode.dispose);

          await tester.pumpWidget(
            _wrap(
              Column(
                children: [
                  ElevatedButton(
                    focusNode: focusNode,
                    onPressed: () {},
                    child: const Text('Focus Anchor'),
                  ),
                  SchemaActionForm(
                    schema: obsSchema,
                    initial: const {},
                    onChanged: (_) {},
                  ),
                ],
              ),
            ),
          );
          await tester.pumpAndSettle();

          focusNode.requestFocus();
          await tester.pump();
          expect(focusNode.hasFocus, isTrue);
          expect(find.byType(StatusBanner), findsNothing);

          // Transition to disconnected -> StatusBanner appears with polite liveRegion.
          signalR.obsState.value = {'connected': false};
          await tester.pump();

          final bannerFinder = find.byType(StatusBanner);
          expect(bannerFinder, findsOneWidget);
          expect(
            tester
                .getSemantics(bannerFinder)
                .getSemanticsData()
                .flagsCollection
                .isLiveRegion,
            isTrue,
          );
          expect(focusNode.hasFocus, isTrue);
          expect(
            announcements.any(
              (a) =>
                  (a['message'] as String).contains(
                    'OBS Studio não está conectado',
                  ) &&
                  a['assertiveness'] == null,
            ),
            isTrue,
          );
        } finally {
          handle.dispose();
        }
      },
    );

    testWidgets(
      'RoutineBuilderPage error banner exposes liveRegion and announces assertively',
      (tester) async {
        final handle = tester.ensureSemantics();
        try {
          final announcements = _captureAnnouncements(tester);
          final client = _MockCommandClient();
          when(() => client.getRoutines()).thenAnswer((_) async => const []);

          await tester.pumpWidget(_wrap(RoutineBuilderPage(client: client)));
          await tester.pumpAndSettle();

          // Tap save with empty name to trigger validation error banner
          final saveBtn = find.byType(ElevatedButton).last;
          await tester.ensureVisible(saveBtn);
          await tester.tap(saveBtn);
          await tester.pumpAndSettle();

          final banner = find.byType(StatusBanner);
          expect(banner, findsOneWidget);
          expect(
            tester
                .getSemantics(banner)
                .getSemanticsData()
                .flagsCollection
                .isLiveRegion,
            isTrue,
          );
          expect(announcements.any((a) => a['assertiveness'] == 1), isTrue);
        } finally {
          handle.dispose();
        }
      },
    );

    testWidgets(
      'PairedDevicesSheet error banner exposes liveRegion and announces assertively',
      (tester) async {
        final handle = tester.ensureSemantics();
        try {
          final announcements = _captureAnnouncements(tester);
          final client = _MockCommandClient();
          when(() => client.getPairedDevices()).thenThrow(Exception('boom'));

          await tester.pumpWidget(_wrap(PairedDevicesSheet(client: client)));
          await tester.pumpAndSettle();

          final banner = find.byKey(const Key('paired_devices_error_banner'));
          expect(banner, findsOneWidget);
          expect(
            tester
                .getSemantics(banner)
                .getSemanticsData()
                .flagsCollection
                .isLiveRegion,
            isTrue,
          );
          expect(announcements.any((a) => a['assertiveness'] == 1), isTrue);
        } finally {
          handle.dispose();
        }
      },
    );

    testWidgets(
      'ShareReceiverSheet error and success banners expose liveRegion with assertive/polite urgency',
      (tester) async {
        registerFallbackValue(CancelToken());
        final handle = tester.ensureSemantics();
        try {
          final announcements = _captureAnnouncements(tester);
          final client = _MockCommandClient();
          when(
            () => client.listDestinations(),
          ).thenAnswer((_) async => const []);
          when(
            () => client.uploadStream(
              sessionId: any(named: 'sessionId'),
              deviceId: any(named: 'deviceId'),
              fileName: any(named: 'fileName'),
              length: any(named: 'length'),
              openRead: any(named: 'openRead'),
              rootId: any(named: 'rootId'),
              cancelToken: any(named: 'cancelToken'),
              confirmedOffset: any(named: 'confirmedOffset'),
              conflictPolicy: any(named: 'conflictPolicy'),
              subPath: any(named: 'subPath'),
              onProgress: any(named: 'onProgress'),
              onPhase: any(named: 'onPhase'),
            ),
          ).thenThrow(Exception('upload failed'));

          await tester.pumpWidget(
            _wrap(
              ShareReceiverSheet(
                fileName: 'doc.txt',
                fileSize: 4,
                openRead: (_, _) => Stream.value([1, 2, 3, 4]),
                client: client,
              ),
            ),
          );
          await tester.pumpAndSettle();

          final sendBtn = find.byType(ElevatedButton).last;
          await tester.ensureVisible(sendBtn);
          await tester.tap(sendBtn);
          await tester.pumpAndSettle();

          expect(find.byType(StatusBanner), findsOneWidget);
          expect(
            tester
                .getSemantics(find.byType(StatusBanner))
                .getSemanticsData()
                .flagsCollection
                .isLiveRegion,
            isTrue,
          );
          expect(announcements.any((a) => a['assertiveness'] == 1), isTrue);

          // Now succeed -> polite liveRegion announcement
          announcements.clear();
          when(
            () => client.uploadStream(
              sessionId: any(named: 'sessionId'),
              deviceId: any(named: 'deviceId'),
              fileName: any(named: 'fileName'),
              length: any(named: 'length'),
              openRead: any(named: 'openRead'),
              rootId: any(named: 'rootId'),
              cancelToken: any(named: 'cancelToken'),
              confirmedOffset: any(named: 'confirmedOffset'),
              conflictPolicy: any(named: 'conflictPolicy'),
              subPath: any(named: 'subPath'),
              onProgress: any(named: 'onProgress'),
              onPhase: any(named: 'onPhase'),
            ),
          ).thenAnswer(
            (_) async => const ChunkUploadResponse(
              success: true,
              uploadId: 's1',
              fileName: 'doc.txt',
              bytesReceived: 4,
              isComplete: true,
            ),
          );

          final retrySendBtn = find.byType(ElevatedButton).last;
          await tester.ensureVisible(retrySendBtn);
          await tester.tap(retrySendBtn);
          await tester.pumpAndSettle();

          expect(find.byType(StatusBanner), findsOneWidget);
          expect(
            tester
                .getSemantics(find.byType(StatusBanner))
                .getSemanticsData()
                .flagsCollection
                .isLiveRegion,
            isTrue,
          );
          expect(
            announcements.any(
              (a) =>
                  (a['message'] as String).contains('Arquivo enviado') &&
                  a['assertiveness'] == null,
            ),
            isTrue,
          );
        } finally {
          handle.dispose();
        }
      },
    );

    testWidgets(
      'LegacyRePairingBanner exposes liveRegion and announces assertively',
      (tester) async {
        final handle = tester.ensureSemantics();
        try {
          final announcements = _captureAnnouncements(tester);
          await tester.pumpWidget(
            _wrap(LegacyRePairingBanner(onRepairWithQr: () {})),
          );
          await tester.pump();

          final banner = find.byKey(const Key('legacy_repair_banner'));
          expect(banner, findsOneWidget);
          final region = find.byType(AccessibleStatusRegion);
          expect(region, findsOneWidget);
          expect(
            tester
                .getSemantics(region)
                .getSemanticsData()
                .flagsCollection
                .isLiveRegion,
            isTrue,
          );
          expect(
            announcements.any(
              (a) =>
                  (a['message'] as String).contains('Re-pareamento seguro') &&
                  a['assertiveness'] == 1,
            ),
            isTrue,
          );
        } finally {
          handle.dispose();
        }
      },
    );

    testWidgets(
      'SliderSettings and DisplayBrightnessSliderSettings announce errors assertively and old-backend politely',
      (tester) async {
        final handle = tester.ensureSemantics();
        try {
          final announcements = _captureAnnouncements(tester);
          final client = _MockCommandClient();
          when(() => client.getSliderTargets()).thenThrow(Exception('fail'));
          when(
            () => client.getDisplayState(),
          ).thenAnswer((_) async => DisplayControlState.unsupportedOldBackend);
          if (GetIt.instance.isRegistered<CommandClient>()) {
            await GetIt.instance.unregister<CommandClient>();
          }
          GetIt.instance.registerSingleton<CommandClient>(client);

          await tester.pumpWidget(
            _wrap(
              Column(
                children: [
                  SliderSettings(parameters: const {}, onChanged: (_) {}),
                  DisplayBrightnessSliderSettings(
                    parameters: const {},
                    onChanged: (_) {},
                  ),
                ],
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.byType(AccessibleStatusRegion), findsNWidgets(2));
          expect(
            announcements.any(
              (a) =>
                  (a['message'] as String).contains('controles deslizantes') &&
                  a['assertiveness'] == 1,
            ),
            isTrue,
          );
          expect(
            announcements.any(
              (a) =>
                  (a['message'] as String).contains('Atualize o Command') &&
                  a['assertiveness'] == null,
            ),
            isTrue,
          );
        } finally {
          handle.dispose();
        }
      },
    );

    testWidgets(
      'DesktopStreamVideoSurface announces sessionStateMessage assertively once across repeated frames',
      (tester) async {
        final handle = tester.ensureSemantics();
        final announcements = _captureAnnouncements(tester);
        final controller = DesktopStreamController();
        addTearDown(controller.dispose);

        try {
          controller.setStreamStateForTesting(
            textureId: 1,
            videoWidth: 1280,
            videoHeight: 720,
            sessionStateMessage: 'Sessão do Windows bloqueada.',
          );

          await tester.pumpWidget(
            _wrap(
              SizedBox(
                width: 320,
                height: 180,
                child: DesktopStreamVideoSurface(controller: controller),
              ),
            ),
          );
          await tester.pump();

          expect(find.byType(AccessibleStatusRegion), findsOneWidget);
          final matching = announcements
              .where(
                (a) =>
                    a['message'] == 'Sessão do Windows bloqueada.' &&
                    a['assertiveness'] == 1,
              )
              .toList();
          expect(matching, hasLength(1));

          // Repeated frame update with identical sessionStateMessage must deduplicate.
          controller.setStreamStateForTesting(
            textureId: 1,
            videoWidth: 1280,
            videoHeight: 720,
            sessionStateMessage: 'Sessão do Windows bloqueada.',
          );
          await tester.pump();

          final afterSecondFrame = announcements
              .where((a) => a['message'] == 'Sessão do Windows bloqueada.')
              .toList();
          expect(afterSecondFrame, hasLength(1));
        } finally {
          handle.dispose();
        }
      },
    );

    testWidgets(
      'IconLibraryPicker announces storeError assertively and empty search politely without stealing focus',
      (tester) async {
        final handle = tester.ensureSemantics();
        final announcements = _captureAnnouncements(tester);
        IconPackStore.instance.resetForTesting();
        addTearDown(IconPackStore.instance.resetForTesting);

        try {
          IconPackStore.instance.error.value =
              'Falha ao carregar pacotes de ícones.';

          await tester.pumpWidget(
            _wrap(
              SingleChildScrollView(
                child: IconLibraryPicker(
                  selectedBuiltIn: null,
                  onSelectBuiltIn: (_) {},
                  onSelectBase64: (_) {},
                ),
              ),
            ),
          );
          await tester.pump();

          expect(
            announcements.any(
              (a) =>
                  a['message'] == 'Falha ao carregar pacotes de ícones.' &&
                  a['assertiveness'] == 1,
            ),
            isTrue,
          );

          // Type non-matching query -> polite empty search announcement while focus stays on TextField.
          final searchField = find.byKey(const ValueKey('icon-library-search'));
          await tester.tap(searchField);
          await tester.enterText(searchField, 'zzznomatch999');
          await tester.pump();

          expect(
            announcements.any(
              (a) =>
                  (a['message'] as String).contains('zzznomatch999') &&
                  a['assertiveness'] == null,
            ),
            isTrue,
          );
          final editable = tester.widget<EditableText>(
            find.descendant(
              of: searchField,
              matching: find.byType(EditableText),
            ),
          );
          expect(editable.focusNode.hasFocus, isTrue);
        } finally {
          handle.dispose();
        }
      },
    );

    testWidgets(
      'SmsInboxPage announces _error assertively via StatusBanner(liveRegion: true)',
      (tester) async {
        final handle = tester.ensureSemantics();
        final announcements = _captureAnnouncements(tester);
        const smsChannel = MethodChannel('command/sms_bridge');
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          smsChannel,
          (call) async => false,
        );
        addTearDown(() {
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            smsChannel,
            null,
          );
        });

        try {
          await tester.pumpWidget(_wrap(const SmsInboxPage()));
          await tester.pumpAndSettle();

          expect(find.byType(StatusBanner), findsOneWidget);
          expect(announcements.any((a) => a['assertiveness'] == 1), isTrue);
        } finally {
          handle.dispose();
        }
      },
    );
  });
}
