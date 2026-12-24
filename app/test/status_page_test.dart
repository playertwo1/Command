import 'dart:async';

import 'package:command/core/core.dart';
import 'package:command/src/config/config_page.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/connection/reconnection_fallback_service.dart';
import 'package:command/src/home/actions_page.dart';
import 'package:command/src/home/pc_dashboard_card.dart';
import 'package:command/src/home/status_metric_card.dart';
import 'package:command/src/home/status_page.dart';
import 'package:command/src/security/security_center_card.dart';
import 'package:command/src/services/mdns_discovery_service.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockCommandClient extends Mock implements CommandClient {}

class _RecordingSignalRService extends SignalRService {
  final List<
    ({
      String baseUrl,
      String? apiKey,
      String? bearerToken,
      String? certificatePin,
    })
  >
  updatedUrls = [];

  @override
  Future<void> updateUrl(
    String baseUrl, {
    String? apiKey,
    String? bearerToken,
    String? certificatePin,
  }) async {
    updatedUrls.add((
      baseUrl: baseUrl,
      apiKey: apiKey,
      bearerToken: bearerToken,
      certificatePin: certificatePin,
    ));
  }
}

class _FakeReconnectionFallbackService extends ReconnectionFallbackService {
  final Future<String?> Function(SavedPc pc) onResolve;
  int calls = 0;

  _FakeReconnectionFallbackService(this.onResolve);

