import 'dart:async';

import 'package:command/core/core.dart';
import 'package:command/src/config/config_page.dart';
import 'package:command/src/config/pc_switcher.dart';
import 'package:command/src/connection/pc_connections.dart';
import 'package:command/src/connection/pc_reachability_controller.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/connection/reconnection_fallback_service.dart';
import 'package:command/src/home/pc_dashboard_card.dart';
import 'package:command/src/home/pc_switcher_modal.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _StubSignalRService extends SignalRService {
  @override
  Future<void> init(
    String url, {
    String? apiKey,
    String? bearerToken,
    String? certificatePin,
  }) async {
    currentUrl.value = url;
  }

  @override
  Future<void> dispose() async {
    connectionStatus.value = 'Disconnected';
  }
}

class _StubFallbackService extends ReconnectionFallbackService {
  _StubFallbackService(this.responses);

  final Map<String, Future<bool> Function()> responses;
  final List<String> probedIps = [];

  @override
  Future<bool> probeAddress(
    String ip,
    String port, {
    String? apiKey,
    String? bearerToken,
    String? certificatePin,
    Duration timeout = const Duration(milliseconds: 1200),
  }) async {
    probedIps.add(ip);
    final fn = responses[ip];
    if (fn != null) return fn();
    return false;
  }
}

SavedPc _pinnedPc({
  required String id,
  required String name,
  required String ip,
  WakeOnLanConfig? wolConfig,
}) => SavedPc(
  id: id,
  name: name,
  ip: ip,
  port: '4787',
  controlPort: '4788',
  controlCertificatePin: 'pin-$id',
  controlCredential: 'cred-$id',
  wolConfig: wolConfig,
);

