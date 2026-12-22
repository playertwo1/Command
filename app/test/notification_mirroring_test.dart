import 'package:command/core/core.dart';
import 'package:command/src/config/notification_mirroring_settings_page.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/services/android_background_bridge.dart';
import 'package:command/src/services/notification_mirroring_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
    Widget wrapPage(NotificationMirroringService service) {
      return MaterialApp(
        theme: ThemeData.dark(useMaterial3: true),
        home: NotificationMirroringSettingsPage(service: service),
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
  });
}
