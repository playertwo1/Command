import 'dart:async';
import 'dart:typed_data';

import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/home/home_controller.dart';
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
    required void Function(String actionId, String? payload) onNotificationAction,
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

    test('parses optional routineId query param and notification status URI', () {
      final routineReq = parseShortcutUri(
        'command://shortcut/work_mode?routineId=preset_dev_orbit',
      );
      expect(routineReq, isNotNull);
      expect(routineReq!.action, AndroidShortcutAction.workMode);
      expect(routineReq.routineId, 'preset_dev_orbit');

      final notifReq = parseShortcutUri('command://notification/status');
      expect(notifReq?.action, AndroidShortcutAction.statusPc);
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
    test('sanitizes text before dispatching OS notifications on matching channels', () async {
      final adapter = _FakeNotificationAdapter(grantPermission: true);
      final service = MobileNotificationService(adapter: adapter);
      await service.initialize(requestPermission: true);

      service.notifyCriticalAlert(
        title: 'Superaquecimento em 192.168.1.44',
        message: r'Processo em C:\Users\alice\app.exe com token=super_secret_99',
      );
      service.notifyJobCompleted(
        title: 'Transferência concluída',
        message: r'Arquivo C:\Users\bob\video.mp4 enviado para 10.0.0.12',
      );

      await Future<void>.delayed(Duration.zero);

      expect(adapter.shown.length, 2);

      final alert = adapter.shown[0];
      expect(alert.channelId, MobileNotificationService.channelCriticalAlerts);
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
      expect(job.body, contains(r'C:\Users\***'));
      expect(job.body, contains('10.*.*.***'));
      expect(job.body, isNot(contains('bob')));
    });

    test('degrades gracefully when POST_NOTIFICATIONS is denied on Android 13+', () async {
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
    });
  });

  group('HealthAlertService & ShareReceiverSheet Notification Integration', () {
    test('HealthAlertService dispatches sanitized OS notification on threshold breach', () async {
      final adapter = _FakeNotificationAdapter(grantPermission: true);
      final notifications = MobileNotificationService(adapter: adapter);
      await notifications.initialize(requestPermission: true);

      final healthService = HealthAlertService(notificationService: notifications);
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
    });

    testWidgets('ShareReceiverSheet dispatches sanitized transfer completion notification', (tester) async {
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
              openRead: (start, end) => Stream.value(List<int>.filled(end - start, 1)),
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
    });
  });

  group('HomeController Active Media Notification', () {
    test('shows media controls while SignalR is connected, dispatches actions, and cancels on disconnect', () async {
      final client = _MockCommandClient();
      final signalR = SignalRService();
      final adapter = _FakeNotificationAdapter(grantPermission: true);
      final notifications = MobileNotificationService(adapter: adapter);
      await notifications.initialize(requestPermission: true);

      when(() => client.sendMediaCommand('spotify', 'play_pause')).thenAnswer(
        (_) async => {'playing': false, 'sessionId': 'spotify'},
      );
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
      expect(mediaNotif.channelId, MobileNotificationService.channelMediaControls);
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
      verify(() => client.sendMediaCommand('spotify', 'play_pause')).called(1);

      // Disconnecting SignalR cancels the ongoing media controls notification
      signalR.connectionStatus.value = 'Disconnected';
      await Future<void>.delayed(Duration.zero);
      expect(
        adapter.cancelledIds,
        contains(MobileNotificationService.mediaNotificationId),
      );

      controller.dispose();
    });
  });

  group('BackgroundActionExecutor (Widget & Quick Settings Tile Bridge)', () {
    test('returns clear fallback error and notification when no PC is paired', () async {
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
    });

    test('fails clearly when active PC has no Wake-on-LAN configured', () async {
      final notifications = MobileNotificationService(
        adapter: _FakeNotificationAdapter(),
      );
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
      expect(res.ok, isFalse);
      expect(res.message, contains('Wake-on-LAN não configurado'));
    });

    test('sends 102-byte Magic Packet for wake_on_lan', () async {
      Uint8List? sentPacket;
      String? sentIp;
      int? sentPort;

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
        notificationService: MobileNotificationService(
          adapter: _FakeNotificationAdapter(),
        ),
      );

      final res = await executor.execute('wake_on_lan');
      expect(res.ok, isTrue);
      expect(sentPacket?.length, 102);
      expect(sentIp, '192.168.1.255');
      expect(sentPort, 9);
    });

    test('executes capture_screen and bound non-confirmed work_mode via CommandClient, and blocks unbound or confirmed routines in background', () async {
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
        notificationService: MobileNotificationService(
          adapter: _FakeNotificationAdapter(),
        ),
      );

      final shotRes = await executor.execute('capture_screen');
      expect(shotRes.ok, isTrue);
      verify(
        () => client.captureScreenshot(
          requestId: any(named: 'requestId'),
          deviceId: 'pc1',
        ),
      ).called(1);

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
      boundRoutineId = 'custom_work';
      final routineRes = await executor.execute('work_mode');
      expect(routineRes.ok, isTrue);
      expect(routineRes.message, contains('Modo Trabalho'));
      verify(
        () => client.executeRoutine(
          'custom_work',
          confirmed: true,
          deviceId: 'pc1',
        ),
      ).called(1);
    });
  });

  group('StatusPage Shortcut Routing Widget Tests', () {
    testWidgets('shows fallback snackbar when wake_on_lan shortcut runs with no PC paired', (tester) async {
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

      shortcutNotifier.value = parseShortcutUri('command://shortcut/wake_on_lan');
      await tester.pumpAndSettle();

      expect(
        find.text('Nenhum PC pareado para enviar Wake-on-LAN.'),
        findsOneWidget,
      );
    });

    testWidgets('executes bound work_mode shortcut on StatusPage after explicit confirmation', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final client = _MockCommandClient();
      when(() => client.getJobs()).thenAnswer((_) async => []);
      when(() => client.listOutboundTransfers(deviceId: any(named: 'deviceId')))
          .thenAnswer((_) async => []);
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
    });
  });
}
