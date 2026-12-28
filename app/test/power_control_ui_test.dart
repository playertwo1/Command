import 'dart:async';
import 'dart:typed_data';

import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/home/pc_dashboard_card.dart';
import 'package:command/src/power/power_control_card.dart';
import 'package:command/src/services/biometric_guard_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakePowerClient extends CommandClient {
  int executeCalls = 0;
  String? lastAction;
  bool? lastConfirmed;
  int? lastDelaySeconds;
  NetworkWakeInfo wakeInfoResponse;
  LidPowerPolicyStatus lidStatusResponse;
  ScheduledPowerAction scheduleResponse;
  int getLidCalls = 0;
  int setLidCalls = 0;
  int cancelScheduleCalls = 0;
  bool? lastLidKeepAwake;
  bool? lastLidConfirmed;
  PowerActionResult? customActionResult;

  FakePowerClient({
    this.wakeInfoResponse = const NetworkWakeInfo(
      hostName: 'DESKTOP-COMMAND',
      macAddress: '02:BB:CC:DD:EE:FF',
      localIp: '192.168.1.100',
      subnetMask: '255.255.255.0',
      broadcastIp: '192.168.1.255',
      wolPort: 9,
      supportsWakeOnLan: true,
      interfaceName: 'Ethernet',
      interfaceType: 'ethernet',
      isEthernet: true,
      readiness: 'ready',
      diagnosticMessage: 'Interface Ethernet validada na LAN.',
    ),
    this.lidStatusResponse = const LidPowerPolicyStatus(
      lidPresent: true,
      canModify: true,
      state: 'inactive',
      acActionIndex: 1,
      dcActionIndex: 1,
      acActionLabel: 'Suspender',
      dcActionLabel: 'Suspender',
    ),
    this.scheduleResponse = const ScheduledPowerAction.inactive(),
    this.customActionResult,
  }) : super(baseUrl: 'http://localhost:4787');

  @override
  Future<NetworkWakeInfo> getWakeInfo() async {
    return wakeInfoResponse;
  }

  @override
  Future<LidPowerPolicyStatus> getLidPolicyStatus() async {
    getLidCalls++;
    return lidStatusResponse;
  }

  @override
  Future<LidPowerPolicyStatus> setLidPolicy({
    required bool keepAwakeOnAc,
    required bool confirmed,
    String? requestId,
  }) async {
    setLidCalls++;
    lastLidKeepAwake = keepAwakeOnAc;
    lastLidConfirmed = confirmed;
    if (keepAwakeOnAc) {
      lidStatusResponse = const LidPowerPolicyStatus(
        lidPresent: true,
        canModify: true,
        state: 'active_by_command',
        acActionIndex: 0,
        dcActionIndex: 1,
        acActionLabel: 'Não fazer nada',
        dcActionLabel: 'Suspender',
        keepAwakeOnAc: true,
        managedByCommand: true,
        canUndo: true,
        previousAcActionIndex: 1,
        previousAcActionLabel: 'Suspender',
      );
    } else {
      lidStatusResponse = const LidPowerPolicyStatus(
        lidPresent: true,
        canModify: true,
        state: 'inactive',
        acActionIndex: 1,
        dcActionIndex: 1,
        acActionLabel: 'Suspender',
        dcActionLabel: 'Suspender',
        keepAwakeOnAc: false,
        managedByCommand: false,
        canUndo: false,
      );
    }
    return lidStatusResponse;
  }

  @override
  Future<ScheduledPowerAction> getPowerSchedule() async {
    return scheduleResponse;
  }

  @override
  Future<CancelScheduledPowerActionResult> cancelPowerSchedule({
    String? scheduleId,
    String? requestId,
  }) async {
    cancelScheduleCalls++;
    scheduleResponse = const ScheduledPowerAction.inactive();
    return const CancelScheduledPowerActionResult(
      success: true,
      cancelled: true,
      scheduledAction: ScheduledPowerAction.inactive(),
    );
  }

  @override
  Future<PowerActionResult> executePowerAction({
    required String action,
    required bool confirmed,
    String? requestId,
    String? deviceId,
    int? delaySeconds,
    bool replaceExisting = false,
  }) async {
    executeCalls++;
    lastAction = action;
    lastConfirmed = confirmed;
    lastDelaySeconds = delaySeconds;
    if (customActionResult != null) {
      return customActionResult!;
    }
    if (delaySeconds != null && delaySeconds > 0) {
      final now = DateTime.now().toUtc();
      scheduleResponse = ScheduledPowerAction(
        active: true,
        scheduleId: 'sched_1',
        action: action,
        scheduledAtUtc: now,
        executeAtUtc: now.add(Duration(seconds: delaySeconds)),
        remainingSeconds: delaySeconds,
        jobId: 'job_sched_1',
      );
      return PowerActionResult(
        success: true,
        action: action,
        status: 'scheduled',
        jobId: 'job_sched_1',
        scheduledAction: scheduleResponse,
      );
    }
    return PowerActionResult(
      success: true,
      action: action,
      status: 'executed',
      jobId: 'job_power_1',
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Power Models Serialization', () {
    test('NetworkWakeInfo: serialização e parsing', () {
      const info = NetworkWakeInfo(
        hostName: 'PC-TEST',
        macAddress: '11:22:33:44:55:66',
        localIp: '192.168.0.50',
        wolPort: 9,
        supportsWakeOnLan: true,
      );

      final json = info.toJson();
      final fromJson = NetworkWakeInfo.fromJson(json);

      expect(fromJson.hostName, 'PC-TEST');
      expect(fromJson.macAddress, '11:22:33:44:55:66');
      expect(fromJson.localIp, '192.168.0.50');
      expect(fromJson.wolPort, 9);
      expect(fromJson.supportsWakeOnLan, isTrue);

      final pascalJson = {
        'HostName': 'PC-PASCAL',
        'MacAddress': 'AA-BB-CC-DD-EE-FF',
        'LocalIp': '10.0.0.5',
        'WolPort': 7,
        'SupportsWakeOnLan': false,
      };
      final fromPascal = NetworkWakeInfo.fromJson(pascalJson);
      expect(fromPascal.hostName, 'PC-PASCAL');
      expect(fromPascal.supportsWakeOnLan, isFalse);
    });

    test('PowerActionResult: parsing de sucesso e erro', () {
      final json = {
        'success': true,
        'action': 'lock',
        'status': 'executed',
        'jobId': 'job_123',
      };
      final res = PowerActionResult.fromJson(json);
      expect(res.success, isTrue);
      expect(res.action, 'lock');
      expect(res.jobId, 'job_123');
    });
  });

  group('PowerControlCard Widget Tests', () {
    testWidgets('renderiza botões e exige confirmação para bloquear PC', (
      tester,
    ) async {
      final client = FakePowerClient();
      int dockModeCalls = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PowerControlCard(
              client: client,
              savedMacAddress: 'AA:BB:CC:DD:EE:FF',
              targetPcName: 'PC Sala',
              onOpenDockMode: () => dockModeCalls++,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Controle de Energia & Sessão'), findsOneWidget);
      expect(find.text('Bloquear PC'), findsOneWidget);
      expect(find.text('Suspender PC'), findsOneWidget);
      expect(find.text('Desligar PC'), findsWidgets);
      expect(find.text('Reiniciar PC'), findsWidgets);
      expect(find.text('Wake-on-LAN (Ligar PC)'), findsOneWidget);
      expect(find.text('Modo Dock (Mesa)'), findsOneWidget);

      // Toca em Bloquear PC
      await tester.tap(find.text('Bloquear PC'));
      await tester.pumpAndSettle();

      // Diálogo de confirmação obrigatória
      expect(find.text('Confirmar Controle de Sessão'), findsOneWidget);
      expect(find.textContaining('PC-alvo: PC Sala'), findsOneWidget);
      expect(
        find.text(
          'Atenção: Ao bloquear ou suspender o PC, a captura de tela ficará indisponível até o desbloqueio local.',
        ),
        findsOneWidget,
      );
      expect(find.text('Cancelar'), findsOneWidget);
      expect(find.text('Confirmar Agora'), findsOneWidget);

      // Cancela
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();

      expect(client.executeCalls, 0);

      // Clica novamente e agora confirma
      await tester.tap(find.text('Bloquear PC'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Confirmar Agora'));
      await tester.pumpAndSettle();

      expect(client.executeCalls, 1);
      expect(client.lastAction, 'lock');
      expect(client.lastConfirmed, isTrue);
      expect(find.textContaining('executada com sucesso'), findsOneWidget);

      // Testa Modo Dock
      await tester.tap(find.text('Modo Dock (Mesa)'));
      await tester.pumpAndSettle();
      expect(dockModeCalls, 1);
    });

    testWidgets('confirmação para suspender PC chama ação sleep', (
      tester,
    ) async {
      final client = FakePowerClient();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PowerControlCard(
              client: client,
              savedMacAddress: 'AA:BB:CC:DD:EE:FF',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Suspender PC'));
      await tester.pumpAndSettle();

      expect(find.text('Confirmar Controle de Sessão'), findsOneWidget);
      await tester.tap(find.text('Confirmar Agora'));
      await tester.pumpAndSettle();

      expect(client.executeCalls, 1);
      expect(client.lastAction, 'sleep');
      expect(client.lastConfirmed, isTrue);
    });

    testWidgets('desligar e reiniciar exigem confirmação e nomeiam o PC', (
      tester,
    ) async {
      final client = FakePowerClient();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PowerControlCard(client: client, targetPcName: 'PC Sala'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Desligar PC'));
      await tester.pumpAndSettle();

      expect(find.textContaining('PC-alvo: PC Sala'), findsOneWidget);
      expect(find.textContaining('A sessão será encerrada'), findsOneWidget);
      expect(find.text('Desligar agora'), findsOneWidget);
      expect(client.executeCalls, 0);

      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect(client.executeCalls, 0);

      await tester.tap(find.text('Desligar PC'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Desligar agora'));
      await tester.pumpAndSettle();

      expect(client.executeCalls, 1);
      expect(client.lastAction, 'shutdown');
      expect(client.lastConfirmed, isTrue);
      expect(find.textContaining('executada com sucesso'), findsOneWidget);

      await tester.tap(find.text('Reiniciar PC'));
      await tester.pumpAndSettle();
      expect(find.textContaining('A sessão será encerrada'), findsOneWidget);
      await tester.tap(find.text('Reiniciar agora'));
      await tester.pumpAndSettle();

      expect(client.executeCalls, 2);
      expect(client.lastAction, 'restart');
      expect(client.lastConfirmed, isTrue);
    });

    testWidgets('card de PCs mostra status de Wake-on-LAN por dispositivo', (
      tester,
    ) async {
      final desktop = SavedPc(
        id: 'pc-desktop',
        name: 'Desktop',
        ip: '192.168.1.50',
        port: '4787',
        wolConfig: WakeOnLanConfig(
          macAddress: '02:DE:AD:BE:EF:01',
          broadcastIp: '192.168.1.255',
          confirmedAt: DateTime.utc(2026, 12, 4),
        ),
      );
      const notebook = SavedPc(
        id: 'pc-notebook',
        name: 'Notebook',
        ip: '192.168.1.60',
        port: '4787',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PcDashboardCard(
              primaryPc: desktop,
              secondaryPc: notebook,
              primaryConnection: null,
              secondaryConnection: null,
              targetPcId: desktop.id,
              onTargetSelected: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Acordar'), findsOneWidget);
      expect(find.text('Configurar WoL'), findsOneWidget);
    });

    testWidgets(
      'primeira configuração valida interface, rejeita MAC inválido e confirma MAC salvo',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final client = FakePowerClient();
        WakeOnLanConfig? savedConfig;
        const pc = SavedPc(
          id: 'pc-1',
          name: 'Desktop',
          ip: '192.168.1.100',
          port: '4787',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: PowerControlCard(
                  client: client,
                  targetPc: pc,
                  onWakeConfigSaved: (cfg) => savedConfig = cfg,
                  wolSender: (packet, ip, port) async => packet.length,
                  wolProbe: () async => true,
                  wolPollInterval: Duration.zero,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.textContaining('WoL não configurado'), findsOneWidget);

        // Toca no único botão Wake-on-LAN (sem segundo botão)
        await tester.tap(find.text('Wake-on-LAN (Ligar PC)'));
        await tester.pumpAndSettle();

        expect(
          find.textContaining('Configurar Wake-on-LAN · Desktop'),
          findsOneWidget,
        );
        expect(find.textContaining('Interface: Ethernet'), findsOneWidget);

        // Tenta salvar MAC inválido -> bloqueia
        await tester.enterText(
          find.byKey(const ValueKey('wol-mac-input')),
          '00:00:00:00:00:00',
        );
        await tester.tap(find.text('Confirmar MAC'));
        await tester.pumpAndSettle();
        expect(find.textContaining('MAC inválido'), findsOneWidget);
        expect(savedConfig, isNull);

        // Informa MAC válido e confirma
        await tester.enterText(
          find.byKey(const ValueKey('wol-mac-input')),
          '02-aa-bb-cc-dd-ee',
        );
        await tester.tap(find.text('Confirmar MAC'));
        await tester.pumpAndSettle();

        expect(savedConfig, isNotNull);
        expect(savedConfig!.macAddress, '02:AA:BB:CC:DD:EE');
        expect(
          find.textContaining('WoL configurado: 02:AA:BB:CC:DD:EE'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'diferencia pedido enviado, PC voltou a responder e sem confirmação com retry manual',
      (tester) async {
        final client = FakePowerClient();
        final sent = <Uint8List>[];
        bool shouldRespond = false;

        final pc = SavedPc(
          id: 'pc-desktop',
          name: 'Desktop',
          ip: '192.168.1.100',
          port: '4787',
          wolConfig: WakeOnLanConfig(
            macAddress: '02:11:22:33:44:55',
            broadcastIp: '192.168.1.255',
            interfaceType: 'ethernet',
            expectedLocalIp: '192.168.1.100',
            confirmedAt: DateTime.utc(2026, 12, 4),
          ),
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: PowerControlCard(
                  client: client,
                  targetPc: pc,
                  wolMaxAttempts: 2,
                  wolPollInterval: Duration.zero,
                  localIpProvider: () async => '192.168.1.10',
                  wolSender: (packet, ip, port) async {
                    sent.add(packet);
                    return packet.length;
                  },
                  wolProbe: () async => shouldRespond,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1) Timeout -> "Sem confirmação" + passos de diagnóstico + botão "Tentar novamente"
        await tester.tap(find.text('Wake-on-LAN (Ligar PC)'));
        await tester.pumpAndSettle();

        expect(sent.length, 1);
        expect(find.text('Sem confirmação'), findsOneWidget);
        expect(find.textContaining('BIOS/UEFI'), findsOneWidget);
        expect(find.text('Tentar novamente'), findsOneWidget);

        // 2) Retry manual agora com PC respondendo -> "PC voltou a responder"
        shouldRespond = true;
        await tester.ensureVisible(
          find.byKey(const ValueKey('wol-retry-button')),
        );
        await tester.tap(find.byKey(const ValueKey('wol-retry-button')));
        await tester.pumpAndSettle();

        expect(sent.length, 2);
        expect(find.text('PC voltou a responder'), findsOneWidget);
      },
    );

    testWidgets('cancela verificação em andamento ao trocar de PC-alvo', (
      tester,
    ) async {
      final probeGate = Completer<bool>();
      final desktop = SavedPc(
        id: 'pc-desktop',
        name: 'Desktop',
        ip: '192.168.1.100',
        port: '4787',
        wolConfig: WakeOnLanConfig(
          macAddress: '02:11:22:33:44:55',
          broadcastIp: '192.168.1.255',
          confirmedAt: DateTime.utc(2026, 12, 4),
        ),
      );
      const notebook = SavedPc(
        id: 'pc-notebook',
        name: 'Notebook',
        ip: '192.168.1.120',
        port: '4787',
      );

      SavedPc currentTarget = desktop;
      late StateSetter outerSetState;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                outerSetState = setState;
                return SingleChildScrollView(
                  child: PowerControlCard(
                    targetPc: currentTarget,
                    wolMaxAttempts: 3,
                    wolPollInterval: Duration.zero,
                    localIpProvider: () async => '192.168.1.10',
                    wolSender: (packet, ip, port) async => packet.length,
                    wolProbe: () => probeGate.future,
                  ),
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Inicia WoL no Desktop -> entra em "Pedido enviado"
      await tester.tap(find.text('Wake-on-LAN (Ligar PC)'));
      await tester.pump();
      await tester.pump();

      expect(find.text('Pedido enviado'), findsOneWidget);

      // Troca para Notebook -> cancela verificação e limpa status do Desktop
      outerSetState(() => currentTarget = notebook);
      await tester.pump();

      expect(find.text('Pedido enviado'), findsNothing);
      expect(
        find.textContaining('WoL não configurado para Notebook'),
        findsOneWidget,
      );

      // Mesmo se o probe antigo completar depois, não contamina o Notebook
      probeGate.complete(true);
      await tester.pumpAndSettle();
      expect(find.text('PC voltou a responder'), findsNothing);
    });

    testWidgets(
      'Desligar tela usa diálogo próprio, cancela sem chamada e reporta comando enviado',
      (tester) async {
        final client = FakePowerClient(
          customActionResult: const PowerActionResult(
            success: true,
            action: 'display_off',
            status: 'succeeded',
            message: 'Comando para desligar a tela enviado.',
          ),
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: PowerControlCard(
                  client: client,
                  targetPcName: 'Notebook Sala',
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final btn = find.byKey(const ValueKey('power-display-off-button'));
        expect(btn, findsOneWidget);
        await tester.ensureVisible(btn);
        await tester.tap(btn);
        await tester.pumpAndSettle();

        expect(find.text('Desligar tela do PC'), findsOneWidget);
        expect(find.textContaining('PC-alvo: Notebook Sala'), findsOneWidget);
        expect(find.textContaining('sem bloquear a sessão'), findsOneWidget);
        expect(
          find.textContaining('Confirmar Controle de Sessão'),
          findsNothing,
        );

        // Cancela -> nenhuma chamada
        await tester.tap(find.text('Cancelar'));
        await tester.pumpAndSettle();
        expect(client.executeCalls, 0);

        // Confirma -> chama display_off
        await tester.tap(btn);
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.widgetWithText(ElevatedButton, 'Desligar tela'),
          ),
        );
        await tester.pumpAndSettle();

        expect(client.executeCalls, 1);
        expect(client.lastAction, 'display_off');
        expect(client.lastConfirmed, isTrue);
        expect(
          find.textContaining('Comando para desligar a tela enviado'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'Ao fechar a tampa exibe estados incompatíveis e confirma ativação/restauração no notebook',
      (tester) async {
        // 1) Desktop sem tampa -> switch ausente
        final desktopClient = FakePowerClient(
          lidStatusResponse: const LidPowerPolicyStatus(
            lidPresent: false,
            canModify: false,
            state: 'unsupported_no_lid',
          ),
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: PowerControlCard(
                  client: desktopClient,
                  targetPcName: 'Desktop',
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Ao fechar a tampa'), findsOneWidget);
        expect(find.text('Somente na tomada'), findsOneWidget);
        expect(find.textContaining('PC sem tampa'), findsOneWidget);
        expect(find.byKey(const ValueKey('lid-policy-switch')), findsNothing);

        // 2) Host antigo -> switch ausente e aviso específico
        final oldClient = FakePowerClient(
          lidStatusResponse: const LidPowerPolicyStatus(
            lidPresent: false,
            canModify: false,
            state: 'unsupported_old_backend',
            errorMessage: 'Este PC está com uma versão antiga do Command.',
          ),
        );
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: PowerControlCard(
                  client: oldClient,
                  targetPcName: 'PC Antigo',
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('versão antiga do Command'), findsOneWidget);
        expect(find.byKey(const ValueKey('lid-policy-switch')), findsNothing);

        // 3) Notebook compatível -> ativa e restaura com confirmação
        final notebookClient = FakePowerClient();
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: PowerControlCard(
                  client: notebookClient,
                  targetPcName: 'Notebook',
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final lidSwitch = find.byKey(const ValueKey('lid-policy-switch'));
        expect(lidSwitch, findsOneWidget);
        await tester.ensureVisible(lidSwitch);
        await tester.tap(lidSwitch);
        await tester.pumpAndSettle();

        expect(
          find.text('Manter PC ligado com a tampa fechada'),
          findsOneWidget,
        );
        expect(find.textContaining('somente na tomada'), findsOneWidget);
        expect(find.textContaining('bolsa ou mochila fechada'), findsOneWidget);

        // Cancela sem chamada
        await tester.tap(find.text('Cancelar'));
        await tester.pumpAndSettle();
        expect(notebookClient.setLidCalls, 0);

        // Confirma ativação
        await tester.tap(lidSwitch);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Ativar na tomada'));
        await tester.pumpAndSettle();

        expect(notebookClient.setLidCalls, 1);
        expect(notebookClient.lastLidKeepAwake, isTrue);
        expect(notebookClient.lastLidConfirmed, isTrue);
        expect(
          find.textContaining('Ao desativar, restaura: Suspender'),
          findsOneWidget,
        );
        expect(find.textContaining('bolsa fechada'), findsOneWidget);

        // Desativa -> restaura política anterior
        await tester.tap(lidSwitch);
        await tester.pumpAndSettle();
        expect(find.text('Restaurar política da tampa'), findsOneWidget);
        await tester.tap(find.text('Restaurar agora'));
        await tester.pumpAndSettle();

        expect(notebookClient.setLidCalls, 2);
        expect(notebookClient.lastLidKeepAwake, isFalse);
        expect(find.textContaining('Na tomada: Suspender'), findsOneWidget);
      },
    );

    testWidgets(
      'exige PIN em energia, desligar tela e política da tampa quando guard está ativo',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final guard = BiometricGuardService();
        await guard.setPin('4321');
        await guard.setGuardEnabled(true);

        final client = FakePowerClient();
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: PowerControlCard(
                  client: client,
                  targetPcName: 'Notebook Principal',
                  guardService: guard,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1) Desligar PC: cancelar PIN bloqueia execução; PIN correto executa
        await tester.tap(find.text('Desligar PC'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Desligar agora'));
        await tester.pumpAndSettle();

        expect(find.text('Guardião de Segurança'), findsOneWidget);
        await tester.tap(find.text('Cancelar'));
        await tester.pumpAndSettle();
        expect(client.executeCalls, 0);

        await tester.tap(find.text('Desligar PC'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Desligar agora'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('field_pin_verify')),
          '4321',
        );
        await tester.tap(find.text('Autorizar'));
        await tester.pumpAndSettle();
        expect(client.executeCalls, 1);
        expect(client.lastAction, 'shutdown');

        // 2) Desligar tela: exige PIN
        await tester.tap(
          find.byKey(const ValueKey('power-display-off-button')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.text('Desligar tela'),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Guardião de Segurança'), findsOneWidget);
        await tester.enterText(
          find.byKey(const Key('field_pin_verify')),
          '4321',
        );
        await tester.tap(find.text('Autorizar'));
        await tester.pumpAndSettle();
        expect(client.executeCalls, 2);
        expect(client.lastAction, 'display_off');

        // 3) Política da tampa: exige PIN
        final lidSwitch = find.byKey(const ValueKey('lid-policy-switch'));
        await tester.ensureVisible(lidSwitch);
        await tester.tap(lidSwitch);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Ativar na tomada'));
        await tester.pumpAndSettle();

        expect(find.text('Guardião de Segurança'), findsOneWidget);
        await tester.tap(find.text('Cancelar'));
        await tester.pumpAndSettle();
        expect(client.setLidCalls, 0);

        await tester.tap(lidSwitch);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Ativar na tomada'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('field_pin_verify')),
          '4321',
        );
        await tester.tap(find.text('Autorizar'));
        await tester.pumpAndSettle();
        expect(client.setLidCalls, 1);
      },
    );

    testWidgets(
      'PowerControlCard: exibe Hibernar PC e Sair da sessão e executa após confirmação',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final client = FakePowerClient();

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: PowerControlCard(
                  client: client,
                  targetPcName: 'Meu-PC',
                  guardService: BiometricGuardService(),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Hibernate
        final hibernateBtn = find.byKey(
          const ValueKey('power-hibernate-button'),
        );
        expect(hibernateBtn, findsOneWidget);
        await tester.ensureVisible(hibernateBtn);
        await tester.tap(hibernateBtn);
        await tester.pumpAndSettle();
        expect(find.text('Hibernar agora'), findsOneWidget);
        await tester.tap(find.text('Hibernar agora'));
        await tester.pumpAndSettle();
        expect(client.lastAction, 'hibernate');
        expect(client.lastConfirmed, isTrue);

        // Logoff
        final logoffBtn = find.byKey(const ValueKey('power-logoff-button'));
        expect(logoffBtn, findsOneWidget);
        await tester.ensureVisible(logoffBtn);
        await tester.tap(logoffBtn);
        await tester.pumpAndSettle();
        expect(find.text('Sair agora'), findsOneWidget);
        await tester.tap(find.text('Sair agora'));
        await tester.pumpAndSettle();
        expect(client.lastAction, 'logoff');
        expect(client.lastConfirmed, isTrue);
      },
    );

    testWidgets(
      'PowerControlCard: agenda desligamento com atraso, exibe banner de contagem e cancela',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final client = FakePowerClient();

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: PowerControlCard(
                  client: client,
                  targetPcName: 'Meu-PC',
                  guardService: BiometricGuardService(),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('power-schedule-banner')),
          findsNothing,
        );

        final shutdownBtn = find.text('Desligar PC');
        await tester.ensureVisible(shutdownBtn);
        await tester.tap(shutdownBtn);
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('power-delay-3600')));
        await tester.pumpAndSettle();
        expect(find.text('Agendar ação'), findsOneWidget);
        await tester.tap(find.text('Agendar ação'));
        await tester.pumpAndSettle();

        expect(client.lastAction, 'shutdown');
        expect(client.lastDelaySeconds, 3600);
        expect(
          find.byKey(const ValueKey('power-schedule-banner')),
          findsOneWidget,
        );

        final cancelBtn = find.byKey(
          const ValueKey('power-schedule-cancel-button'),
        );
        await tester.ensureVisible(cancelBtn);
        await tester.tap(cancelBtn);
        await tester.pumpAndSettle();

        expect(client.cancelScheduleCalls, 1);
        expect(
          find.byKey(const ValueKey('power-schedule-banner')),
          findsNothing,
        );
      },
    );
  });
}
