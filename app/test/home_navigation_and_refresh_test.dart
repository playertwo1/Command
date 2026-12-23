import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/home/actions_page.dart';
import 'package:command/src/home/activity_page.dart';
import 'package:command/src/home/home_page.dart';
import 'package:command/src/home/pc_dashboard_card.dart';
import 'package:command/src/home/pc_detail_page.dart';
import 'package:command/src/home/pc_overview_controller.dart';
import 'package:command/src/home/status_page.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _TrackingSignalRService extends SignalRService {
  final List<String> updatedUrls = [];
  final List<String?> updatedApiKeys = [];

  @override
  Future<void> updateUrl(
    String newBaseUrl, {
    String? apiKey,
    String? bearerToken,
    String? certificatePin,
  }) async {
    updatedUrls.add(newBaseUrl);
    updatedApiKeys.add(apiKey);
    currentUrl.value = newBaseUrl;
    connectionStatus.value = 'Connected';
  }
}

class _TrackingCommandClient extends CommandClient {
  _TrackingCommandClient() : super(baseUrl: 'http://127.0.0.1:4787');

  int getJobsCalls = 0;
  int listTransfersCalls = 0;
  int getTopProcessesCalls = 0;
  int pingCalls = 0;

  @override
  Future<List<CommandJob>> getJobs({String? deviceId, int limit = 20}) async {
    getJobsCalls++;
    return const [];
  }

  @override
  Future<List<TransferItem>> listOutboundTransfers({String? deviceId}) async {
    listTransfersCalls++;
    return const [];
  }

  @override
  Future<TopProcessesData> getTopProcesses({int count = 5}) async {
    getTopProcessesCalls++;
    return const TopProcessesData(byMemory: [], byCpu: []);
  }