Widget _wrap(Widget child) => MaterialApp(
  theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
  home: Scaffold(body: child),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    AppLanguage.choice.value = 'pt';
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    await GetIt.I.reset();
  });

  tearDown(() async {
    await GetIt.I.reset();
  });

  testWidgets(
    'PcSwitcherModal shows live badges for 3 PCs and inline Acordar flips offline to Online without switching active PC',
    (tester) async {
      final pc1 = _pinnedPc(id: 'pc-1', name: 'Desktop', ip: '192.168.1.10');
      final pc2 = _pinnedPc(id: 'pc-2', name: 'Notebook', ip: '192.168.1.11');
      final pc3 = _pinnedPc(
        id: 'pc-3',
        name: 'Media PC',
        ip: '192.168.1.12',
        wolConfig: const WakeOnLanConfig(
          macAddress: 'AA:BB:CC:DD:EE:FF',
          broadcastIp: '192.168.1.255',
          wolPort: 9,
        ),
      );
      PcStore.currentId = pc1.id;

      final primary = _StubSignalRService()
        ..connectionStatus.value = 'Connected';
      final secondary = _StubSignalRService()
        ..connectionStatus.value = 'Connected';
      final connections = PcConnections(primary, factory: () => secondary);
      await connections.connectSecondary(pc2);

      var pc3Online = false;
      final wakeProbeCompleter = Completer<bool>();
      var wakeCalls = 0;
      final fallback = _StubFallbackService({
        '192.168.1.12': () async {
          if (wakeCalls > 0) return wakeProbeCompleter.future;
          return pc3Online;
        },
      });

      final reachability = PcReachabilityController(
        connections: connections,
        fallbackService: fallback,
        isWeb: false,
        wolSender: (packet, ip, port) async {
          wakeCalls++;
          return packet.length;
        },
        localIpProvider: () async => '192.168.1.50',
        wolMaxAttempts: 2,
        wolPollInterval: Duration.zero,
      );

      SavedPc? selectedPc;
      await tester.pumpWidget(
        _wrap(
          PcSwitcherModal(
            savedPcs: [pc1, pc2, pc3],
            currentPc: pc1,
            reachabilityController: reachability,
            onClose: () {},
            onSelectPc: (pc) async => selectedPc = pc,
            onManagePcs: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Desktop'), findsOneWidget);
      expect(find.text('Notebook'), findsOneWidget);
      expect(find.text('Media PC'), findsOneWidget);
      expect(find.text('Online'), findsNWidgets(2));
      expect(find.text('Offline'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('pc-switcher-wake-pc-3')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('pc-switcher-wake-pc-3')));
      await tester.pump();
      await tester.pump();

      expect(selectedPc, isNull);
      expect(wakeCalls, 1);
      expect(
        find.byKey(const ValueKey('pc-switcher-waking-pc-3')),
        findsOneWidget,
      );
      expect(find.text('Acordando...'), findsOneWidget);

      pc3Online = true;
      wakeProbeCompleter.complete(true);
      await tester.pumpAndSettle();

      expect(find.text('Online'), findsNWidgets(3));
      expect(find.byKey(const ValueKey('pc-switcher-wake-pc-3')), findsNothing);
      expect(selectedPc, isNull);
    },
  );

  testWidgets(
    'PcDashboardCard shows actionable Acordar and Configurar WoL without hijacking card target selection',
    (tester) async {
      final pc1 = _pinnedPc(
        id: 'pc-1',
        name: 'Desktop',
        ip: '192.168.1.10',
        wolConfig: const WakeOnLanConfig(
          macAddress: 'AA:BB:CC:DD:EE:FF',
          broadcastIp: '192.168.1.255',
          wolPort: 9,
        ),
      );
      final pc2 = _pinnedPc(id: 'pc-2', name: 'Notebook', ip: '192.168.1.11');
      PcStore.currentId = pc1.id;

      final primary = _StubSignalRService()
        ..connectionStatus.value = 'Disconnected';
      final secondary = _StubSignalRService()
        ..connectionStatus.value = 'Disconnected';
      final connections = PcConnections(primary, factory: () => secondary);
      await connections.connectSecondary(pc2);

      final reachability = PcReachabilityController(
        connections: connections,
        fallbackService: _StubFallbackService({}),
        isWeb: false,
      );

      SavedPc? selectedTarget;
      SavedPc? wokenPc;
      SavedPc? configuredPc;

      await tester.pumpWidget(
        _wrap(
          PcDashboardCard(
            primaryPc: pc1,
            secondaryPc: pc2,
            primaryConnection: primary,
            secondaryConnection: secondary,
            targetPcId: pc1.id,
            reachabilityController: reachability,
            onTargetSelected: (pc) => selectedTarget = pc,
            onWakePc: (pc) async => wokenPc = pc,
            onConfigureWol: (pc) async => configuredPc = pc,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('pc-wol-action-pc-1')), findsOneWidget);
      expect(find.byKey(const ValueKey('pc-wol-action-pc-2')), findsOneWidget);
      expect(find.text('Acordar'), findsOneWidget);
      expect(find.text('Configurar WoL'), findsOneWidget);

      // Tapping Acordar must NOT trigger card target selection.
      await tester.tap(find.byKey(const ValueKey('pc-wol-action-pc-1')));
      await tester.pump();
      expect(wokenPc?.id, 'pc-1');
      expect(selectedTarget, isNull);

      // Tapping Configurar WoL must NOT trigger card target selection.
      await tester.tap(find.byKey(const ValueKey('pc-wol-action-pc-2')));
      await tester.pump();
      expect(configuredPc?.id, 'pc-2');
      expect(selectedTarget, isNull);

      // Tapping the card title still selects the target PC.
      await tester.tap(find.text('Notebook'));
      await tester.pump();
      expect(selectedTarget?.id, 'pc-2');
    },
  );

  testWidgets(
    'ConfigPage shows live probed status instead of Desconectado and includes Acordar (WoL) in menu',
    (tester) async {
      final pc1 = await PcStore.upsert(
        ip: '192.168.1.10',
        port: '4787',
        name: 'Desktop',
      );
      await PcStore.setControlCredential(
        pcId: pc1.id,
        deviceId: 'dev-1',
        certificatePin: 'pin-1',
        credential: 'cred-1',
      );

      final pc2 = await PcStore.upsert(
        ip: '192.168.1.11',
        port: '4787',
        name: 'Notebook',
      );
      await PcStore.setControlCredential(
        pcId: pc2.id,
        deviceId: 'dev-2',
        certificatePin: 'pin-2',
        credential: 'cred-2',
      );

      final pc3 = await PcStore.upsert(
        ip: '192.168.1.12',
        port: '4787',
        name: 'Media PC',
      );
      await PcStore.setControlCredential(
        pcId: pc3.id,
        deviceId: 'dev-3',
        certificatePin: 'pin-3',
        credential: 'cred-3',
      );
      await PcStore.setWakeOnLanConfig(
        pc3.id,
        const WakeOnLanConfig(
          macAddress: 'AA:BB:CC:DD:EE:FF',
          broadcastIp: '192.168.1.255',
          wolPort: 9,
        ),
      );
      await PcStore.select(pc1);

      final primary = _StubSignalRService()
        ..connectionStatus.value = 'Connected';
      final secondary = _StubSignalRService()
        ..connectionStatus.value = 'Connected';
      final connections = PcConnections(primary, factory: () => secondary);
      GetIt.I.registerSingleton<SignalRService>(primary);
      GetIt.I.registerSingleton<PcConnections>(connections);
      GetIt.I.registerSingleton<CommandClient>(
        CommandClient(baseUrl: 'https://192.168.1.10:4788'),
      );

      var wakeSent = false;
      final fallback = _StubFallbackService({
        '192.168.1.11': () async => true,
        '192.168.1.12': () async => wakeSent,
      });
      final reachability = PcReachabilityController(
        connections: connections,
        fallbackService: fallback,
        isWeb: false,
        wolSender: (packet, ip, port) async {
          wakeSent = true;
          return packet.length;
        },
        localIpProvider: () async => '192.168.1.50',
        wolMaxAttempts: 2,
        wolPollInterval: Duration.zero,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
          home: ConfigPage(reachabilityController: reachability),
        ),
      );
      await tester.pumpAndSettle();

      // Non-connected PCs show live probed Online/Offline, never static Desconectado.
      expect(find.textContaining('Desconectado'), findsNothing);
      final notebookTile = find.ancestor(
        of: find.text('Notebook'),
        matching: find.byType(ListTile),
      );
      final mediaPcTile = find.ancestor(
        of: find.text('Media PC'),
        matching: find.byType(ListTile),
      );
      expect(
        find.descendant(
          of: notebookTile,
          matching: find.textContaining('192.168.1.11:4788'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: notebookTile,
          matching: find.textContaining('Online'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: mediaPcTile,
          matching: find.textContaining('192.168.1.12:4788'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: mediaPcTile,
          matching: find.textContaining('Offline'),
        ),
        findsOneWidget,
      );

      // Open trailing menu on Media PC (3rd ListTile) and tap Acordar (WoL).
      final menuButtons = find.byType(PopupMenuButton<String>);
      await tester.tap(menuButtons.at(2));
      await tester.pumpAndSettle();

      expect(find.text('Acordar (WoL)'), findsOneWidget);
      await tester.tap(find.text('Acordar (WoL)'));
      await tester.pumpAndSettle();

      expect(wakeSent, isTrue);
      expect(
        find.descendant(
          of: mediaPcTile,
          matching: find.textContaining('Online'),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'PcMenuButton refreshes on open, shows live badges, and wakes offline PC inline without switching',
    (tester) async {
      final pc1 = await PcStore.upsert(
        ip: '192.168.1.10',
        port: '4787',
        name: 'Desktop',
      );
      await PcStore.setControlCredential(
        pcId: pc1.id,
        deviceId: 'dev-1',
        certificatePin: 'pin-1',
        credential: 'cred-1',
      );
      final pc2 = await PcStore.upsert(
        ip: '192.168.1.11',
        port: '4787',
        name: 'Media PC',
      );
      await PcStore.setControlCredential(
        pcId: pc2.id,
        deviceId: 'dev-2',
        certificatePin: 'pin-2',
        credential: 'cred-2',
      );
      await PcStore.setWakeOnLanConfig(
        pc2.id,
        const WakeOnLanConfig(
          macAddress: 'AA:BB:CC:DD:EE:FF',
          broadcastIp: '192.168.1.255',
          wolPort: 9,
        ),
      );
      await PcStore.select(pc1);

      final primary = _StubSignalRService()
        ..connectionStatus.value = 'Connected';
      final connections = PcConnections(
        primary,
        factory: _StubSignalRService.new,
      );

      var wakeSent = false;
      final fallback = _StubFallbackService({
        '192.168.1.11': () async => wakeSent,
      });
      final reachability = PcReachabilityController(
        connections: connections,
        fallbackService: fallback,
        isWeb: false,
        wolSender: (packet, ip, port) async {
          wakeSent = true;
          return packet.length;
        },
        localIpProvider: () async => '192.168.1.50',
        wolMaxAttempts: 2,
        wolPollInterval: Duration.zero,
      );

      SavedPc? switchedTo;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
          home: Scaffold(
            appBar: AppBar(
              actions: [
                PcMenuButton(
                  reachabilityController: reachability,
                  onSelectPc: (pc) async => switchedTo = pc,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.computer));
      await tester.pumpAndSettle();

      expect(fallback.probedIps, contains('192.168.1.11'));
      expect(find.byKey(ValueKey('pc-menu-status-${pc1.id}')), findsOneWidget);
      expect(find.byKey(ValueKey('pc-menu-status-${pc2.id}')), findsOneWidget);
      expect(find.text('Online'), findsOneWidget);
      expect(find.text('Offline'), findsOneWidget);
      expect(find.byKey(ValueKey('pc-menu-wake-${pc2.id}')), findsOneWidget);

      await tester.tap(find.byKey(ValueKey('pc-menu-wake-${pc2.id}')));
      await tester.pumpAndSettle();

      expect(wakeSent, isTrue);
      expect(switchedTo, isNull);
      expect(find.text('Online'), findsNWidgets(2));
    },
  );
}
