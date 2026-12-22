import 'dart:typed_data';

import 'package:command/core/core.dart';
import 'package:command/src/config/notification_mirroring_settings_page.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/services/android_background_bridge.dart';
import 'package:command/src/services/notification_mirroring_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Minimal valid 1x1 transparent PNG for testing app icon thumbnail rendering.
final Uint8List _kSamplePngBytes = Uint8List.fromList(const [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
  0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
  0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
  0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
  0x42, 0x60, 0x82,
]);

class _FakeMirrorAdapter implements NotificationMirrorPlatformAdapter {
  _FakeMirrorAdapter({
    this.permissionGranted = false,
    this.installedApps = const [],
  });

  bool permissionGranted;
  bool openSettingsResult = true;
  List<InstalledAndroidApp> installedApps;
  int openSettingsCalls = 0;
  bool? lastSyncedEnabled;
  Set<String>? lastSyncedPackages;
  Map<String, Object?>? lastSyncedTarget;
  int clearTargetCalls = 0;

  @override
  Future<bool> isPermissionGranted() async => permissionGranted;

  @override
  Future<bool> openPermissionSettings() async {
    openSettingsCalls++;
    return openSettingsResult;
  }

  @override
  Future<List<InstalledAndroidApp>> getInstalledApps() async => installedApps;

  @override
  Future<void> syncConfig({
    required bool enabled,
    required Set<String> allowedPackages,
  }) async {
    lastSyncedEnabled = enabled;
    lastSyncedPackages = Set<String>.from(allowedPackages);
  }

  @override
  Future<void> syncTarget({
    required String baseUrl,
    String? controlCertificatePin,
    String? apiKey,
    required String acceptLanguage,
    String? controlCredential,
  }) async {
    lastSyncedTarget = {
      'baseUrl': baseUrl,
      'controlCertificatePin': controlCertificatePin,
      'apiKey': apiKey,
      'acceptLanguage': acceptLanguage,
      'controlCredential': controlCredential,
    };
  }

  @override
  Future<void> clearTarget() async {
    clearTargetCalls++;
    lastSyncedTarget = null;
  }
}

class _MockCommandClient extends Mock implements CommandClient {}

