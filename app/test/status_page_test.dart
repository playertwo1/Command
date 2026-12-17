import 'dart:async';
import 'dart:ui' show Tristate;

import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/connection/reconnection_fallback_service.dart';
import 'package:command/src/home/local_quick_command_bar.dart';
import 'package:command/src/home/pc_dashboard_card.dart';
import 'package:command/src/home/status_page.dart';
import 'package:command/src/power/power_control_card.dart';
import 'package:command/src/remote_input/remote_input_card.dart';
import 'package:command/src/security/security_center_card.dart';
import 'package:command/src/services/mdns_discovery_service.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockCommandClient extends Mock implements CommandClient {}

class _RecordingSignalRService extends SignalRService {
  final List<({String baseUrl, String? apiKey})> updatedUrls = [];

  @override
  Future<void> updateUrl(String baseUrl, {String? apiKey}) async {
    updatedUrls.add((baseUrl: baseUrl, apiKey: apiKey));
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

    // Header unificado e status
    expect(find.text('Status'), findsOneWidget);
    expect(find.byKey(const ValueKey('unified_pc_header')), findsOneWidget);
    expect(find.text('Online'), findsOneWidget);

    // Métricas de Hardware e barra rápida no Resumo
    expect(find.text('CPU'), findsOneWidget);
    expect(find.text('25.4%'), findsOneWidget);

    expect(find.text('RAM'), findsOneWidget);
    expect(find.text('60.0%'), findsOneWidget);

    expect(find.text('Disco'), findsOneWidget);
    expect(find.text('42.1%'), findsOneWidget);

    expect(find.text('GPU'), findsOneWidget);
    expect(find.text('18.0%'), findsOneWidget);

    expect(find.byType(LocalQuickCommandBar), findsOneWidget);

    // Rede e Uptime na sub-aba Telemetria
    await tester.tap(find.byKey(const ValueKey('status_subtab_telemetria')));
    await tester.pumpAndSettle();

    expect(find.text('Rede'), findsOneWidget);
    expect(find.text('1250.5 KB/s'), findsOneWidget);
    expect(find.text('85.0 KB/s'), findsOneWidget);

    expect(find.text('Tempo ligado'), findsOneWidget);
    expect(find.text('2h 2m'), findsOneWidget);
  });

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
        when(() => client.getJobs(deviceId: any(named: 'deviceId')))
            .thenAnswer((_) async => []);
        when(() => client.listOutboundTransfers(deviceId: any(named: 'deviceId')))
            .thenAnswer((_) async => []);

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
              '/config': (_) => const Scaffold(
                    body: Text('Config Screen'),
                  ),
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
        verify(() => client.setBaseUrl('http://192.168.1.55:4787')).called(1);
        expect(signalR.updatedUrls, hasLength(1));
        expect(
          signalR.updatedUrls.first.baseUrl,
          equals('http://192.168.1.55:4787'),
        );
        expect(signalR.updatedUrls.first.apiKey, equals('api-key-1'));
        expect((await PcStore.current())?.ip, equals('192.168.1.55'));

        // Tap Configurações -> navigates to /config
        await tester.tap(find.text('Configurações'));
        await tester.pumpAndSettle();

        expect(find.text('Config Screen'), findsOneWidget);
      },
    );
  });

  testWidgets(
    'StatusPage unifica cabeçalho, deduplica exportação e alterna entre as 4 sub-abas',
    (tester) async {
      tester.view.physicalSize = const Size(824, 1830);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final signalR = SignalRService();
      signalR.connectionStatus.value = 'Connected';
      signalR.recordSystemStats(
        SystemStats(
          cpuUsage: 30.0,
          ramUsage: 50.0,
          ramTotal: 16384,
          ramAvailable: 8192,
          diskUsage: 40.0,
          diskTotalGb: 500,
          diskAvailableGb: 300,
          gpuUsage: 15.0,
          uptimeSeconds: 3600,
        ),
      );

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

      // Apenas um cabeçalho unificado e nenhum PcDashboardCard duplicado
      expect(find.byKey(const ValueKey('unified_pc_header')), findsOneWidget);
      expect(find.byType(PcDashboardCard), findsNothing);

      // Apenas um botão de exportar diagnóstico (na AppBar), sem card duplicado no corpo
      expect(
        find.byKey(const ValueKey('export_health_report_button')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('export_diagnostics_card_button')),
        findsNothing,
      );

      // As 4 sub-abas estão visíveis
      expect(find.text('Resumo'), findsOneWidget);
      expect(find.text('Telemetria'), findsOneWidget);
      expect(find.text('Controles'), findsOneWidget);
      expect(find.text('Atividade'), findsOneWidget);

      // Resumo (padrão): métricas + barra rápida, sem cards de outras sub-abas
      expect(find.byType(LocalQuickCommandBar), findsOneWidget);
      expect(find.text('Rede'), findsNothing);
      expect(find.byType(PowerControlCard), findsNothing);
      expect(find.text('Atividade Recente'), findsNothing);

      // Telemetria
      await tester.tap(find.byKey(const ValueKey('status_subtab_telemetria')));
      await tester.pumpAndSettle();
      expect(find.text('Rede'), findsOneWidget);
      expect(find.text('Tempo ligado'), findsOneWidget);
      expect(find.byType(LocalQuickCommandBar), findsNothing);

      // Controles
      await tester.tap(find.byKey(const ValueKey('status_subtab_controles')));
      await tester.pumpAndSettle();
      expect(find.byType(PowerControlCard), findsOneWidget);
      expect(find.byType(RemoteInputCard), findsOneWidget);
      expect(
        find.byKey(const ValueKey('export_diagnostics_card_button')),
        findsNothing,
      );

      // Atividade
      await tester.tap(find.byKey(const ValueKey('status_subtab_atividade')));
      await tester.pumpAndSettle();
      expect(find.text('Atividade Recente'), findsOneWidget);
      expect(find.byKey(const ValueKey('activity-pc-filter')), findsOneWidget);
    },
  );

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
    'SecurityCenterCard alinha horizontalmente a 16dp das bordas na sub-aba Controles',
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
          home: StatusPage(
            isFullscreen: false,
            onToggleFullscreen: () {},
            signalRService: signalR,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('status_subtab_controles')));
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

        for (final key in const [
          ValueKey('status_subtab_resumo'),
          ValueKey('status_subtab_telemetria'),
          ValueKey('status_subtab_controles'),
          ValueKey('status_subtab_atividade'),
        ]) {
          final rect = tester.getRect(find.byKey(key));
          expect(rect.height, greaterThanOrEqualTo(48.0));
          expect(rect.width, greaterThanOrEqualTo(48.0));
        }

        final reconnectRect = tester.getRect(
          find.byKey(const ValueKey('reconnect_bridge_button')),
        );
        expect(reconnectRect.height, greaterThanOrEqualTo(48.0));

        // Semântica da sub-aba selecionada
        final semantics = tester.getSemantics(
          find.byKey(const ValueKey('status_subtab_resumo')),
        );
        expect(semantics.label, contains('Resumo'));
        expect(semantics.flagsCollection.isSelected, Tristate.isTrue);
      }
    },
  );
}
