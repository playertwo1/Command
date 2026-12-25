import 'dart:convert';

import 'package:command/src/config/saved_pcs_section.dart';
import 'package:command/src/connection/connection_event_log.dart';
import 'package:command/src/connection/connection_troubleshooter_service.dart';
import 'package:command/src/connection/connection_troubleshooter_sheet.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/home/pc_dashboard_card.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:command/src/stream_deck/widgets/connection_chip.dart';
import 'package:command/src/stream_deck/widgets/deck_app_bar.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  setUp(() async {
    await GetIt.I.reset();
  });

  tearDown(() async {
    await GetIt.I.reset();
  });

  const usbPc = SavedPc(
    id: 'usb-pc-1',
    name: 'Desktop USB',
    ip: '127.0.0.1',
    port: '4787',
    lanIp: '192.168.1.50',
    controlPort: '4788',
    controlCertificatePin: 'aabbccdd',
    controlCredential: 'token-123',
  );

  group('ConnectionTransport & effectiveLanIpForPc', () {
    test('resolves usb, tailscale, and lan transports accurately', () {
      expect(usbPc.transport, ConnectionTransport.usb);
      expect(
        resolveConnectionTransport(targetIp: '100.64.1.2'),
        ConnectionTransport.tailscale,
      );
      expect(
        resolveConnectionTransport(targetIp: '192.168.1.20'),
        ConnectionTransport.lan,
      );
      expect(
        resolveConnectionTransport(baseUrl: 'https://127.0.0.1:4789'),
        ConnectionTransport.usb,
      );
    });

    test('effectiveLanIpForPc never returns loopback IP', () {
      const loopbackOnly = SavedPc(
        id: 'loop',
        name: 'Loop',
        ip: '127.0.0.1',
        port: '4787',
      );
      expect(effectiveLanIpForPc(loopbackOnly), isNull);
      expect(effectiveLanIpForPc(usbPc), '192.168.1.50');
    });
  });

  group('ConnectionTroubleshooterService USB flow', () {
    test(
      'runs 3-step USB pipeline on port 4789 and passes when healthy',
      () async {
        final probedPorts = <int>[];
        final service = ConnectionTroubleshooterService(
          pinnedClientFactory: (config) {
            probedPorts.add(config.port);
            return MockClient((req) async {
              if (req.url.path == '/api/ping') {
                return http.Response('{"ok":true}', 200);
              }
              return http.Response(jsonEncode({'ok': true}), 200);
            });
          },
        );

        final result = await service.run(pc: usbPc);
        expect(result.checks.map((c) => c.id).toList(), [
          'usb_route',
          'https_control',
          'auth',
        ]);
        expect(
          result.checks.every((c) => c.status == TroubleshootStatus.pass),
          isTrue,
        );
        expect(probedPorts, everyElement(4789));
      },
    );

    test('shows USB remediation when port 4789 refuses connections', () async {
      final service = ConnectionTroubleshooterService(
        probeTcpPort: (host, port, timeout) async {
          expect(host, '127.0.0.1');
          expect(port, 4789);
          return TcpProbeOutcome.refused;
        },
      );

      const unpinnedUsb = SavedPc(
        id: 'usb-2',
        name: 'USB',
        ip: '127.0.0.1',
        port: '4787',
      );
      final result = await service.run(pc: unpinnedUsb);
      final httpsCheck = result.checks.firstWhere(
        (c) => c.id == 'https_control',
      );
      expect(httpsCheck.status, TroubleshootStatus.fail);
      expect(httpsCheck.remediation, contains('USB'));
      expect(httpsCheck.remediation, isNot(contains('Wi-Fi')));
    });
  });

  group('USB indicators across status widgets', () {
    testWidgets('ConnectionChip and DeckAppBar render USB icon and label', (
      tester,
    ) async {
      final signalR = SignalRService();
      signalR.connectionStatus.value = 'Connected';
      GetIt.I.registerSingleton<SignalRService>(signalR);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.light(),
          home: Scaffold(
            appBar: DeckAppBar(
              title: 'Deck',
              showBackButton: false,
              onBack: null,
              editMode: false,
              hasActiveProfile: true,
              canImportBackup: false,
              transport: ConnectionTransport.usb,
              onOpenConnectionTroubleshooter: () {},
              onToggleEditMode: () {},
              onManageProfiles: () {},
              onOpenProfileSettings: () {},
              onOpenStarterTemplates: () {},
              onImportProfile: () {},
              onOpenSettings: () {},
            ),
            body: Column(
              children: [
                ConnectionChip(
                  signalRService: signalR,
                  transport: ConnectionTransport.usb,
                ),
                ConnectionChip(
                  compact: true,
                  signalRService: signalR,
                  transport: ConnectionTransport.usb,
                ),
              ],
            ),
          ),
        ),
      );

      expect(find.byIcon(Icons.usb), findsNWidgets(3));
      expect(find.text('Conectado via USB'), findsOneWidget);
      expect(find.text('USB'), findsOneWidget);
    });

    testWidgets('PcDashboardCard displays USB badge and port 4789', (
      tester,
    ) async {
      final signalR = SignalRService();
      signalR.connectionStatus.value = 'Connected';
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.light(),
          home: Scaffold(
            body: PcDashboardCard(
              primaryPc: usbPc,
              secondaryPc: null,
              primaryConnection: signalR,
              secondaryConnection: null,
              targetPcId: usbPc.id,
              onTargetSelected: (_) {},
            ),
          ),
        ),
      );

      expect(
        find.byKey(const ValueKey('pc-usb-badge-usb-pc-1')),
        findsOneWidget,
      );
      expect(find.text('127.0.0.1:4789'), findsOneWidget);
      expect(find.text('127.0.0.1:4787'), findsNothing);
    });

    testWidgets('ConnectionTroubleshooterSheet renders USB transport banner', (
      tester,
    ) async {
      final service = ConnectionTroubleshooterService(
        pinnedClientFactory: (_) =>
            MockClient((_) async => http.Response('{"ok":true}', 200)),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.light(),
          home: Scaffold(
            body: ConnectionTroubleshooterSheet(pc: usbPc, service: service),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('troubleshooter_transport_banner')),
        findsOneWidget,
      );
      expect(find.textContaining('127.0.0.1:4789'), findsWidgets);
    });
  });
}