void main() {
  setUpAll(() {
    registerFallbackValue(
      MirroredNotificationPayload(
        notificationKey: 'k',
        packageName: 'com.example',
        appLabel: 'Example',
        title: 'Title',
        text: 'Body',
        timestamp: DateTime.utc(2026, 12, 19),
      ),
    );
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AppLanguage.choice.value = 'pt';
  });

  group('NotificationMirroringService', () {
    test('defaults to disabled with empty allowlist and excludes Command itself', () async {
      final adapter = _FakeMirrorAdapter(
        permissionGranted: true,
        installedApps: const [
          InstalledAndroidApp(
            packageName: NotificationMirroringService.commandPackageName,
            appLabel: 'Command',
          ),
          InstalledAndroidApp(
            packageName: 'com.whatsapp',
            appLabel: 'WhatsApp',
          ),
        ],
      );
      final service = NotificationMirroringService(adapter: adapter);

      await service.load();

      expect(service.isEnabled, isFalse);
      expect(service.allowedPackages, isEmpty);
      expect(adapter.lastSyncedEnabled, isFalse);
      expect(adapter.lastSyncedPackages, isEmpty);

      final apps = await service.getInstalledApps();
      expect(apps.map((e) => e.packageName), ['com.whatsapp']);

      await service.setPackageAllowed(
        NotificationMirroringService.commandPackageName,
        true,
      );
      expect(service.allowedPackages, isEmpty);
    });

    test('persists enabled flag and per-app allowlist across reloads', () async {
      final adapter = _FakeMirrorAdapter(permissionGranted: true);
      final service = NotificationMirroringService(adapter: adapter);
      await service.load();

      await service.setEnabled(true);
      await service.setPackageAllowed('com.whatsapp', true);
      await service.setPackageAllowed('com.google.android.apps.messaging', true);

      expect(adapter.lastSyncedEnabled, isTrue);
      expect(
        adapter.lastSyncedPackages,
        containsAll(['com.whatsapp', 'com.google.android.apps.messaging']),
      );

      final reloaded = NotificationMirroringService(adapter: adapter);
      await reloaded.load();
      expect(reloaded.isEnabled, isTrue);
      expect(
        reloaded.allowedPackages,
        containsAll(['com.whatsapp', 'com.google.android.apps.messaging']),
      );
    });

    test('prepareMirrorPayload sanitizes sensitive text, truncates body, and drops stale/own payloads', () {
      final now = DateTime.utc(2026, 12, 19, 12, 0, 0);

      // Own package is always dropped.
      expect(
        NotificationMirroringService.prepareMirrorPayload(
          notificationKey: 'k1',
          packageName: NotificationMirroringService.commandPackageName,
          appLabel: 'Command',
          title: 'Alert',
          text: 'Hello',
          timestamp: now,
          now: now,
        ),
        isNull,
      );

      // Stale (>30s) is dropped.
      expect(
        NotificationMirroringService.prepareMirrorPayload(
          notificationKey: 'k2',
          packageName: 'com.whatsapp',
          appLabel: 'WhatsApp',
          title: 'Alice',
          text: 'Late message',
          timestamp: now.subtract(const Duration(seconds: 31)),
          now: now,
        ),
        isNull,
      );

      // Sensitive data is masked and overly long body is truncated.
      final longBody =
          'Host 192.168.1.10 token=secret123 C:\\Users\\rafael\\doc.txt ${'x' * 600}';
      final payload = NotificationMirroringService.prepareMirrorPayload(
        notificationKey: 'k3',
        packageName: 'com.whatsapp',
        appLabel: 'WhatsApp',
        title: 'Alice',
        text: longBody,
        timestamp: now.subtract(const Duration(seconds: 2)),
        now: now,
      );

      expect(payload, isNotNull);
      expect(payload!.text, isNot(contains('192.168.1.10')));
      expect(payload.text, isNot(contains('secret123')));
      expect(payload.text, isNot(contains('rafael')));
      expect(
        payload.text.length,
        lessThanOrEqualTo(NotificationMirroringService.maxBodyLength),
      );
      expect(payload.text, endsWith('…'));
    });
  });

  group('BackgroundActionExecutor.forwardMirroredNotification', () {
    test('forwards sanitized notification to paired PC client', () async {
      final mockClient = _MockCommandClient();
      MirroredNotificationPayload? captured;
      when(() => mockClient.mirrorNotification(any())).thenAnswer((inv) async {
        captured = inv.positionalArguments.first as MirroredNotificationPayload;
        return const MirroredNotificationResult(
          accepted: true,
          displayed: true,
          status: 'displayed',
        );
      });

      final pc = SavedPc(
        id: 'pc-1',
        name: 'Desktop',
        ip: '192.168.1.20',
        port: '4787',
        controlPort: '4788',
        controlCredential: 'cred-123',
        controlCertificatePin: 'a' * 64,
      );
      final executor = BackgroundActionExecutor(
        loadCurrentPc: () async => pc,
        clientFactory: (_) => mockClient,
      );

      final now = DateTime.utc(2026, 12, 19, 12, 0, 0);
      final result = await executor.forwardMirroredNotification(
        {
          'notificationKey': '0|com.whatsapp|1|null|100',
          'packageName': 'com.whatsapp',
          'appLabel': 'WhatsApp',
          'title': 'Bob',
          'text': 'Server 192.168.0.55 ready',
          'timestamp': now.toIso8601String(),
        },
        now: now,
      );

      expect(result.ok, isTrue);
      expect(captured, isNotNull);
      expect(captured!.packageName, 'com.whatsapp');
      expect(captured!.text, isNot(contains('192.168.0.55')));
      verify(() => mockClient.mirrorNotification(any())).called(1);
    });

    test('drops cleanly when offline / client throws without crashing', () async {
      final mockClient = _MockCommandClient();
      when(() => mockClient.mirrorNotification(any())).thenThrow(
        DioException(requestOptions: RequestOptions(path: '/api/v1/notifications/mirror')),
      );

      const pc = SavedPc(
        id: 'pc-1',
        name: 'Desktop',
        ip: '192.168.1.20',
        port: '4787',
      );
      final executor = BackgroundActionExecutor(
        loadCurrentPc: () async => pc,
        clientFactory: (_) => mockClient,
      );

      final now = DateTime.utc(2026, 12, 19, 12, 0, 0);
      final result = await executor.forwardMirroredNotification(
        {
          'notificationKey': 'k-off',
          'packageName': 'com.whatsapp',
          'appLabel': 'WhatsApp',
          'title': 'Bob',
          'text': 'Hi',
          'timestamp': now.toIso8601String(),
        },
        now: now,
      );

      expect(result.ok, isFalse);
      expect(result.errorCode, 'forward_failed');
      verify(() => mockClient.close()).called(1);
    });

    test('closes CommandClient after forwardMirroredNotification succeeds', () async {
      final mockClient = _MockCommandClient();
      when(() => mockClient.mirrorNotification(any())).thenAnswer(
        (_) async => const MirroredNotificationResult(
          accepted: true,
          displayed: true,
          status: 'displayed',
        ),
      );
      const pc = SavedPc(
        id: 'pc-1',
        name: 'Desktop',
        ip: '192.168.1.20',
        port: '4787',
      );
      final executor = BackgroundActionExecutor(
        loadCurrentPc: () async => pc,
        clientFactory: (_) => mockClient,
      );

      final now = DateTime.utc(2026, 12, 19, 12, 0, 0);
      final result = await executor.forwardMirroredNotification(
        {
          'notificationKey': 'k-close',
          'packageName': 'com.whatsapp',
          'appLabel': 'WhatsApp',
          'title': 'Bob',
          'text': 'Hi',
          'timestamp': now.toIso8601String(),
        },
        now: now,
      );

      expect(result.ok, isTrue);
      verify(() => mockClient.close()).called(1);
    });

    test('closes CommandClient after _executeCaptureScreen succeeds or throws', () async {
      final okClient = _MockCommandClient();
      when(
        () => okClient.captureScreenshot(
          requestId: any(named: 'requestId'),
          deviceId: any(named: 'deviceId'),
        ),
      ).thenAnswer(
        (_) async => ScreenshotInfo(
          id: 'sc-1',
          requestId: 'req-1',
          width: 1920,
          height: 1080,
          sizeBytes: 1024,
          createdAtUtc: DateTime.utc(2026, 12, 19),
          expiresAtUtc: DateTime.utc(2026, 12, 19, 1),
        ),
      );

      const pc = SavedPc(
        id: 'pc-1',
        name: 'Desktop',
        ip: '192.168.1.20',
        port: '4787',
      );
      final okExecutor = BackgroundActionExecutor(
        loadCurrentPc: () async => pc,
        clientFactory: (_) => okClient,
      );
      final okResult = await okExecutor.execute('capture_screen');
      expect(okResult.ok, isTrue);
      verify(() => okClient.close()).called(1);

      final errClient = _MockCommandClient();
      when(
        () => errClient.captureScreenshot(
          requestId: any(named: 'requestId'),
          deviceId: any(named: 'deviceId'),
        ),
      ).thenThrow(Exception('offline'));
      final errExecutor = BackgroundActionExecutor(
        loadCurrentPc: () async => pc,
        clientFactory: (_) => errClient,
      );
      final errResult = await errExecutor.execute('capture_screen');
      expect(errResult.ok, isFalse);
      verify(() => errClient.close()).called(1);
    });

    test('closes CommandClient after _executeWorkModeRoutine succeeds or exits early', () async {
      const pc = SavedPc(
        id: 'pc-1',
        name: 'Desktop',
        ip: '192.168.1.20',
        port: '4787',
      );

      final okClient = _MockCommandClient();
      when(() => okClient.getRoutines()).thenAnswer(
        (_) async => const [
          RoutineDefinitionData(
            id: 'r-work',
            name: 'Work Mode',
            description: 'Start work',
            isPreset: false,
            requiresConfirmation: false,
            steps: [],
          ),
        ],
      );
      when(
        () => okClient.executeRoutine(
          'r-work',
          confirmed: true,
          deviceId: 'pc-1',
        ),
      ).thenAnswer(
        (_) async => const RoutineExecutionResult(
          routineId: 'r-work',
          routineName: 'Work Mode',
          overallStatus: 'completed',
        ),
      );

      final okExecutor = BackgroundActionExecutor(
        loadCurrentPc: () async => pc,
        clientFactory: (_) => okClient,
        loadBoundRoutineId: (_) async => 'r-work',
        isPinGuardEnabled: () async => false,
      );
      final okResult = await okExecutor.execute(
        'work_mode',
        suppressForegroundNotification: true,
      );
      expect(okResult.ok, isTrue);
      verify(() => okClient.close()).called(1);

      final missingClient = _MockCommandClient();
      when(() => missingClient.getRoutines()).thenAnswer((_) async => const []);
      final missingExecutor = BackgroundActionExecutor(
        loadCurrentPc: () async => pc,
        clientFactory: (_) => missingClient,
        loadBoundRoutineId: (_) async => 'r-missing',
        isPinGuardEnabled: () async => false,
      );
      final missingResult = await missingExecutor.execute(
        'work_mode',
        suppressForegroundNotification: true,
      );
      expect(missingResult.ok, isFalse);
      expect(missingResult.errorCode, 'routine_not_found');
      verify(() => missingClient.close()).called(1);
    });
  });

  group('NotificationMirroringService.load target sync', () {
    test('syncs active PC target on load and clears when none paired', () async {
      final adapter = _FakeMirrorAdapter(permissionGranted: true);
      final pc = SavedPc(
        id: 'pc-1',
        name: 'Desktop',
        ip: '192.168.1.20',
        port: '4787',
        controlPort: '4788',
        controlCertificatePin: 'a' * 64,
        controlCredential: 'cred-xyz',
      );
      final service = NotificationMirroringService(
        adapter: adapter,
        loadCurrentPc: () async => pc,
      );

      await service.load();

      expect(adapter.lastSyncedTarget, isNotNull);
      expect(adapter.lastSyncedTarget!['baseUrl'], 'https://192.168.1.20:4788');
      expect(adapter.lastSyncedTarget!['controlCertificatePin'], 'a' * 64);
      expect(adapter.lastSyncedTarget!['controlCredential'], 'cred-xyz');
      expect(adapter.lastSyncedTarget!['acceptLanguage'], 'pt-BR');

      final emptyService = NotificationMirroringService(
        adapter: adapter,
        loadCurrentPc: () async => null,
      );
      await emptyService.load();
      expect(adapter.clearTargetCalls, 1);
      expect(adapter.lastSyncedTarget, isNull);
    });
  });

  group('NotificationMirroringSettingsPage', () {
    Widget wrapPage(
      NotificationMirroringService service, {
      CommandClient? client,
    }) {
      return MaterialApp(
        theme: ThemeData.dark(useMaterial3: true),
        home: NotificationMirroringSettingsPage(
          service: service,
          client: client,
        ),
      );
    }

    testWidgets('shows opt-in off by default, filters apps, and toggles allowlist', (tester) async {
      final adapter = _FakeMirrorAdapter(
        permissionGranted: true,
        installedApps: const [
          InstalledAndroidApp(packageName: 'com.whatsapp', appLabel: 'WhatsApp'),
          InstalledAndroidApp(
            packageName: 'com.google.android.apps.messaging',
            appLabel: 'Messages',
          ),
          InstalledAndroidApp(packageName: 'com.bank.app', appLabel: 'Bank'),
        ],
      );
      final service = NotificationMirroringService(adapter: adapter);

      await tester.pumpWidget(wrapPage(service));
      await tester.pumpAndSettle();

      // Master toggle starts OFF and 0 apps allowed.
      final masterSwitch = tester.widget<SwitchListTile>(
        find.byKey(const Key('switch_notification_mirror_enabled')),
      );
      expect(masterSwitch.value, isFalse);
      expect(find.text('0 permitido(s)'), findsOneWidget);

      // Enable mirroring.
      await tester.tap(find.byKey(const Key('switch_notification_mirror_enabled')));
      await tester.pumpAndSettle();
      expect(service.isEnabled, isTrue);

      // Search for WhatsApp and enable only WhatsApp.
      await tester.enterText(
        find.byKey(const Key('input_search_mirror_apps')),
        'WhatsApp',
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('mirror_app_com.whatsapp')), findsOneWidget);
      expect(find.byKey(const Key('mirror_app_com.bank.app')), findsNothing);

      await tester.ensureVisible(
        find.byKey(const Key('mirror_app_com.whatsapp')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('mirror_app_com.whatsapp')));
      await tester.pumpAndSettle();

      expect(service.allowedPackages, {'com.whatsapp'});
      expect(find.text('1 permitido(s)'), findsOneWidget);
    });

    testWidgets('degrades gracefully when notification access is missing or revoked', (tester) async {
      final adapter = _FakeMirrorAdapter(
        permissionGranted: false,
        installedApps: const [
          InstalledAndroidApp(packageName: 'com.whatsapp', appLabel: 'WhatsApp'),
        ],
      );
      final service = NotificationMirroringService(adapter: adapter);

      await tester.pumpWidget(wrapPage(service));
      await tester.pumpAndSettle();

      expect(find.text('Acesso às notificações desativado'), findsOneWidget);

      // Tapping master toggle without permission opens Android settings and stays off.
      await tester.tap(find.byKey(const Key('switch_notification_mirror_enabled')));
      await tester.pumpAndSettle();

      expect(adapter.openSettingsCalls, 1);
      expect(service.isEnabled, isFalse);
    });

    testWidgets('completes pending activation automatically on resume when permission is granted', (tester) async {
      final adapter = _FakeMirrorAdapter(
        permissionGranted: false,
        installedApps: const [
          InstalledAndroidApp(packageName: 'com.whatsapp', appLabel: 'WhatsApp'),
        ],
      );
      final mockClient = _MockCommandClient();
      when(() => mockClient.getMirrorStatus()).thenAnswer(
        (_) async => const NotificationMirrorStatus(isPaused: false),
      );
      final service = NotificationMirroringService(adapter: adapter);

      await tester.pumpWidget(wrapPage(service, client: mockClient));
      await tester.pumpAndSettle();

      // Tap master switch without permission: opens settings without flashing an error SnackBar.
      await tester.tap(find.byKey(const Key('switch_notification_mirror_enabled')));
      await tester.pumpAndSettle();

      expect(adapter.openSettingsCalls, 1);
      expect(service.isEnabled, isFalse);
      expect(find.byType(SnackBar), findsNothing);

      // User grants permission in Android settings and returns to the app.
      adapter.permissionGranted = true;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();

      expect(service.isEnabled, isTrue);
      expect(adapter.lastSyncedEnabled, isTrue);
      final masterSwitch = tester.widget<SwitchListTile>(
        find.byKey(const Key('switch_notification_mirror_enabled')),
      );
      expect(masterSwitch.value, isTrue);
      // Inline empty-allowlist warning prompts user to pick at least one app.
      expect(find.byKey(const Key('empty_allowlist_banner')), findsOneWidget);

      // Verify setting was persisted across service reloads.
      final reloaded = NotificationMirroringService(adapter: adapter);
      await reloaded.load();
      expect(reloaded.isEnabled, isTrue);
    });

    testWidgets('keeps switch off and shows brief notice on resume when permission remains denied', (tester) async {
      final adapter = _FakeMirrorAdapter(
        permissionGranted: false,
        installedApps: const [
          InstalledAndroidApp(packageName: 'com.whatsapp', appLabel: 'WhatsApp'),
        ],
      );
      final service = NotificationMirroringService(adapter: adapter);

      await tester.pumpWidget(wrapPage(service));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('switch_notification_mirror_enabled')));
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing);

      // User returns without granting permission.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();

      expect(service.isEnabled, isFalse);
      expect(
        find.text(
          'Ativação não concluída. Conceda o acesso às notificações do Android para ativar o espelhamento.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('shows Windows paused banner and degrades gracefully when PC is unreachable', (tester) async {
      final adapter = _FakeMirrorAdapter(
        permissionGranted: true,
        installedApps: const [
          InstalledAndroidApp(packageName: 'com.whatsapp', appLabel: 'WhatsApp'),
        ],
      );
      final mockClient = _MockCommandClient();
      when(() => mockClient.getMirrorStatus()).thenAnswer(
        (_) async => const NotificationMirrorStatus(isPaused: true),
      );
      final service = NotificationMirroringService(adapter: adapter);

      await tester.pumpWidget(wrapPage(service, client: mockClient));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('windows_paused_banner')), findsOneWidget);
      expect(find.text('Espelhamento pausado no Windows'), findsOneWidget);
      verify(() => mockClient.getMirrorStatus()).called(1);

      // PC becomes unreachable on manual refresh: banner clears gracefully, local edits still work.
      when(() => mockClient.getMirrorStatus()).thenThrow(
        DioException(
          requestOptions: RequestOptions(path: '/api/v1/notifications/mirror/status'),
        ),
      );
      await tester.tap(find.byKey(const Key('btn_refresh_notification_permission')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('windows_paused_banner')), findsNothing);
      await tester.tap(find.byKey(const Key('switch_notification_mirror_enabled')));
      await tester.pumpAndSettle();
      expect(service.isEnabled, isTrue);
    });

    testWidgets('shows empty-allowlist warning when enabled with 0 apps and hides it once 1 app is enabled', (tester) async {
      final adapter = _FakeMirrorAdapter(
        permissionGranted: true,
        installedApps: const [
          InstalledAndroidApp(packageName: 'com.whatsapp', appLabel: 'WhatsApp'),
        ],
      );
      final mockClient = _MockCommandClient();
      when(() => mockClient.getMirrorStatus()).thenAnswer(
        (_) async => const NotificationMirrorStatus(isPaused: false),
      );
      final service = NotificationMirroringService(adapter: adapter);

      await tester.pumpWidget(wrapPage(service, client: mockClient));
      await tester.pumpAndSettle();

      // Mirroring is off initially: no empty-allowlist warning yet.
      expect(find.byKey(const Key('empty_allowlist_banner')), findsNothing);

      // Turn mirroring on with 0 apps allowed -> amber warning appears.
      await tester.tap(find.byKey(const Key('switch_notification_mirror_enabled')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('empty_allowlist_banner')), findsOneWidget);
      expect(find.text('Nenhum app permitido'), findsOneWidget);

      // Enable one app -> warning disappears immediately.
      await tester.ensureVisible(find.byKey(const Key('mirror_app_com.whatsapp')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('mirror_app_com.whatsapp')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('empty_allowlist_banner')), findsNothing);
    });

    testWidgets('sends test notification and displays displayed, paused, and connection error feedback', (tester) async {
      final adapter = _FakeMirrorAdapter(
        permissionGranted: true,
        installedApps: const [
          InstalledAndroidApp(packageName: 'com.whatsapp', appLabel: 'WhatsApp'),
        ],
      );
      final mockClient = _MockCommandClient();
      when(() => mockClient.getMirrorStatus()).thenAnswer(
        (_) async => const NotificationMirrorStatus(isPaused: false),
      );
      final service = NotificationMirroringService(adapter: adapter);
      await service.load();
      await service.setEnabled(true);
      await service.setPackageAllowed('com.whatsapp', true);

      await tester.pumpWidget(wrapPage(service, client: mockClient));
      await tester.pumpAndSettle();

      // 1) Displayed
      when(() => mockClient.mirrorNotification(any())).thenAnswer(
        (_) async => const MirroredNotificationResult(
          accepted: true,
          displayed: true,
          status: 'displayed',
        ),
      );
      await tester.tap(find.byKey(const Key('btn_send_test_notification')));
      await tester.pumpAndSettle();
      expect(find.text('Notificação de teste exibida no Windows.'), findsOneWidget);

      // 2) Paused on Windows
      when(() => mockClient.mirrorNotification(any())).thenAnswer(
        (_) async => const MirroredNotificationResult(
          accepted: true,
          displayed: false,
          status: 'paused',
        ),
      );
      await tester.tap(find.byKey(const Key('btn_send_test_notification')));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Espelhamento pausado no Windows. Retome na bandeja do Windows para ver alertas.',
        ),
        findsOneWidget,
      );
      expect(find.byKey(const Key('windows_paused_banner')), findsOneWidget);

      // 3) Connection failed
      when(() => mockClient.mirrorNotification(any())).thenThrow(
        DioException(
          requestOptions: RequestOptions(path: '/api/v1/notifications/mirror'),
        ),
      );
      await tester.tap(find.byKey(const Key('btn_send_test_notification')));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Não foi possível conectar ao PC para enviar a notificação de teste.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('shows app icons or monograms, hides raw packages unless duplicated, and filters with Todos/Permitidos chips', (tester) async {
      final adapter = _FakeMirrorAdapter(
        permissionGranted: true,
        installedApps: [
          InstalledAndroidApp(
            packageName: 'com.whatsapp',
            appLabel: 'WhatsApp',
            iconBytes: _kSamplePngBytes,
          ),
          const InstalledAndroidApp(
            packageName: 'com.google.android.gm',
            appLabel: 'Gmail',
          ),
          const InstalledAndroidApp(
            packageName: 'com.google.android.apps.messaging',
            appLabel: 'Mensagens',
          ),
          const InstalledAndroidApp(
            packageName: 'com.samsung.messaging',
            appLabel: 'Mensagens',
          ),
        ],
      );
      final service = NotificationMirroringService(adapter: adapter);
      await service.load();
      await service.setPackageAllowed('com.whatsapp', true);
      await service.setPackageAllowed('com.google.android.gm', true);

      await tester.pumpWidget(wrapPage(service));
      await tester.pumpAndSettle();

      // Icon image rendered for WhatsApp, monogram fallback rendered for Gmail.
      expect(find.byType(Image), findsOneWidget);
      expect(find.text('G'), findsOneWidget);

      // Unique labels hide raw package names; duplicate 'Mensagens' labels show package names.
      expect(find.text('com.whatsapp'), findsNothing);
      expect(find.text('com.google.android.gm'), findsNothing);
      expect(find.text('com.google.android.apps.messaging'), findsOneWidget);
      expect(find.text('com.samsung.messaging'), findsOneWidget);

      // Select 'Permitidos' filter chip -> shows only enabled apps.
      await tester.tap(find.byKey(const Key('filter_chip_allowed_apps')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('mirror_app_com.whatsapp')), findsOneWidget);
      expect(find.byKey(const Key('mirror_app_com.google.android.gm')), findsOneWidget);
      expect(
        find.byKey(const Key('mirror_app_com.google.android.apps.messaging')),
        findsNothing,
      );

      // Search respects the active 'Permitidos' filter.
      await tester.enterText(
        find.byKey(const Key('input_search_mirror_apps')),
        'Whats',
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('mirror_app_com.whatsapp')), findsOneWidget);
      expect(find.byKey(const Key('mirror_app_com.google.android.gm')), findsNothing);

      // Switch back to 'Todos' and clear search -> all apps visible again.
      await tester.tap(find.byKey(const Key('filter_chip_all_apps')));
      await tester.enterText(find.byKey(const Key('input_search_mirror_apps')), '');
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('mirror_app_com.google.android.apps.messaging')),
        findsOneWidget,
      );
    });
  });

  group('NotificationMirrorStatus & NotificationsClient', () {
    test('parses both camelCase and PascalCase isPaused JSON payloads', () {
      expect(NotificationMirrorStatus.fromJson({'isPaused': true}).isPaused, isTrue);
      expect(NotificationMirrorStatus.fromJson({'isPaused': false}).isPaused, isFalse);
      expect(NotificationMirrorStatus.fromJson({'IsPaused': true}).isPaused, isTrue);
      expect(NotificationMirrorStatus.fromJson({}).isPaused, isFalse);
    });

    test('getMirrorStatus calls GET /api/v1/notifications/mirror/status', () async {
      final dio = Dio(BaseOptions(baseUrl: 'http://127.0.0.1:4787'));
      String? requestedPath;
      String? requestedMethod;
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            requestedPath = options.path;
            requestedMethod = options.method;
            handler.resolve(
              Response<dynamic>(
                requestOptions: options,
                statusCode: 200,
                data: {'isPaused': true},
              ),
            );
          },
        ),
      );
      final client = CommandClient(baseUrl: 'http://127.0.0.1:4787', dio: dio);
      final status = await client.getMirrorStatus();

      expect(requestedMethod, 'GET');
      expect(requestedPath, '/api/v1/notifications/mirror/status');
      expect(status.isPaused, isTrue);
      client.close(force: true);
    });
  });
}
