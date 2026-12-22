import 'dart:convert';

import 'package:command/core/core.dart';
import 'package:command/src/config/config_page.dart';
import 'package:command/src/connection/pc_connections.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/connection/reconnection_fallback_service.dart';
import 'package:command/src/services/notification_mirroring_service.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _RecordingSignalR extends SignalRService {
  final List<({String baseUrl, String? apiKey, String? bearer, String? pin})>
      initCalls = [];

  @override
  Future<void> init(
    String baseUrl, {
    String? apiKey,
    String? bearerToken,
    String? certificatePin,
  }) async {
    initCalls.add((
      baseUrl: baseUrl,
      apiKey: apiKey,
      bearer: bearerToken,
      pin: certificatePin,
    ));
    currentUrl.value = baseUrl;
    connectionStatus.value = 'Connected';
  }

  @override
  Future<void> dispose() async {}
}

class _CapturingHttpClient extends http.BaseClient {
  final Map<String, int> statusByHost;
  final List<http.BaseRequest> requests = [];

  _CapturingHttpClient(this.statusByHost);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests.add(request);
    final code = statusByHost[request.url.host] ?? 404;
    return http.StreamedResponse(Stream.value(utf8.encode('{}')), code);
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    PcStore.currentId = null;
    NotificationMirroringService.targetSyncOverride = null;
  });

  tearDown(() async {
    NotificationMirroringService.targetSyncOverride = null;
    await GetIt.I.reset();
  });

  Future<SavedPc> seedPinnedPc({
    required String name,
    required String ip,
    String? lanIp,
    String? tailscaleIp,
    String pinChar = 'a',
  }) async {
    final pin = List.filled(64, pinChar).join();
    final pc = await PcStore.upsert(
      name: name,
      ip: ip,
      port: '4787',
      lanIp: lanIp,
      tailscaleIp: tailscaleIp,
      controlPort: '4788',
      apiKey: 'legacy-key',
    );
    await PcStore.setControlCredential(
      pcId: pc.id,
      deviceId: 'dev-$name',
      certificatePin: pin,
      credential: 'bearer-$name',
      controlPort: '4788',
    );
    final pcs = await PcStore.load();
    return pcs.firstWhere((p) => p.id == pc.id);
  }

  testWidgets(
    'displays labeled LAN and Tailscale rows with explicit active icon+text and muted empty state without overflow on 320px width',
    (tester) async {
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final signalR = _RecordingSignalR();
      GetIt.I.registerSingleton<SignalRService>(signalR);
      GetIt.I.registerSingleton<PcConnections>(PcConnections(signalR));

      final dualPc = await seedPinnedPc(
        name: 'Desktop-Principal',
        ip: '192.168.100.250',
        lanIp: '192.168.100.250',
        tailscaleIp: '100.88.12.34',
      );
      final lanOnlyPc = await seedPinnedPc(
        name: 'Notebook-Escritorio',
        ip: '192.168.1.40',
        lanIp: '192.168.1.40',
        pinChar: 'b',
      );
      await PcStore.select(dualPc);

      await tester.pumpWidget(const MaterialApp(home: ConfigPage()));
      await tester.pumpAndSettle();

      // Dual-IP PC shows both LAN and Tailscale rows; LAN has active icon + text.
      final dualLanRow = find.byKey(Key('pc_lan_row_${dualPc.id}'));
      final dualTsRow = find.byKey(Key('pc_tailscale_row_${dualPc.id}'));
      expect(dualLanRow, findsOneWidget);
      expect(dualTsRow, findsOneWidget);

      expect(
        find.descendant(of: dualLanRow, matching: find.text('LAN:')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: dualLanRow,
          matching: find.text('192.168.100.250:4788'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: dualLanRow, matching: find.text('Ativo')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: dualLanRow,
          matching: find.byIcon(Icons.check_circle),
        ),
        findsOneWidget,
      );

      expect(
        find.descendant(of: dualTsRow, matching: find.text('Tailscale:')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: dualTsRow,
          matching: find.text('100.88.12.34:4788'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: dualTsRow, matching: find.text('Ativo')),
        findsNothing,
      );

      // LAN-only PC shows muted empty state for Tailscale.
      final lanOnlyTsRow = find.byKey(Key('pc_tailscale_row_${lanOnlyPc.id}'));
      expect(
        find.descendant(
          of: lanOnlyTsRow,
          matching: find.text('Não configurado'),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'clearing inactive Tailscale slot removes it without probing and stops getCandidates from returning it',
    (tester) async {
      final signalR = _RecordingSignalR();
      final client = CommandClient(baseUrl: 'https://192.168.1.50:4788');
      GetIt.I.registerSingleton<CommandClient>(client);
      GetIt.I.registerSingleton<SignalRService>(signalR);
      GetIt.I.registerSingleton<PcConnections>(PcConnections(signalR));

      await seedPinnedPc(
        name: 'WorkPC',
        ip: '192.168.1.50',
        lanIp: '192.168.1.50',
        tailscaleIp: '100.64.12.34',
      );

      final mockHttp = _CapturingHttpClient({});
      final reconnection = ReconnectionFallbackService(httpClient: mockHttp);

      await tester.pumpWidget(
        MaterialApp(home: ConfigPage(reconnectionService: reconnection)),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Atualizar IP'));
      await tester.pumpAndSettle();

      // Both fields are prefilled.
      final lanField = tester.widget<LabeledTextField>(
        find.byKey(const Key('update_pc_lan_ip_field')),
      );
      final tsField = tester.widget<LabeledTextField>(
        find.byKey(const Key('update_pc_tailscale_ip_field')),
      );
      expect(lanField.controller?.text, '192.168.1.50');
      expect(tsField.controller?.text, '100.64.12.34');

      // Clear inactive Tailscale slot and save.
      await tester.tap(find.byKey(const Key('btn_clear_tailscale_ip')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('btn_confirm_update_pc_ip')));
      await tester.pumpAndSettle();

      // No network probe should be performed for a cleared slot.
      expect(mockHttp.requests, isEmpty);
      expect(signalR.initCalls, isEmpty);

      final updatedPc = (await PcStore.load()).single;
      expect(updatedPc.ip, '192.168.1.50');
      expect(updatedPc.lanIp, '192.168.1.50');
      expect(updatedPc.tailscaleIp, isNull);

      final candidates = await reconnection.getCandidates(
        updatedPc,
        discoveredDevices: const [],
      );
      expect(candidates, equals(['192.168.1.50']));
    },
  );

  testWidgets(
    'clearing active LAN slot promotes Tailscale to pc.ip and refreshes CommandClient, SignalRService, and NotificationMirroringService',
    (tester) async {
      final synced = <SavedPc?>[];
      NotificationMirroringService.targetSyncOverride = (pc) async {
        synced.add(pc);
      };

      final signalR = _RecordingSignalR();
      final client = CommandClient(baseUrl: 'https://192.168.1.50:4788');
      GetIt.I.registerSingleton<CommandClient>(client);
      GetIt.I.registerSingleton<SignalRService>(signalR);
      GetIt.I.registerSingleton<PcConnections>(PcConnections(signalR));

      await seedPinnedPc(
        name: 'WorkPC',
        ip: '192.168.1.50',
        lanIp: '192.168.1.50',
        tailscaleIp: '100.64.12.34',
      );
      synced.clear();

      final mockHttp = _CapturingHttpClient({});
      final reconnection = ReconnectionFallbackService(httpClient: mockHttp);

      await tester.pumpWidget(
        MaterialApp(home: ConfigPage(reconnectionService: reconnection)),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Atualizar IP'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('btn_clear_lan_ip')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('btn_confirm_update_pc_ip')));
      await tester.pumpAndSettle();

      expect(mockHttp.requests, isEmpty);

      final updatedPc = (await PcStore.load()).single;
      expect(updatedPc.ip, '100.64.12.34');
      expect(updatedPc.lanIp, isNull);
      expect(updatedPc.tailscaleIp, '100.64.12.34');
      expect(client.currentBaseUrl, 'https://100.64.12.34:4788');
      expect(signalR.initCalls, hasLength(1));
      expect(signalR.initCalls.single.baseUrl, 'https://100.64.12.34:4788');
      expect(synced, isNotEmpty);
      expect(synced.last?.baseUrl, 'https://100.64.12.34:4788');
    },
  );

  testWidgets(
    'clearing active slot on connected secondary PC refreshes PcConnections',
    (tester) async {
      final primarySignalR = _RecordingSignalR();
      final secondaryServices = <_RecordingSignalR>[];
      final connections = PcConnections(
        primarySignalR,
        factory: () {
          final svc = _RecordingSignalR();
          secondaryServices.add(svc);
          return svc;
        },
      );
      final client = CommandClient(baseUrl: 'https://192.168.1.10:4788');
      GetIt.I.registerSingleton<CommandClient>(client);
      GetIt.I.registerSingleton<SignalRService>(primarySignalR);
      GetIt.I.registerSingleton<PcConnections>(connections);

      final primaryPc = await seedPinnedPc(
        name: 'PrimaryPC',
        ip: '192.168.1.10',
        lanIp: '192.168.1.10',
        pinChar: 'a',
      );
      final secondaryPc = await seedPinnedPc(
        name: 'SecondaryPC',
        ip: '192.168.1.20',
        lanIp: '192.168.1.20',
        tailscaleIp: '100.77.2.3',
        pinChar: 'b',
      );
      await PcStore.select(primaryPc);
      await connections.connectSecondary(secondaryPc);
      expect(secondaryServices, hasLength(1));

      final reconnection = ReconnectionFallbackService(
        httpClient: _CapturingHttpClient({}),
      );
      await tester.pumpWidget(
        MaterialApp(home: ConfigPage(reconnectionService: reconnection)),
      );
      await tester.pumpAndSettle();

      // Open menu of the second PC (SecondaryPC).
      await tester.tap(find.byType(PopupMenuButton<String>).at(1));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Atualizar IP'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('btn_clear_lan_ip')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('btn_confirm_update_pc_ip')));
      await tester.pumpAndSettle();

      // Secondary connection was torn down and recreated with the promoted Tailscale IP.
      expect(secondaryServices, hasLength(2));
      expect(
        secondaryServices.last.initCalls.single.baseUrl,
        'https://100.77.2.3:4788',
      );
      expect(connections.secondaryPc?.ip, '100.77.2.3');
    },
  );

  testWidgets(
    'dialog validates both-empty and wrong-network IPs inline without probing or mutating PcStore',
    (tester) async {
      final signalR = _RecordingSignalR();
      GetIt.I.registerSingleton<SignalRService>(signalR);
      GetIt.I.registerSingleton<PcConnections>(PcConnections(signalR));

      await seedPinnedPc(
        name: 'WorkPC',
        ip: '192.168.1.50',
        lanIp: '192.168.1.50',
        tailscaleIp: '100.64.12.34',
      );

      final mockHttp = _CapturingHttpClient({});
      final reconnection = ReconnectionFallbackService(httpClient: mockHttp);

      await tester.pumpWidget(
        MaterialApp(home: ConfigPage(reconnectionService: reconnection)),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Atualizar IP'));
      await tester.pumpAndSettle();

      // 1) Both fields empty -> inline error, dialog stays open.
      await tester.tap(find.byKey(const Key('btn_clear_lan_ip')));
      await tester.tap(find.byKey(const Key('btn_clear_tailscale_ip')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('btn_confirm_update_pc_ip')));
      await tester.pumpAndSettle();

      expect(
        find.text('Informe pelo menos um endereço (LAN ou Tailscale).'),
        findsOneWidget,
      );

      // 2) Tailscale IP in LAN field + LAN IP in Tailscale field -> inline field errors.
      await tester.enterText(
        find.byKey(const Key('update_pc_lan_ip_field')),
        '100.64.1.9',
      );
      await tester.enterText(
        find.byKey(const Key('update_pc_tailscale_ip_field')),
        '192.168.1.99',
      );
      await tester.tap(find.byKey(const Key('btn_confirm_update_pc_ip')));
      await tester.pumpAndSettle();

      expect(
        find.text(
          'Endereços Tailscale (100.64.0.0/10) devem ir no campo Tailscale.',
        ),
        findsOneWidget,
      );
      expect(
        find.text('Informe um endereço Tailscale válido (faixa 100.64.0.0/10).'),
        findsOneWidget,
      );

      // Cancel and verify nothing was probed or changed.
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();

      expect(mockHttp.requests, isEmpty);
      final saved = (await PcStore.load()).single;
      expect(saved.ip, '192.168.1.50');
      expect(saved.lanIp, '192.168.1.50');
      expect(saved.tailscaleIp, '100.64.12.34');
    },
  );

  testWidgets(
    'failed probe reports which address failed and leaves saved profile unchanged',
    (tester) async {
      final signalR = _RecordingSignalR();
      GetIt.I.registerSingleton<SignalRService>(signalR);
      GetIt.I.registerSingleton<PcConnections>(PcConnections(signalR));

      await seedPinnedPc(
        name: 'WorkPC',
        ip: '192.168.1.50',
        lanIp: '192.168.1.50',
      );

      // New LAN succeeds, new Tailscale fails verification.
      final mockHttp = _CapturingHttpClient({
        '192.168.1.60': 200,
        '100.64.99.88': 500,
      });
      final reconnection = ReconnectionFallbackService(httpClient: mockHttp);

      await tester.pumpWidget(
        MaterialApp(home: ConfigPage(reconnectionService: reconnection)),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Atualizar IP'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('update_pc_lan_ip_field')),
        '192.168.1.60',
      );
      await tester.enterText(
        find.byKey(const Key('update_pc_tailscale_ip_field')),
        '100.64.99.88',
      );
      await tester.tap(find.byKey(const Key('btn_confirm_update_pc_ip')));
      await tester.pumpAndSettle();

      expect(mockHttp.requests, hasLength(2));
      expect(
        find.textContaining('100.64.99.88'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Não foi possível verificar o certificado'),
        findsOneWidget,
      );

      final saved = (await PcStore.load()).single;
      expect(saved.ip, '192.168.1.50');
      expect(saved.lanIp, '192.168.1.50');
      expect(saved.tailscaleIp, isNull);
    },
  );
}
