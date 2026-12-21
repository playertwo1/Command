import 'dart:async';

import 'package:command/core/core.dart';
import 'package:command/src/config/notification_mirroring_settings_page.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/services/android_background_bridge.dart';
import 'package:command/src/services/notification_mirroring_service.dart';
import 'package:flutter/services.dart';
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
  Exception? getInstalledAppsError;
  Exception? isPermissionGrantedError;
  Exception? syncConfigError;
  Future<List<InstalledAndroidApp>> Function()? onGetInstalledApps;
  int openSettingsCalls = 0;
  int getInstalledAppsCalls = 0;
  bool? lastSyncedEnabled;
  Set<String>? lastSyncedPackages;
  Map<String, Object?>? lastSyncedTarget;
  int clearTargetCalls = 0;

  @override
  Future<bool> isPermissionGranted() async {
    if (isPermissionGrantedError != null) {
      throw isPermissionGrantedError!;
    }
    return permissionGranted;
  }

  @override
  Future<bool> openPermissionSettings() async {
    openSettingsCalls++;
    return openSettingsResult;
  }

  @override
  Future<List<InstalledAndroidApp>> getInstalledApps() async {
    getInstalledAppsCalls++;
    if (onGetInstalledApps != null) {
      return onGetInstalledApps!();
    }
    if (getInstalledAppsError != null) {
      throw getInstalledAppsError!;
    }
    return installedApps;
  }

  @override
  Future<void> syncConfig({
    required bool enabled,
    required Set<String> allowedPackages,
  }) async {
    if (syncConfigError != null) {
      throw syncConfigError!;
    }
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

    test('propagates SharedPreferences and platform errors while rolling back state', () async {
      final adapter = _FakeMirrorAdapter(permissionGranted: true);
      final failingLoadService = NotificationMirroringService(
        adapter: adapter,
        prefsProvider: () async => throw StateError('prefs unavailable'),
      );

      await expectLater(failingLoadService.load(), throwsStateError);
      expect(failingLoadService.isEnabled, isFalse);
      expect(failingLoadService.allowedPackages, isEmpty);

      adapter.getInstalledAppsError = PlatformException(
        code: 'GET_INSTALLED_APPS_FAILED',
        message: 'PackageManager failed',
      );
      await expectLater(
        failingLoadService.getInstalledApps(),
        throwsA(isA<PlatformException>()),
      );

      // Sync failure rolls back enabled and allowlist mutations.
      adapter.getInstalledAppsError = null;
      final service = NotificationMirroringService(adapter: adapter);
      await service.load();

      adapter.syncConfigError = PlatformException(
        code: 'SET_CONFIG_FAILED',
        message: 'Native sync failed',
      );
      await expectLater(
        service.setEnabled(true),
        throwsA(isA<PlatformException>()),
      );
      expect(service.isEnabled, isFalse);

      await expectLater(
        service.setPackageAllowed('com.whatsapp', true),
        throwsA(isA<PlatformException>()),
      );
      expect(service.allowedPackages, isEmpty);
    });

    test('MethodChannelNotificationMirrorAdapter no-ops gracefully on non-Android', () async {
      const adapter = MethodChannelNotificationMirrorAdapter();
      expect(await adapter.isPermissionGranted(), isFalse);
      expect(await adapter.openPermissionSettings(), isFalse);
      expect(await adapter.getInstalledApps(), isEmpty);
      await expectLater(
        adapter.syncConfig(enabled: true, allowedPackages: {'com.whatsapp'}),
        completes,
      );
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
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('completes pending opt-in automatically on AppLifecycleState.resumed when granted', (tester) async {
      final adapter = _FakeMirrorAdapter(
        permissionGranted: false,
        installedApps: const [
          InstalledAndroidApp(packageName: 'com.whatsapp', appLabel: 'WhatsApp'),
        ],
      );
      final service = NotificationMirroringService(adapter: adapter);

      await tester.pumpWidget(wrapPage(service));
      await tester.pumpAndSettle();

      // Tapping master switch opens Android Settings with no premature error SnackBar.
      await tester.tap(find.byKey(const Key('switch_notification_mirror_enabled')));
      await tester.pumpAndSettle();

      expect(adapter.openSettingsCalls, 1);
      expect(service.isEnabled, isFalse);
      expect(find.byType(SnackBar), findsNothing);

      // User grants permission in Android Settings and returns to Command.
      adapter.permissionGranted = true;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();

      expect(service.isEnabled, isTrue);
      final masterSwitch = tester.widget<SwitchListTile>(
        find.byKey(const Key('switch_notification_mirror_enabled')),
      );
      expect(masterSwitch.value, isTrue);
      expect(find.text('Acesso às notificações concedido'), findsOneWidget);
      expect(
        find.text('Acesso concedido. Espelhamento de notificações ativado.'),
        findsOneWidget,
      );
    });

    testWidgets('clears pending opt-in and shows guidance when permission is still denied on resume', (tester) async {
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

      // User backs out of Android Settings without granting access.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();

      expect(service.isEnabled, isFalse);
      expect(
        find.text('Conceda o acesso às notificações do Android para ativar o espelhamento.'),
        findsOneWidget,
      );

      // Pending flag was cleared: a later resume with permission granted should NOT auto-enable.
      adapter.permissionGranted = true;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();

      expect(service.isEnabled, isFalse);
      expect(find.text('Acesso às notificações concedido'), findsOneWidget);
    });

    testWidgets('manual refresh disables button, shows progress, and re-enables on completion', (tester) async {
      final refreshCompleter = Completer<List<InstalledAndroidApp>>();
      var loadCount = 0;
      final adapter = _FakeMirrorAdapter(
        permissionGranted: true,
        installedApps: const [
          InstalledAndroidApp(packageName: 'com.whatsapp', appLabel: 'WhatsApp'),
        ],
      );
      adapter.onGetInstalledApps = () {
        loadCount++;
        if (loadCount == 1) {
          return Future.value(adapter.installedApps);
        }
        return refreshCompleter.future;
      };

      final service = NotificationMirroringService(adapter: adapter);

      await tester.pumpWidget(wrapPage(service));
      await tester.pumpAndSettle();
      expect(loadCount, 1);

      // Tap manual refresh button.
      await tester.tap(find.byKey(const Key('btn_refresh_notification_permission')));
      await tester.pump();

      final disabledButton = tester.widget<IconButton>(
        find.byKey(const Key('btn_refresh_notification_permission')),
      );
      expect(disabledButton.onPressed, isNull);
      expect(
        find.byKey(const Key('notification_mirror_refresh_progress')),
        findsOneWidget,
      );

      // Duplicate tap while refreshing is ignored.
      await tester.tap(
        find.byKey(const Key('btn_refresh_notification_permission')),
        warnIfMissed: false,
      );
      await tester.pump();
      expect(loadCount, 2);

      // Complete refresh.
      refreshCompleter.complete(const [
        InstalledAndroidApp(packageName: 'com.whatsapp', appLabel: 'WhatsApp'),
        InstalledAndroidApp(packageName: 'com.signal', appLabel: 'Signal'),
      ]);
      await tester.pumpAndSettle();

      final reEnabledButton = tester.widget<IconButton>(
        find.byKey(const Key('btn_refresh_notification_permission')),
      );
      expect(reEnabledButton.onPressed, isNotNull);
      expect(
        find.byKey(const Key('notification_mirror_refresh_progress')),
        findsNothing,
      );
      await tester.scrollUntilVisible(
        find.byKey(const Key('mirror_app_com.signal')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.byKey(const Key('mirror_app_com.signal')), findsOneWidget);
    });

    testWidgets('native getInstalledApps error renders SectionStateView error with working retry', (tester) async {
      final adapter = _FakeMirrorAdapter(
        permissionGranted: true,
        installedApps: const [
          InstalledAndroidApp(packageName: 'com.whatsapp', appLabel: 'WhatsApp'),
        ],
      );
      adapter.getInstalledAppsError = PlatformException(
        code: 'GET_INSTALLED_APPS_FAILED',
        message: 'PackageManager query failed',
      );
      final service = NotificationMirroringService(adapter: adapter);

      await tester.pumpWidget(wrapPage(service));
      await tester.pumpAndSettle();

      final errorView = tester.widget<SectionStateView>(
        find.byKey(const Key('notification_mirror_error_state')),
      );
      expect(errorView.kind, SectionStateKind.error);
      expect(
        find.text('Nenhum aplicativo elegível encontrado neste dispositivo.'),
        findsNothing,
      );

      // Clear error and retry.
      adapter.getInstalledAppsError = null;
      await tester.ensureVisible(find.text('Tentar novamente'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Tentar novamente'));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('notification_mirror_error_state')),
        findsNothing,
      );
      expect(find.byKey(const Key('mirror_app_com.whatsapp')), findsOneWidget);
    });

    testWidgets('SharedPreferences failure renders SectionStateView error with working retry', (tester) async {
      var shouldFailPrefs = true;
      final adapter = _FakeMirrorAdapter(
        permissionGranted: true,
        installedApps: const [
          InstalledAndroidApp(packageName: 'com.whatsapp', appLabel: 'WhatsApp'),
        ],
      );
      final service = NotificationMirroringService(
        adapter: adapter,
        prefsProvider: () async {
          if (shouldFailPrefs) {
            throw StateError('storage error');
          }
          return SharedPreferences.getInstance();
        },
      );

      await tester.pumpWidget(wrapPage(service));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.byKey(const Key('notification_mirror_error_state')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      final errorView = tester.widget<SectionStateView>(
        find.byKey(const Key('notification_mirror_error_state')),
      );
      expect(errorView.kind, SectionStateKind.error);

      // Recover storage and retry.
      shouldFailPrefs = false;
      await tester.ensureVisible(find.text('Tentar novamente'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Tentar novamente'));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('notification_mirror_error_state')),
        findsNothing,
      );
      expect(find.byKey(const Key('mirror_app_com.whatsapp')), findsOneWidget);
    });

    testWidgets('search field shows clear button and resets filter, with empty-search state', (tester) async {
      final adapter = _FakeMirrorAdapter(
        permissionGranted: true,
        installedApps: const [
          InstalledAndroidApp(packageName: 'com.whatsapp', appLabel: 'WhatsApp'),
          InstalledAndroidApp(packageName: 'com.bank.app', appLabel: 'Bank'),
        ],
      );
      final service = NotificationMirroringService(adapter: adapter);

      await tester.pumpWidget(wrapPage(service));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('btn_clear_search_mirror_apps')), findsNothing);

      // Enter non-matching query.
      await tester.enterText(
        find.byKey(const Key('input_search_mirror_apps')),
        'NonExistentApp',
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('btn_clear_search_mirror_apps')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('notification_mirror_empty_search_state')),
        findsOneWidget,
      );

      // Tap clear button in search field.
      await tester.tap(find.byKey(const Key('btn_clear_search_mirror_apps')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('btn_clear_search_mirror_apps')), findsNothing);
      expect(find.byKey(const Key('mirror_app_com.whatsapp')), findsOneWidget);
      await tester.scrollUntilVisible(
        find.byKey(const Key('mirror_app_com.bank.app')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.byKey(const Key('mirror_app_com.bank.app')), findsOneWidget);
    });

    testWidgets('renders lazily with CustomScrollView + SliverList and exposes WCAG heading and live-region semantics', (tester) async {
      final semanticsHandle = tester.ensureSemantics();
      try {
        final manyApps = List<InstalledAndroidApp>.generate(
          60,
          (i) => InstalledAndroidApp(
            packageName: 'com.example.app$i',
            appLabel: 'App $i',
          ),
        );
        final adapter = _FakeMirrorAdapter(
          permissionGranted: true,
          installedApps: manyApps,
        );
        final service = NotificationMirroringService(adapter: adapter);

        await tester.pumpWidget(wrapPage(service));
        await tester.pumpAndSettle();

        // Lazy sliver architecture: far-off-screen items are not built yet.
        expect(find.byType(CustomScrollView), findsOneWidget);
        expect(find.byType(SliverList), findsWidgets);
        expect(find.byKey(const Key('mirror_app_com.example.app0')), findsOneWidget);
        expect(find.byKey(const Key('mirror_app_com.example.app59')), findsNothing);

        // Permission status uses StatusBanner wrapped in AccessibleStatusRegion.
        expect(
          find.byKey(const Key('notification_permission_card')),
          findsOneWidget,
        );
        expect(
          tester.widget<StatusBanner>(
            find.byKey(const Key('notification_permission_card')),
          ).tone,
          StatusBannerTone.success,
        );
        expect(find.byType(AccessibleStatusRegion), findsOneWidget);

        // Section heading uses AccessibleSectionHeader with Semantics(header: true).
        expect(find.byType(AccessibleSectionHeader), findsOneWidget);
        final headerSemantics = tester.getSemantics(find.text('Apps permitidos'));
        expect(headerSemantics.flagsCollection.isHeader, isTrue);

        // Live region semantics is exposed on the permission status region.
        final statusRegionSemantics = tester.getSemantics(
          find.byType(AccessibleStatusRegion),
        );
        expect(statusRegionSemantics.flagsCollection.isLiveRegion, isTrue);
      } finally {
        semanticsHandle.dispose();
      }
    });
  });
}
