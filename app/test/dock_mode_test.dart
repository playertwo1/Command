import 'dart:async';
import 'dart:typed_data';

import 'package:command/core/core.dart';
import 'package:command/src/dock/dock_dashboard_page.dart';
import 'package:command/src/home/actions_page.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeDockCommandClient extends CommandClient {
  int lockCalls = 0;
  String? lastAction;
  bool? lastConfirmed;
  PowerActionResult? lockResult;
  Exception? lockError;

  int captureCalls = 0;
  Exception? captureError;

  _FakeDockCommandClient() : super(baseUrl: 'http://127.0.0.1:4787');

  @override
  Future<List<CommandJob>> getJobs({String? deviceId, int limit = 50}) async =>
      const [];

  @override
  Future<TopProcessesData> getTopProcesses({int count = 5}) async =>
      const TopProcessesData(byCpu: [], byMemory: []);

  @override
  Future<PingResult> ping() async => PingResult(
    hostName: 'DESKTOP-ULTRA',
    status: 'ok',
    serverTimeUtc: DateTime.utc(2026, 12, 16, 14, 31),
    latencyMs: 5,
  );

  @override
  Future<LidPowerPolicyStatus> getLidPolicyStatus() async =>
      const LidPowerPolicyStatus(
        lidPresent: false,
        canModify: false,
        state: 'no_lid',
      );

  @override
  Future<PowerActionResult> executePowerAction({
    required String action,
    required bool confirmed,
    int? delaySeconds,
    bool replaceExisting = false,
    String? requestId,
    String? deviceId,
  }) async {
    lockCalls++;
    lastAction = action;
    lastConfirmed = confirmed;
    if (lockError != null) throw lockError!;
    return lockResult ??
        PowerActionResult(
          success: true,
          action: action,
          status: 'executed',
          jobId: 'job_lock_1',
        );
  }

  @override
  Future<ScreenshotInfo> captureScreenshot({
    String? requestId,
    String? deviceId,
    int? monitorIndex,
    String? displayId,
  }) async {
    captureCalls++;
    if (captureError != null) throw captureError!;
    return ScreenshotInfo(
      id: 'sc_1',
      requestId: requestId ?? 'req_1',
      width: 1920,
      height: 1080,
      sizeBytes: 1234,
      createdAtUtc: DateTime.utc(2026, 12, 16, 14, 31),
      expiresAtUtc: DateTime.utc(2026, 12, 16, 14, 41),
    );
  }

  @override
  Future<Uint8List> getScreenshotBytes(String id, {String? deviceId}) async =>
      Uint8List.fromList([0, 1, 2, 3]);
}

