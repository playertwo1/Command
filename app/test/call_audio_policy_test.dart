import 'dart:async';
import 'dart:io';

import 'package:command/core/core.dart';
import 'package:command/src/config/call_audio_settings_page.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/home/audio_page.dart';
import 'package:command/src/home/home_controller.dart';
import 'package:command/src/services/android_background_bridge.dart';
import 'package:command/src/services/call_audio_service.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeCallAudioPlatformAdapter implements CallAudioPlatformAdapter {
  bool permissionGranted = false;
  bool requestPermissionResult = true;
  int requestPermissionCalls = 0;
  int openAppSettingsCalls = 0;
  int syncCalls = 0;
  bool lastEnabled = false;
  CallAudioTrigger lastTrigger = CallAudioTrigger.ringing;
  bool lastPauseMedia = true;
  bool lastMuteSystemAudio = false;
  bool lastAutoResume = true;
  void Function(Map<String, dynamic> args)? handler;

  @override
  Future<bool> isPermissionGranted() async => permissionGranted;

  @override
  Future<bool> requestPermission() async {
    requestPermissionCalls++;
    if (requestPermissionResult) {
      permissionGranted = true;
    }
    return requestPermissionResult;
  }

  @override
  Future<bool> openAppSettings() async {
    openAppSettingsCalls++;
    return true;
  }

  @override
  Future<void> syncConfig({
    required bool enabled,
    required CallAudioTrigger trigger,
    required bool pauseMedia,
    required bool muteSystemAudio,
    required bool autoResume,
  }) async {
    syncCalls++;
    lastEnabled = enabled;
    lastTrigger = trigger;
    lastPauseMedia = pauseMedia;
    lastMuteSystemAudio = muteSystemAudio;
    lastAutoResume = autoResume;
  }

  @override
  void setCallStateHandler(void Function(Map<String, dynamic> args)? handler) {
    this.handler = handler;
  }
}

class _MockCommandClient extends Mock implements CommandClient {}

class _FakeCallStateEventPayload extends Fake
    implements CallStateEventPayload {}

