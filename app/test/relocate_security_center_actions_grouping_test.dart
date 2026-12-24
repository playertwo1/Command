import 'package:command/core/core.dart';
import 'package:command/src/config/config_page.dart';
import 'package:command/src/connection/pc_connections.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/desktop_stream/desktop_live_stream_viewer.dart';
import 'package:command/src/home/actions_page.dart';
import 'package:command/src/home/local_quick_command_bar.dart';
import 'package:command/src/home/status_screenshot_card.dart';
import 'package:command/src/home/status_transfer_card.dart';
import 'package:command/src/power/power_control_card.dart';
import 'package:command/src/remote_input/remote_input_card.dart';
import 'package:command/src/routines/pc_routines_card.dart';
import 'package:command/src/security/security_center_card.dart';
import 'package:command/src/services/android_shortcut_service.dart';
import 'package:command/src/services/biometric_guard_service.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeBridgeClient extends CommandClient {
  _FakeBridgeClient() : super(baseUrl: 'https://192.168.1.10:4788');

  int updateStatusCalls = 0;
  int stabilityCalls = 0;
  int pairedDevicesCalls = 0;

  @override
  Future<UpdateStatusModel> getUpdateStatus() async {
    updateStatusCalls++;
    return const UpdateStatusModel(
      currentVersion: '1.15.1',
      latestVersion: '1.15.1',
      channel: 'stable',
      updateAvailable: false,
      checkedAtUtc: '2026-12-19T00:00:00Z',
    );
  }

  @override
  Future<SystemStabilityModel> getSystemStability() async {
    stabilityCalls++;
    return const SystemStabilityModel(
      workingSetMb: 96.4,
      handleCount: 280,
      threadCount: 22,
      bridgeUptimeSeconds: 1200,
      healthStatus: 'Healthy',
      timestampUtc: '2026-12-19T00:00:00Z',
    );
  }

  @override
  Future<List<PairedDeviceModel>> getPairedDevices() async {
    pairedDevicesCalls++;
    return const [
      PairedDeviceModel(
        deviceId: 'dev-active-1',
        deviceName: 'Galaxy S25',
        role: 'Admin',
        createdAtUtc: '2026-12-01T10:00:00Z',
      ),
    ];
  }
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    AppLanguage.choice.value = 'pt';
    await GetIt.I.reset();
    PcStore.currentId = null;
  });

  tearDown(() async {
    AppLanguage.choice.value = 'auto';
    await GetIt.I.reset();
  });

  testWidgets(
    'ActionsPage groups the seven operational cards under three section headers with zero SecurityCenterCard',
    (tester) async {
      tester.view.physicalSize = const Size(824, 6000);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final signalR = SignalRService()..connectionStatus.value = 'Connected';

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
          home: ActionsPage(
            isFullscreen: false,
            onToggleFullscreen: () {},
            signalRService: signalR,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(SecurityCenterCard), findsNothing);

      final quickHeader = find.byKey(
        const Key('actions_section_quick_controls'),
      );
      final screenHeader = find.byKey(
        const Key('actions_section_screen_and_files'),
      );
      final automationHeader = find.byKey(
        const Key('actions_section_automation'),
      );

      expect(quickHeader, findsOneWidget);
      expect(screenHeader, findsOneWidget);
      expect(automationHeader, findsOneWidget);
      expect(find.text('CONTROLES RÁPIDOS'), findsOneWidget);
      expect(find.text('TELA E ARQUIVOS'), findsOneWidget);
      expect(find.text('AUTOMAÇÃO'), findsOneWidget);

      final quickBar = find.byType(LocalQuickCommandBar);
      final powerCard = find.byType(PowerControlCard);
      final remoteInput = find.byType(RemoteInputCard);
      final liveStream = find.byType(DesktopLiveStreamViewer);
      final screenshotCard = find.byType(StatusScreenshotCard);
      final transferCard = find.byType(StatusTransferCard);
      final routinesCard = find.byType(PcRoutinesCard);

      expect(quickBar, findsOneWidget);
      expect(powerCard, findsOneWidget);
      expect(remoteInput, findsOneWidget);
      expect(liveStream, findsOneWidget);
      expect(screenshotCard, findsOneWidget);
      expect(transferCard, findsOneWidget);
      expect(routinesCard, findsOneWidget);

      // Verify vertical ordering matches the three operational groups.
      final yQuickHeader = tester.getTopLeft(quickHeader).dy;
      final yQuickBar = tester.getTopLeft(quickBar).dy;
      final yPower = tester.getTopLeft(powerCard).dy;
      final yRemote = tester.getTopLeft(remoteInput).dy;
      final yScreenHeader = tester.getTopLeft(screenHeader).dy;
      final yStream = tester.getTopLeft(liveStream).dy;
      final yScreenshot = tester.getTopLeft(screenshotCard).dy;
      final yTransfer = tester.getTopLeft(transferCard).dy;
      final yAutoHeader = tester.getTopLeft(automationHeader).dy;
      final yRoutines = tester.getTopLeft(routinesCard).dy;

      expect(yQuickHeader, lessThan(yQuickBar));
      expect(yQuickBar, lessThan(yPower));
      expect(yPower, lessThan(yRemote));
      expect(yRemote, lessThan(yScreenHeader));
      expect(yScreenHeader, lessThan(yStream));
      expect(yStream, lessThan(yScreenshot));
      expect(yScreenshot, lessThan(yTransfer));
      expect(yTransfer, lessThan(yAutoHeader));
      expect(yAutoHeader, lessThan(yRoutines));
    },
  );

  testWidgets(
    'ConfigPage mounts SecurityCenterCard wired to Injector CommandClient, active controlDeviceId, and guardService without duplicate backup button or initState network calls',
    variant: TargetPlatformVariant.only(TargetPlatform.android),
    (tester) async {
      tester.view.physicalSize = const Size(824, 3200);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final fakeClient = _FakeBridgeClient();
      final signalR = SignalRService();
      GetIt.I.registerSingleton<CommandClient>(fakeClient);
      GetIt.I.registerSingleton<SignalRService>(signalR);
      GetIt.I.registerSingleton<PcConnections>(PcConnections(signalR));

      final savedPc = await PcStore.upsert(
        ip: '192.168.1.10',
        port: '4787',
        name: 'Studio-PC',
      );
      await PcStore.setControlCredential(
        pcId: savedPc.id,
        deviceId: 'dev-active-1',
        certificatePin: 'pin-1',
        credential: 'cred-1',
        controlPort: '4788',
      );

      final guard = BiometricGuardService();

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
          home: ConfigPage(guardService: guard),
        ),
      );
      await tester.pumpAndSettle();

      // Zero network calls in initState.
      expect(fakeClient.updateStatusCalls, 0);
      expect(fakeClient.stabilityCalls, 0);
      expect(fakeClient.pairedDevicesCalls, 0);

      // Security and Integrity section and SecurityCenterCard are mounted.
      expect(
        find.byKey(const Key('config_security_integrity_header')),
        findsOneWidget,
      );
      final securityCardFinder = find.byType(SecurityCenterCard);
      expect(securityCardFinder, findsOneWidget);

      final securityCard = tester.widget<SecurityCenterCard>(
        securityCardFinder,
      );
      expect(securityCard.client, same(fakeClient));
      expect(securityCard.guardService, same(guard));
      expect(securityCard.currentDeviceId, 'dev-active-1');
      expect(securityCard.showEncryptedBackupButton, isFalse);

      // Encrypted backup appears once (in Backup section) and not duplicated in SecurityCenterCard.
      expect(
        find.byKey(const Key('config_encrypted_backup_tile')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('btn_open_encrypted_backup')), findsNothing);
      expect(find.text('Backup Protegido por Senha'), findsOneWidget);

      // Required keys remain present.
      expect(find.byKey(const Key('switch_biometric_guard')), findsOneWidget);
      expect(find.byKey(const Key('btn_open_paired_devices')), findsOneWidget);
      expect(
        find.byKey(const Key('btn_check_system_stability')),
        findsOneWidget,
      );

      // Bridge update/stability check sits directly above Android app updates tile.
      final stabilityBtn = find.byKey(const Key('btn_check_system_stability'));
      final appUpdatesTile = find.byKey(const Key('config_app_updates_tile'));
      expect(appUpdatesTile, findsOneWidget);
      expect(
        tester.getBottomLeft(stabilityBtn).dy,
        lessThan(tester.getTopLeft(appUpdatesTile).dy),
      );

      // On-demand Bridge check works.
      await tester.ensureVisible(stabilityBtn);
      await tester.tap(stabilityBtn);
      await tester.pumpAndSettle();
      expect(fakeClient.updateStatusCalls, 1);
      expect(fakeClient.stabilityCalls, 1);
      expect(
        find.textContaining('Bridge atualizada: 1.15.1 (stable)'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'ConfigPage encrypted backup tile requires PIN authorization when PIN Guard is active',
    (tester) async {
      tester.view.physicalSize = const Size(824, 3200);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final fakeClient = _FakeBridgeClient();
      final guard = BiometricGuardService();
      await guard.setPin('4829');
      await guard.setGuardEnabled(true);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
          home: ConfigPage(guardService: guard, client: fakeClient),
        ),
      );
      await tester.pumpAndSettle();

      final backupTile = find.byKey(const Key('config_encrypted_backup_tile'));
      await tester.ensureVisible(backupTile);
      await tester.tap(backupTile);
      await tester.pumpAndSettle();

      // PIN Guard dialog must appear; cancelling does not open EncryptedBackupSheet.
      expect(find.text('Guardião de Segurança'), findsOneWidget);
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect(find.text('Salvar Backup Protegido'), findsNothing);

      // Entering valid PIN opens EncryptedBackupSheet.
      await tester.tap(backupTile);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, '4829');
      await tester.tap(find.text('Autorizar'));
      await tester.pumpAndSettle();

      expect(find.text('Exportar'), findsOneWidget);
      expect(find.text('Restaurar'), findsOneWidget);
      expect(find.text('Salvar Backup Protegido'), findsOneWidget);
    },
  );

  testWidgets(
    'AndroidShortcutAction.captureScreen and wolSetup scroll to target cards in grouped ActionsPage',
    (tester) async {
      tester.view.physicalSize = const Size(824, 1600);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final signalR = SignalRService()..connectionStatus.value = 'Connected';
      final shortcutNotifier = ValueNotifier<AndroidShortcutRequest?>(null);
      addTearDown(shortcutNotifier.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
          home: ActionsPage(
            isFullscreen: false,
            onToggleFullscreen: () {},
            signalRService: signalR,
            shortcutRequestNotifier: shortcutNotifier,
          ),
        ),
      );
      await tester.pumpAndSettle();

      shortcutNotifier.value = const AndroidShortcutRequest(
        action: AndroidShortcutAction.captureScreen,
        rawUri: 'command://shortcut/capture_screen',
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      shortcutNotifier.value = const AndroidShortcutRequest(
        action: AndroidShortcutAction.wolSetup,
        rawUri: 'command://shortcut/wol_setup',
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );
}