void _setLandscapeViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(1200, 600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('DockDashboardPage Widget Tests', () {
    testWidgets(
      'renderiza telemetria em alto contraste e botões de ação (fallback estático)',
      (tester) async {
        _setLandscapeViewport(tester);

        int lockCalls = 0;
        int captureCalls = 0;

        final stats = SystemStats(
          cpuUsage: 42.5,
          ramUsage: 68.2,
          ramTotal: 16384,
          ramAvailable: 5210,
          gpuUsage: 25.0,
          cpuTempC: 58.0,
          uptimeSeconds: 7320, // 2h 2m
        );

        await tester.pumpWidget(
          MaterialApp(
            home: DockDashboardPage(
              stats: stats,
              pcName: 'DESKTOP-ULTRA',
              onLockPc: () => lockCalls++,
              onCaptureScreen: () => captureCalls++,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Cabeçalho e Uptime
        expect(find.text('DESKTOP-ULTRA'), findsOneWidget);
        expect(find.text('Uptime: 2h 2m'), findsOneWidget);

        // Gauges de telemetria
        expect(find.text('CPU'), findsOneWidget);
        expect(find.text('42.5%'), findsOneWidget);
        expect(find.text('RAM'), findsOneWidget);
        expect(find.text('68.2%'), findsOneWidget);
        expect(find.text('GPU'), findsOneWidget);
        expect(find.text('25.0%'), findsOneWidget);
        expect(find.text('TEMP'), findsOneWidget);
        expect(find.text('58°C'), findsOneWidget);
        expect(find.text('Sensor CPU'), findsOneWidget);

        // Botões rápidos
        expect(find.text('Bloquear PC'), findsOneWidget);
        expect(find.text('Capturar Tela'), findsOneWidget);
        expect(find.text('Sair do Dock'), findsOneWidget);

        // Toca em Bloquear PC -> abre confirmação -> confirma
        await tester.tap(find.text('Bloquear PC'));
        await tester.pumpAndSettle();
        expect(find.text('Confirmar Controle de Sessão'), findsOneWidget);
        expect(lockCalls, 0);

        await tester.tap(find.text('Confirmar Agora'));
        await tester.pumpAndSettle();
        expect(lockCalls, 1);

        // Toca em Capturar Tela
        await tester.tap(find.text('Capturar Tela'));
        await tester.pumpAndSettle();
        expect(captureCalls, 1);
      },
    );

    testWidgets(
      'atualiza telemetria e uptime ao vivo quando SignalRService.systemStats muda',
      (tester) async {
        _setLandscapeViewport(tester);

        final now = DateTime(2026, 12, 16, 14, 32, 0);
        final signalR = SignalRService();
        signalR.connectionStatus.value = 'Connected';
        signalR.lastSeen.value = now.subtract(const Duration(seconds: 2));
        signalR.systemStats.value = SystemStats(
          cpuUsage: 20.0,
          ramUsage: 40.0,
          gpuUsage: 10.0,
          cpuTempC: 50.0,
          uptimeSeconds: 3600, // 1h 0m
        );

        await tester.pumpWidget(
          MaterialApp(
            home: DockDashboardPage(
              pcName: 'WORKSTATION',
              signalRService: signalR,
              nowProvider: () => now,
            ),
          ),
        );
        await tester.pump();

        expect(find.text('20.0%'), findsOneWidget);
        expect(find.text('40.0%'), findsOneWidget);
        expect(find.text('10.0%'), findsOneWidget);
        expect(find.text('50°C'), findsOneWidget);
        expect(find.text('Uptime: 1h 0m'), findsOneWidget);
        expect(find.text('Ao vivo · há 2s'), findsOneWidget);

        // Emite novo pacote SignalR sem reconstruir a rota pai
        signalR.systemStats.value = SystemStats(
          cpuUsage: 77.5,
          ramUsage: 81.3,
          gpuUsage: 64.2,
          cpuTempC: 74.0,
          uptimeSeconds: 7320, // 2h 2m
        );
        signalR.lastSeen.value = now;
        await tester.pump();

        expect(find.text('77.5%'), findsOneWidget);
        expect(find.text('81.3%'), findsOneWidget);
        expect(find.text('64.2%'), findsOneWidget);
        expect(find.text('74°C'), findsOneWidget);
        expect(find.text('Uptime: 2h 2m'), findsOneWidget);
        expect(find.text('Ao vivo · agora'), findsOneWidget);
      },
    );

    testWidgets(
      'atualiza relógio a cada minuto, marca stale após 10s e desabilita ações quando desconectado',
      (tester) async {
        _setLandscapeViewport(tester);

        DateTime fakeNow = DateTime(2026, 12, 16, 14, 32, 0);
        final signalR = SignalRService();
        signalR.connectionStatus.value = 'Connected';
        signalR.lastSeen.value = fakeNow.subtract(const Duration(seconds: 2));
        signalR.systemStats.value = SystemStats(
          cpuUsage: 35.0,
          ramUsage: 55.0,
          gpuUsage: 15.0,
          cpuTempC: 52.0,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: DockDashboardPage(
              pcName: 'WORKSTATION',
              signalRService: signalR,
              nowProvider: () => fakeNow,
              onLockPc: () {},
              onCaptureScreen: () {},
            ),
          ),
        );
        await tester.pump();

        expect(find.text('14:32'), findsOneWidget);
        expect(find.text('Ao vivo · há 2s'), findsOneWidget);

        // Avança 12 segundos (> 10s threshold) -> marca como desatualizado
        fakeNow = fakeNow.add(const Duration(seconds: 12));
        await tester.pump(const Duration(seconds: 1));
        expect(find.text('Desatualizado · há 14s'), findsOneWidget);

        // Avança para o minuto seguinte -> relógio atualiza para 14:33
        fakeNow = DateTime(2026, 12, 16, 14, 33, 0);
        await tester.pump(const Duration(seconds: 1));
        expect(find.text('14:33'), findsOneWidget);

        // Desconecta SignalR -> badge Offline, ações desabilitadas e banner explicativo
        signalR.connectionStatus.value = 'Disconnected';
        await tester.pump();

        expect(find.textContaining('Offline'), findsWidgets);
        expect(
          find.text('PC desconectado. Ações indisponíveis até a reconexão.'),
          findsOneWidget,
        );

        final lockBtn = tester.widget<ElevatedButton>(
          find.byKey(const ValueKey('dock_btn_lock')),
        );
        final captureBtn = tester.widget<ElevatedButton>(
          find.byKey(const ValueKey('dock_btn_capture')),
        );
        expect(lockBtn.onPressed, isNull);
        expect(captureBtn.onPressed, isNull);
      },
    );

    testWidgets(
      'TEMP usa gpuTempC/100 quando cpuTempC é null e ratio 0.0 quando ambos são null',
      (tester) async {
        _setLandscapeViewport(tester);

        final signalR = SignalRService();
        signalR.connectionStatus.value = 'Connected';
        signalR.lastSeen.value = DateTime.now();
        signalR.systemStats.value = SystemStats(
          cpuUsage: 30.0,
          ramUsage: 50.0,
          gpuUsage: 40.0,
          cpuTempC: null,
          gpuTempC: 72.0,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: DockDashboardPage(
              pcName: 'GPU-ONLY-PC',
              signalRService: signalR,
            ),
          ),
        );
        await tester.pump();

        expect(find.text('72°C'), findsOneWidget);
        expect(find.text('Sensor GPU'), findsOneWidget);
        var tempProgress = tester.widget<LinearProgressIndicator>(
          find.byKey(const ValueKey('dock_temp_progress')),
        );
        expect(tempProgress.value, closeTo(0.72, 0.001));

        // Quando ambos os sensores são nulos: N/A, Sem sensor e barra 0.0
        signalR.systemStats.value = SystemStats(
          cpuUsage: 30.0,
          ramUsage: 50.0,
          gpuUsage: 40.0,
          cpuTempC: null,
          gpuTempC: null,
        );
        await tester.pump();

        expect(find.text('N/A'), findsOneWidget);
        expect(find.text('Sem sensor'), findsOneWidget);
        tempProgress = tester.widget<LinearProgressIndicator>(
          find.byKey(const ValueKey('dock_temp_progress')),
        );
        expect(tempProgress.value, 0.0);
      },
    );

    testWidgets(
      'exibe estados em andamento, sucesso e erros mapeados (SESSION_LOCKED, NOT_INTERACTIVE e rede)',
      (tester) async {
        _setLandscapeViewport(tester);

        final now = DateTime(2026, 12, 16, 14, 31, 0);
        final signalR = SignalRService();
        signalR.connectionStatus.value = 'Connected';
        signalR.lastSeen.value = now;
        signalR.systemStats.value = SystemStats(cpuUsage: 25.0, cpuTempC: 55.0);

        Completer<void>? captureCompleter;
        Exception? nextCaptureError;

        await tester.pumpWidget(
          MaterialApp(
            home: DockDashboardPage(
              pcName: 'DESKTOP-ULTRA',
              signalRService: signalR,
              nowProvider: () => now,
              onLockPc: () async {},
              onCaptureScreen: () async {
                final completer = captureCompleter;
                if (completer != null) {
                  await completer.future;
                }
                final err = nextCaptureError;
                if (err != null) {
                  throw err;
                }
              },
            ),
          ),
        );
        await tester.pump();

        // 1. Captura em andamento -> desabilita botões e mostra loading
        captureCompleter = Completer<void>();
        await tester.tap(find.byKey(const ValueKey('dock_btn_capture')));
        await tester.pump();

        expect(find.text('Capturando...'), findsOneWidget);
        expect(find.text('Capturando tela...'), findsOneWidget);
        expect(
          tester
              .widget<ElevatedButton>(
                find.byKey(const ValueKey('dock_btn_lock')),
              )
              .onPressed,
          isNull,
        );

        // Conclui com sucesso -> mostra confirmação inline
        captureCompleter.complete();
        captureCompleter = null;
        await tester.pumpAndSettle();
        expect(find.text('Captura de tela salva · 14:31'), findsOneWidget);

        // 2. Erro SESSION_LOCKED (HTTP 423)
        nextCaptureError = DioException(
          requestOptions: RequestOptions(path: '/api/screenshot'),
          response: Response(
            requestOptions: RequestOptions(path: '/api/screenshot'),
            statusCode: 423,
            data: {'code': 'SESSION_LOCKED'},
          ),
        );
        await tester.tap(find.byKey(const ValueKey('dock_btn_capture')));
        await tester.pumpAndSettle();
        expect(
          find.textContaining(
            'Acesso Bloqueado: A área de trabalho está bloqueada',
          ),
          findsOneWidget,
        );

        // 3. Erro NOT_INTERACTIVE (HTTP 503)
        nextCaptureError = DioException(
          requestOptions: RequestOptions(path: '/api/screenshot'),
          response: Response(
            requestOptions: RequestOptions(path: '/api/screenshot'),
            statusCode: 503,
            data: {'code': 'NOT_INTERACTIVE'},
          ),
        );
        await tester.tap(find.byKey(const ValueKey('dock_btn_capture')));
        await tester.pumpAndSettle();
        expect(
          find.text(
            'Sessão do Windows não interativa ou monitor indisponível.',
          ),
          findsOneWidget,
        );

        // 4. Erro de rede
        nextCaptureError = DioException(
          requestOptions: RequestOptions(path: '/api/screenshot'),
          type: DioExceptionType.connectionTimeout,
        );
        await tester.tap(find.byKey(const ValueKey('dock_btn_capture')));
        await tester.pumpAndSettle();
        expect(find.textContaining('O PC não respondeu.'), findsOneWidget);

        // Dispensar banner
        await tester.tap(find.byKey(const ValueKey('dock_feedback_dismiss')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('dock_feedback_strip')), findsNothing);
      },
    );

    testWidgets(
      'ActionsPage abre Modo Dock com SignalR ao vivo, onLockPc funcional e captura com erro mapeado',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 1920);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final signalR = SignalRService();
        signalR.connectionStatus.value = 'Connected';
        signalR.lastSeen.value = DateTime.now();
        signalR.systemStats.value = SystemStats(
          cpuUsage: 31.0,
          ramUsage: 52.0,
          gpuUsage: 19.0,
          cpuTempC: 61.0,
          uptimeSeconds: 3660,
        );
        final fakeClient = _FakeDockCommandClient();

        await tester.pumpWidget(
          MaterialApp(
            home: ActionsPage(
              isFullscreen: false,
              onToggleFullscreen: () {},
              signalRService: signalR,
              client: fakeClient,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Rola até o botão "Modo Dock (Mesa)" em PowerControlCard
        final dockFinder = find.text('Modo Dock (Mesa)');
        await tester.scrollUntilVisible(
          dockFinder,
          400,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(dockFinder);
        await tester.pumpAndSettle();
        await tester.tap(dockFinder);
        await tester.pumpAndSettle();

        // Verifica que abriu DockDashboardPage com dados ao vivo
        expect(find.byType(DockDashboardPage), findsOneWidget);
        expect(find.text('31.0%'), findsOneWidget);

        // Atualiza SignalR enquanto Dock Mode está aberto
        signalR.systemStats.value = SystemStats(
          cpuUsage: 88.8,
          ramUsage: 71.0,
          gpuUsage: 45.0,
          cpuTempC: 67.0,
          uptimeSeconds: 7200,
        );
        signalR.lastSeen.value = DateTime.now();
        await tester.pump();
        expect(find.text('88.8%'), findsOneWidget);

        // Bloquear PC deve estar habilitado, pedir confirmação e chamar executePowerAction(lock, confirmed: true)
        await tester.tap(find.byKey(const ValueKey('dock_btn_lock')));
        await tester.pumpAndSettle();
        expect(find.text('Confirmar Controle de Sessão'), findsOneWidget);

        await tester.tap(find.text('Confirmar Agora'));
        await tester.pumpAndSettle();
        expect(fakeClient.lockCalls, 1);
        expect(fakeClient.lastAction, 'lock');
        expect(fakeClient.lastConfirmed, isTrue);
        expect(find.textContaining('PC bloqueado com sucesso'), findsOneWidget);

        // Capturar Tela com erro SESSION_LOCKED exibe banner no próprio Dock Mode
        fakeClient.captureError = DioException(
          requestOptions: RequestOptions(path: '/api/screenshot'),
          response: Response(
            requestOptions: RequestOptions(path: '/api/screenshot'),
            statusCode: 423,
            data: {'code': 'SESSION_LOCKED'},
          ),
        );
        await tester.tap(find.byKey(const ValueKey('dock_btn_capture')));
        await tester.pumpAndSettle();
        expect(fakeClient.captureCalls, 1);
        expect(
          find.textContaining(
            'Acesso Bloqueado: A área de trabalho está bloqueada',
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'portrait and short-portrait viewports render without overflow and keep >= 48dp action buttons',
      (tester) async {
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final now = DateTime(2026, 12, 16, 14, 32, 0);
        final signalR = SignalRService();
        signalR.connectionStatus.value = 'Connected';
        signalR.lastSeen.value = now;
        signalR.systemStats.value = SystemStats(
          cpuUsage: 42.5,
          ramUsage: 68.2,
          gpuUsage: 25.0,
          cpuTempC: 58.0,
          uptimeSeconds: 5400,
        );

        for (final viewport in const [
          Size(360, 640),
          Size(390, 844),
          Size(360, 480),
        ]) {
          tester.view.physicalSize = viewport;
          tester.view.devicePixelRatio = 1.0;

          await tester.pumpWidget(
            MaterialApp(
              home: DockDashboardPage(
                pcName: 'WORKSTATION-PRO-LONG-NAME',
                signalRService: signalR,
                nowProvider: () => now,
                onLockPc: () {},
                onCaptureScreen: () {},
              ),
            ),
          );
          await tester.pump();

          expect(tester.takeException(), isNull);
          expect(find.text('CPU'), findsOneWidget);
          expect(find.text('RAM'), findsOneWidget);
          expect(find.text('GPU'), findsOneWidget);
          expect(find.text('TEMP'), findsOneWidget);

          for (final key in const [
            ValueKey('dock_btn_lock'),
            ValueKey('dock_btn_capture'),
          ]) {
            final size = tester.getSize(find.byKey(key));
            expect(size.height, greaterThanOrEqualTo(48.0));
          }
        }
      },
    );
  });
}
