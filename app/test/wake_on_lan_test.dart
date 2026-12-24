import 'dart:async';
import 'dart:io';

import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/home/pc_dashboard_card.dart';
import 'package:command/src/home/pc_overview_controller.dart';
import 'package:command/src/power/wake_info_provisioner.dart';
import 'package:command/src/power/wake_on_lan_section.dart';
import 'package:command/src/services/android_background_bridge.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:command/src/services/wake_on_lan_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeWakeInfoClient extends CommandClient {
  _FakeWakeInfoClient({required this.wakeInfo})
    : super(baseUrl: 'http://127.0.0.1:4787');

  final NetworkWakeInfo wakeInfo;
  int wakeInfoCalls = 0;

  @override
  Future<PingResult> ping() async => PingResult(
    hostName: wakeInfo.hostName,
    status: 'ok',
    serverTimeUtc: DateTime.utc(2026, 12, 21),
    latencyMs: 12,
  );

  @override
  Future<List<CommandJob>> getJobs({String? deviceId, int limit = 50}) async =>
      const [];

  @override
  Future<NetworkWakeInfo> getWakeInfo() async {
    wakeInfoCalls++;
    return wakeInfo;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('WakeOnLanService MAC parsing e validação', () {
    test('converte MAC válido com dois-pontos ou hífens em 6 bytes', () {
      final macColon = WakeOnLanService.parseMacAddress('AA:BB:CC:DD:EE:FF');
      expect(macColon, [0xAA, 0xBB, 0xCC, 0xDD, 0xEE, 0xFF]);

      final macHyphen = WakeOnLanService.parseMacAddress('00-11-22-33-44-55');
      expect(macHyphen, [0x00, 0x11, 0x22, 0x33, 0x44, 0x55]);

      final macLower = WakeOnLanService.parseMacAddress('1a:2b:3c:4d:5e:6f');
      expect(macLower, [0x1A, 0x2B, 0x3C, 0x4D, 0x5E, 0x6F]);

      expect(
        WakeOnLanService.normalizeMacAddress('02-1a-2b-3c-4d-5e'),
        '02:1A:2B:3C:4D:5E',
      );
    });

    test('rejeita formatos inválidos, MAC zerado e broadcast', () {
      expect(
        () => WakeOnLanService.parseMacAddress(''),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => WakeOnLanService.parseMacAddress('AA:BB:CC:DD:EE'),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => WakeOnLanService.parseMacAddress('AA:BB:CC:DD:EE:FF:00'),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => WakeOnLanService.parseMacAddress('GG:HH:II:JJ:KK:LL'),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => WakeOnLanService.parseMacAddress('not-a-mac'),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => WakeOnLanService.parseMacAddress('00:00:00:00:00:00'),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => WakeOnLanService.parseMacAddress('FF:FF:FF:FF:FF:FF'),
        throwsA(isA<FormatException>()),
      );

      expect(WakeOnLanService.isValidMacAddress(null), isFalse);
      expect(WakeOnLanService.isValidMacAddress('00:00:00:00:00:00'), isFalse);
      expect(WakeOnLanService.isValidMacAddress('02:1A:2B:3C:4D:5E'), isTrue);
    });
  });

  group('WakeOnLanService Magic Packet Builder e socket loopback local', () {
    test('constrói pacote com exatamente 102 bytes e formato IEEE', () {
      final packet = WakeOnLanService.buildMagicPacket('AA:BB:CC:DD:EE:FF');

      expect(packet, isA<Uint8List>());
      expect(packet.length, 102);

      for (int i = 0; i < 6; i++) {
        expect(packet[i], 0xFF, reason: 'Byte $i deve ser 0xFF');
      }

      final expectedMac = [0xAA, 0xBB, 0xCC, 0xDD, 0xEE, 0xFF];
      for (int repetition = 0; repetition < 16; repetition++) {
        final offset = 6 + (repetition * 6);
        for (int j = 0; j < 6; j++) {
          expect(
            packet[offset + j],
            expectedMac[j],
            reason: 'Repetição $repetition byte $j deve corresponder ao MAC',
          );
        }
      }
    });

    test('constrói corretamente para MAC com hífens', () {
      final packet = WakeOnLanService.buildMagicPacket('00-1A-2B-3C-4D-5E');
      expect(packet.length, 102);
      expect(packet.sublist(0, 6), [0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF]);
      expect(packet.sublist(6, 12), [0x00, 0x1A, 0x2B, 0x3C, 0x4D, 0x5E]);
      expect(packet.sublist(96, 102), [0x00, 0x1A, 0x2B, 0x3C, 0x4D, 0x5E]);
    });

    test(
      'envia Magic Packet para socket UDP local em 127.0.0.1 sem tocar rede real',
      () async {
        final receiver = await RawDatagramSocket.bind(
          InternetAddress.loopbackIPv4,
          0,
        );
        final received = Completer<Uint8List>();
        receiver.listen((event) {
          if (event == RawSocketEvent.read && !received.isCompleted) {
            final datagram = receiver.receive();
            if (datagram != null) {
              received.complete(Uint8List.fromList(datagram.data));
            }
          }
        });

        try {
          const fakeMac = '02:DE:AD:BE:EF:10';
          final sent = await WakeOnLanService.sendWakeOnLan(
            macAddress: fakeMac,
            broadcastIp: InternetAddress.loopbackIPv4.address,
            port: receiver.port,
          );

          expect(sent, isTrue);
          final payload = await received.future.timeout(
            const Duration(seconds: 2),
          );
          expect(payload, WakeOnLanService.buildMagicPacket(fakeMac));
        } finally {
          receiver.close();
        }
      },
    );
  });

  group('WakeOnLanService Diagnóstico', () {
    test('detecta MAC ausente e MAC inválido como erro bloqueante', () {
      final missing = WakeOnLanService.diagnoseTarget(
        targetName: 'Desktop',
        macAddress: '',
      );
      expect(missing.isBlockingError, isTrue);
      expect(missing.title, contains('não configurado'));

      final invalid = WakeOnLanService.diagnoseTarget(
        targetName: 'Desktop',
        macAddress: '00:00:00:00:00:00',
      );
      expect(invalid.isBlockingError, isTrue);
      expect(invalid.title, contains('inválido'));
    });

    test(
      'detecta Tailscale (100.64.0.0/10) e explica limitação de broadcast',
      () {
        final diag = WakeOnLanService.diagnoseTarget(
          targetName: 'Desktop',
          macAddress: '02:11:22:33:44:55',
          targetIp: '100.88.10.2',
          currentClientIp: '100.88.10.9',
        );

        expect(diag.readiness, 'warning');
        expect(diag.isTailscaleWarning, isTrue);
        expect(diag.message, contains('Tailscale'));
        expect(diag.steps.any((s) => s.contains('Tailscale')), isTrue);
      },
    );

    test(
      'detecta mudança de Wi-Fi quando sub-rede do celular difere do PC salvo',
      () {
        final diag = WakeOnLanService.diagnoseTarget(
          targetName: 'Notebook',
          macAddress: '02:11:22:33:44:66',
          targetIp: '192.168.1.50',
          currentClientIp: '192.168.50.12',
        );

        expect(diag.readiness, 'warning');
        expect(diag.isWifiChangeWarning, isTrue);
        expect(diag.message, contains('sub-rede'));
        expect(diag.steps.any((s) => s.contains('Wi-Fi')), isTrue);
      },
    );

    test('alerta interface Wi-Fi sem prometer despertar sem fio', () {
      final diag = WakeOnLanService.diagnoseTarget(
        targetName: 'Notebook',
        macAddress: '02:11:22:33:44:77',
        targetIp: '192.168.1.50',
        currentClientIp: '192.168.1.12',
        interfaceType: 'wifi',
      );

      expect(diag.readiness, 'warning');
      expect(diag.isWifiInterfaceWarning, isTrue);
      expect(diag.steps.any((s) => s.contains('BIOS/UEFI')), isTrue);
      expect(diag.steps.any((s) => s.contains('Ethernet')), isTrue);
    });
  });

  group('WakeOnLanService Verificação e Confirmação', () {
    test(
      'diferencia pedido enviado e PC voltou a responder na reconexão confirmada',
      () async {
        final sentPackets = <Uint8List>[];
        final statuses = <WakeVerificationStatus>[];
        int probeCount = 0;

        final result = await WakeOnLanService.wakeAndVerify(
          targetName: 'Desktop',
          macAddress: '02:AA:BB:CC:DD:01',
          broadcastIp: '192.168.1.255',
          port: 9,
          targetIp: '192.168.1.50',
          currentClientIp: '192.168.1.10',
          maxAttempts: 4,
          pollInterval: Duration.zero,
          sender: (packet, ip, port) async {
            sentPackets.add(packet);
            expect(ip, '192.168.1.255');
            expect(port, 9);
            return packet.length;
          },
          probeConnection: () async {
            probeCount++;
            return probeCount >= 2;
          },
          onStatusChanged: (status, attempt, max, msg) => statuses.add(status),
        );

        expect(sentPackets.length, 1);
        expect(result.status, WakeVerificationStatus.confirmed);
        expect(result.attemptsUsed, 2);
        expect(statuses, contains(WakeVerificationStatus.sentWaiting));
        expect(statuses.last, WakeVerificationStatus.confirmed);
      },
    );

    test(
      'retorna sem confirmação no timeout sem falso sucesso e oferece passos úteis',
      () async {
        final statuses = <WakeVerificationStatus>[];

        final result = await WakeOnLanService.wakeAndVerify(
          targetName: 'Desktop',
          macAddress: '02:AA:BB:CC:DD:02',
          broadcastIp: '192.168.1.255',
          maxAttempts: 3,
          pollInterval: Duration.zero,
          sender: (packet, ip, port) async => packet.length,
          probeConnection: () async => false,
          onStatusChanged: (status, attempt, max, msg) => statuses.add(status),
        );

        expect(result.status, WakeVerificationStatus.unconfirmed);
        expect(result.attemptsUsed, 3);
        expect(statuses, contains(WakeVerificationStatus.sentWaiting));
        expect(statuses.last, WakeVerificationStatus.unconfirmed);
        expect(result.summary, contains('sem confirmação'));
        expect(
          result.troubleshootingSteps.any((s) => s.contains('Ethernet')),
          isTrue,
        );
        expect(
          result.troubleshootingSteps.any((s) => s.contains('BIOS/UEFI')),
          isTrue,
        );
        expect(
          result.troubleshootingSteps.any((s) => s.contains('driver')),
          isTrue,
        );
      },
    );

    test('cancela verificação imediatamente ao trocar de alvo', () async {
      bool cancelled = false;
      int probeCount = 0;

      final result = await WakeOnLanService.wakeAndVerify(
        targetName: 'Notebook',
        macAddress: '02:AA:BB:CC:DD:03',
        maxAttempts: 5,
        pollInterval: Duration.zero,
        sender: (packet, ip, port) async => packet.length,
        isCancelled: () => cancelled,
        probeConnection: () async {
          probeCount++;
          cancelled = true;
          return false;
        },
      );

      expect(result.cancelled, isTrue);
      expect(probeCount, 1);
    });
  });

  group('PcStore isolamento de parâmetros WoL por dispositivo', () {
    const secureChannel = MethodChannel(
      'plugins.it_nomads.com/flutter_secure_storage',
    );
    final secureMemory = <String, String>{};

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      secureMemory.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(secureChannel, (call) async {
            final args = Map<String, dynamic>.from(
              call.arguments as Map? ?? {},
            );
            final key = args['key'] as String?;
            switch (call.method) {
              case 'read':
                return key == null ? null : secureMemory[key];
              case 'write':
                if (key != null && args['value'] != null) {
                  secureMemory[key] = args['value'].toString();
                }
                return null;
              case 'delete':
                if (key != null) secureMemory.remove(key);
                return null;
              default:
                return null;
            }
          });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(secureChannel, null);
    });

    test(
      'guarda MAC por PC e alternar entre notebook e desktop não muda alvo salvo',
      () async {
        final desktop = await PcStore.upsert(
          ip: '192.168.1.50',
          port: '4787',
          name: 'Desktop',
        );
        final notebook = await PcStore.upsert(
          ip: '192.168.1.60',
          port: '4787',
          name: 'Notebook',
        );

        await PcStore.setWakeOnLanConfig(
          desktop.id,
          WakeOnLanConfig(
            macAddress: '02:DE:5C:00:00:01',
            broadcastIp: '192.168.1.255',
            wolPort: 9,
            interfaceName: 'Ethernet',
            interfaceType: 'ethernet',
            expectedLocalIp: '192.168.1.50',
            confirmedAt: DateTime.utc(2026, 12, 4),
          ),
        );

        // Alterna foco para Desktop e depois de volta para Notebook
        await PcStore.select(desktop);
        await PcStore.select(notebook);

        final loaded = await PcStore.load();
        final loadedDesktop = loaded.firstWhere((p) => p.id == desktop.id);
        final loadedNotebook = loaded.firstWhere((p) => p.id == notebook.id);

        expect(loadedDesktop.hasWakeOnLan, isTrue);
        expect(loadedDesktop.wolConfig?.macAddress, '02:DE:5C:00:00:01');
        expect(loadedNotebook.hasWakeOnLan, isFalse);
        expect(loadedNotebook.wolConfig, isNull);
      },
    );
  });

  group('Auto-provisionamento de Wake-on-LAN (wake_info_provisioner)', () {
    const secureChannel = MethodChannel(
      'plugins.it_nomads.com/flutter_secure_storage',
    );
    final secureMemory = <String, String>{};

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      PcStore.currentId = null;
      secureMemory.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(secureChannel, (call) async {
            final args = Map<String, dynamic>.from(
              call.arguments as Map? ?? {},
            );
            final key = args['key'] as String?;
            switch (call.method) {
              case 'read':
                return key == null ? null : secureMemory[key];
              case 'write':
                if (key != null && args['value'] != null) {
                  secureMemory[key] = args['value'].toString();
                }
                return null;
              case 'delete':
                if (key != null) secureMemory.remove(key);
                return null;
              default:
                return null;
            }
          });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(secureChannel, null);
    });

    test(
      'buildAutoWakeOnLanConfig mapeia campos físicos e mantém confirmedAt nulo',
      () {
        final config = buildAutoWakeOnLanConfig(
          const NetworkWakeInfo(
            hostName: 'DESKTOP-MAIN',
            macAddress: '02-aa-bb-cc-dd-ee',
            localIp: '192.168.1.42',
            broadcastIp: '192.168.1.255',
            wolPort: 9,
            supportsWakeOnLan: true,
            interfaceName: 'Ethernet',
            interfaceType: 'ethernet',
            isEthernet: true,
            isTailscaleOrVpn: false,
          ),
        );

        expect(config, isNotNull);
        expect(config!.macAddress, '02:AA:BB:CC:DD:EE');
        expect(config.broadcastIp, '192.168.1.255');
        expect(config.wolPort, 9);
        expect(config.interfaceName, 'Ethernet');
        expect(config.interfaceType, 'ethernet');
        expect(config.expectedLocalIp, '192.168.1.42');
        expect(config.confirmedAt, isNull);
      },
    );

    test(
      'buildAutoWakeOnLanConfig rejeita VPN, unsupported e MAC vazio ou inválido',
      () {
        expect(
          buildAutoWakeOnLanConfig(
            const NetworkWakeInfo(
              hostName: 'VPN',
              macAddress: '02:AA:BB:CC:DD:EE',
              localIp: '100.64.0.10',
              supportsWakeOnLan: true,
              isTailscaleOrVpn: true,
            ),
          ),
          isNull,
        );
        expect(
          buildAutoWakeOnLanConfig(
            const NetworkWakeInfo(
              hostName: 'NO-WOL',
              macAddress: '02:AA:BB:CC:DD:EE',
              localIp: '192.168.1.42',
              supportsWakeOnLan: false,
            ),
          ),
          isNull,
        );
        expect(
          buildAutoWakeOnLanConfig(
            const NetworkWakeInfo(
              hostName: 'EMPTY-MAC',
              macAddress: '',
              localIp: '192.168.1.42',
              supportsWakeOnLan: true,
            ),
          ),
          isNull,
        );
        expect(
          buildAutoWakeOnLanConfig(
            const NetworkWakeInfo(
              hostName: 'ZERO-MAC',
              macAddress: '00:00:00:00:00:00',
              localIp: '192.168.1.42',
              supportsWakeOnLan: true,
            ),
          ),
          isNull,
        );
      },
    );

    test(
      'provisionWakeInfoForPc captura erros silenciosamente e preserva edição manual',
      () async {
        final pc = await PcStore.upsert(
          ip: '192.168.1.55',
          port: '4787',
          name: 'Desktop',
        );

        final failedResult = await provisionWakeInfoForPc(
          pc,
          fetchWakeInfo: (_) async => throw TimeoutException('3s timeout'),
        );
        expect(failedResult, isFalse);
        expect((await PcStore.load()).single.hasWakeOnLan, isFalse);

        // Salva confirmação manual e verifica que o provisioner não sobrescreve.
        final confirmedAt = DateTime.utc(2026, 12, 15);
        await PcStore.setWakeOnLanConfig(
          pc.id,
          WakeOnLanConfig(
            macAddress: '02:11:22:33:44:AA',
            broadcastIp: '192.168.1.255',
            wolPort: 9,
            confirmedAt: confirmedAt,
          ),
        );

        // Mesmo recebendo snapshot antigo do SavedPc (sem wolConfig), o store protege a edição manual.
        final overwriteAttempt = await provisionWakeInfoForPc(
          pc,
          fetchWakeInfo: (_) async => const NetworkWakeInfo(
            hostName: 'Desktop',
            macAddress: '02:FF:EE:DD:CC:BB',
            localIp: '192.168.1.55',
            supportsWakeOnLan: true,
          ),
        );
        expect(overwriteAttempt, isFalse);
        final stored = (await PcStore.load()).single;
        expect(stored.wolConfig!.macAddress, '02:11:22:33:44:AA');
        expect(stored.wolConfig!.confirmedAt, confirmedAt);
      },
    );

    testWidgets(
      'PcOverviewController auto-provisiona PC online sem WoL e atualiza PcDashboardCard para WoL configurado',
      (tester) async {
        final pc = await PcStore.upsert(
          ip: '192.168.1.70',
          port: '4787',
          apiKey: 'key-70',
          name: 'Workstation',
        );
        expect(pc.hasWakeOnLan, isFalse);

        final fakeClient = _FakeWakeInfoClient(
          wakeInfo: const NetworkWakeInfo(
            hostName: 'Workstation',
            macAddress: '02:44:55:66:77:88',
            localIp: '192.168.1.70',
            broadcastIp: '192.168.1.255',
            wolPort: 9,
            supportsWakeOnLan: true,
            interfaceName: 'Ethernet',
            interfaceType: 'ethernet',
            isEthernet: true,
          ),
        );
        final signalR = SignalRService();
        signalR.connectionStatus.value = 'Connected';

        final controller = PcOverviewController(
          clientOverride: fakeClient,
          signalRServiceOverride: signalR,
        );
        addTearDown(controller.dispose);
        await controller.loadPc();

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ListenableBuilder(
                listenable: controller,
                builder: (context, _) => PcDashboardCard(
                  primaryPc: controller.currentPc,
                  secondaryPc: null,
                  primaryConnection: signalR,
                  secondaryConnection: null,
                  targetPcId: controller.targetPc?.id,
                  onTargetSelected: (_) {},
                  showInlineTelemetry: true,
                ),
              ),
            ),
          ),
        );

        expect(find.text('WoL não configurado'), findsOneWidget);

        await controller.measureLatency();
        await tester.pumpAndSettle();

        expect(fakeClient.wakeInfoCalls, 1);
        expect(controller.currentPc?.hasWakeOnLan, isTrue);
        expect(
          controller.currentPc?.wolConfig?.macAddress,
          '02:44:55:66:77:88',
        );
        expect(controller.currentPc?.wolConfig?.confirmedAt, isNull);
        expect(find.text('WoL configurado'), findsOneWidget);

        // Valida que o BackgroundActionExecutor consegue enviar o Magic Packet imediatamente.
        final sentPackets = <Uint8List>[];
        final executor = BackgroundActionExecutor(
          wakeSender: (packet, ip, port) async {
            sentPackets.add(packet);
            return packet.length;
          },
        );
        final bgResult = await executor.execute('wake_on_lan');
        expect(bgResult.ok, isTrue);
        expect(bgResult.errorCode, isNull);
        expect(sentPackets, hasLength(1));
        expect(
          sentPackets.single,
          WakeOnLanService.buildMagicPacket('02:44:55:66:77:88'),
        );
      },
    );
  });

  group('WakeConfigSummaryCard Touch Targets', () {
    testWidgets(
      'wol-configure-icon measures at least 48x48dp and invokes onConfigure',
      (tester) async {
        var tapped = 0;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(16),
                child: WakeConfigSummaryCard(
                  config: const WakeOnLanConfig(
                    macAddress: '02:44:55:66:77:88',
                    broadcastIp: '192.168.1.255',
                    wolPort: 9,
                    interfaceType: 'ethernet',
                  ),
                  effectivePcName: 'Workstation',
                  isDisabled: false,
                  onConfigure: () => tapped++,
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        expect(tester.takeException(), isNull);

        final iconFinder = find.byKey(const ValueKey('wol-configure-icon'));
        expect(iconFinder, findsOneWidget);
        final size = tester.getSize(iconFinder);
        expect(size.width, greaterThanOrEqualTo(kMinInteractiveDimension));
        expect(size.height, greaterThanOrEqualTo(kMinInteractiveDimension));

        await tester.tap(iconFinder);
        await tester.pump();
        expect(tapped, 1);
      },
    );
  });
}
