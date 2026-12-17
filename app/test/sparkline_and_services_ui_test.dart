import 'package:command/core/core.dart';
import 'package:command/src/home/actions_page.dart';
import 'package:command/src/home/metric_sparkline.dart';
import 'package:command/src/home/status_page.dart';
import 'package:command/src/power/power_control_card.dart';
import 'package:command/src/routines/workspace_routines_card.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakeDiagnosticsClient extends CommandClient {
  FakeDiagnosticsClient() : super(baseUrl: 'http://localhost:4787');

  int getServicesCallCount = 0;
  int getRoutinesCallCount = 0;
  int executeRoutineCallCount = 0;
  int getTopProcessesCallCount = 0;

  List<WindowsServiceItem> mockServices = [
    const WindowsServiceItem(
      name: 'Tailscale',
      displayName: 'Tailscale Service',
      status: 'Running',
      isRunning: true,
    ),
    const WindowsServiceItem(
      name: 'Spooler',
      displayName: 'Print Spooler',
      status: 'Stopped',
      isRunning: false,
    ),
    const WindowsServiceItem(
      name: 'docker',
      displayName: 'Docker Engine',
      status: 'NotFound',
      isRunning: false,
    ),
  ];

  TopProcessesData mockTopProcesses = const TopProcessesData(
    byMemory: [
      TopProcessItem(
        pid: 10420,
        name: 'qemu-system-x86_64',
        memoryMb: 3512.8,
        cpuPercent: 2.1,
      ),
      TopProcessItem(
        pid: 8840,
        name: 'chrome',
        memoryMb: 1240.5,
        cpuPercent: 1.0,
      ),
    ],
    byCpu: [
      TopProcessItem(
        pid: 22100,
        name: 'Antigravity',
        memoryMb: 850.2,
        cpuPercent: 18.5,
      ),
      TopProcessItem(
        pid: 5432,
        name: 'Code',
        memoryMb: 420.0,
        cpuPercent: 5.4,
      ),
    ],
  );

  @override
  Future<List<AllowedApp>> getApps() async => [];

  @override
  Future<List<CommandJob>> getJobs({String? deviceId, int limit = 50}) async => [];

  @override
  Future<List<TransferItem>> listOutboundTransfers({String? deviceId}) async => [];

  @override
  Future<List<WindowsServiceItem>> getServices({List<String>? names}) async {
    getServicesCallCount++;
    return mockServices;
  }

  @override
  Future<List<RoutineDefinitionData>> getRoutines() async {
    getRoutinesCallCount++;
    return const [];
  }

  @override
  Future<RoutineExecutionResult> executeRoutine(
    String id, {
    bool confirmed = false,
    String? deviceId,
  }) async {
    executeRoutineCallCount++;
    return RoutineExecutionResult(
      routineId: id,
      routineName: 'Removed',
      overallStatus: 'failed',
      stepResults: const [],
    );
  }

  @override
  Future<TopProcessesData> getTopProcesses({int count = 5}) async {
    getTopProcessesCallCount++;
    return mockTopProcesses;
  }

  @override
  Future<PingResult> ping() async => PingResult(
        hostName: 'TEST-HOST',
        status: 'ok',
        serverTimeUtc: DateTime.now().toUtc(),
        latencyMs: 15,
      );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Fase S5 — Sparklines 60s, Serviços Windows e Top Processos', () {
    testWidgets('MetricSparkline renderiza sem erros com diferentes quantidades de dados',
        (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                MetricSparkline(values: [10.0, 25.0, 50.0, 75.0, 40.0]),
                MetricSparkline(values: [55.0]),
                MetricSparkline(values: []),
              ],
            ),
          ),
        ),
      );

      expect(find.byType(MetricSparkline), findsNWidgets(3));
      expect(find.byType(CustomPaint), findsWidgets);
    });

    testWidgets('StatusPage renderiza Histórico de Carga (60s) quando history não está vazio',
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
        cpuUsage: 32.5,
        ramUsage: 64.0,
        ramTotal: 16384,
        ramAvailable: 5898,
        history: [
          MetricSample(
            timestampUtc: DateTime.now().subtract(const Duration(seconds: 2)),
            cpu: 28.0,
            ram: 63.0,
          ),
          MetricSample(
            timestampUtc: DateTime.now().subtract(const Duration(seconds: 1)),
            cpu: 32.5,
            ram: 64.0,
          ),
        ],
      );

      final client = FakeDiagnosticsClient();

      await tester.pumpWidget(
        MaterialApp(
          home: StatusPage(
            isFullscreen: false,
            onToggleFullscreen: () {},
            signalRService: signalR,
            client: client,
          ),
        ),
      );

      await tester.pumpAndSettle();

      // Navega para Detalhes do PC onde fica o Histórico de Carga (60s)
      await tester.tap(find.byKey(const ValueKey('pc_details_entry_card')));
      await tester.pumpAndSettle();

      // Card de Histórico 60s
      expect(find.text('Histórico de Carga (60s)'), findsOneWidget);
      expect(find.byType(MetricSparkline), findsNWidgets(2)); // CPU e RAM
    });

    testWidgets(
        'StatusPage não exibe Modos de Ambiente, Rotinas nem Serviços do Windows e não chama APIs removidas',
        (tester) async {
      for (final (viewport, dpr) in [
        (const Size(1080, 2400), 2.0), // mobile (540x1200 lógico)
        (const Size(1280, 900), 1.0), // desktop
      ]) {
        for (final locale in [const Locale('pt', 'BR'), const Locale('en')]) {
          tester.view.physicalSize = viewport;
          tester.view.devicePixelRatio = dpr;
          addTearDown(() {
            tester.view.resetPhysicalSize();
            tester.view.resetDevicePixelRatio();
          });

          final signalR = SignalRService();
          signalR.connectionStatus.value = 'Connected';
          signalR.systemStats.value = SystemStats(cpuUsage: 20.0);

          final client = FakeDiagnosticsClient();

          await tester.pumpWidget(
            MaterialApp(
              key: UniqueKey(),
              locale: locale,
              home: StatusPage(
                key: UniqueKey(),
                isFullscreen: false,
                onToggleFullscreen: () {},
                signalRService: signalR,
                client: client,
              ),
            ),
          );

          await tester.pumpAndSettle();

          expect(find.byType(WorkspaceRoutinesCard), findsNothing);
          expect(find.text('Serviços do Windows'), findsNothing);
          expect(find.text('Windows Services'), findsNothing);
          expect(find.text('Modos de Ambiente & Rotinas'), findsNothing);
          expect(find.text('Tailscale Service'), findsNothing);

          // Navega para Detalhes do PC e verifica Top Processos sem blocos removidos
          final detailsEntry = find.byKey(const ValueKey('pc_details_entry_card'));
          await tester.scrollUntilVisible(
            detailsEntry,
            200,
            scrollable: find.byType(Scrollable).first,
          );
          await tester.tap(detailsEntry);
          await tester.pumpAndSettle();
          expect(find.text('Top Processos'), findsOneWidget);
          expect(find.byType(WorkspaceRoutinesCard), findsNothing);
          expect(find.text('Serviços do Windows'), findsNothing);

          // Verifica aba Ações para PowerControlCard sem blocos removidos
          await tester.pumpWidget(
            MaterialApp(
              key: UniqueKey(),
              locale: locale,
              home: ActionsPage(
                key: UniqueKey(),
                isFullscreen: false,
                onToggleFullscreen: () {},
                signalRService: signalR,
                client: client,
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(find.byType(PowerControlCard), findsOneWidget);
          expect(find.byType(WorkspaceRoutinesCard), findsNothing);
          expect(find.text('Serviços do Windows'), findsNothing);

          // Desconecta e garante que continua sem os blocos removidos
          signalR.connectionStatus.value = 'Disconnected';
          await tester.pumpAndSettle();
          expect(find.byType(WorkspaceRoutinesCard), findsNothing);
          expect(find.text('Serviços do Windows'), findsNothing);

          expect(client.getServicesCallCount, 0);
          expect(client.getRoutinesCallCount, 0);
          expect(client.executeRoutineCallCount, 0);
          expect(client.getTopProcessesCallCount, greaterThan(0));
        }
      }
    });

    testWidgets('StatusPage exibe card Top Processos e alterna entre Memória e CPU',
        (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final signalR = SignalRService();
      signalR.connectionStatus.value = 'Connected';
      signalR.systemStats.value = SystemStats(cpuUsage: 20.0);

      final client = FakeDiagnosticsClient();

      await tester.pumpWidget(
        MaterialApp(
          home: StatusPage(
            isFullscreen: false,
            onToggleFullscreen: () {},
            signalRService: signalR,
            client: client,
          ),
        ),
      );

      await tester.pumpAndSettle();

      // Navega para Detalhes do PC onde fica o Card de Top Processos
      await tester.tap(find.byKey(const ValueKey('pc_details_entry_card')));
      await tester.pumpAndSettle();

      // Card de Top Processos inicial em "Por Memória (RAM)"
      expect(find.text('Top Processos'), findsOneWidget);
      expect(find.text('Por Memória (RAM)'), findsOneWidget);
      expect(find.text('Por CPU'), findsOneWidget);

      expect(find.text('qemu-system-x86_64'), findsOneWidget);
      expect(find.text('3512.8 MB'), findsOneWidget);
      expect(find.text('PID 10420'), findsOneWidget);

      expect(find.text('chrome'), findsOneWidget);
      expect(find.text('1240.5 MB'), findsOneWidget);

      // Garante visibilidade e alterna para "Por CPU"
      await tester.ensureVisible(find.text('Por CPU'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Por CPU'));
      await tester.pumpAndSettle();

      expect(find.text('Antigravity'), findsOneWidget);
      expect(find.text('18.5%'), findsOneWidget);
      expect(find.text('PID 22100'), findsOneWidget);

      expect(find.text('Code'), findsOneWidget);
      expect(find.text('5.4%'), findsOneWidget);
    });
  });
}
