import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/services/android_background_bridge.dart';
import 'package:command/src/services/health_alert_service.dart';
import 'package:command/src/services/health_report_generator.dart';
import 'package:command/src/services/mobile_notification_service.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:command/src/services/wake_on_lan_service.dart';
import 'package:command/src/stream_deck/actions/editors/action_editor.dart';
import 'package:command/src/stream_deck/actions/editors/hotkey_action_editor.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _CapturedOsNotification {
  const _CapturedOsNotification({
    required this.channelId,
    required this.channelName,
    required this.channelDescription,
    required this.title,
    required this.body,
    required this.actions,
  });

  final String channelId;
  final String channelName;
  final String channelDescription;
  final String title;
  final String body;
  final List<NotificationActionItem> actions;
}

class _CapturingNotificationAdapter implements NotificationPlatformAdapter {
  final List<_CapturedOsNotification> shown = [];

  @override
  Future<void> initialize({
    required void Function(String? payload) onNotificationTap,
    required void Function(String actionId, String? payload)
    onNotificationAction,
  }) async {}

  @override
  Future<bool> requestPermission() async => true;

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
      _CapturedOsNotification(
        channelId: channelId,
        channelName: channelName,
        channelDescription: channelDescription,
        title: title,
        body: body,
        actions: actions,
      ),
    );
  }

  @override
  Future<void> cancel(int id) async {}
}

