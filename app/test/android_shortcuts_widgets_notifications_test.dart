import 'dart:async';
import 'dart:typed_data';

import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/home/actions_page.dart';
import 'package:command/src/home/home_controller.dart';
import 'package:command/src/home/home_page.dart';
import 'package:command/src/home/status_page.dart';
import 'package:command/src/services/android_background_bridge.dart';
import 'package:command/src/services/android_shortcut_service.dart';
import 'package:command/src/services/health_alert_service.dart';
import 'package:command/src/services/mobile_notification_service.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:command/src/transfers/share_receiver_sheet.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockCommandClient extends Mock implements CommandClient {}

class _ShownNotification {
  const _ShownNotification({
    required this.id,
    required this.channelId,
    required this.title,
    required this.body,
    required this.highImportance,
    required this.payload,
    required this.ongoing,
    required this.silent,
    required this.actions,
  });

  final int id;
  final String channelId;
  final String title;
  final String body;
  final bool highImportance;
  final String? payload;
  final bool ongoing;
  final bool silent;
  final List<NotificationActionItem> actions;
}

class _FakeNotificationAdapter implements NotificationPlatformAdapter {
  _FakeNotificationAdapter({this.grantPermission = true});

  bool grantPermission;
  final List<_ShownNotification> shown = [];
  final List<int> cancelledIds = [];
  void Function(String? payload)? _onTap;
  void Function(String actionId, String? payload)? _onAction;

  @override
  Future<void> initialize({
    required void Function(String? payload) onNotificationTap,
    required void Function(String actionId, String? payload)
    onNotificationAction,
  }) async {
    _onTap = onNotificationTap;
    _onAction = onNotificationAction;
  }

  @override
  Future<bool> requestPermission() async => grantPermission;

  @override
  Future<void> show({
    required int id,
    required String channelId,
    required String channelName,
    required String channelDescription,
    required String title,
    required String body,
    bool highImportance = false,
    String? payload,
    bool ongoing = false,
    bool silent = false,
    List<NotificationActionItem> actions = const [],
  }) async {
    shown.add(
      _ShownNotification(
        id: id,
        channelId: channelId,
        title: title,
        body: body,
        highImportance: highImportance,
        payload: payload,
        ongoing: ongoing,
        silent: silent,
        actions: actions,
      ),
    );
  }

  @override
  Future<void> cancel(int id) async {
    cancelledIds.add(id);
  }

  void simulateTap(String? payload) => _onTap?.call(payload);
  void simulateAction(String actionId, [String? payload]) =>
      _onAction?.call(actionId, payload);
}