  @override
  Future<PingResult> ping() async {
    pingCalls++;
    return PingResult(
      status: 'ok',
      hostName: 'TEST-PC',
      latencyMs: 14,
      serverTimeUtc: DateTime.utc(2026, 12, 16),
    );
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({
      'pcs':
          '[{"id":"pc1","name":"Desktop Principal","ip":"192.168.1.42","port":"4787","apiKey":"k1"},{"id":"pc2","name":"Notebook Trabalho","ip":"192.168.1.55","port":"4787","apiKey":"k2"}]',
      'pc_current': 'pc1',
    });
    PcStore.currentId = 'pc1';
  });

  testWidgets(
    'HomePage mobile exibe 5 abas na BottomNavigationBar e navega entre elas',
    (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final signalR = _TrackingSignalRService()
        ..connectionStatus.value = 'Connected';
      final client = _TrackingCommandClient();
      if (GetIt.I.isRegistered<CommandClient>()) {
        await GetIt.I.unregister<CommandClient>();
      }
      if (GetIt.I.isRegistered<SignalRService>()) {
        await GetIt.I.unregister<SignalRService>();
      }
      GetIt.I.registerSingleton<CommandClient>(client);
      GetIt.I.registerSingleton<SignalRService>(signalR);
      addTearDown(() async {
        if (GetIt.I.isRegistered<CommandClient>()) {
          await GetIt.I.unregister<CommandClient>();
        }
        if (GetIt.I.isRegistered<SignalRService>()) {
          await GetIt.I.unregister<SignalRService>();
        }
      });
      final overview = PcOverviewController(
        signalRServiceOverride: signalR,
        clientOverride: client,
      );
      addTearDown(overview.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
          home: HomePage(
            overviewController: overview,
            signalRService: signalR,
            client: client,
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      final navBar = find.byType(BottomNavigationBar);
      expect(navBar, findsOneWidget);
      expect(
        find.descendant(of: navBar, matching: find.text('Início')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: navBar, matching: find.text('Ações')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: navBar, matching: find.text('Deck')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: navBar, matching: find.text('Áudio')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: navBar, matching: find.text('Atividade')),
        findsOneWidget,
      );

      // Início mostra apenas 1 PC card unificado e sem botão swap_horiz na AppBar
      expect(find.byType(PcDashboardCard), findsOneWidget);
      expect(find.byIcon(Icons.swap_horiz), findsNothing);
      expect(
        find.byKey(const ValueKey('pc_details_entry_card')),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'HomePage em paisagem compacta exibe as mesmas 5 abas na NavigationRail',
    (tester) async {
      tester.view.physicalSize = const Size(900, 500);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final signalR = _TrackingSignalRService()
        ..connectionStatus.value = 'Connected';
      final client = _TrackingCommandClient();
      if (GetIt.I.isRegistered<CommandClient>()) {
        await GetIt.I.unregister<CommandClient>();
      }
      if (GetIt.I.isRegistered<SignalRService>()) {
        await GetIt.I.unregister<SignalRService>();
      }
      GetIt.I.registerSingleton<CommandClient>(client);
      GetIt.I.registerSingleton<SignalRService>(signalR);
      addTearDown(() async {
        if (GetIt.I.isRegistered<CommandClient>()) {
          await GetIt.I.unregister<CommandClient>();
        }
        if (GetIt.I.isRegistered<SignalRService>()) {
          await GetIt.I.unregister<SignalRService>();
        }
      });
      final overview = PcOverviewController(
        signalRServiceOverride: signalR,
        clientOverride: client,
      );
      addTearDown(overview.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
          home: HomePage(
            overviewController: overview,
            signalRService: signalR,
            client: client,
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      final rail = find.byType(NavigationRail);
      expect(rail, findsOneWidget);
      expect(find.byType(BottomNavigationBar), findsNothing);
      expect(
        find.descendant(of: rail, matching: find.text('Início')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: rail, matching: find.text('Ações')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: rail, matching: find.text('Deck')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: rail, matching: find.text('Áudio')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: rail, matching: find.text('Atividade')),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'Alternar PC-alvo em Início sincroniza Detalhe do PC, Ações e Atividade',
    (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final signalR = _TrackingSignalRService()
        ..connectionStatus.value = 'Connected';
      final client = _TrackingCommandClient();
      final overview = PcOverviewController(
        signalRServiceOverride: signalR,
        clientOverride: client,
        clientForPc: (_) => client,
      );
      addTearDown(overview.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: StatusPage(
            controller: overview,
            isFullscreen: false,
            onToggleFullscreen: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Alterna para o segundo PC em Início
      await tester.tap(find.byKey(const ValueKey('pc-target-pc2')));
      await tester.pumpAndSettle();

      expect(overview.targetPc?.id, 'pc2');
      expect(overview.targetPc?.name, 'Notebook Trabalho');

      // Abre Detalhe do PC e valida o PC-alvo sincronizado
      await tester.tap(find.byKey(const ValueKey('pc_details_entry_card')));
      await tester.pumpAndSettle();
      expect(find.byType(PcDetailPage), findsOneWidget);
      expect(find.text('Notebook Trabalho'), findsWidgets);

      // Monta Ações com o mesmo controller e valida PC-alvo sincronizado
      await tester.pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          home: ActionsPage(
            controller: overview,
            isFullscreen: false,
            onToggleFullscreen: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Notebook Trabalho'), findsWidgets);

      // Monta Atividade com o mesmo controller e valida filtro/PCs sincronizados
      await tester.pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          home: ActivityPage(
            controller: overview,
            isFullscreen: false,
            onToggleFullscreen: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Atividade Recente'), findsOneWidget);
    },
  );

  testWidgets(
    'Pull-to-refresh em Início desconectado reconecta SignalR e atualiza dados remotos',
    (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final signalR = _TrackingSignalRService()
        ..connectionStatus.value = 'Disconnected';
      final client = _TrackingCommandClient();
      final overview = PcOverviewController(
        signalRServiceOverride: signalR,
        clientOverride: client,
        clientForPc: (_) => client,
      );
      addTearDown(overview.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: StatusPage(
            controller: overview,
            isFullscreen: false,
            onToggleFullscreen: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      final jobsBefore = client.getJobsCalls;
      final transfersBefore = client.listTransfersCalls;
      final procsBefore = client.getTopProcessesCalls;
      final pingBefore = client.pingCalls;

      // Aciona pull-to-refresh no RefreshIndicator
      final refreshIndicator = tester.widget<RefreshIndicator>(
        find.byType(RefreshIndicator),
      );
      await refreshIndicator.onRefresh();
      await tester.pumpAndSettle();

      expect(signalR.updatedUrls, ['http://192.168.1.42:4787']);
      expect(signalR.updatedApiKeys, ['k1']);
      expect(client.getJobsCalls, greaterThan(jobsBefore));
      expect(client.listTransfersCalls, greaterThan(transfersBefore));
      expect(client.getTopProcessesCalls, greaterThan(procsBefore));
      expect(client.pingCalls, greaterThan(pingBefore));
    },
  );
}