  @override
  Future<String?> resolveWorkingAddress(
    SavedPc pc, {
    Duration probeTimeout = const Duration(milliseconds: 1200),
    Duration higherPriorityGraceWindow = const Duration(milliseconds: 200),
    List<DiscoveredCommandDevice>? discoveredDevices,
  }) async {
    calls++;
    return onResolve(pc);
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    PcStore.currentId = null;
  });

  testWidgets('StatusPage exibe métricas de telemetria e estado de conexão', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final signalR = SignalRService();
    signalR.connectionStatus.value = 'Connected';
    signalR.recordSystemStats(
      SystemStats(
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
      ),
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
    await tester.pumpAndSettle();

    // Header e status
    expect(find.text('Início'), findsOneWidget);
    expect(find.byType(PcDashboardCard), findsOneWidget);
    expect(find.text('Online'), findsOneWidget);
    expect(find.byTooltip('Alternar PC ativo'), findsNothing);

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

    // Entrada para Detalhes do PC
    expect(find.text('Detalhes do PC'), findsOneWidget);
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
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(1.5)),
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
      for (final label in ['CPU', 'RAM', 'Disco', 'GPU', 'Detalhes do PC']) {
        await tester.scrollUntilVisible(
          find.text(label),
          200,
          scrollable: listFinder,
        );
        await tester.pumpAndSettle();
        expect(find.text(label), findsOneWidget);
        expect(tester.takeException(), isNull);
      }

      await tester.tap(find.byKey(const ValueKey('pc_details_entry_card')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      final detailListFinder = find.byType(Scrollable).last;
      await tester.scrollUntilVisible(
        find.text('Volumes de Disco'),
        200,
        scrollable: detailListFinder,
      );
      await tester.pumpAndSettle();
      expect(find.text('Volumes de Disco'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  group('SignalRService fallback retry resolution', () {
    test(
      'resolves new working IP during retry and syncs CommandClient',
      () async {
        const savedPc = SavedPc(
          id: 'pc-1',
          name: 'Workstation',
          ip: '192.168.1.20',
          port: '4787',
          apiKey: 'secret-key',
          controlCertificatePin: 'cert-pin-1',
        );

        final client = CommandClient(baseUrl: 'http://192.168.1.20:4787');
        final resolvedCompleter = Completer<void>();
        var resolverCalls = 0;

        final signalR = SignalRService(
          activePcLoader: () async => savedPc,
          addressResolver: (pc) async {
            resolverCalls++;
            if (!resolvedCompleter.isCompleted) {
              resolvedCompleter.complete();
            }
            return '192.168.1.55';
          },
          onBaseUrlResolved: (baseUrl, {apiKey}) {
            client.setBaseUrl(baseUrl);
            if (apiKey != null) client.setApiKey(apiKey);
          },
          retryDelaysMs: const [20],
        );
        addTearDown(signalR.dispose);

        // Initial connection fails against stale IP -> schedules retry.
        await signalR.init('http://192.168.1.20:4787', apiKey: 'secret-key');
        await resolvedCompleter.future.timeout(const Duration(seconds: 2));
        // Allow retry callback to finish updating URL and invoking init.
        await Future<void>.delayed(const Duration(milliseconds: 40));

        expect(resolverCalls, greaterThanOrEqualTo(1));
        expect(signalR.lastBaseUrl, equals('http://192.168.1.55:4787'));
        expect(
          signalR.currentUrl.value,
          contains('http://192.168.1.55:4787/deckHub'),
        );
        expect(client.currentBaseUrl, equals('http://192.168.1.55:4787'));
      },
    );

    test(
      'skips fallback resolution during retry when session is revoked',
      () async {
        const savedPc = SavedPc(
          id: 'pc-1',
          name: 'Workstation',
          ip: '192.168.1.20',
          port: '4787',
          apiKey: 'revoked-key',
          controlCertificatePin: 'cert-pin-1',
        );

        var resolverCalls = 0;
        final signalR = SignalRService(
          activePcLoader: () async => savedPc,
          addressResolver: (pc) async {
            resolverCalls++;
            return '192.168.1.55';
          },
          retryDelaysMs: const [20],
        );
        addTearDown(signalR.dispose);

        signalR.isRevoked.value = true;
        await signalR.init('http://192.168.1.20:4787', apiKey: 'revoked-key');
        signalR.isRevoked.value = true;
        await Future<void>.delayed(const Duration(milliseconds: 60));

        expect(resolverCalls, equals(0));
        expect(signalR.lastBaseUrl, equals('http://192.168.1.20:4787'));
      },
    );

    test(
      'dispose during in-flight init negotiation completes without deadlocking',
      () async {
        final signalR = SignalRService(retryDelaysMs: const [20]);
        final initFuture = signalR.init(
          'http://192.168.1.20:4787',
          apiKey: 'secret-key',
        );

        await signalR.dispose().timeout(const Duration(seconds: 2));
        await initFuture.timeout(const Duration(seconds: 2));

        expect(signalR.connectionStatus.value, equals('Suspended'));
      },
    );
  });

  group('StatusPage offline banner', () {
    testWidgets(
      'displays accurate retry copy, resolves fallback IP on Reconectar, and navigates to /config',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2400);
        tester.view.devicePixelRatio = 2.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final savedPc = await PcStore.upsert(
          name: 'MeuPC',
          ip: '192.168.1.20',
          port: '4787',
          apiKey: 'api-key-1',
        );
        await PcStore.setControlCredential(
          pcId: savedPc.id,
          deviceId: 'dev-1',
          certificatePin: 'pin-123',
          credential: 'cred-123',
        );

        final signalR = _RecordingSignalRService();
        signalR.connectionStatus.value = 'Disconnected';

        final client = _MockCommandClient();
        when(() => client.setBaseUrl(any())).thenReturn(null);
        when(() => client.setApiKey(any())).thenReturn(null);
        when(
          () => client.getJobs(deviceId: any(named: 'deviceId')),
        ).thenAnswer((_) async => []);
        when(
          () => client.listOutboundTransfers(deviceId: any(named: 'deviceId')),
        ).thenAnswer((_) async => []);

        final fallbackService = _FakeReconnectionFallbackService((pc) async {
          await PcStore.updateIpIfIdentityMatches(
            pcId: pc.id,
            newIp: '192.168.1.55',
            certPin: pc.controlCertificatePin,
          );
          return '192.168.1.55';
        });

        await tester.pumpWidget(
          MaterialApp(
            routes: {
              '/config': (_) => const Scaffold(body: Text('Config Screen')),
            },
            home: StatusPage(
              isFullscreen: false,
              onToggleFullscreen: () {},
              signalRService: signalR,
              client: client,
              fallbackService: fallbackService,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Command Bridge Desconectado'), findsOneWidget);
        expect(
          find.text(
            'Tentando reconectar automaticamente. Verifique se o aplicativo está aberto no PC ou abra as configurações.',
          ),
          findsOneWidget,
        );
        expect(find.textContaining('Sem retry automático'), findsNothing);
        expect(find.text('Reconectar'), findsOneWidget);
        expect(find.text('Configurações'), findsOneWidget);

        // Tap Reconectar -> runs fallback resolution, updates client & SignalR, reloads PC state
        await tester.tap(find.text('Reconectar'));
        await tester.pumpAndSettle();

        expect(fallbackService.calls, equals(1));
        verify(
          () => client.configurePinnedHttps(
            baseUrl: 'https://192.168.1.55:4788',
            bearerToken: 'cred-123',
            certificatePin: 'pin-123',
          ),
        ).called(1);
        expect(signalR.updatedUrls, hasLength(1));
        expect(
          signalR.updatedUrls.first.baseUrl,
          equals('https://192.168.1.55:4788'),
        );
        expect(signalR.updatedUrls.first.bearerToken, equals('cred-123'));
        expect(signalR.updatedUrls.first.certificatePin, equals('pin-123'));
        expect((await PcStore.current())?.ip, equals('192.168.1.55'));

        // Tap Configurações -> navigates to /config
        await tester.tap(find.text('Configurações'));
        await tester.pumpAndSettle();

        expect(find.text('Config Screen'), findsOneWidget);
      },
    );
  });

  testWidgets(
    'StatusPage desconectado oculta barras verdes de progresso e exibe estado offline com horário da última coleta',
    (tester) async {
      tester.view.physicalSize = const Size(824, 1830);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final signalR = SignalRService();
      signalR.connectionStatus.value = 'Disconnected';

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
          home: StatusPage(
            isFullscreen: false,
            onToggleFullscreen: () {},
            signalRService: signalR,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Sem coleta prévia: sem barras de progresso vivas, exibe "--" e "Offline · Indisponível"
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.text('--'), findsNWidgets(4));
      expect(find.text('Offline · Indisponível'), findsNWidgets(4));

      // Registra uma coleta e continua desconectado: exibe o horário da última coleta sem barras verdes
      final collectedAt = DateTime(2026, 12, 16, 14, 32, 5);
      signalR.recordSystemStats(
        SystemStats(
          cpuUsage: 44.0,
          ramUsage: 52.0,
          ramTotal: 16384,
          ramAvailable: 7864.3,
          diskUsage: 38.0,
          diskTotalGb: 500,
          diskAvailableGb: 310,
          gpuUsage: 12.0,
        ),
        collectedAt: collectedAt,
      );
      await tester.pumpAndSettle();

      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.text('44.0%'), findsOneWidget);
      expect(find.text('Offline · 14:32:05'), findsNWidgets(4));
    },
  );

  testWidgets(
    'SecurityCenterCard alinha horizontalmente a 16dp das bordas em ConfigPage e não aparece na aba Ações',
    (tester) async {
      tester.view.physicalSize = const Size(824, 1830); // 412 x 915 lógico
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

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
          home: const ConfigPage(),
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.byType(SecurityCenterCard),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      final securityRect = tester.getRect(find.byType(SecurityCenterCard));
      expect(securityRect.left, closeTo(16.0, 0.5));
      expect(securityRect.right, closeTo(412.0 - 16.0, 0.5));
    },
  );

  testWidgets(
    'StatusPage atende acessibilidade (alvos >= 48dp, semântica) e não estoura em retrato ou paisagem compacta',
    (tester) async {
      final signalR = SignalRService()..connectionStatus.value = 'Disconnected';

      for (final size in [const Size(720, 1600), const Size(1688, 780)]) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 2.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
            home: StatusPage(
              key: ValueKey(size),
              isFullscreen: false,
              onToggleFullscreen: () {},
              signalRService: signalR,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);

        final reconnectRect = tester.getRect(
          find.byKey(const ValueKey('reconnect_bridge_button')),
        );
        expect(reconnectRect.height, greaterThanOrEqualTo(48.0));
        expect(reconnectRect.width, greaterThanOrEqualTo(48.0));
      }
    },
  );

  group('StatusPage responsive intrinsic-height cards at 200% text scale', () {
    SystemStats sampleStats() => SystemStats(
      cpuUsage: 48.5,
      cpuTempC: 67.0,
      ramUsage: 64.2,
      ramTotal: 16384,
      ramAvailable: 5865.5,
      diskUsage: 71.0,
      diskTotalGb: 500.0,
      diskAvailableGb: 145.0,
      netDown: 950.0,
      netUp: 120.0,
      gpuUsage: 35.0,
      gpuTempC: 62.0,
      uptimeSeconds: 3660,
    );

    testWidgets(
      'renders connected cards without overflow at 360x800 with TextScaler.linear(2.0) and collapses to 1 column',
      (tester) async {
        tester.view.physicalSize = const Size(720, 1600); // 360x800 dp
        tester.view.devicePixelRatio = 2.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final signalR = SignalRService()..connectionStatus.value = 'Connected';
        signalR.recordSystemStats(sampleStats());

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(2.0)),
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
        expect(find.byType(StatusMetricCard), findsNWidgets(4));

        // Cards collapse to a single column on narrow screens at >= 1.6x scale.
        final cpuRect = tester.getRect(find.byType(StatusMetricCard).at(0));
        final ramRect = tester.getRect(find.byType(StatusMetricCard).at(1));
        expect(cpuRect.left, closeTo(ramRect.left, 0.5));
        expect(ramRect.top, greaterThanOrEqualTo(cpuRect.bottom + 11.5));

        expect(find.text('CPU'), findsOneWidget);
        expect(find.text('48.5%'), findsOneWidget);
        expect(find.text('67°C'), findsOneWidget);
        expect(find.text('Uso do processador'), findsOneWidget);

        await tester.scrollUntilVisible(
          find.text('GPU'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('RAM'), findsOneWidget);
        expect(find.text('Disco'), findsOneWidget);
        expect(find.text('GPU'), findsOneWidget);
        expect(find.text('35.0%'), findsOneWidget);
        expect(find.text('62°C'), findsOneWidget);
        expect(find.text('Vídeo / 3D Engine'), findsOneWidget);
      },
    );

    testWidgets(
      'renders offline cards without overflow at 360x800 with TextScaler.linear(2.0)',
      (tester) async {
        tester.view.physicalSize = const Size(720, 1600); // 360x800 dp
        tester.view.devicePixelRatio = 2.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final signalR = SignalRService()
          ..connectionStatus.value = 'Disconnected';

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(2.0)),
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

        // Scroll past the disconnected banner so metric cards enter the ListView viewport.
        await tester.scrollUntilVisible(
          find.text('CPU'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.byType(StatusMetricCard), findsNWidgets(4));
        expect(find.text('Offline · Indisponível'), findsNWidgets(4));
        expect(find.text('--'), findsNWidgets(4));

        // With previous stats collected while still disconnected
        signalR.recordSystemStats(
          sampleStats(),
          collectedAt: DateTime(2026, 12, 16, 14, 32, 5),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('Offline · 14:32:05'), findsNWidgets(4));
        expect(find.text('48.5%'), findsOneWidget);
      },
    );

    testWidgets(
      'renders connected and offline cards without overflow in compact landscape at TextScaler.linear(2.0)',
      (tester) async {
        tester.view.physicalSize = const Size(1688, 780); // 844x390 dp
        tester.view.devicePixelRatio = 2.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final signalR = SignalRService()..connectionStatus.value = 'Connected';
        signalR.recordSystemStats(sampleStats());

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(2.0)),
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
        expect(find.byType(StatusMetricCard), findsNWidgets(4));

        // All 4 cards share a single equal-height row in compact landscape.
        final rects = List.generate(
          4,
          (i) => tester.getRect(find.byType(StatusMetricCard).at(i)),
        );
        for (var i = 1; i < rects.length; i++) {
          expect(rects[i].top, closeTo(rects[0].top, 0.5));
          expect(rects[i].height, closeTo(rects[0].height, 0.5));
        }

        expect(find.text('CPU'), findsOneWidget);
        expect(find.text('48.5%'), findsOneWidget);
        expect(find.text('RAM'), findsOneWidget);
        expect(find.text('Disco'), findsOneWidget);
        expect(find.text('GPU'), findsOneWidget);

        // Switch to offline state in compact landscape at 2.0x scale
        signalR.connectionStatus.value = 'Disconnected';
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          find.text('CPU'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.textContaining('Offline ·'), findsNWidgets(4));
      },
    );

    testWidgets(
      'keeps 2x2 equal-height grid at 1.0x text scale on 360x800 portrait',
      (tester) async {
        tester.view.physicalSize = const Size(720, 1600); // 360x800 dp
        tester.view.devicePixelRatio = 2.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final signalR = SignalRService()..connectionStatus.value = 'Connected';
        signalR.recordSystemStats(sampleStats());

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
            home: StatusPage(
              isFullscreen: false,
              onToggleFullscreen: () {},
              signalRService: signalR,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        final cpuRect = tester.getRect(find.byType(StatusMetricCard).at(0));
        final ramRect = tester.getRect(find.byType(StatusMetricCard).at(1));
        final diskRect = tester.getRect(find.byType(StatusMetricCard).at(2));
        final gpuRect = tester.getRect(find.byType(StatusMetricCard).at(3));

        // Row 1: CPU and RAM side by side with equal height
        expect(cpuRect.top, closeTo(ramRect.top, 0.5));
        expect(cpuRect.height, closeTo(ramRect.height, 0.5));
        expect(ramRect.left, greaterThan(cpuRect.right));

        // Row 2: Disco and GPU side by side with equal height
        expect(diskRect.top, closeTo(gpuRect.top, 0.5));
        expect(diskRect.height, closeTo(gpuRect.height, 0.5));
        expect(gpuRect.left, greaterThan(diskRect.right));
      },
    );
  });
}
