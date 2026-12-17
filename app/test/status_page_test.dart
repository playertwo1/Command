import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/home/status_page.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('StatusPage exibe métricas de telemetria e estado de conexão',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final signalR = SignalRService();
    signalR.connectionStatus.value = 'Connected';
    signalR.systemStats.value = SystemStats(
      cpuUsage: 25.4,
      ramUsage: 60.0,
      ramTotal: 16384,
      ramAvailable: 6553.6,
      diskUsage: 42.1,
      diskTotalGb: 500.0,
      diskAvailableGb: 289.5,
      netDown: 1250.5,
      netUp: 85.0,
      gpuUsage: 18.0,
      uptimeSeconds: 7320, // 2h 2m
    );

    await tester.pumpWidget(
      MaterialApp(
        home: StatusPage(
          isFullscreen: false,
          onToggleFullscreen: () {},
          signalRService: signalR,
        ),
      ),
    );

    // Header e status
    expect(find.text('Status'), findsOneWidget);
    expect(find.text('Online'), findsOneWidget);

    // Métricas de Hardware
    expect(find.text('CPU'), findsOneWidget);
    expect(find.text('25.4%'), findsOneWidget);

    expect(find.text('RAM'), findsOneWidget);
    expect(find.text('60.0%'), findsOneWidget);

    expect(find.text('Disco'), findsOneWidget);
    expect(find.text('42.1%'), findsOneWidget);

    expect(find.text('GPU'), findsOneWidget);
    expect(find.text('18.0%'), findsOneWidget);

    // Rede e Uptime
    expect(find.text('Rede'), findsOneWidget);
    expect(find.text('1250.5 KB/s'), findsOneWidget);
    expect(find.text('85.0 KB/s'), findsOneWidget);

    expect(find.text('Tempo ligado'), findsOneWidget);
    expect(find.text('2h 2m'), findsOneWidget);
  });

  testWidgets(
      'StatusPage renderiza nomes longos, discos e 4 métricas em 320x640 com fonte 1.5x sem overflow',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    await PcStore.upsert(
      name: 'Notebook Secundário',
      ip: '192.168.100.246',
      port: '4787',
    );
    await PcStore.upsert(
      name: 'Workstation Principal de Edição de Vídeo Ultra Longa',
      ip: '192.168.100.245',
      port: '4787',
    );

    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final signalR = SignalRService();
    signalR.connectionStatus.value = 'Connected';
    signalR.systemStats.value = SystemStats(
      cpuUsage: 78.4,
      ramUsage: 82.6,
      ramTotal: 32768,
      ramAvailable: 5701.6,
      diskUsage: 68.5,
      diskTotalGb: 2000.0,
      diskAvailableGb: 630.0,
      netDown: 12450.5,
      netUp: 3210.0,
      gpuUsage: 64.2,
      cpuTempC: 71.0,
      gpuTempC: 78.5,
      hasBattery: true,
      batteryPercent: 84,
      isCharging: true,
      uptimeSeconds: 18540,
      disks: [
        DiskVolume(
          name: 'C:',
          label: 'Sistema Operacional Windows Principal NVMe',
          totalGb: 1000.0,
          availableGb: 250.0,
          usagePercent: 75.0,
        ),
        DiskVolume(
          name: 'D:',
          label: 'Projetos Audiovisuais e Backups Criptografados',
          totalGb: 4000.0,
          availableGb: 1200.0,
          usagePercent: 70.0,
        ),
      ],
    );

    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: const TextScaler.linear(1.5),
          ),
          child: child!,
        ),
        home: StatusPage(
          isFullscreen: false,
          onToggleFullscreen: () {},
          signalRService: signalR,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);

    final listFinder = find.byType(Scrollable).first;
    for (final label in ['CPU', 'RAM', 'Disco', 'GPU', 'Volumes de Disco']) {
      await tester.scrollUntilVisible(
        find.text(label),
        200,
        scrollable: listFinder,
      );
      await tester.pumpAndSettle();
      expect(find.text(label), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });
}