void main() {
  setUp(() {
    AppLanguage.choice.value = 'en';
    SharedPreferences.setMockInitialValues({'app_language': 'en'});
  });

  tearDown(() {
    AppLanguage.choice.value = 'pt';
  });

  group('English localization across background & system services', () {
    test('AppLanguage.load restores persisted English preference', () async {
      AppLanguage.choice.value = 'pt';
      await AppLanguage.load();
      expect(AppLanguage.current.value, 'en');
    });

    test(
      'MobileNotificationService emits English channels and media controls',
      () async {
        final adapter = _CapturingNotificationAdapter();
        final service = MobileNotificationService(adapter: adapter);
        await service.initialize(requestPermission: true);

        service.notifyCriticalAlert(title: 'High CPU', message: '95%');
        service.notifyJobCompleted(title: 'Done', message: 'Saved');
        await service.showMediaControlsNotification(
          title: '',
          artist: null,
          isPlaying: true,
        );
        await Future<void>.delayed(Duration.zero);

        expect(adapter.shown.length, 3);
        expect(adapter.shown[0].channelName, 'Critical PC Alerts');
        expect(
          adapter.shown[0].channelDescription,
          'PC temperature, CPU, RAM, disk, and battery alerts.',
        );
        expect(adapter.shown[1].channelName, 'Transfers & Actions');
        expect(
          adapter.shown[1].channelDescription,
          'Completion of file transfers, routines, and quick actions.',
        );
        expect(adapter.shown[2].channelName, 'PC Media Controls');
        expect(adapter.shown[2].title, 'PC Media');
        expect(adapter.shown[2].body, 'Playing on PC');
        expect(adapter.shown[2].actions.map((a) => a.title).toList(), [
          'Previous',
          'Pause',
          'Next',
        ]);
      },
    );

    test(
      'BackgroundActionExecutor emits English messages and notifications',
      () async {
        final adapter = _CapturingNotificationAdapter();
        final notifications = MobileNotificationService(adapter: adapter);
        await notifications.initialize(requestPermission: true);

        final noPcExecutor = BackgroundActionExecutor(
          loadCurrentPc: () async => null,
          notificationService: notifications,
        );
        final noPcResult = await noPcExecutor.execute('wake_on_lan');
        expect(noPcResult.ok, isFalse);
        expect(
          noPcResult.message,
          'No paired PC. Open Command to pair your PC.',
        );

        const pc = SavedPc(
          id: 'pc-1',
          name: 'StudioPC',
          ip: '192.168.1.50',
          port: '4787',
          apiKey: 'test-key',
          wolConfig: WakeOnLanConfig(
            macAddress: 'AA:BB:CC:DD:EE:FF',
            broadcastIp: '192.168.1.255',
            wolPort: 9,
          ),
        );

        final wolExecutor = BackgroundActionExecutor(
          loadCurrentPc: () async => pc,
          wakeSender: (packet, targetIp, port) async => packet.length,
          notificationService: notifications,
        );
        final wolResult = await wolExecutor.execute('wake_on_lan');
        expect(wolResult.ok, isTrue);
        expect(wolResult.message, 'Wake-on-LAN packet sent to StudioPC.');

        final unknownResult = await wolExecutor.execute('unknown_cmd');
        expect(unknownResult.ok, isFalse);
        expect(unknownResult.message, 'Unknown action: unknown_cmd');
      },
    );

    test(
      'WakeOnLanService emits English diagnostics and verification summaries',
      () async {
        final missingMac = WakeOnLanService.diagnoseTarget(
          targetName: 'WorkPC',
        );
        expect(missingMac.title, 'Wake-on-LAN not configured');
        expect(
          missingMac.message,
          contains('No MAC address saved for "WorkPC"'),
        );
        expect(missingMac.steps.first, contains('Ethernet cable'));

        final tailscale = WakeOnLanService.diagnoseTarget(
          targetName: 'WorkPC',
          macAddress: 'AA:BB:CC:DD:EE:FF',
          targetIp: '100.64.1.10',
        );
        expect(tailscale.title, 'Tailscale / VPN network detected');
        expect(tailscale.message, contains('Tailscale does not carry'));

        final verify = await WakeOnLanService.wakeAndVerify(
          targetName: 'WorkPC',
          macAddress: 'AA:BB:CC:DD:EE:FF',
          sender: (packet, ip, port) async => packet.length,
          probeConnection: () async => true,
          pollInterval: Duration.zero,
          maxAttempts: 1,
        );
        expect(verify.status, WakeVerificationStatus.confirmed);
        expect(
          verify.summary,
          'WorkPC is responding again on the paired connection.',
        );
      },
    );

    test('HealthAlertService emits English alert titles and messages', () {
      final adapter = _CapturingNotificationAdapter();
      final notifications = MobileNotificationService(adapter: adapter);
      final alerts = HealthAlertService(notificationService: notifications);

      alerts.evaluate(
        SystemStats(
          cpuUsage: 95.0,
          ramUsage: 92.0,
          diskUsage: 98.0,
          cpuTempC: 91.0,
          hasBattery: true,
          isCharging: false,
          batteryPercent: 10,
        ),
      );

      final titles = alerts.activeAlerts.map((a) => a.title).toSet();
      expect(
        titles,
        containsAll([
          'Critical CPU',
          'High RAM',
          'Overheating',
          'Disk Almost Full',
          'Low PC Battery',
        ]),
      );
      for (final alert in alerts.activeAlerts) {
        expect(alert.message, contains('threshold:'));
        expect(alert.message, isNot(contains('limiar')));
      }
    });

    test('HealthReportGenerator emits English Markdown and JSON fallback', () {
      final input = HealthReportInput(
        stats: SystemStats(
          cpuUsage: 42.0,
          ramUsage: 50.0,
          diskUsage: 60.0,
          hasBattery: true,
          isCharging: true,
          batteryPercent: 80,
        ),
      );

      final jsonMap = HealthReportGenerator.generateJsonMap(input);
      expect((jsonMap['pc'] as Map)['name'], 'Unknown');

      final md = HealthReportGenerator.generateMarkdown(input);
      expect(md, contains('# System Health Report — Command'));
      expect(md, contains('## 1. Hardware Telemetry'));
      expect(md, contains('## 2. Storage & Volumes'));
      expect(md, contains('## 3. Top Running Processes'));
      expect(md, contains('Charging'));
      expect(md, isNot(contains('Relatório de Saúde')));
      expect(md, isNot(contains('Desconhecido')));
    });

    testWidgets('HotkeyActionEditor renders English preset labels', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: HotkeyActionEditor(
                args: ActionEditorArgs(
                  initial: const {'keys': 'Win+D'},
                  onChanged: (_) {},
                  suggestLabel: (_) {},
                  suggestIcon: (_) {},
                  remote: true,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Common shortcuts'), findsOneWidget);
      expect(find.text('Desktop (Win+D)'), findsOneWidget);
      expect(find.text('Área de trabalho (Win+D)'), findsNothing);
    });
  });
}
