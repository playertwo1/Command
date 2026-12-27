import 'package:command/core/core.dart';
import 'package:command/src/home/home_android_media_bridge_coordinator.dart';
import 'package:command/src/home/home_audio_mixer_coordinator.dart';
import 'package:command/src/home/home_call_audio_coordinator.dart';
import 'package:command/src/home/home_media_session_coordinator.dart';
import 'package:command/src/services/android_media_session_bridge.dart';
import 'package:command/src/services/mobile_notification_service.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class _MockCommandClient extends Mock implements CommandClient {}

class _MockNotificationService extends Mock
    implements MobileNotificationService {}

class _MockMediaSessionBridge extends Mock
    implements AndroidMediaSessionBridge {}

void main() {
  setUpAll(() {
    registerFallbackValue(MixerData(volume: 50));
  });

  group('HomeAudioMixerCoordinator', () {
    test(
      'fetches outputs, patches volume in place, and disposes cleanly',
      () async {
        final client = _MockCommandClient();
        final signalR = SignalRService();
        final commandError = signal<String?>(null);

        final entity = MixerEntity(
          id: 'out-1',
          config: MixerConfig(),
          device: MixerMaster(
            id: 'out-1',
            title: 'Headset',
            description: 'USB',
            volume: 40,
            mute: false,
            channels: const [],
          ),
          volume: 40,
          mute: false,
        );
        when(() => client.getOutputs()).thenAnswer((_) async => [entity]);
        when(() => client.setOutput('out-1', any())).thenAnswer(
          (_) async => MixerMaster(
            id: 'out-1',
            title: 'Headset',
            description: 'USB',
            volume: 75,
            mute: false,
            channels: const [],
          ),
        );

        final coordinator = HomeAudioMixerCoordinator(
          client: client,
          signalR: signalR,
          commandError: commandError,
        );

        await coordinator.fetchOutputs();
        expect(coordinator.outputs.value.length, 1);
        expect(coordinator.outputs.value.first.volume, 40);

        await coordinator.setVolume('out-1', 75);
        expect(coordinator.outputs.value.first.volume, 75);
        expect(commandError.value, isNull);

        coordinator.dispose();
        // After dispose, SignalR updates should not crash or mutate state.
        signalR.volumeUpdates.value = {
          'out-1': {
            'type': 'output',
            'timestamp': 999,
            'data': {'volume': 10},
          },
        };
        expect(coordinator.outputs.value.first.volume, 75);
      },
    );

    test('sets commandError when setVolume fails', () async {
      final client = _MockCommandClient();
      final signalR = SignalRService();
      final commandError = signal<String?>(null);
      when(
        () => client.setOutput('out-1', any()),
      ).thenThrow(Exception('offline'));

      final coordinator = HomeAudioMixerCoordinator(
        client: client,
        signalR: signalR,
        commandError: commandError,
      );
      await coordinator.setVolume('out-1', 50);
      expect(commandError.value, isNotNull);
      coordinator.dispose();
    });
  });

  group('HomeCallAudioCoordinator', () {
    test('syncs SignalR call audio state, resumes, and disposes', () async {
      final client = _MockCommandClient();
      final signalR = SignalRService();
      final commandError = signal<String?>(null);
      const activeState = CallAudioPolicyState(
        active: true,
        callState: 'ringing',
      );
      const idleState = CallAudioPolicyState.inactive;

      when(() => client.resumeCallAudio()).thenAnswer(
        (_) async => const CallStateEventResult(
          accepted: true,
          action: 'resumed',
          state: idleState,
        ),
      );

      final coordinator = HomeCallAudioCoordinator(
        client: client,
        signalR: signalR,
        commandError: commandError,
      );

      signalR.callAudioState.value = activeState;
      expect(coordinator.callAudioState.value?.callState, 'ringing');

      var resumedCallbackCount = 0;
      final ok = await coordinator.resumeCallAudio(
        onResumed: () => resumedCallbackCount++,
      );
      expect(ok, isTrue);
      expect(resumedCallbackCount, 1);
      expect(coordinator.callAudioState.value?.callState, 'idle');

      coordinator.dispose();
      signalR.callAudioState.value = activeState;
      expect(coordinator.callAudioState.value?.callState, 'idle');
    });
  });

  group('HomeMediaSessionCoordinator', () {
    test(
      'fetches sessions, selects default playing session, and disposes',
      () async {
        final client = _MockCommandClient();
        final signalR = SignalRService();
        final session = MediaSession(
          id: 'spotify',
          title: 'Track 1',
          artist: 'Artist 1',
          playbackStatus: 'Playing',
        );
        when(
          () => client.getMediaSessions(includeThumbnails: false),
        ).thenAnswer((_) async => [session]);

        final coordinator = HomeMediaSessionCoordinator(
          client: client,
          signalR: signalR,
        );
        await coordinator.fetchMediaSessions();

        expect(coordinator.mediaSessions.value.containsKey('spotify'), isTrue);
        expect(coordinator.selectedMediaSession?.id, 'spotify');

        coordinator.dispose();
      },
    );
  });

  group('HomeAndroidMediaBridgeCoordinator', () {
    test(
      'registers callbacks and unregisters by identity on dispose',
      () async {
        final signalR = SignalRService();
        final notifications = _MockNotificationService();
        final bridge = _MockMediaSessionBridge();
        final sessions = signal<Map<String, MediaSession>>({});

        when(() => bridge.isSupported).thenReturn(true);
        when(() => bridge.ensureInitialized()).thenReturn(null);
        when(
          () => notifications.cancelMediaControlsNotification(),
        ).thenAnswer((_) async {});
        when(() => bridge.clearSession()).thenAnswer((_) async {});

        void Function(String)? storedMediaAction;
        when(
          () => notifications.onMediaAction,
        ).thenAnswer((_) => storedMediaAction);
        when(() => notifications.onMediaAction = any()).thenAnswer((inv) {
          storedMediaAction =
              inv.positionalArguments[0] as void Function(String)?;
          return storedMediaAction;
        });

        void Function(String)? storedBridgeCmd;
        when(() => bridge.onMediaCommand).thenAnswer((_) => storedBridgeCmd);
        when(() => bridge.onMediaCommand = any()).thenAnswer((inv) {
          storedBridgeCmd =
              inv.positionalArguments[0] as void Function(String)?;
          return storedBridgeCmd;
        });

        void Function(double)? storedSeek;
        when(() => bridge.onMediaSeek).thenAnswer((_) => storedSeek);
        when(() => bridge.onMediaSeek = any()).thenAnswer((inv) {
          storedSeek = inv.positionalArguments[0] as void Function(double)?;
          return storedSeek;
        });

        void Function(int)? storedVolSet;
        when(() => bridge.onRemoteVolumeSet).thenAnswer((_) => storedVolSet);
        when(() => bridge.onRemoteVolumeSet = any()).thenAnswer((inv) {
          storedVolSet = inv.positionalArguments[0] as void Function(int)?;
          return storedVolSet;
        });

        void Function(int)? storedVolStep;
        when(() => bridge.onRemoteVolumeStep).thenAnswer((_) => storedVolStep);
        when(() => bridge.onRemoteVolumeStep = any()).thenAnswer((inv) {
          storedVolStep = inv.positionalArguments[0] as void Function(int)?;
          return storedVolStep;
        });

        final coordinator = HomeAndroidMediaBridgeCoordinator(
          signalR: signalR,
          notifications: notifications,
          mediaSessionBridge: bridge,
          mediaSessions: sessions,
          pickActiveMediaSession: () => null,
          currentDefaultOutputVolume: () => 50,
          sendMediaCommand: (_, _) async => null,
          seekMediaSession: (_, _) async => null,
          setDefaultOutputVolume: (_) {},
          stepDefaultOutputVolume: (_) async {},
        );

        expect(storedMediaAction, isNotNull);
        expect(storedBridgeCmd, isNotNull);
        expect(storedSeek, isNotNull);
        expect(storedVolSet, isNotNull);
        expect(storedVolStep, isNotNull);

        coordinator.dispose();

        expect(storedMediaAction, isNull);
        expect(storedBridgeCmd, isNull);
        expect(storedSeek, isNull);
        expect(storedVolSet, isNull);
        expect(storedVolStep, isNull);
        verify(() => notifications.cancelMediaControlsNotification()).called(1);
        verify(() => bridge.clearSession()).called(1);
      },
    );
  });
}