void main() {
  setUpAll(() {
    registerFallbackValue(_FakeCallStateEventPayload());
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  SavedPc samplePc() => const SavedPc(
    id: 'pc-1',
    name: 'Desktop',
    ip: '192.168.1.20',
    port: '5000',
  );

  group('CallAudioService', () {
    test(
      'defaults to opt-in disabled and does not request permission on load',
      () async {
        final adapter = _FakeCallAudioPlatformAdapter();
        final service = CallAudioService(
          adapter: adapter,
          loadCurrentPc: () async => null,
        );

        await service.load();

        expect(service.isEnabled, isFalse);
        expect(service.trigger, CallAudioTrigger.ringing);
        expect(service.pauseMedia, isTrue);
        expect(service.muteSystemAudio, isFalse);
        expect(service.autoResume, isTrue);
        expect(adapter.requestPermissionCalls, 0);
        expect(adapter.syncCalls, 1);
      },
    );

    test(
      'prepareCallStatePayload sanitizes state and ignores private fields',
      () {
        final payload = CallAudioService.prepareCallStatePayload({
          'state': 'OFFHOOK',
          'trigger': 'answered',
          'pauseMedia': true,
          'muteSystemAudio': true,
          'autoResume': false,
          'phoneNumber': '+5511999999999', // must never be included
        });

        expect(payload, isNotNull);
        final json = payload!.toJson();
        expect(json['state'], 'offhook');
        expect(json['trigger'], 'answered');
        expect(json['pauseMedia'], isTrue);
        expect(json['muteSystemAudio'], isTrue);
        expect(json['autoResume'], isFalse);
        expect(json.containsKey('phoneNumber'), isFalse);

        expect(
          CallAudioService.prepareCallStatePayload({'state': 'unknown'}),
          isNull,
        );
      },
    );

    test(
      'marks pcUpdateRequired when paired PC returns 404/unsupported',
      () async {
        final adapter = _FakeCallAudioPlatformAdapter();
        final mockClient = _MockCommandClient();
        when(
          () => mockClient.getCallAudioState(),
        ).thenThrow(const CallAudioUnsupportedException());
        when(
          () => mockClient.close(force: any(named: 'force')),
        ).thenReturn(null);

        final service = CallAudioService(
          adapter: adapter,
          loadCurrentPc: () async => samplePc(),
          clientFactory: (_) => mockClient,
        );

        await service.load();
        final supported = await service.checkPcSupport();

        expect(supported, isFalse);
        expect(service.pcUpdateRequired, isTrue);
      },
    );

    test(
      'probePcSupport distinguishes supported, updateRequired, noPairedPc, and unreachable without marking pcUpdateRequired on network error',
      () async {
        final adapter = _FakeCallAudioPlatformAdapter();

        // 1. noPairedPc
        final noPcService = CallAudioService(
          adapter: adapter,
          loadCurrentPc: () async => null,
        );
        await noPcService.load();
        final noPcResult = await noPcService.probePcSupport();
        expect(noPcResult.status, CallAudioPcSupportStatus.noPairedPc);
        expect(noPcResult.isNoPairedPc, isTrue);
        expect(noPcService.pcUpdateRequired, isFalse);

        // 2. unreachable (network failure must NOT set pcUpdateRequired)
        final offlineClient = _MockCommandClient();
        when(
          () => offlineClient.getCallAudioState(),
        ).thenThrow(const SocketException('Connection refused'));
        when(
          () => offlineClient.close(force: any(named: 'force')),
        ).thenReturn(null);

        final offlineService = CallAudioService(
          adapter: adapter,
          loadCurrentPc: () async => samplePc(),
          clientFactory: (_) => offlineClient,
        );
        await offlineService.load();
        final offlineResult = await offlineService.probePcSupport();
        expect(offlineResult.status, CallAudioPcSupportStatus.unreachable);
        expect(offlineResult.isUnreachable, isTrue);
        expect(offlineResult.error, isA<SocketException>());
        expect(offlineService.pcUpdateRequired, isFalse);
        // Backwards-compatible checkPcSupport() stays true when not flagged outdated
        expect(await offlineService.checkPcSupport(), isTrue);
        expect(offlineService.pcUpdateRequired, isFalse);

        // 3. updateRequired
        final outdatedClient = _MockCommandClient();
        when(
          () => outdatedClient.getCallAudioState(),
        ).thenThrow(const CallAudioUnsupportedException());
        when(
          () => outdatedClient.close(force: any(named: 'force')),
        ).thenReturn(null);

        final outdatedService = CallAudioService(
          adapter: adapter,
          loadCurrentPc: () async => samplePc(),
          clientFactory: (_) => outdatedClient,
        );
        await outdatedService.load();
        final outdatedResult = await outdatedService.probePcSupport();
        expect(outdatedResult.status, CallAudioPcSupportStatus.updateRequired);
        expect(outdatedResult.isUpdateRequired, isTrue);
        expect(outdatedService.pcUpdateRequired, isTrue);

        // 4. supported clears previously persisted pcUpdateRequired
        final okClient = _MockCommandClient();
        when(
          () => okClient.getCallAudioState(),
        ).thenAnswer((_) async => CallAudioPolicyState.inactive);
        when(() => okClient.close(force: any(named: 'force'))).thenReturn(null);

        final okService = CallAudioService(
          adapter: adapter,
          loadCurrentPc: () async => samplePc(),
          clientFactory: (_) => okClient,
        );
        await okService.load();
        expect(okService.pcUpdateRequired, isTrue);
        final okResult = await okService.probePcSupport();
        expect(okResult.status, CallAudioPcSupportStatus.supported);
        expect(okResult.isSupported, isTrue);
        expect(okService.pcUpdateRequired, isFalse);
      },
    );
  });

  group('BackgroundActionExecutor.forwardCallState', () {
    test(
      'forwards sanitized call state and handles unsupported PC gracefully',
      () async {
        final mockClient = _MockCommandClient();
        when(
          () => mockClient.sendCallState(any()),
        ).thenThrow(const CallAudioUnsupportedException());
        when(
          () => mockClient.close(force: any(named: 'force')),
        ).thenReturn(null);

        final executor = BackgroundActionExecutor(
          loadCurrentPc: () async => samplePc(),
          clientFactory: (_) => mockClient,
        );

        final result = await executor.forwardCallState({
          'state': 'ringing',
          'trigger': 'ringing',
          'pauseMedia': true,
          'muteSystemAudio': true,
          'autoResume': true,
        });

        expect(result.ok, isFalse);
        expect(result.errorCode, 'pc_update_required');

        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getBool(CallAudioService.pcUpdateRequiredPrefKey), isTrue);
      },
    );

    test('returns ok when CommandPC accepts call state', () async {
      final mockClient = _MockCommandClient();
      when(() => mockClient.sendCallState(any())).thenAnswer(
        (_) async => const CallStateEventResult(
          accepted: true,
          action: 'paused',
          state: CallAudioPolicyState(
            active: true,
            callState: 'ringing',
            pausedMediaCount: 1,
          ),
        ),
      );
      when(() => mockClient.close(force: any(named: 'force'))).thenReturn(null);

      final executor = BackgroundActionExecutor(
        loadCurrentPc: () async => samplePc(),
        clientFactory: (_) => mockClient,
      );

      final result = await executor.forwardCallState({
        'state': 'ringing',
        'trigger': 'ringing',
      });

      expect(result.ok, isTrue);
      expect(result.errorCode, isNull);
    });
  });

  group('CallAudioSettingsPage widget', () {
    testWidgets(
      'enabling requests READ_PHONE_STATE and persists trigger, mute, and auto-resume',
      (tester) async {
        final adapter = _FakeCallAudioPlatformAdapter()
          ..permissionGranted = false
          ..requestPermissionResult = true;
        final service = CallAudioService(
          adapter: adapter,
          loadCurrentPc: () async => null,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(useMaterial3: true),
            home: CallAudioSettingsPage(service: service),
          ),
        );
        await tester.pumpAndSettle();

        expect(adapter.requestPermissionCalls, 0);

        // Enable master switch -> requests READ_PHONE_STATE
        await tester.tap(find.byKey(const Key('switch_call_audio_enabled')));
        await tester.pumpAndSettle();

        expect(adapter.requestPermissionCalls, 1);
        expect(service.isEnabled, isTrue);

        // Switch trigger to answered
        await tester.tap(find.text(tr('Ao atender')));
        await tester.pumpAndSettle();
        expect(service.trigger, CallAudioTrigger.answered);

        // Enable mute system audio
        await tester.scrollUntilVisible(
          find.byKey(const Key('switch_call_audio_mute_system')),
          200,
        );
        await tester.tap(
          find.byKey(const Key('switch_call_audio_mute_system')),
        );
        await tester.pumpAndSettle();
        expect(service.muteSystemAudio, isTrue);

        // Disable auto-resume
        await tester.scrollUntilVisible(
          find.byKey(const Key('switch_call_audio_auto_resume')),
          200,
        );
        await tester.tap(
          find.byKey(const Key('switch_call_audio_auto_resume')),
        );
        await tester.pumpAndSettle();
        expect(service.autoResume, isFalse);
      },
    );

    testWidgets(
      'shows permission warning when revoked and PC update card when unsupported',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          CallAudioService.enabledPrefKey: true,
          CallAudioService.pcUpdateRequiredPrefKey: true,
        });
        final adapter = _FakeCallAudioPlatformAdapter()
          ..permissionGranted = false;
        final service = CallAudioService(
          adapter: adapter,
          loadCurrentPc: () async => null,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(useMaterial3: true),
            home: CallAudioSettingsPage(service: service),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('call_audio_permission_card')),
          findsOneWidget,
        );
        expect(
          find.text(tr('Permissão de estado do telefone necessária')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('call_audio_pc_update_card')),
          findsOneWidget,
        );

        // Dependent controls must be dimmed and non-interactive when PC update is required.
        await tester.scrollUntilVisible(
          find.byKey(const Key('call_audio_dependent_controls')),
          200,
        );
        final dimmed = tester.widget<AnimatedOpacity>(
          find.byKey(const Key('call_audio_dependent_controls')),
        );
        expect(dimmed.opacity, lessThan(1.0));

        await tester.scrollUntilVisible(
          find.byKey(const Key('segmented_call_audio_trigger')),
          200,
        );
        final segmented = tester.widget<SegmentedButton<CallAudioTrigger>>(
          find.byKey(const Key('segmented_call_audio_trigger')),
        );
        expect(segmented.onSelectionChanged, isNull);

        for (final keyName in [
          'switch_call_audio_pause_media',
          'switch_call_audio_mute_system',
          'switch_call_audio_auto_resume',
        ]) {
          await tester.scrollUntilVisible(find.byKey(Key(keyName)), 200);
          final tile = tester.widget<SwitchListTile>(find.byKey(Key(keyName)));
          expect(tile.onChanged, isNull);
        }

        // Tapping dependent controls must be ignored.
        await tester.scrollUntilVisible(
          find.byKey(const Key('segmented_call_audio_trigger')),
          -200,
        );
        await tester.tap(find.text(tr('Ao atender')), warnIfMissed: false);
        await tester.pumpAndSettle();
        expect(service.trigger, CallAudioTrigger.ringing);
      },
    );

    testWidgets(
      'dims and disables dependent controls when master switch is off',
      (tester) async {
        final adapter = _FakeCallAudioPlatformAdapter()
          ..permissionGranted = true;
        final service = CallAudioService(
          adapter: adapter,
          loadCurrentPc: () async => null,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(useMaterial3: true),
            home: CallAudioSettingsPage(service: service),
          ),
        );
        await tester.pumpAndSettle();

        expect(service.isEnabled, isFalse);

        final dimmed = tester.widget<AnimatedOpacity>(
          find.byKey(const Key('call_audio_dependent_controls')),
        );
        expect(dimmed.opacity, lessThan(1.0));

        final segmented = tester.widget<SegmentedButton<CallAudioTrigger>>(
          find.byKey(const Key('segmented_call_audio_trigger')),
        );
        expect(segmented.onSelectionChanged, isNull);

        await tester.scrollUntilVisible(
          find.byKey(const Key('switch_call_audio_pause_media')),
          200,
        );
        final pauseTile = tester.widget<SwitchListTile>(
          find.byKey(const Key('switch_call_audio_pause_media')),
        );
        await tester.scrollUntilVisible(
          find.byKey(const Key('switch_call_audio_mute_system')),
          200,
        );
        final muteTile = tester.widget<SwitchListTile>(
          find.byKey(const Key('switch_call_audio_mute_system')),
        );
        await tester.scrollUntilVisible(
          find.byKey(const Key('switch_call_audio_auto_resume')),
          200,
        );
        final autoResumeTile = tester.widget<SwitchListTile>(
          find.byKey(const Key('switch_call_audio_auto_resume')),
        );
        expect(pauseTile.onChanged, isNull);
        expect(muteTile.onChanged, isNull);
        expect(autoResumeTile.onChanged, isNull);

        await tester.scrollUntilVisible(
          find.byKey(const Key('call_audio_controls_disabled_hint')),
          200,
        );
        expect(
          find.byKey(const Key('call_audio_controls_disabled_hint')),
          findsOneWidget,
        );

        // Tapping controls while disabled must not mutate service state.
        await tester.scrollUntilVisible(
          find.byKey(const Key('segmented_call_audio_trigger')),
          -200,
        );
        await tester.tap(find.text(tr('Ao atender')), warnIfMissed: false);
        await tester.scrollUntilVisible(
          find.byKey(const Key('switch_call_audio_mute_system')),
          200,
        );
        await tester.tap(
          find.byKey(const Key('switch_call_audio_mute_system')),
          warnIfMissed: false,
        );
        await tester.pumpAndSettle();
        expect(service.trigger, CallAudioTrigger.ringing);
        expect(service.muteSystemAudio, isFalse);
      },
    );

    testWidgets(
      'guards turning off the sole active audio action while enabled and shows inline guidance',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          CallAudioService.enabledPrefKey: true,
          CallAudioService.pauseMediaPrefKey: true,
          CallAudioService.muteSystemAudioPrefKey: false,
        });
        final adapter = _FakeCallAudioPlatformAdapter()
          ..permissionGranted = true;
        final service = CallAudioService(
          adapter: adapter,
          loadCurrentPc: () async => null,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(useMaterial3: true),
            home: CallAudioSettingsPage(service: service),
          ),
        );
        await tester.pumpAndSettle();

        // Attempt to disable pauseMedia while muteSystemAudio is off.
        await tester.scrollUntilVisible(
          find.byKey(const Key('switch_call_audio_pause_media')),
          200,
        );
        await tester.tap(
          find.byKey(const Key('switch_call_audio_pause_media')),
        );
        await tester.pumpAndSettle();

        expect(service.pauseMedia, isTrue);
        expect(
          tester
              .widget<SwitchListTile>(
                find.byKey(const Key('switch_call_audio_pause_media')),
              )
              .value,
          isTrue,
        );
        expect(
          find.byKey(const Key('call_audio_min_action_hint')),
          findsOneWidget,
        );

        // Enable muteSystemAudio -> clears hint, now pauseMedia can be turned off.
        await tester.scrollUntilVisible(
          find.byKey(const Key('switch_call_audio_mute_system')),
          200,
        );
        await tester.tap(
          find.byKey(const Key('switch_call_audio_mute_system')),
        );
        await tester.pumpAndSettle();
        expect(service.muteSystemAudio, isTrue);
        expect(
          find.byKey(const Key('call_audio_min_action_hint')),
          findsNothing,
        );

        await tester.tap(
          find.byKey(const Key('switch_call_audio_pause_media')),
        );
        await tester.pumpAndSettle();
        expect(service.pauseMedia, isFalse);

        // Now attempting to disable muteSystemAudio (sole remaining action) is blocked.
        await tester.tap(
          find.byKey(const Key('switch_call_audio_mute_system')),
        );
        await tester.pumpAndSettle();
        expect(service.muteSystemAudio, isTrue);
        expect(
          find.byKey(const Key('call_audio_min_action_hint')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'shows inline warning card for legacy no-op state and restores media pause in one tap',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          CallAudioService.enabledPrefKey: true,
          CallAudioService.pauseMediaPrefKey: false,
          CallAudioService.muteSystemAudioPrefKey: false,
        });
        final adapter = _FakeCallAudioPlatformAdapter()
          ..permissionGranted = true;
        final service = CallAudioService(
          adapter: adapter,
          loadCurrentPc: () async => null,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(useMaterial3: true),
            home: CallAudioSettingsPage(service: service),
          ),
        );
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          find.byKey(const Key('btn_call_audio_restore_pause_media')),
          200,
        );
        await tester.ensureVisible(
          find.byKey(const Key('btn_call_audio_restore_pause_media')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('call_audio_noop_warning_card')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('btn_call_audio_restore_pause_media')),
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(const Key('btn_call_audio_restore_pause_media')),
        );
        await tester.pumpAndSettle();

        expect(service.pauseMedia, isTrue);
        expect(
          find.byKey(const Key('call_audio_noop_warning_card')),
          findsNothing,
        );
        expect(
          tester
              .widget<SwitchListTile>(
                find.byKey(const Key('switch_call_audio_pause_media')),
              )
              .value,
          isTrue,
        );
      },
    );

    testWidgets(
      'refresh shows progress indicators, ignores concurrent taps, and surfaces unreachable PC error without marking PC outdated',
      (tester) async {
        final adapter = _FakeCallAudioPlatformAdapter()
          ..permissionGranted = true;
        final mockClient = _MockCommandClient();
        var probeCount = 0;
        Completer<CallAudioPolicyState>? refreshCompleter;

        when(() => mockClient.getCallAudioState()).thenAnswer((_) {
          probeCount++;
          if (probeCount == 1) {
            return Future.value(CallAudioPolicyState.inactive);
          }
          refreshCompleter = Completer<CallAudioPolicyState>();
          return refreshCompleter!.future;
        });
        when(
          () => mockClient.close(force: any(named: 'force')),
        ).thenReturn(null);

        final service = CallAudioService(
          adapter: adapter,
          loadCurrentPc: () async => samplePc(),
          clientFactory: (_) => mockClient,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(useMaterial3: true),
            home: CallAudioSettingsPage(service: service),
          ),
        );
        await tester.pumpAndSettle();

        expect(probeCount, 1);
        expect(
          find.byKey(const Key('call_audio_probe_error_banner')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('call_audio_pc_update_card')),
          findsNothing,
        );

        // Tap refresh to start an in-flight probe
        await tester.tap(
          find.byKey(const Key('btn_refresh_call_audio_status')),
        );
        await tester.pump();
        await tester.pump();

        expect(probeCount, 2);
        expect(
          find.byKey(const Key('call_audio_refresh_progress')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('btn_refresh_call_audio_status')),
            matching: find.byType(CircularProgressIndicator),
          ),
          findsOneWidget,
        );

        // Concurrent tap while refreshing must be ignored
        await tester.tap(
          find.byKey(const Key('btn_refresh_call_audio_status')),
        );
        await tester.pump();
        expect(probeCount, 2);

        // Complete probe with offline error
        refreshCompleter!.completeError(
          const SocketException('Host unreachable'),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('call_audio_refresh_progress')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('call_audio_probe_error_banner')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('call_audio_pc_update_card')),
          findsNothing,
        );
        expect(service.pcUpdateRequired, isFalse);
      },
    );

    testWidgets(
      'shows warning StatusBanner when enabled with both pauseMedia and muteSystemAudio off',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          CallAudioService.enabledPrefKey: false,
          CallAudioService.pauseMediaPrefKey: false,
          CallAudioService.muteSystemAudioPrefKey: false,
        });
        final adapter = _FakeCallAudioPlatformAdapter()
          ..permissionGranted = true;
        final service = CallAudioService(
          adapter: adapter,
          loadCurrentPc: () async => null,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(useMaterial3: true),
            home: CallAudioSettingsPage(service: service),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('call_audio_noop_policy_banner')),
          findsNothing,
        );

        // Enable master switch while both actions are off -> warning banner appears
        await tester.tap(find.byKey(const Key('switch_call_audio_enabled')));
        await tester.pumpAndSettle();

        expect(service.isEnabled, isTrue);
        expect(
          find.byKey(const Key('call_audio_noop_policy_banner')),
          findsOneWidget,
        );

        // Turn on pause media -> warning banner disappears
        await tester.scrollUntilVisible(
          find.byKey(const Key('switch_call_audio_pause_media')),
          200,
        );
        await tester.tap(
          find.byKey(const Key('switch_call_audio_pause_media')),
        );
        await tester.pumpAndSettle();

        expect(service.pauseMedia, isTrue);
        expect(
          find.byKey(const Key('call_audio_noop_policy_banner')),
          findsNothing,
        );
      },
    );
  });

  group('AudioPage active-call banner', () {
    testWidgets('shows banner when active and Resume now / Dismiss work', (
      tester,
    ) async {
      final mockClient = _MockCommandClient();
      when(() => mockClient.resumeCallAudio()).thenAnswer(
        (_) async => const CallStateEventResult(
          accepted: true,
          action: 'resumed',
          state: CallAudioPolicyState.inactive,
        ),
      );
      when(() => mockClient.dismissCallAudio()).thenAnswer(
        (_) async => const CallStateEventResult(
          accepted: true,
          action: 'dismissed',
          state: CallAudioPolicyState.inactive,
        ),
      );
      when(() => mockClient.getMediaSessions()).thenAnswer((_) async => []);
      when(() => mockClient.getOutputs()).thenAnswer((_) async => []);

      final signalR = SignalRService();
      signalR.callAudioState.value = const CallAudioPolicyState(
        active: true,
        callState: 'offhook',
        pausedMediaCount: 1,
        mutedOutputCount: 1,
      );

      final controller = HomeController(client: mockClient, signalR: signalR);
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: AudioPage(
            controller: controller,
            isFullscreen: false,
            onToggleFullscreen: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('active_call_audio_banner')), findsOneWidget);

      await tester.tap(find.byKey(const Key('btn_call_audio_resume_now')));
      await tester.pumpAndSettle();

      verify(() => mockClient.resumeCallAudio()).called(1);
      expect(find.byKey(const Key('active_call_audio_banner')), findsNothing);

      // Re-activate banner and test dismiss
      signalR.callAudioState.value = const CallAudioPolicyState(
        active: true,
        callState: 'ringing',
        pausedMediaCount: 1,
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('active_call_audio_banner')), findsOneWidget);

      await tester.tap(find.byKey(const Key('btn_call_audio_dismiss')));
      await tester.pumpAndSettle();

      verify(() => mockClient.dismissCallAudio()).called(1);
      expect(find.byKey(const Key('active_call_audio_banner')), findsNothing);
    });

    testWidgets(
      'stacks Resume now on a second row at 360x800 and 1.3x text scale without overflow',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final mockClient = _MockCommandClient();
        when(() => mockClient.getMediaSessions()).thenAnswer((_) async => []);
        when(() => mockClient.getOutputs()).thenAnswer((_) async => []);

        final signalR = SignalRService();
        signalR.callAudioState.value = const CallAudioPolicyState(
          active: true,
          callState: 'offhook',
          pausedMediaCount: 1,
          mutedOutputCount: 1,
        );

        final controller = HomeController(client: mockClient, signalR: signalR);
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(useMaterial3: true),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(1.3)),
              child: child!,
            ),
            home: AudioPage(
              controller: controller,
              isFullscreen: false,
              onToggleFullscreen: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const Key('active_call_audio_banner')),
          findsOneWidget,
        );
        expect(
          find.text(tr('Áudio do PC pausado pela ligação')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('btn_call_audio_resume_now')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('btn_call_audio_dismiss')), findsOneWidget);

        final titleRect = tester.getRect(
          find.text(tr('Áudio do PC pausado pela ligação')),
        );
        final resumeRect = tester.getRect(
          find.byKey(const Key('btn_call_audio_resume_now')),
        );
        final dismissRect = tester.getRect(
          find.byKey(const Key('btn_call_audio_dismiss')),
        );

        // Row 2: Resume now sits below the top row's title.
        expect(resumeRect.top, greaterThanOrEqualTo(titleRect.bottom));
        // Dismiss button sits on Row 1 to the right of the title.
        expect(dismissRect.left, greaterThanOrEqualTo(titleRect.right));
        // Everything stays within the 360dp viewport width.
        expect(resumeRect.right, lessThanOrEqualTo(360));
        expect(dismissRect.right, lessThanOrEqualTo(360));
      },
    );

    testWidgets('keeps single-row banner layout when width is 480dp or wider', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(600, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final mockClient = _MockCommandClient();
      when(() => mockClient.getMediaSessions()).thenAnswer((_) async => []);
      when(() => mockClient.getOutputs()).thenAnswer((_) async => []);

      final signalR = SignalRService();
      signalR.callAudioState.value = const CallAudioPolicyState(
        active: true,
        callState: 'offhook',
        pausedMediaCount: 1,
        mutedOutputCount: 1,
      );

      final controller = HomeController(client: mockClient, signalR: signalR);
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: AudioPage(
            controller: controller,
            isFullscreen: false,
            onToggleFullscreen: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      final titleRect = tester.getRect(
        find.text(tr('Áudio do PC pausado pela ligação')),
      );
      final resumeRect = tester.getRect(
        find.byKey(const Key('btn_call_audio_resume_now')),
      );

      // Single-row: Resume now sits to the right of the title.
      expect(resumeRect.left, greaterThanOrEqualTo(titleRect.right));
    });

    for (final config in const [
      (name: '320x568@1.0x', size: Size(320, 568), textScale: 1.0),
      (name: '360x640@1.0x', size: Size(360, 640), textScale: 1.0),
      (name: '360x640@1.5x', size: Size(360, 640), textScale: 1.5),
    ]) {
      testWidgets(
        'renders without overflow and with readable title width at ${config.name}',
        (tester) async {
          tester.view.physicalSize = config.size;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(() {
            tester.view.resetPhysicalSize();
            tester.view.resetDevicePixelRatio();
          });

          final mockClient = _MockCommandClient();
          final signalR = SignalRService();
          signalR.callAudioState.value = const CallAudioPolicyState(
            active: true,
            callState: 'offhook',
            pausedMediaCount: 2,
            mutedOutputCount: 1,
          );

          final controller = HomeController(
            client: mockClient,
            signalR: signalR,
          );
          addTearDown(controller.dispose);

          await tester.pumpWidget(
            MaterialApp(
              theme: ThemeData.dark(useMaterial3: true),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(config.textScale)),
                child: child!,
              ),
              home: AudioPage(
                controller: controller,
                isFullscreen: false,
                onToggleFullscreen: () {},
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          expect(
            find.byKey(const Key('active_call_audio_banner')),
            findsOneWidget,
          );
          expect(
            find.byKey(const Key('btn_call_audio_resume_now')),
            findsOneWidget,
          );
          expect(
            find.byKey(const Key('btn_call_audio_dismiss')),
            findsOneWidget,
          );

          final titleRect = tester.getRect(
            find.text(tr('Áudio do PC pausado pela ligação')),
          );
          expect(titleRect.width, greaterThanOrEqualTo(150.0));
        },
      );
    }

    testWidgets(
      'shows loading indicator and blocks duplicate taps while resume or dismiss is in flight',
      (tester) async {
        final mockClient = _MockCommandClient();
        final resumeCompleter = Completer<CallStateEventResult>();
        when(
          () => mockClient.resumeCallAudio(),
        ).thenAnswer((_) => resumeCompleter.future);
        when(() => mockClient.getMediaSessions()).thenAnswer((_) async => []);
        when(() => mockClient.getOutputs()).thenAnswer((_) async => []);

        final signalR = SignalRService();
        signalR.callAudioState.value = const CallAudioPolicyState(
          active: true,
          callState: 'offhook',
          pausedMediaCount: 1,
        );

        final controller = HomeController(client: mockClient, signalR: signalR);
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(useMaterial3: true),
            home: AudioPage(
              controller: controller,
              isFullscreen: false,
              onToggleFullscreen: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('btn_call_audio_resume_now')));
        await tester.pump();

        expect(
          find.byKey(const Key('call_audio_banner_loading')),
          findsOneWidget,
        );

        // Duplicate taps on resume and dismiss while in flight are ignored
        await tester.tap(find.byKey(const Key('btn_call_audio_resume_now')));
        await tester.tap(find.byKey(const Key('btn_call_audio_dismiss')));
        await tester.pump();

        verify(() => mockClient.resumeCallAudio()).called(1);
        verifyNever(() => mockClient.dismissCallAudio());

        resumeCompleter.complete(
          const CallStateEventResult(
            accepted: true,
            action: 'resumed',
            state: CallAudioPolicyState.inactive,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('active_call_audio_banner')), findsNothing);
      },
    );

    testWidgets(
      'surfaces friendlyPcError in audio_command_error_banner when resumeCallAudio or dismissCallAudio fails',
      (tester) async {
        final mockClient = _MockCommandClient();
        when(
          () => mockClient.resumeCallAudio(),
        ).thenThrow(const SocketException('Connection refused'));
        when(
          () => mockClient.dismissCallAudio(),
        ).thenThrow(TimeoutException('Timed out'));

        final signalR = SignalRService();
        signalR.callAudioState.value = const CallAudioPolicyState(
          active: true,
          callState: 'offhook',
          pausedMediaCount: 1,
        );

        final controller = HomeController(client: mockClient, signalR: signalR);
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(useMaterial3: true),
            home: AudioPage(
              controller: controller,
              isFullscreen: false,
              onToggleFullscreen: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('audio_command_error_banner')),
          findsNothing,
        );

        // Failure on resume surfaces friendly error banner
        await tester.tap(find.byKey(const Key('btn_call_audio_resume_now')));
        await tester.pumpAndSettle();

        expect(controller.commandError.value, isNotNull);
        expect(
          find.byKey(const Key('audio_command_error_banner')),
          findsOneWidget,
        );
        expect(
          find.text(
            tr(
              'O PC não respondeu. Confira se o Command está aberto nele e se os dois estão na mesma rede.',
            ),
          ),
          findsOneWidget,
        );

        // Clear error banner and verify dismiss failure also surfaces error
        controller.clearCommandError();
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('audio_command_error_banner')),
          findsNothing,
        );

        await tester.tap(find.byKey(const Key('btn_call_audio_dismiss')));
        await tester.pumpAndSettle();

        expect(controller.commandError.value, isNotNull);
        expect(
          find.byKey(const Key('audio_command_error_banner')),
          findsOneWidget,
        );
      },
    );
  });

  group('CallAudioClient HTTP status handling', () {
    test(
      'translates 404 DioException into CallAudioUnsupportedException',
      () async {
        final dio = Dio(BaseOptions(baseUrl: 'http://localhost:5000'));
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              handler.reject(
                DioException(
                  requestOptions: options,
                  response: Response(requestOptions: options, statusCode: 404),
                  type: DioExceptionType.badResponse,
                ),
              );
            },
          ),
        );
        final client = CommandClient(
          baseUrl: 'http://localhost:5000',
          dio: dio,
        );

        await expectLater(
          () => client.sendCallState(
            const CallStateEventPayload(state: 'ringing'),
          ),
          throwsA(isA<CallAudioUnsupportedException>()),
        );
      },
    );
  });
}