void main() {
  setUpAll(() {
    registerFallbackValue(CancelToken());
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Android Shortcut URI Parsing', () {
    test('parses all four static launcher shortcut URIs distinctly', () {
      expect(
        parseShortcutUri('command://shortcut/status_pc')?.action,
        AndroidShortcutAction.statusPc,
      );
      expect(
        parseShortcutUri('command://shortcut/capture_screen')?.action,
        AndroidShortcutAction.captureScreen,
      );
      expect(
        parseShortcutUri('command://shortcut/work_mode')?.action,
        AndroidShortcutAction.workMode,
      );
      expect(
        parseShortcutUri('command://shortcut/wake_on_lan')?.action,
        AndroidShortcutAction.wakeOnLan,
      );
    });

    test(
      'parses optional routineId query param and notification status URI',
      () {
        final routineReq = parseShortcutUri(
          'command://shortcut/work_mode?routineId=preset_dev_orbit',
        );
        expect(routineReq, isNotNull);
        expect(routineReq!.action, AndroidShortcutAction.workMode);
        expect(routineReq.routineId, 'preset_dev_orbit');

        final notifReq = parseShortcutUri('command://notification/status');
        expect(notifReq?.action, AndroidShortcutAction.statusPc);
      },
    );

    test('parses typed notification destination URIs and wol_setup URI', () {
      expect(
        parseShortcutUri('command://notification/actions')?.action,
        AndroidShortcutAction.openActions,
      );
      expect(
        parseShortcutUri('command://notification/audio')?.action,
        AndroidShortcutAction.openAudio,
      );
      expect(
        parseShortcutUri('command://notification/status')?.action,
        AndroidShortcutAction.statusPc,
      );
      expect(
        parseShortcutUri('command://shortcut/wol_setup')?.action,
        AndroidShortcutAction.wolSetup,
      );
      expect(
        HomePage.tabIndexForShortcut(AndroidShortcutAction.captureScreen),
        1,
      );
      expect(HomePage.tabIndexForShortcut(AndroidShortcutAction.wolSetup), 1);
      expect(
        HomePage.tabIndexForShortcut(AndroidShortcutAction.openActions),
        1,
      );
      expect(HomePage.tabIndexForShortcut(AndroidShortcutAction.openAudio), 3);
      expect(HomePage.tabIndexForShortcut(AndroidShortcutAction.statusPc), 0);
      expect(HomePage.tabIndexForShortcut(AndroidShortcutAction.workMode), 0);
      expect(HomePage.tabIndexForShortcut(AndroidShortcutAction.wakeOnLan), 0);
    });

    test('returns null for empty, foreign-scheme, or unknown URIs', () {
      expect(parseShortcutUri(null), isNull);
      expect(parseShortcutUri(''), isNull);
      expect(parseShortcutUri('   '), isNull);
      expect(parseShortcutUri('https://example.com/status_pc'), isNull);
      expect(parseShortcutUri('command://shortcut/unknown_action'), isNull);
    });
  });

  group('MobileNotificationService OS Dispatch & Permission Degradation', () {
    test(
      'sanitizes text before dispatching OS notifications on matching channels',
      () async {
        final adapter = _FakeNotificationAdapter(grantPermission: true);
        final service = MobileNotificationService(adapter: adapter);
        await service.initialize(requestPermission: true);

        service.notifyCriticalAlert(
          title: 'Superaquecimento em 192.168.1.44',
          message:
              r'Processo em C:\Users\alice\app.exe com token=super_secret_99',
        );
        service.notifyJobCompleted(
          title: 'Transferência concluída',
          message: r'Arquivo C:\Users\bob\video.mp4 enviado para 10.0.0.12',
        );

        await Future<void>.delayed(Duration.zero);

        expect(adapter.shown.length, 2);

        final alert = adapter.shown[0];
        expect(
          alert.channelId,
          MobileNotificationService.channelCriticalAlerts,
        );
        expect(alert.highImportance, isTrue);
        expect(alert.payload, MobileNotificationService.statusTapPayload);
        expect(alert.title, contains('192.168.*.***'));
        expect(alert.body, contains(r'C:\Users\***'));
        expect(alert.body, contains('token=***'));
        expect(alert.body, isNot(contains('alice')));
        expect(alert.body, isNot(contains('super_secret_99')));

        final job = adapter.shown[1];
        expect(job.channelId, MobileNotificationService.channelTransferJobs);
        expect(job.highImportance, isFalse);
        expect(job.payload, MobileNotificationService.statusTapPayload);
        expect(job.body, contains(r'C:\Users\***'));
        expect(job.body, contains('10.*.*.***'));
        expect(job.body, isNot(contains('bob')));
      },
    );

    test(
      'supports custom destination payloads on notifyJobCompleted',
      () async {
        final adapter = _FakeNotificationAdapter(grantPermission: true);
        final service = MobileNotificationService(adapter: adapter);
        await service.initialize(requestPermission: true);

        service.notifyJobCompleted(
          title: 'Captura de Tela',
          message: 'Tela capturada.',
          payload: MobileNotificationService.actionsTapPayload,
        );
        service.notifyJobCompleted(
          title: 'Wake-on-LAN',
          message: 'Wake-on-LAN não configurado.',
          payload: MobileNotificationService.wolSetupPayload,
        );
        await Future<void>.delayed(Duration.zero);

        expect(adapter.shown.length, 2);
        expect(
          adapter.shown[0].payload,
          MobileNotificationService.actionsTapPayload,
        );
        expect(
          adapter.shown[1].payload,
          MobileNotificationService.wolSetupPayload,
        );
      },
    );

    test(
      'degrades gracefully when POST_NOTIFICATIONS is denied on Android 13+',
      () async {
        final adapter = _FakeNotificationAdapter(grantPermission: false);
        final service = MobileNotificationService(adapter: adapter);

        final granted = await service.initialize(requestPermission: true);
        expect(granted, isFalse);
        expect(service.permissionGranted, isFalse);

        // Must not throw, still records in-memory history, skips OS dispatch.
        service.notifyCriticalAlert(title: 'CPU Crítica', message: '95%');
        await service.showMediaControlsNotification(
          title: 'Song',
          artist: 'Artist',
          isPlaying: true,
        );
        await Future<void>.delayed(Duration.zero);

        expect(service.dispatchedNotifications.length, 1);
        expect(adapter.shown, isEmpty);
      },
    );
  });

  group('HealthAlertService & ShareReceiverSheet Notification Integration', () {
    test(
      'HealthAlertService dispatches sanitized OS notification on threshold breach',
      () async {
        final adapter = _FakeNotificationAdapter(grantPermission: true);
        final notifications = MobileNotificationService(adapter: adapter);
        await notifications.initialize(requestPermission: true);

        final healthService = HealthAlertService(
          notificationService: notifications,
        );
        healthService.evaluate(
          SystemStats(
            cpuUsage: 20.0,
            ramUsage: 30.0,
            diskUsage: 40.0,
            cpuTempC: 92.0,
          ),
        );
        await Future<void>.delayed(Duration.zero);

        expect(notifications.dispatchedNotifications.length, 1);
        expect(adapter.shown.length, 1);
        expect(
          adapter.shown.first.channelId,
          MobileNotificationService.channelCriticalAlerts,
        );
        expect(adapter.shown.first.title, 'Superaquecimento');
        expect(adapter.shown.first.body, contains('92°C'));
      },
    );

    testWidgets(
      'ShareReceiverSheet dispatches sanitized transfer completion notification',
      (tester) async {
        final client = _MockCommandClient();
        when(() => client.listDestinations()).thenAnswer((_) async => []);
        when(
          () => client.uploadStream(
            sessionId: any(named: 'sessionId'),
            deviceId: any(named: 'deviceId'),
            fileName: any(named: 'fileName'),
            length: any(named: 'length'),
            openRead: any(named: 'openRead'),
            rootId: any(named: 'rootId'),
            conflictPolicy: any(named: 'conflictPolicy'),
            cancelToken: any(named: 'cancelToken'),
            confirmedOffset: any(named: 'confirmedOffset'),
            onPhase: any(named: 'onPhase'),
            onProgress: any(named: 'onProgress'),
          ),
        ).thenAnswer(
          (_) async => const ChunkUploadResponse(
            success: true,
            fileName: 'relatorio.pdf',
            bytesReceived: 1024,
            isComplete: true,
          ),
        );

        final adapter = _FakeNotificationAdapter(grantPermission: true);
        final notifications = MobileNotificationService(adapter: adapter);
        await notifications.initialize(requestPermission: true);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ShareReceiverSheet(
                fileName: 'relatorio.pdf',
                fileSize: 1024,
                openRead: (start, end) =>
                    Stream.value(List<int>.filled(end - start, 1)),
                client: client,
                targetPc: const SavedPc(
                  id: 'pc1',
                  name: 'PC 192.168.0.50',
                  ip: '192.168.0.50',
                  port: '4787',
                ),
                notificationService: notifications,
              ),
            ),
          ),
        );

        await tester.tap(find.text('Confirmar e Enviar para o PC'));
        await tester.pumpAndSettle();

        expect(adapter.shown.length, 1);
        expect(
          adapter.shown.first.channelId,
          MobileNotificationService.channelTransferJobs,
        );
        expect(adapter.shown.first.body, contains('relatorio.pdf'));
        expect(adapter.shown.first.body, contains('192.168.*.***'));
        expect(adapter.shown.first.body, isNot(contains('192.168.0.50')));
      },
    );
  });

  group('HomeController Active Media Notification', () {
    test(
      'shows media controls while SignalR is connected, dispatches actions, and cancels on disconnect',
      () async {
        final client = _MockCommandClient();
        final signalR = SignalRService();
        final adapter = _FakeNotificationAdapter(grantPermission: true);
        final notifications = MobileNotificationService(adapter: adapter);
        await notifications.initialize(requestPermission: true);

        when(
          () => client.sendMediaCommand('spotify', 'play_pause'),
        ).thenAnswer((_) async => {'playing': false, 'sessionId': 'spotify'});
        when(() => client.getMediaSessions()).thenAnswer((_) async => []);

        final controller = HomeController(
          client: client,
          signalR: signalR,
          notificationService: notifications,
        );

        signalR.connectionStatus.value = 'Connected';
        controller.mediaSessions.value = {
          'spotify': MediaSession(
            id: 'spotify',
            title: 'Track from 192.168.1.9',
            artist: 'Band',
            playbackStatus: 'Playing',
            canPlayPause: true,
            canGoNext: true,
            canGoPrevious: true,
          ),
        };
        await Future<void>.delayed(Duration.zero);

        expect(adapter.shown.length, 1);
        final mediaNotif = adapter.shown.first;
        expect(
          mediaNotif.channelId,
          MobileNotificationService.channelMediaControls,
        );
        expect(mediaNotif.payload, MobileNotificationService.audioTapPayload);
        expect(mediaNotif.ongoing, isTrue);
        expect(mediaNotif.silent, isTrue);
        expect(mediaNotif.title, contains('192.168.*.***'));
        expect(mediaNotif.actions.map((a) => a.id), [
          MobileNotificationService.mediaActionPrevious,
          MobileNotificationService.mediaActionPlayPause,
          MobileNotificationService.mediaActionNext,
        ]);

        // Tapping notification Play/Pause button triggers CommandClient.sendMediaCommand
        adapter.simulateAction(MobileNotificationService.mediaActionPlayPause);
        await Future<void>.delayed(Duration.zero);
        verify(
          () => client.sendMediaCommand('spotify', 'play_pause'),
        ).called(1);

        // Disconnecting SignalR cancels the ongoing media controls notification
        signalR.connectionStatus.value = 'Disconnected';
        await Future<void>.delayed(Duration.zero);
        expect(
          adapter.cancelledIds,
          contains(MobileNotificationService.mediaNotificationId),
        );

        controller.dispose();
      },
    );
  });

  group('BackgroundActionExecutor (Widget & Quick Settings Tile Bridge)', () {
    test(
      'returns clear fallback error and notification when no PC is paired',
      () async {
        final adapter = _FakeNotificationAdapter(grantPermission: true);
        final notifications = MobileNotificationService(adapter: adapter);
        await notifications.initialize(requestPermission: true);

        final executor = BackgroundActionExecutor(
          loadCurrentPc: () async => null,
          notificationService: notifications,
        );

        final res = await executor.execute('wake_on_lan');
        await Future<void>.delayed(Duration.zero);

        expect(res.ok, isFalse);
        expect(res.message, contains('Nenhum PC pareado'));
        expect(adapter.shown.length, 1);
      },
    );

    test(
      'fails clearly when active PC has no Wake-on-LAN configured',
      () async {
        final adapter = _FakeNotificationAdapter(grantPermission: true);
        final notifications = MobileNotificationService(adapter: adapter);
        await notifications.initialize(requestPermission: true);
        final executor = BackgroundActionExecutor(
          loadCurrentPc: () async => const SavedPc(
            id: 'pc1',
            name: 'Workstation',
            ip: '192.168.1.20',
            port: '4787',
          ),
          notificationService: notifications,
        );

        final res = await executor.execute('wake_on_lan');
        await Future<void>.delayed(Duration.zero);
        expect(res.ok, isFalse);
        expect(res.message, contains('Wake-on-LAN não configurado'));
        expect(res.errorCode, 'wol_not_configured');
        expect(res.launchUri, MobileNotificationService.wolSetupPayload);
        expect(adapter.shown.length, 1);
        expect(
          adapter.shown.first.payload,
          MobileNotificationService.wolSetupPayload,
        );
      },
    );

    test(
      'sends 102-byte Magic Packet for wake_on_lan without duplicate OS notification',
      () async {
        Uint8List? sentPacket;
        String? sentIp;
        int? sentPort;

        final adapter = _FakeNotificationAdapter(grantPermission: true);
        final notifications = MobileNotificationService(adapter: adapter);
        await notifications.initialize(requestPermission: true);

        final executor = BackgroundActionExecutor(
          loadCurrentPc: () async => const SavedPc(
            id: 'pc1',
            name: 'Workstation',
            ip: '192.168.1.20',
            port: '4787',
            wolConfig: WakeOnLanConfig(
              macAddress: 'AA:BB:CC:DD:EE:FF',
              broadcastIp: '192.168.1.255',
              wolPort: 9,
            ),
          ),
          wakeSender: (packet, ip, port) async {
            sentPacket = packet;
            sentIp = ip;
            sentPort = port;
            return packet.length;
          },
          notificationService: notifications,
        );

        final res = await executor.execute('wake_on_lan');
        await Future<void>.delayed(Duration.zero);
        expect(res.ok, isTrue);
        expect(sentPacket?.length, 102);
        expect(sentIp, '192.168.1.255');
        expect(sentPort, 9);
        expect(adapter.shown, isEmpty);
      },
    );

    test(
      'executes capture_screen and bound non-confirmed work_mode with single-channel notification policy, blocking unbound or confirmed routines in background',
      () async {
        final client = _MockCommandClient();
        when(
          () => client.captureScreenshot(
            requestId: any(named: 'requestId'),
            deviceId: any(named: 'deviceId'),
          ),
        ).thenAnswer(
          (_) async => ScreenshotInfo(
            id: 'shot1',
            requestId: 'req1',
            width: 1920,
            height: 1080,
            sizeBytes: 12345,
            createdAtUtc: DateTime.utc(2026),
            expiresAtUtc: DateTime.utc(2026, 1, 2),
          ),
        );
        when(() => client.getRoutines()).thenAnswer(
          (_) async => const [
            RoutineDefinitionData(
              id: 'preset_focus',
              name: 'Limpeza de Foco',
              description: '',
              icon: 'cleaning_services',
              requiresConfirmation: true,
            ),
            RoutineDefinitionData(
              id: 'custom_work',
              name: 'Modo Trabalho',
              description: '',
              icon: 'work',
              requiresConfirmation: false,
            ),
          ],
        );
        when(
          () => client.executeRoutine(
            'custom_work',
            confirmed: true,
            deviceId: 'pc1',
          ),
        ).thenAnswer(
          (_) async => const RoutineExecutionResult(
            routineId: 'custom_work',
            routineName: 'Modo Trabalho',
            overallStatus: 'Completed',
          ),
        );

        String? boundRoutineId;
        final adapter = _FakeNotificationAdapter(grantPermission: true);
        final notifications = MobileNotificationService(adapter: adapter);
        await notifications.initialize(requestPermission: true);
        final executor = BackgroundActionExecutor(
          loadCurrentPc: () async => const SavedPc(
            id: 'pc1',
            name: 'Workstation',
            ip: '192.168.1.20',
            port: '4787',
          ),
          clientFactory: (_) => client,
          loadBoundRoutineId: (_) async => boundRoutineId,
          isPinGuardEnabled: () async => false,
          notificationService: notifications,
        );

        final shotRes = await executor.execute('capture_screen');
        await Future<void>.delayed(Duration.zero);
        expect(shotRes.ok, isTrue);
        verify(
          () => client.captureScreenshot(
            requestId: any(named: 'requestId'),
            deviceId: 'pc1',
          ),
        ).called(1);
        // Screenshot emits 1 OS notification with tap-to-view Actions payload.
        expect(adapter.shown.length, 1);
        expect(
          adapter.shown.first.payload,
          MobileNotificationService.actionsTapPayload,
        );

        // Unbound work_mode must never guess a fallback preset.
        final unboundRes = await executor.execute('work_mode');
        expect(unboundRes.ok, isFalse);
        expect(unboundRes.requiresForeground, isTrue);
        verifyNever(
          () => client.executeRoutine(
            any(),
            confirmed: any(named: 'confirmed'),
            deviceId: any(named: 'deviceId'),
          ),
        );

        // Bound routine with requiresConfirmation=true must require foreground confirmation.
        boundRoutineId = 'preset_focus';
        final confirmRes = await executor.execute('work_mode');
        expect(confirmRes.ok, isFalse);
        expect(confirmRes.requiresForeground, isTrue);
        verifyNever(
          () => client.executeRoutine(
            'preset_focus',
            confirmed: any(named: 'confirmed'),
            deviceId: any(named: 'deviceId'),
          ),
        );

        // Bound routine with requiresConfirmation=false and PIN disabled executes in background.
        final notificationsBeforeSuccess = adapter.shown.length;
        boundRoutineId = 'custom_work';
        final routineRes = await executor.execute('work_mode');
        await Future<void>.delayed(Duration.zero);
        expect(routineRes.ok, isTrue);
        expect(routineRes.message, contains('Modo Trabalho'));
        verify(
          () => client.executeRoutine(
            'custom_work',
            confirmed: true,
            deviceId: 'pc1',
          ),
        ).called(1);
        // Work mode success does NOT emit a duplicate OS notification.
        expect(adapter.shown.length, notificationsBeforeSuccess);
      },
    );

    test(
      'workModePayload builds command://shortcut/work_mode with optional encoded routineId',
      () {
        expect(
          MobileNotificationService.workModePayload(),
          'command://shortcut/work_mode',
        );
        expect(
          MobileNotificationService.workModePayload(routineId: '   '),
          'command://shortcut/work_mode',
        );
        expect(
          MobileNotificationService.workModePayload(
            routineId: 'preset_dev_orbit',
          ),
          'command://shortcut/work_mode?routineId=preset_dev_orbit',
        );

        final encoded = MobileNotificationService.workModePayload(
          routineId: 'dev mode & focus',
        );
        final parsed = parseShortcutUri(encoded);
        expect(parsed, isNotNull);
        expect(parsed!.action, AndroidShortcutAction.workMode);
        expect(parsed.routineId, 'dev mode & focus');
      },
    );

    test(
      'populates launchUri, deep-link payload, and respects suppressForegroundNotification across all four requiresForeground branches',
      () async {
        const pc = SavedPc(
          id: 'pc1',
          name: 'Workstation',
          ip: '192.168.1.20',
          port: '4787',
        );
        final client = _MockCommandClient();
        when(() => client.getRoutines()).thenAnswer(
          (_) async => const [
            RoutineDefinitionData(
              id: 'preset_focus',
              name: 'Limpeza de Foco',
              description: '',
              icon: 'cleaning_services',
              requiresConfirmation: true,
            ),
          ],
        );

        String? boundRoutineId;
        bool pinGuardEnabled = false;

        final adapter = _FakeNotificationAdapter(grantPermission: true);
        final notifications = MobileNotificationService(adapter: adapter);
        await notifications.initialize(requestPermission: true);

        final executor = BackgroundActionExecutor(
          loadCurrentPc: () async => pc,
          clientFactory: (_) => client,
          loadBoundRoutineId: (_) async => boundRoutineId,
          isPinGuardEnabled: () async => pinGuardEnabled,
          notificationService: notifications,
        );

        // 1. Unbound routine
        final unboundRes = await executor.execute('work_mode');
        await Future<void>.delayed(Duration.zero);
        expect(unboundRes.ok, isFalse);
        expect(unboundRes.requiresForeground, isTrue);
        expect(unboundRes.routineId, isNull);
        expect(unboundRes.errorCode, 'routine_unbound');
        expect(unboundRes.launchUri, 'command://shortcut/work_mode');
        expect(adapter.shown.length, 1);
        expect(adapter.shown.last.payload, 'command://shortcut/work_mode');

        final unboundSuppressed = await executor.execute(
          'work_mode',
          suppressForegroundNotification: true,
        );
        await Future<void>.delayed(Duration.zero);
        expect(unboundSuppressed.requiresForeground, isTrue);
        expect(unboundSuppressed.errorCode, 'routine_unbound');
        expect(unboundSuppressed.launchUri, 'command://shortcut/work_mode');
        expect(adapter.shown.length, 1);

        // 2. PIN guard active
        boundRoutineId = 'preset_focus';
        pinGuardEnabled = true;
        final pinRes = await executor.execute('work_mode');
        await Future<void>.delayed(Duration.zero);
        expect(pinRes.ok, isFalse);
        expect(pinRes.requiresForeground, isTrue);
        expect(pinRes.routineId, 'preset_focus');
        expect(pinRes.errorCode, 'pin_guard_enabled');
        expect(
          pinRes.launchUri,
          'command://shortcut/work_mode?routineId=preset_focus',
        );
        expect(adapter.shown.length, 2);
        expect(
          adapter.shown.last.payload,
          'command://shortcut/work_mode?routineId=preset_focus',
        );

        final pinSuppressed = await executor.execute(
          'work_mode',
          suppressForegroundNotification: true,
        );
        await Future<void>.delayed(Duration.zero);
        expect(pinSuppressed.requiresForeground, isTrue);
        expect(pinSuppressed.errorCode, 'pin_guard_enabled');
        expect(
          pinSuppressed.launchUri,
          'command://shortcut/work_mode?routineId=preset_focus',
        );
        expect(adapter.shown.length, 2);

        // 3. Bound routine missing on PC
        pinGuardEnabled = false;
        boundRoutineId = 'deleted_routine';
        final missingRes = await executor.execute('work_mode');
        await Future<void>.delayed(Duration.zero);
        expect(missingRes.ok, isFalse);
        expect(missingRes.requiresForeground, isTrue);
        expect(missingRes.routineId, isNull);
        expect(missingRes.errorCode, 'routine_not_found');
        expect(missingRes.launchUri, 'command://shortcut/work_mode');
        expect(adapter.shown.length, 3);
        expect(adapter.shown.last.payload, 'command://shortcut/work_mode');

        final missingSuppressed = await executor.execute(
          'work_mode',
          suppressForegroundNotification: true,
        );
        await Future<void>.delayed(Duration.zero);
        expect(missingSuppressed.requiresForeground, isTrue);
        expect(missingSuppressed.errorCode, 'routine_not_found');
        expect(missingSuppressed.launchUri, 'command://shortcut/work_mode');
        expect(adapter.shown.length, 3);

        // 4. Bound routine requires confirmation
        boundRoutineId = 'preset_focus';
        final confirmRes = await executor.execute('work_mode');
        await Future<void>.delayed(Duration.zero);
        expect(confirmRes.ok, isFalse);
        expect(confirmRes.requiresForeground, isTrue);
        expect(confirmRes.routineId, 'preset_focus');
        expect(confirmRes.errorCode, 'confirmation_required');
        expect(
          confirmRes.launchUri,
          'command://shortcut/work_mode?routineId=preset_focus',
        );
        expect(adapter.shown.length, 4);
        expect(
          adapter.shown.last.payload,
          'command://shortcut/work_mode?routineId=preset_focus',
        );

        final confirmSuppressed = await executor.execute(
          'work_mode',
          suppressForegroundNotification: true,
        );
        await Future<void>.delayed(Duration.zero);
        expect(confirmSuppressed.requiresForeground, isTrue);
        expect(confirmSuppressed.errorCode, 'confirmation_required');
        expect(
          confirmSuppressed.launchUri,
          'command://shortcut/work_mode?routineId=preset_focus',
        );
        expect(adapter.shown.length, 4);

        verifyNever(
          () => client.executeRoutine(
            any(),
            confirmed: any(named: 'confirmed'),
            deviceId: any(named: 'deviceId'),
          ),
        );
      },
    );

    test(
      'deck_button closes ephemeral CommandClient on success, 404, 409, and rethrown errors',
      () async {
        const pc = SavedPc(
          id: 'pc-deck',
          name: 'DeckPC',
          ip: '192.168.1.50',
          port: '4787',
        );
        final adapter = _FakeNotificationAdapter(grantPermission: true);
        final notifications = MobileNotificationService(adapter: adapter);
        await notifications.initialize(requestPermission: true);

        // 1. Success
        final okClient = _MockCommandClient();
        when(
          () => okClient.pressButton(
            'prof-1',
            'btn-1',
            gesture: any(named: 'gesture'),
            confirmed: false,
          ),
        ).thenAnswer((_) async {});
        when(() => okClient.close()).thenReturn(null);

        final okExecutor = BackgroundActionExecutor(
          loadCurrentPc: () async => pc,
          clientFactory: (_) => okClient,
          notificationService: notifications,
          isPinGuardEnabled: () async => false,
        );
        final okRes = await okExecutor.execute(
          'deck_button',
          profileId: 'prof-1',
          buttonId: 'btn-1',
        );
        expect(okRes.ok, isTrue);
        verify(() => okClient.close()).called(1);

        // 2. Handled 404
        final notFoundClient = _MockCommandClient();
        when(
          () => notFoundClient.pressButton(
            'prof-1',
            'btn-404',
            gesture: any(named: 'gesture'),
            confirmed: false,
          ),
        ).thenThrow(
          DioException(
            requestOptions: RequestOptions(path: '/api/v1/streamdeck/press'),
            response: Response(
              requestOptions: RequestOptions(path: '/api/v1/streamdeck/press'),
              statusCode: 404,
            ),
          ),
        );
        when(() => notFoundClient.close()).thenReturn(null);

        final notFoundExecutor = BackgroundActionExecutor(
          loadCurrentPc: () async => pc,
          clientFactory: (_) => notFoundClient,
          notificationService: notifications,
          isPinGuardEnabled: () async => false,
        );
        final notFoundRes = await notFoundExecutor.execute(
          'deck_button',
          profileId: 'prof-1',
          buttonId: 'btn-404',
        );
        expect(notFoundRes.ok, isFalse);
        expect(notFoundRes.errorCode, 'deck_button_not_found');
        verify(() => notFoundClient.close()).called(1);

        // 3. Handled 409 CONFIRMATION_REQUIRED
        final confirmClient = _MockCommandClient();
        when(
          () => confirmClient.pressButton(
            'prof-1',
            'btn-409',
            gesture: any(named: 'gesture'),
            confirmed: false,
          ),
        ).thenThrow(
          DioException(
            requestOptions: RequestOptions(path: '/api/v1/streamdeck/press'),
            response: Response(
              requestOptions: RequestOptions(path: '/api/v1/streamdeck/press'),
              statusCode: 409,
              data: {'errorCode': 'CONFIRMATION_REQUIRED'},
            ),
          ),
        );
        when(() => confirmClient.close()).thenReturn(null);

        final confirmExecutor = BackgroundActionExecutor(
          loadCurrentPc: () async => pc,
          clientFactory: (_) => confirmClient,
          notificationService: notifications,
          isPinGuardEnabled: () async => false,
        );
        final confirmRes = await confirmExecutor.execute(
          'deck_button',
          profileId: 'prof-1',
          buttonId: 'btn-409',
          suppressForegroundNotification: true,
        );
        expect(confirmRes.ok, isFalse);
        expect(confirmRes.errorCode, 'confirmation_required');
        verify(() => confirmClient.close()).called(1);

        // 4. Rethrown 500 error (caught by top-level execute() error handler)
        final errorClient = _MockCommandClient();
        when(
          () => errorClient.pressButton(
            'prof-1',
            'btn-500',
            gesture: any(named: 'gesture'),
            confirmed: false,
          ),
        ).thenThrow(
          DioException(
            requestOptions: RequestOptions(path: '/api/v1/streamdeck/press'),
            response: Response(
              requestOptions: RequestOptions(path: '/api/v1/streamdeck/press'),
              statusCode: 500,
            ),
          ),
        );
        when(() => errorClient.close()).thenReturn(null);

        final errorExecutor = BackgroundActionExecutor(
          loadCurrentPc: () async => pc,
          clientFactory: (_) => errorClient,
          notificationService: notifications,
          isPinGuardEnabled: () async => false,
        );
        final errorRes = await errorExecutor.execute(
          'deck_button',
          profileId: 'prof-1',
          buttonId: 'btn-500',
        );
        expect(errorRes.ok, isFalse);
        verify(() => errorClient.close()).called(1);
      },
    );

    test(
      'send_clipboard succeeds, closes client, and formats character count',
      () async {
        const pc = SavedPc(
          id: 'pc-clip',
          name: 'Desktop',
          ip: '192.168.1.40',
          port: '4787',
        );
        final client = _MockCommandClient();
        when(() => client.setClipboardText('hello world')).thenAnswer(
          (_) async =>
              const ClipboardWriteResult(success: true, byteLength: 11),
        );
        when(() => client.close()).thenReturn(null);

        final notifications = MobileNotificationService(
          adapter: _FakeNotificationAdapter(grantPermission: true),
        );
        final executor = BackgroundActionExecutor(
          loadCurrentPc: () async => pc,
          clientFactory: (_) => client,
          notificationService: notifications,
        );

        final result = await executor.execute(
          'send_clipboard',
          clipboardText: 'hello world',
        );

        expect(result.ok, isTrue);
        expect(result.message, contains('11'));
        verify(() => client.setClipboardText('hello world')).called(1);
        verify(() => client.close()).called(1);
      },
    );

    test(
      'send_clipboard rejects empty text and oversized payloads without opening a client',
      () async {
        const pc = SavedPc(
          id: 'pc-clip',
          name: 'Desktop',
          ip: '192.168.1.40',
          port: '4787',
        );
        var factoryCalls = 0;
        final notifications = MobileNotificationService(
          adapter: _FakeNotificationAdapter(grantPermission: true),
        );
        final executor = BackgroundActionExecutor(
          loadCurrentPc: () async => pc,
          clientFactory: (_) {
            factoryCalls++;
            return _MockCommandClient();
          },
          notificationService: notifications,
        );

        final emptyRes = await executor.execute(
          'send_clipboard',
          clipboardText: '',
        );
        expect(emptyRes.ok, isFalse);
        expect(emptyRes.errorCode, 'clipboard_empty');

        final nullRes = await executor.execute('send_clipboard');
        expect(nullRes.ok, isFalse);
        expect(nullRes.errorCode, 'clipboard_empty');

        final oversized = 'a' * (kMaxClipboardUtf8Bytes + 1);
        final largeRes = await executor.execute(
          'send_clipboard',
          clipboardText: oversized,
        );
        expect(largeRes.ok, isFalse);
        expect(largeRes.errorCode, 'clipboard_too_large');
        expect(factoryCalls, 0);
      },
    );

    test(
      'send_clipboard maps unauthorized, too-large, and no-paired-PC errors cleanly',
      () async {
        final notifications = MobileNotificationService(
          adapter: _FakeNotificationAdapter(grantPermission: true),
        );

        // No paired PC
        final noPcExecutor = BackgroundActionExecutor(
          loadCurrentPc: () async => null,
          notificationService: notifications,
        );
        final noPcRes = await noPcExecutor.execute(
          'send_clipboard',
          clipboardText: 'test',
        );
        expect(noPcRes.ok, isFalse);
        expect(noPcRes.errorCode, 'no_pc_paired');

        const pc = SavedPc(
          id: 'pc-clip',
          name: 'Desktop',
          ip: '192.168.1.40',
          port: '4787',
        );

        // Unauthorized
        final unauthClient = _MockCommandClient();
        when(
          () => unauthClient.setClipboardText('secret'),
        ).thenThrow(const ClipboardUnauthorizedException('Forbidden'));
        when(() => unauthClient.close()).thenReturn(null);

        final unauthExecutor = BackgroundActionExecutor(
          loadCurrentPc: () async => pc,
          clientFactory: (_) => unauthClient,
          notificationService: notifications,
        );
        final unauthRes = await unauthExecutor.execute(
          'send_clipboard',
          clipboardText: 'secret',
        );
        expect(unauthRes.ok, isFalse);
        expect(unauthRes.errorCode, 'clipboard_unauthorized');
        verify(() => unauthClient.close()).called(1);

        // Server-side 413 too large
        final tooLargeClient = _MockCommandClient();
        when(
          () => tooLargeClient.setClipboardText('payload'),
        ).thenThrow(const ClipboardTooLargeException('Too large'));
        when(() => tooLargeClient.close()).thenReturn(null);

        final tooLargeExecutor = BackgroundActionExecutor(
          loadCurrentPc: () async => pc,
          clientFactory: (_) => tooLargeClient,
          notificationService: notifications,
        );
        final tooLargeRes = await tooLargeExecutor.execute(
          'send_clipboard',
          clipboardText: 'payload',
        );
        expect(tooLargeRes.ok, isFalse);
        expect(tooLargeRes.errorCode, 'clipboard_too_large');
        verify(() => tooLargeClient.close()).called(1);
      },
    );
  });

  group('StatusPage Shortcut Routing Widget Tests', () {
    testWidgets(
      'shows fallback snackbar when wake_on_lan shortcut runs with no PC paired',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2400);
        tester.view.devicePixelRatio = 2.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final shortcutNotifier = ValueNotifier<AndroidShortcutRequest?>(null);
        addTearDown(shortcutNotifier.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: StatusPage(
                isFullscreen: false,
                onToggleFullscreen: () {},
                signalRService: SignalRService(),
                shortcutRequestNotifier: shortcutNotifier,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        shortcutNotifier.value = parseShortcutUri(
          'command://shortcut/wake_on_lan',
        );
        await tester.pumpAndSettle();

        expect(
          find.text('Nenhum PC pareado para enviar Wake-on-LAN.'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'executes bound work_mode shortcut on StatusPage after explicit confirmation',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2400);
        tester.view.devicePixelRatio = 2.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final client = _MockCommandClient();
        when(() => client.getJobs()).thenAnswer((_) async => []);
        when(
          () => client.listOutboundTransfers(deviceId: any(named: 'deviceId')),
        ).thenAnswer((_) async => []);
        when(() => client.getTopProcesses()).thenAnswer(
          (_) async => const TopProcessesData(byCpu: [], byMemory: []),
        );
        when(() => client.ping()).thenAnswer(
          (_) async => PingResult(
            hostName: 'Workstation',
            status: 'ok',
            serverTimeUtc: DateTime.utc(2026),
            latencyMs: 5,
          ),
        );
        when(() => client.getRoutines()).thenAnswer(
          (_) async => const [
            RoutineDefinitionData(
              id: 'preset_dev_orbit',
              name: 'Modo Dev Orbit',
              description: '',
              icon: 'terminal',
              requiresConfirmation: true,
            ),
          ],
        );
        when(
          () => client.executeRoutine(
            'preset_dev_orbit',
            confirmed: true,
            deviceId: any(named: 'deviceId'),
          ),
        ).thenAnswer(
          (_) async => const RoutineExecutionResult(
            routineId: 'preset_dev_orbit',
            routineName: 'Modo Dev Orbit',
            overallStatus: 'Completed',
          ),
        );

        final shortcutNotifier = ValueNotifier<AndroidShortcutRequest?>(null);
        addTearDown(shortcutNotifier.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: StatusPage(
                isFullscreen: false,
                onToggleFullscreen: () {},
                signalRService: SignalRService(),
                client: client,
                shortcutRequestNotifier: shortcutNotifier,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        shortcutNotifier.value = parseShortcutUri(
          'command://shortcut/work_mode?routineId=preset_dev_orbit',
        );
        await tester.pumpAndSettle();

        // Must show confirmation sheet before calling executeRoutine.
        expect(find.text('Confirmar execução'), findsOneWidget);
        verifyNever(
          () => client.executeRoutine(
            any(),
            confirmed: any(named: 'confirmed'),
            deviceId: any(named: 'deviceId'),
          ),
        );

        await tester.tap(find.byKey(const Key('btn_routine_confirm_execute')));
        await tester.pumpAndSettle();

        verify(
          () => client.executeRoutine(
            'preset_dev_orbit',
            confirmed: true,
            deviceId: any(named: 'deviceId'),
          ),
        ).called(1);
        expect(find.text('Rotina "Modo Dev Orbit" executada.'), findsOneWidget);
      },
    );
  });

  group('HomePage & ActionsPage Tab Routing Widget Tests', () {
    // 1x1 transparent PNG bytes for screenshot preview tests.
    final samplePng = Uint8List.fromList(const [
      0x89,
      0x50,
      0x4E,
      0x47,
      0x0D,
      0x0A,
      0x1A,
      0x0A,
      0x00,
      0x00,
      0x00,
      0x0D,
      0x49,
      0x48,
      0x44,
      0x52,
      0x00,
      0x00,
      0x00,
      0x01,
      0x00,
      0x00,
      0x00,
      0x01,
      0x08,
      0x06,
      0x00,
      0x00,
      0x00,
      0x1F,
      0x15,
      0xC4,
      0x89,
      0x00,
      0x00,
      0x00,
      0x0A,
      0x49,
      0x44,
      0x41,
      0x54,
      0x78,
      0x9C,
      0x63,
      0x00,
      0x01,
      0x00,
      0x00,
      0x05,
      0x00,
      0x01,
      0x0D,
      0x0A,
      0x2D,
      0xB4,
      0x00,
      0x00,
      0x00,
      0x00,
      0x49,
      0x45,
      0x4E,
      0x44,
      0xAE,
      0x42,
      0x60,
      0x82,
    ]);

    _MockCommandClient buildMockClient({
      Completer<ScreenshotInfo>? captureCompleter,
      bool captureFails = false,
    }) {
      final client = _MockCommandClient();
      when(() => client.baseUrl).thenReturn('http://192.168.1.20:4787');
      when(() => client.apiKey).thenReturn('test-key');
      when(() => client.getJobs()).thenAnswer((_) async => []);
      when(
        () => client.listOutboundTransfers(deviceId: any(named: 'deviceId')),
      ).thenAnswer((_) async => []);
      when(() => client.getTopProcesses()).thenAnswer(
        (_) async => const TopProcessesData(byCpu: [], byMemory: []),
      );
      when(() => client.getOutputs()).thenAnswer((_) async => []);
      when(() => client.getMediaSessions()).thenAnswer((_) async => []);
      when(() => client.getLidPolicyStatus()).thenAnswer(
        (_) async => const LidPowerPolicyStatus(
          lidPresent: false,
          canModify: false,
          keepAwakeOnAc: false,
          state: 'unsupported_no_lid',
        ),
      );
      when(() => client.getWakeInfo()).thenAnswer(
        (_) async => const NetworkWakeInfo(
          hostName: 'Workstation',
          macAddress: 'AA:BB:CC:DD:EE:FF',
          broadcastIp: '192.168.1.255',
          wolPort: 9,
          localIp: '192.168.1.20',
          interfaceName: 'Ethernet',
          interfaceType: 'ethernet',
        ),
      );
      when(() => client.ping()).thenAnswer(
        (_) async => PingResult(
          hostName: 'Workstation',
          status: 'ok',
          serverTimeUtc: DateTime.utc(2026),
          latencyMs: 5,
        ),
      );
      if (captureFails) {
        when(
          () => client.captureScreenshot(
            requestId: any(named: 'requestId'),
            deviceId: any(named: 'deviceId'),
          ),
        ).thenThrow(Exception('Sessão bloqueada no Windows'));
      } else {
        when(
          () => client.captureScreenshot(
            requestId: any(named: 'requestId'),
            deviceId: any(named: 'deviceId'),
          ),
        ).thenAnswer((_) {
          if (captureCompleter != null) return captureCompleter.future;
          return Future.value(
            ScreenshotInfo(
              id: 'shot_shortcut_1',
              requestId: 'req_1',
              width: 1920,
              height: 1080,
              sizeBytes: samplePng.length,
              createdAtUtc: DateTime.now().toUtc(),
              expiresAtUtc: DateTime.now().toUtc().add(
                const Duration(minutes: 10),
              ),
            ),
          );
        });
      }
      when(
        () =>
            client.getScreenshotBytes(any(), deviceId: any(named: 'deviceId')),
      ).thenAnswer((_) async => samplePng);
      return client;
    }

    testWidgets(
      'HomePage routes capture_screen to Actions, audio notification to Audio, and actions notification to Actions',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2400);
        tester.view.devicePixelRatio = 2.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final client = buildMockClient();
        final signalR = SignalRService();
        final shortcutService = AndroidShortcutService();
        final adapter = _FakeNotificationAdapter(grantPermission: true);
        final notificationService = MobileNotificationService(adapter: adapter);
        final homeController = HomeController(
          client: client,
          signalR: signalR,
          notificationService: notificationService,
        );
        addTearDown(homeController.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: HomePage(
              controller: homeController,
              shortcutService: shortcutService,
              notificationService: notificationService,
              signalRService: signalR,
              client: client,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final homeState = tester.state<HomePageState>(find.byType(HomePage));
        expect(homeState.selectedIndex, 0);

        // 1. Tapping Capturar Tela shortcut routes to tab 1 (Ações) and triggers captureScreenshot
        shortcutService.emitUri('command://shortcut/capture_screen');
        await tester.pumpAndSettle();

        expect(homeState.selectedIndex, 1);
        verify(
          () => client.captureScreenshot(
            requestId: any(named: 'requestId'),
            deviceId: any(named: 'deviceId'),
          ),
        ).called(1);

        await tester.scrollUntilVisible(
          find.text('Captura de Tela'),
          300,
          scrollable: find
              .descendant(
                of: find.byType(ActionsPage),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await tester.pumpAndSettle();
        expect(find.text('Capturada agora via atalho'), findsOneWidget);
        expect(find.text('Visualizar'), findsOneWidget);

        // 2. Tapping media notification routes to tab 3 (Áudio)
        adapter.simulateTap(MobileNotificationService.audioTapPayload);
        await tester.pumpAndSettle();
        expect(homeState.selectedIndex, 3);

        // 3. Tapping screenshot notification routes to tab 1 (Ações)
        adapter.simulateTap(MobileNotificationService.actionsTapPayload);
        await tester.pumpAndSettle();
        expect(homeState.selectedIndex, 1);
        // Para o timer de polling de 60s antes da verificação de invariantes do teste.
        homeController.stopPolling();
      },
    );

    testWidgets(
      'ActionsPage shows loading then preview on capture_screen and opens WoL modal on wol_setup',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2400);
        tester.view.devicePixelRatio = 2.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final completer = Completer<ScreenshotInfo>();
        final client = buildMockClient(captureCompleter: completer);
        final shortcutNotifier = ValueNotifier<AndroidShortcutRequest?>(null);
        addTearDown(shortcutNotifier.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: ActionsPage(
              isFullscreen: false,
              onToggleFullscreen: () {},
              signalRService: SignalRService(),
              client: client,
              shortcutRequestNotifier: shortcutNotifier,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Scroll down to screenshot card so we can observe loading -> preview directly
        await tester.scrollUntilVisible(
          find.text('Captura de Tela'),
          300,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();

        shortcutNotifier.value = parseShortcutUri(
          'command://shortcut/capture_screen',
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(find.text('Capturando tela...'), findsOneWidget);

        completer.complete(
          ScreenshotInfo(
            id: 'shot_2',
            requestId: 'req_2',
            width: 1920,
            height: 1080,
            sizeBytes: samplePng.length,
            createdAtUtc: DateTime.now().toUtc(),
            expiresAtUtc: DateTime.now().toUtc().add(
              const Duration(minutes: 10),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Capturada agora via atalho'), findsOneWidget);

        // Scroll back up to PowerControlCard and trigger wol_setup
        await tester.drag(find.byType(ListView).first, const Offset(0, 1200));
        await tester.pumpAndSettle();

        shortcutNotifier.value = parseShortcutUri(
          'command://shortcut/wol_setup',
        );
        await tester.pumpAndSettle();

        // Wake-on-LAN configuration dialog opens
        expect(find.byKey(const ValueKey('wol-mac-input')), findsOneWidget);
        expect(find.text('Confirmar MAC'), findsOneWidget);
      },
    );
  });
}
