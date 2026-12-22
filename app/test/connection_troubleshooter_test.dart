import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:command/core/core.dart';
import 'package:command/src/config/config_page.dart';
import 'package:command/src/connection/connection_event_log.dart';
import 'package:command/src/connection/connection_troubleshooter_service.dart';
import 'package:command/src/connection/connection_troubleshooter_sheet.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/home/export_health_report_sheet.dart';
import 'package:command/src/home/status_page.dart';
import 'package:command/src/services/health_report_generator.dart';
import 'package:command/src/services/mdns_discovery_service.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    PcStore.currentId = null;
    ConnectionEventLog.instance.clear();
  });

  group('ConnectionEventLog', () {
    test('caps rolling buffer at 100 entries and strips secrets', () {
      final log = ConnectionEventLog();
      for (var i = 0; i < 120; i++) {
        log.record(
          category: 'signalr',
          message:
              'Event $i access_token=SECRET123 Bearer TOPSECRET999 from 192.168.1.50',
          targetHost: '192.168.1.50',
        );
      }

      expect(log.entries.length, ConnectionEventLog.maxEntries);
      expect(log.entries.first.message, contains('Event 20'));
      expect(log.entries.last.message, contains('Event 119'));
      expect(log.entries.last.message, isNot(contains('SECRET123')));
      expect(log.entries.last.message, isNot(contains('TOPSECRET999')));

      final sanitized = log.entries.last.toJson(sanitize: true);
      expect(sanitized['targetHost'], '192.168.*.***');
      expect(sanitized['message'], contains('192.168.*.***'));
      expect(sanitized['message'], isNot(contains('192.168.1.50')));
    });
  });

  group('ConnectionTroubleshooterService', () {
    const samplePc = SavedPc(
      id: 'pc-1',
      name: 'Desktop-Lab',
      ip: '192.168.1.42',
      port: '4787',
      apiKey: 'MY-SECRET-API-KEY-999',
    );

    test('passes all 6 checks when network, discovery, ports and auth succeed',
        () async {
      final mockHttp = MockClient((request) async {
        if (request.url.path == '/api/ping') {
          return http.Response('{"ok":true}', 200);
        }
        if (request.url.path == '/api/v1/diagnostics/network') {
          expect(request.headers['X-API-KEY'], 'MY-SECRET-API-KEY-999');
          return http.Response('{"overallStatus":"pass"}', 200);
        }
        return http.Response('Not Found', 404);
      });

      final service = ConnectionTroubleshooterService(
        getLocalWifiIp: () async => '192.168.1.10',
        discoverDevices: (_) async => const [
          DiscoveredCommandDevice(name: 'Desktop-Lab', ip: '192.168.1.42'),
        ],
        httpClient: mockHttp,
        probeTcpPort: (_, _, _) async => TcpProbeOutcome.reachable,
      );

      final result = await service.run(pc: samplePc);

      expect(result.checks.length, 6);
      expect(result.hasFailures, isFalse);
      expect(result.hasWarnings, isFalse);
      expect(
        result.checks.every((c) => c.status == TroubleshootStatus.pass),
        isTrue,
      );
      expect(ConnectionEventLog.instance.lastChecks.length, 6);
    });

    test('identifies subnet mismatch, HTTP timeout, HTTPS refused, and 401 auth',
        () async {
      final mockHttp = MockClient((request) async {
        if (request.url.path == '/api/ping') {
          return http.Response('{"ok":true}', 200);
        }
        if (request.url.path == '/api/v1/diagnostics/network') {
          return http.Response('Unauthorized', 401);
        }
        return http.Response('Not Found', 404);
      });

      final service = ConnectionTroubleshooterService(
        getLocalWifiIp: () async => '192.168.2.15',
        discoverDevices: (_) async => const [],
        httpClient: mockHttp,
        probeTcpPort: (_, _, _) async => TcpProbeOutcome.refused,
      );

      final result = await service.run(pc: samplePc);

      final byId = {for (final c in result.checks) c.id: c};
      expect(byId['wifi']!.status, TroubleshootStatus.pass);
      expect(byId['subnet']!.status, TroubleshootStatus.fail);
      expect(byId['subnet']!.remediation, isNotNull);
      expect(byId['discovery']!.status, TroubleshootStatus.warning);
      expect(byId['discovery']!.remediation, contains('Liberar no firewall'));
      expect(byId['http_ping']!.status, TroubleshootStatus.pass);
      expect(byId['https_control']!.status, TroubleshootStatus.fail);
      expect(byId['auth']!.status, TroubleshootStatus.fail);
      expect(byId['auth']!.summary, contains('401'));
    });

    test('identifies HTTP connection refused and skips auth gracefully',
        () async {
      final mockHttp = MockClient((request) async {
        throw const SocketException('Connection refused');
      });

      final service = ConnectionTroubleshooterService(
        getLocalWifiIp: () async => '192.168.1.10',
        discoverDevices: (_) async => const [],
        httpClient: mockHttp,
        probeTcpPort: (_, _, _) async => TcpProbeOutcome.timeout,
      );

      final result = await service.run(pc: samplePc);
      final byId = {for (final c in result.checks) c.id: c};

      expect(byId['http_ping']!.status, TroubleshootStatus.fail);
      expect(byId['http_ping']!.summary, contains('recusada'));
      expect(byId['https_control']!.status, TroubleshootStatus.fail);
      expect(byId['auth']!.status, TroubleshootStatus.warning);
    });

    test('handles HTTP timeout within bounded duration', () async {
      final mockHttp = MockClient((request) async {
        throw TimeoutException('timed out');
      });

      final service = ConnectionTroubleshooterService(
        getLocalWifiIp: () async => '192.168.1.10',
        discoverDevices: (_) async => const [],
        httpClient: mockHttp,
        probeTcpPort: (_, _, _) async => TcpProbeOutcome.timeout,
      );

      final result = await service.run(
        pc: samplePc,
        checkTimeout: const Duration(milliseconds: 200),
      );
      final byId = {for (final c in result.checks) c.id: c};

      expect(byId['http_ping']!.status, TroubleshootStatus.fail);
      expect(byId['http_ping']!.summary, contains('Tempo esgotado'));
    });

    test('validates pinned HTTPS /api/ping and Bearer auth on /api/v1/diagnostics/network',
        () async {
      const pinnedPc = SavedPc(
        id: 'pc-pinned',
        name: 'Pinned-PC',
        ip: '192.168.1.42',
        port: '4787',
        controlPort: '4788',
        controlCertificatePin: 'AABBCCDD11223344',
        controlCredential: 'BEARER-SECRET-TOKEN',
      );
      final seenConfigs = <PinnedTlsConfig>[];
      final seenRequests = <http.Request>[];

      final service = ConnectionTroubleshooterService(
        getLocalWifiIp: () async => '192.168.1.10',
        discoverDevices: (_) async => const [
          DiscoveredCommandDevice(name: 'Pinned-PC', ip: '192.168.1.42'),
        ],
        // Even if plaintext HTTP fails and apiKey is null, pinned HTTPS + Bearer auth must run and pass.
        httpClient: MockClient((_) async => throw const SocketException('Connection refused')),
        pinnedClientFactory: (config) {
          seenConfigs.add(config);
          return MockClient((request) async {
            seenRequests.add(request);
            if (request.url.path == '/api/ping') {
              return http.Response('{"ok":true}', 200);
            }
            if (request.url.path == '/api/v1/diagnostics/network') {
              expect(
                request.headers['Authorization'],
                'Bearer BEARER-SECRET-TOKEN',
              );
              return http.Response(
                '{"overallStatus":"pass","hostName":"PINNED-HOST","listeners":[{"id":"https","protocol":"TCP","port":4788,"listening":true,"detail":"ok"}],"firewall":{"allRulesPresent":true,"rules":[]}}',
                200,
              );
            }
            return http.Response('Not Found', 404);
          });
        },
        probeTcpPort: (_, _, _) async =>
            throw StateError('Raw TCP probe should not run when pin is set'),
      );

      final result = await service.run(pc: pinnedPc);
      final byId = {for (final c in result.checks) c.id: c};

      expect(byId['https_control']!.status, TroubleshootStatus.pass);
      expect(byId['https_control']!.requiresRepair, isFalse);
      expect(byId['auth']!.status, TroubleshootStatus.pass);
      expect(byId['auth']!.requiresRepair, isFalse);
      expect(result.pcNetworkDiagnostics, isNotNull);
      expect(result.pcNetworkDiagnostics!.hostName, 'PINNED-HOST');
      expect(result.pcNetworkDiagnostics!.listeners.single.port, 4788);
      expect(
        ConnectionEventLog.instance.lastPcNetworkDiagnostics?.hostName,
        'PINNED-HOST',
      );
      expect(seenConfigs.length, 2);
      expect(seenConfigs.first.host, '192.168.1.42');
      expect(seenConfigs.first.port, 4788);
      expect(seenConfigs.first.certificatePin, 'aabbccdd11223344');
      expect(
        seenRequests.map((r) => r.url.toString()),
        [
          'https://192.168.1.42:4788/api/ping',
          'https://192.168.1.42:4788/api/v1/diagnostics/network',
        ],
      );
    });

    test('falls back to /api/metrics over pinned HTTPS when diagnostics returns 404',
        () async {
      const pinnedPc = SavedPc(
        id: 'pc-pinned-fallback',
        name: 'Pinned-PC',
        ip: '192.168.1.42',
        port: '4787',
        controlCertificatePin: 'pin-sha256',
        controlCredential: 'TOKEN-123',
      );
      final paths = <String>[];

      final service = ConnectionTroubleshooterService(
        getLocalWifiIp: () async => '192.168.1.10',
        discoverDevices: (_) async => const [],
        httpClient: MockClient((_) async => http.Response('ok', 200)),
        pinnedClientFactory: (_) => MockClient((request) async {
          paths.add(request.url.path);
          if (request.url.path == '/api/ping') {
            return http.Response('ok', 200);
          }
          if (request.url.path == '/api/v1/diagnostics/network') {
            return http.Response('Not Found', 404);
          }
          if (request.url.path == '/api/metrics') {
            expect(request.headers['Authorization'], 'Bearer TOKEN-123');
            return http.Response('{"cpu":10}', 200);
          }
          return http.Response('Not Found', 404);
        }),
      );

      final result = await service.run(pc: pinnedPc);
      final byId = {for (final c in result.checks) c.id: c};

      expect(byId['https_control']!.status, TroubleshootStatus.pass);
      expect(byId['auth']!.status, TroubleshootStatus.pass);
      expect(paths, ['/api/ping', '/api/v1/diagnostics/network', '/api/metrics']);
    });

    test('fails https_control with requiresRepair on HandshakeException and warns on auth',
        () async {
      const pinnedPc = SavedPc(
        id: 'pc-pin-mismatch',
        name: 'Pinned-PC',
        ip: '192.168.1.42',
        port: '4787',
        controlCertificatePin: 'stale-pin',
        controlCredential: 'TOKEN-123',
      );
      var pinnedCalls = 0;

      final service = ConnectionTroubleshooterService(
        getLocalWifiIp: () async => '192.168.1.10',
        discoverDevices: (_) async => const [],
        httpClient: MockClient((_) async => http.Response('ok', 200)),
        pinnedClientFactory: (_) => MockClient((_) async {
          pinnedCalls++;
          throw const HandshakeException('Certificate pin mismatch');
        }),
      );

      final result = await service.run(pc: pinnedPc);
      final byId = {for (final c in result.checks) c.id: c};

      expect(pinnedCalls, 1);
      expect(byId['https_control']!.status, TroubleshootStatus.fail);
      expect(byId['https_control']!.requiresRepair, isTrue);
      expect(byId['https_control']!.summary, contains('pin'));
      expect(byId['https_control']!.remediation, contains('QR'));
      expect(byId['https_control']!.toJson(sanitize: true)['requiresRepair'], isTrue);
      expect(byId['auth']!.status, TroubleshootStatus.warning);
      expect(byId['auth']!.requiresRepair, isFalse);
    });

    test('fails auth with requiresRepair on HTTP 401 revoked Bearer token',
        () async {
      const pinnedPc = SavedPc(
        id: 'pc-revoked',
        name: 'Pinned-PC',
        ip: '192.168.1.42',
        port: '4787',
        controlCertificatePin: 'valid-pin',
        controlCredential: 'REVOKED-TOKEN',
      );

      final service = ConnectionTroubleshooterService(
        getLocalWifiIp: () async => '192.168.1.10',
        discoverDevices: (_) async => const [],
        httpClient: MockClient((_) async => http.Response('ok', 200)),
        pinnedClientFactory: (_) => MockClient((request) async {
          if (request.url.path == '/api/ping') {
            return http.Response('ok', 200);
          }
          if (request.url.path == '/api/v1/diagnostics/network') {
            return http.Response('Unauthorized', 401);
          }
          return http.Response('Not Found', 404);
        }),
      );

      final result = await service.run(pc: pinnedPc);
      final byId = {for (final c in result.checks) c.id: c};

      expect(byId['https_control']!.status, TroubleshootStatus.pass);
      expect(byId['https_control']!.requiresRepair, isFalse);
      expect(byId['auth']!.status, TroubleshootStatus.fail);
      expect(byId['auth']!.requiresRepair, isTrue);
      expect(byId['auth']!.summary, contains('401'));
      expect(byId['auth']!.remediation, contains('QR'));
    });

    test('uses custom SavedPc.controlPort for pinned HTTPS and Bearer probes',
        () async {
      const customPortPc = SavedPc(
        id: 'pc-custom-port',
        name: 'Custom-Port-PC',
        ip: '192.168.1.42',
        port: '4787',
        controlPort: '4899',
        controlCertificatePin: 'custom-pin',
        controlCredential: 'CUSTOM-TOKEN',
      );
      final seenPorts = <int>[];
      final seenUrls = <Uri>[];

      final service = ConnectionTroubleshooterService(
        getLocalWifiIp: () async => '192.168.1.10',
        discoverDevices: (_) async => const [
          DiscoveredCommandDevice(
            name: 'Custom-Port-PC',
            ip: '192.168.1.42',
            controlPort: 4788,
          ),
        ],
        httpClient: MockClient((_) async => http.Response('ok', 200)),
        pinnedClientFactory: (config) {
          seenPorts.add(config.port);
          return MockClient((request) async {
            seenUrls.add(request.url);
            return http.Response('ok', 200);
          });
        },
      );

      final result = await service.run(pc: customPortPc);
      final byId = {for (final c in result.checks) c.id: c};

      expect(byId['https_control']!.status, TroubleshootStatus.pass);
      expect(byId['https_control']!.title, contains('4899'));
      expect(byId['auth']!.status, TroubleshootStatus.pass);
      expect(seenPorts, [4899, 4899]);
      expect(seenUrls.every((u) => u.port == 4899 && u.scheme == 'https'), isTrue);
    });

    test(
      'mobile remediation without saved PC advises QR pairing and omits manual IP entry',
      () async {
        final service = ConnectionTroubleshooterService(
          getLocalWifiIp: () async => '192.168.1.10',
          discoverDevices: (_) async => const [],
          httpClient: MockClient((_) async => http.Response('ok', 200)),
          probeTcpPort: (_, _, _) async => TcpProbeOutcome.reachable,
        );

        final result = await service.run();
        final byId = {for (final c in result.checks) c.id: c};

        expect(byId['subnet']!.status, TroubleshootStatus.warning);
        expect(byId['subnet']!.remediation, contains('QR'));
        expect(
          byId['subnet']!.remediation!.toLowerCase(),
          isNot(contains('digite o ip')),
        );
        expect(
          byId['subnet']!.remediation!.toLowerCase(),
          isNot(contains('manualmente')),
        );

        expect(byId['http_ping']!.status, TroubleshootStatus.warning);
        expect(byId['http_ping']!.remediation, contains('QR'));
        expect(
          byId['http_ping']!.remediation!.toLowerCase(),
          isNot(contains('informe o ip')),
        );
        expect(
          byId['http_ping']!.remediation!.toLowerCase(),
          isNot(contains('manualmente')),
        );
      },
    );
  });

  group('Offline Health Report with Connection Diagnostics & Events', () {
    test('includes connection checks and sanitized events when stats is null',
        () {
      const pc = SavedPc(
        id: 'pc-offline',
        name: 'Home-PC',
        ip: '192.168.1.88',
        port: '4787',
        apiKey: 'DO-NOT-LEAK-KEY',
      );
      final checks = [
        const ConnectionCheckResult(
          id: 'http_ping',
          title: 'Conexão HTTP (/api/ping)',
          status: TroubleshootStatus.fail,
          summary: 'Tempo esgotado em 192.168.1.88:4787',
          remediation: 'Libere o firewall no Windows.',
          durationMs: 3000,
        ),
      ];
      final events = [
        ConnectionEventEntry(
          timestampUtc: DateTime.utc(2026, 12, 18, 10, 0),
          category: 'discovery',
          level: ConnectionEventLevel.warning,
          message: 'Nenhum PC encontrado em 192.168.1.88',
          targetHost: '192.168.1.88',
        ),
      ];

      final input = HealthReportInput(
        pc: pc,
        stats: null,
        sanitize: true,
        connectionChecks: checks,
        connectionEvents: events,
      );

      final md = HealthReportGenerator.generateMarkdown(input);
      expect(md, contains('## 4. Diagnóstico de Conexão'));
      expect(md, contains('## 5. Eventos Recentes de Conexão'));
      expect(md, contains('192.168.*.***'));
      expect(md, isNot(contains('192.168.1.88')));
      expect(md, isNot(contains('DO-NOT-LEAK-KEY')));

      final jsonStr = HealthReportGenerator.generateJson(input);
      final decoded = jsonDecode(jsonStr) as Map<String, dynamic>;
      expect((decoded['connectionDiagnostics']['checks'] as List).length, 1);
      expect((decoded['connectionEvents'] as List).length, 1);
      expect(jsonStr, isNot(contains('192.168.1.88')));
      expect(jsonStr, isNot(contains('DO-NOT-LEAK-KEY')));
    });

    testWidgets('ExportHealthReportSheet renders offline report with probes',
        (tester) async {
      const pc = SavedPc(
        id: 'pc-offline',
        name: 'Offline-PC',
        ip: '192.168.1.77',
        port: '4787',
      );
      ConnectionEventLog.instance.record(
        category: 'signalr',
        level: ConnectionEventLevel.error,
        message: 'Falha ao conectar em 192.168.1.77',
        targetHost: '192.168.1.77',
      );
      ConnectionEventLog.instance.recordTroubleshootResult(const [
        ConnectionCheckResult(
          id: 'wifi',
          title: 'Rede Wi-Fi local',
          status: TroubleshootStatus.pass,
          summary: 'Wi-Fi conectado (IP local: 192.168.*.***).',
        ),
      ]);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: ExportHealthReportSheet(
              pc: pc,
              stats: null,
              topProcesses: null,
              latencyMs: null,
              jitterMs: null,
            ),
          ),
        ),
      );

      final preview = tester
          .widget<SelectableText>(
            find.byKey(const ValueKey('report_preview_text')),
          )
          .data!;
      expect(preview, contains('## 4. Diagnóstico de Conexão'));
      expect(preview, contains('Rede Wi-Fi local'));
      expect(preview, contains('## 5. Eventos Recentes de Conexão'));
      expect(preview, contains('192.168.*.***'));
      expect(preview, isNot(contains('192.168.1.77')));
    });
  });

  group('UI Triggers for Connection Troubleshooter', () {
    testWidgets('StatusPage offline banner shows Troubleshoot button',
        (tester) async {
      final signalR = SignalRService();
      signalR.connectionStatus.value = 'Disconnected';

      await tester.pumpWidget(
        MaterialApp(
          home: StatusPage(
            isFullscreen: false,
            onToggleFullscreen: () {},
            signalRService: signalR,
          ),
        ),
      );
      await tester.pump();

      final btn = find.byKey(const ValueKey('troubleshoot_bridge_button'));
      expect(btn, findsOneWidget);
      expect(find.text('Diagnosticar'), findsOneWidget);
    });

    testWidgets(
        'ConfigPage empty LAN scan shows Run Diagnostics and opens troubleshooter sheet',
        (tester) async {
      final mockService = ConnectionTroubleshooterService(
        getLocalWifiIp: () async => '192.168.1.10',
        discoverDevices: (_) async => const [],
        httpClient: MockClient((_) async => http.Response('ok', 200)),
        probeTcpPort: (_, _, _) async => TcpProbeOutcome.reachable,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: ConfigPage(
            discoverDevices: () async => const [],
            troubleshooterService: mockService,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Pesquisar Servidor'));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('empty_lan_scan_card')), findsOneWidget);
      final runDiagBtn =
          find.byKey(const ValueKey('run_diagnostics_empty_scan_button'));
      expect(runDiagBtn, findsOneWidget);

      await tester.tap(runDiagBtn);
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: find.byType(ConnectionTroubleshooterSheet),
          matching: find.text('Diagnóstico de Conexão'),
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('troubleshoot_check_wifi')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('troubleshooter_export_button')),
        findsOneWidget,
      );
    });

    testWidgets('ConnectionTroubleshooterSheet exports offline diagnostics report',
        (tester) async {
      final mockService = ConnectionTroubleshooterService(
        getLocalWifiIp: () async => null,
        discoverDevices: (_) async => const [],
        httpClient: MockClient((_) async => throw TimeoutException('timeout')),
        probeTcpPort: (_, _, _) async => TcpProbeOutcome.timeout,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ConnectionTroubleshooterSheet(
              pc: const SavedPc(
                id: 'pc-1',
                name: 'Studio',
                ip: '192.168.1.20',
                port: '4787',
              ),
              service: mockService,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Diagnóstico de Conexão'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('troubleshooter_export_button')),
        findsOneWidget,
      );

      await tester
          .tap(find.byKey(const ValueKey('troubleshooter_export_button')));
      await tester.pumpAndSettle();

      expect(find.text('Diagnóstico do PC'), findsOneWidget);
      final preview = tester
          .widget<SelectableText>(
            find.byKey(const ValueKey('report_preview_text')),
          )
          .data!;
      expect(preview, contains('## 4. Diagnóstico de Conexão'));
      expect(preview, contains('192.168.*.***'));
    });

    testWidgets(
      'StatusPage troubleshooter sheet renders Configurações button, dismisses sheet, and navigates to /config',
      (tester) async {
        final signalR = SignalRService();
        signalR.connectionStatus.value = 'Disconnected';

        await tester.pumpWidget(
          MaterialApp(
            routes: {
              '/': (_) => StatusPage(
                    isFullscreen: false,
                    onToggleFullscreen: () {},
                    signalRService: signalR,
                  ),
              '/config': (_) => const Scaffold(body: Text('config-screen')),
            },
          ),
        );
        await tester.pump();

        await tester.tap(find.byKey(const ValueKey('troubleshoot_bridge_button')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        final settingsBtn =
            find.byKey(const ValueKey('troubleshooter_settings_button'));
        expect(settingsBtn, findsOneWidget);
        expect(
          find.descendant(of: settingsBtn, matching: find.text('Configurações')),
          findsOneWidget,
        );

        await tester.ensureVisible(settingsBtn);
        await tester.tap(settingsBtn);
        await tester.pumpAndSettle();

        expect(find.byType(ConnectionTroubleshooterSheet), findsNothing);
        expect(find.text('config-screen'), findsOneWidget);

        // Drain background probe timeouts started by the default troubleshooter service.
        for (var i = 0; i < 4; i++) {
          await tester.pump(const Duration(seconds: 4));
        }
      },
    );

    testWidgets(
      'mobile ConnectionTroubleshooterService remediations for http_ping and subnet reference QR pairing instead of manual IP entry',
      (tester) async {
        final noHostService = ConnectionTroubleshooterService(
          getLocalWifiIp: () async => '192.168.1.10',
          discoverDevices: (_) async => const [],
          httpClient: MockClient((_) async => http.Response('ok', 200)),
          probeTcpPort: (_, _, _) async => TcpProbeOutcome.reachable,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ConnectionTroubleshooterSheet(
                service: noHostService,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.textContaining('QR Code'), findsWidgets);
        expect(find.textContaining('informe o IP manualmente'), findsNothing);
        expect(find.textContaining('digite o IP do PC'), findsNothing);

        final noHostResult = await noHostService.run();
        final noHostById = {for (final c in noHostResult.checks) c.id: c};
        expect(noHostById['subnet']!.remediation, contains('QR Code'));
        expect(
          noHostById['subnet']!.remediation,
          isNot(contains('digite o IP')),
        );
        expect(noHostById['http_ping']!.remediation, contains('QR Code'));
        expect(
          noHostById['http_ping']!.remediation,
          isNot(contains('informe o IP manualmente')),
        );

        final genericErrorService = ConnectionTroubleshooterService(
          getLocalWifiIp: () async => '192.168.1.10',
          discoverDevices: (_) async => const [],
          httpClient: MockClient((_) async => throw StateError('unexpected')),
          probeTcpPort: (_, _, _) async => TcpProbeOutcome.reachable,
        );
        final errResult = await genericErrorService.run(
          targetIp: '192.168.1.42',
          targetPort: '4787',
        );
        final errById = {for (final c in errResult.checks) c.id: c};
        expect(errById['http_ping']!.remediation, contains('QR Code'));
        expect(
          errById['http_ping']!.remediation,
          isNot(contains('Confirme o IP')),
        );
      },
    );

    testWidgets(
      'ConnectionTroubleshooterSheet exposes isLiveRegion and announces running -> failure (assertive) and pass (polite) without stealing focus',
      (tester) async {
        final handle = tester.ensureSemantics();

        final announcements = <Map<String, dynamic>>[];
        tester.binding.defaultBinaryMessenger
            .setMockDecodedMessageHandler<dynamic>(
          SystemChannels.accessibility,
          (dynamic message) async {
            if (message is Map && message['type'] == 'announce') {
              announcements.add(
                Map<String, dynamic>.from(message['data'] as Map),
              );
            }
            return null;
          },
        );
        addTearDown(() {
          tester.binding.defaultBinaryMessenger
              .setMockDecodedMessageHandler<dynamic>(
            SystemChannels.accessibility,
            null,
          );
        });

        final gate = Completer<String?>();
        final failingService = ConnectionTroubleshooterService(
          getLocalWifiIp: () => gate.future,
          discoverDevices: (_) async => const [],
          httpClient: MockClient((_) async => throw TimeoutException('timeout')),
          probeTcpPort: (_, _, _) async => TcpProbeOutcome.timeout,
        );
        final focusNode = FocusNode();
        addTearDown(focusNode.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  TextButton(
                    focusNode: focusNode,
                    onPressed: () {},
                    child: const Text('Keep Focus'),
                  ),
                  Expanded(
                    child: ConnectionTroubleshooterSheet(
                      pc: const SavedPc(
                        id: 'pc-1',
                        name: 'Studio',
                        ip: '192.168.1.20',
                        port: '4787',
                      ),
                      service: failingService,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );

        focusNode.requestFocus();
        await tester.pump();
        expect(focusNode.hasFocus, isTrue);

        // Running state: polite announcement + liveRegion semantics.
        expect(
          tester.getSemantics(find.byType(AccessibleStatusRegion)),
          matchesSemantics(isLiveRegion: true),
        );
        expect(announcements, hasLength(1));
        expect(
          announcements.last['message'],
          'Executando verificações de rede e da Bridge…',
        );
        expect(announcements.last['assertiveness'], isNull);

        // Complete diagnostics with failures -> assertive announcement, focus retained.
        gate.complete(null);
        await tester.pumpAndSettle();
        expect(focusNode.hasFocus, isTrue);
        expect(
          announcements.last['message'],
          'Foram encontrados problemas que impedem a conexão. Siga as recomendações abaixo.',
        );
        expect(
          announcements.last['assertiveness'],
          Assertiveness.assertive.index,
        );

        // Pass state -> polite announcement.
        announcements.clear();
        final passService = ConnectionTroubleshooterService(
          getLocalWifiIp: () async => '192.168.1.10',
          discoverDevices: (_) async => const [
            DiscoveredCommandDevice(name: 'Studio', ip: '192.168.1.20'),
          ],
          httpClient: MockClient((request) async {
            if (request.url.path == '/api/ping') {
              return http.Response('{"ok":true}', 200);
            }
            return http.Response('{"overallStatus":"pass"}', 200);
          }),
          probeTcpPort: (_, _, _) async => TcpProbeOutcome.reachable,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ConnectionTroubleshooterSheet(
                pc: const SavedPc(
                  id: 'pc-1',
                  name: 'Studio',
                  ip: '192.168.1.20',
                  port: '4787',
                  apiKey: 'secret',
                ),
                service: passService,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          announcements.last['message'],
          'Todas as verificações passaram com sucesso.',
        );
        expect(announcements.last['assertiveness'], isNull);
        handle.dispose();
      },
    );

    testWidgets(
        'ConnectionTroubleshooterSheet shows Re-pair via QR button on pin mismatch and invokes callback',
        (tester) async {
      var repairTapped = false;
      var settingsTapped = false;
      final mockService = ConnectionTroubleshooterService(
        getLocalWifiIp: () async => '192.168.1.10',
        discoverDevices: (_) async => const [],
        httpClient: MockClient((_) async => http.Response('ok', 200)),
        pinnedClientFactory: (_) => MockClient((_) async {
          throw const HandshakeException('Certificate pin mismatch');
        }),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ConnectionTroubleshooterSheet(
              pc: const SavedPc(
                id: 'pc-pin-fail',
                name: 'Studio',
                ip: '192.168.1.20',
                port: '4787',
                controlCertificatePin: 'stale-pin',
                controlCredential: 'TOKEN',
              ),
              service: mockService,
              onRepairWithQr: () => repairTapped = true,
              onOpenSettings: () => settingsTapped = true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final repairBtn =
          find.byKey(const ValueKey('troubleshooter_repair_qr_button'));
      final settingsBtn =
          find.byKey(const ValueKey('troubleshooter_settings_button'));
      expect(repairBtn, findsOneWidget);
      expect(settingsBtn, findsOneWidget);

      await tester.tap(repairBtn);
      await tester.pumpAndSettle();
      expect(repairTapped, isTrue);

      await tester.tap(settingsBtn);
      await tester.pumpAndSettle();
      expect(settingsTapped, isTrue);
    });

    testWidgets(
        'ConnectionTroubleshooterSheet hides Re-pair via QR button when all checks pass',
        (tester) async {
      final mockService = ConnectionTroubleshooterService(
        getLocalWifiIp: () async => '192.168.1.10',
        discoverDevices: (_) async => const [
          DiscoveredCommandDevice(name: 'Studio', ip: '192.168.1.20'),
        ],
        httpClient: MockClient((_) async => http.Response('ok', 200)),
        pinnedClientFactory: (_) =>
            MockClient((_) async => http.Response('ok', 200)),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ConnectionTroubleshooterSheet(
              pc: const SavedPc(
                id: 'pc-ok',
                name: 'Studio',
                ip: '192.168.1.20',
                port: '4787',
                controlCertificatePin: 'valid-pin',
                controlCredential: 'VALID-TOKEN',
              ),
              service: mockService,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('troubleshooter_repair_qr_button')),
        findsNothing,
      );
    });
  });
}
