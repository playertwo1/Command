import 'package:command/core/core.dart';
import 'package:command/src/config/config_page.dart';
import 'package:command/src/connection/pc_connections.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/dock/dock_dashboard_page.dart';
import 'package:command/src/home/local_quick_command_bar.dart';
import 'package:command/src/security/security_center_card.dart';
import 'package:command/src/services/biometric_guard_service.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:command/src/stream_deck/stream_deck_page.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeDeckPowerClient extends CommandClient {
  _FakeDeckPowerClient() : super(baseUrl: 'http://example.invalid');

  final List<String> executedButtonIds = [];
  final List<bool> executedConfirmedFlags = [];

  final DeckProfile profile = DeckProfile(
    id: 'deck-power',
    revision: 'rev-1',
    rows: 2,
    columns: 2,
    useCustomGrid: true,
    buttons: [
      DeckButton(
        id: 'btn-shutdown',
        label: 'Desligar',
        row: 0,
        column: 0,
        action: DeckAction(
          type: 'windows',
          parameters: {'operation': 'shutdown'},
        ),
      ),
      DeckButton(
        id: 'btn-restart',
        label: 'Reiniciar',
        row: 0,
        column: 1,
        action: DeckAction(
          type: 'windows',
          parameters: {'operation': 'restart'},
        ),
      ),
    ],
  );

  @override
  Future<List<DeckProfile>> getProfiles() async => [profile];

  @override
  Future<List<Map<String, dynamic>>> getActionSchema() async => const [];

  @override
  Future<void> saveLayout(int rows, int columns) async {}

  @override
  Future<void> pressButton(
    String profileId,
    String buttonId, {
    String gesture = 'tap',
    bool confirmed = false,
  }) async {
    executedButtonIds.add(buttonId);
    executedConfirmedFlags.add(confirmed);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    AppLanguage.choice.value = 'pt';
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    PackageInfo.setMockInitialValues(
      appName: 'Command',
      packageName: 'com.command.app',
      version: '1.15.1',
      buildNumber: '1015001',
      buildSignature: '',
    );
    await GetIt.I.reset();
  });

  tearDown(() async {
    AppLanguage.choice.value = 'pt';
    await GetIt.I.reset();
  });

  group('ConfigPage PC removal confirmation & PIN Guard', () {
    Future<void> seedTwoPcs() async {
      await PcStore.upsert(
        ip: '192.168.1.10',
        port: '4787',
        name: 'PC Escritório',
        apiKey: 'key-1',
      );
      await PcStore.upsert(
        ip: '192.168.1.20',
        port: '4787',
        name: 'Notebook Sala',
        apiKey: 'key-2',
      );
      final signalR = SignalRService();
      GetIt.I.registerSingleton<SignalRService>(signalR);
      GetIt.I.registerSingleton<PcConnections>(PcConnections(signalR));
      GetIt.I.registerSingleton<CommandClient>(
        CommandClient(baseUrl: 'http://192.168.1.10:4787'),
      );
    }

    testWidgets(
      'exige confirmação ao esquecer PC e mantém PcStore intacto ao cancelar (guard desativado)',
      (tester) async {
        await seedTwoPcs();
        final guard = BiometricGuardService();

        await tester.pumpWidget(
          MaterialApp(home: ConfigPage(guardService: guard)),
        );
        await tester.pumpAndSettle();

        expect(find.text('PC Escritório'), findsOneWidget);
        expect(find.text('Notebook Sala'), findsOneWidget);

        // Abre menu do primeiro PC e toca em "Esquecer este PC"
        await tester.tap(find.byType(PopupMenuButton<String>).first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Esquecer este PC'));
        await tester.pumpAndSettle();

        // Diálogo de confirmação deve nomear o PC e avisar sobre credenciais
        expect(find.text('Esquecer este PC?'), findsOneWidget);
        expect(find.textContaining('PC Escritório'), findsWidgets);
        expect(
          find.textContaining('credenciais de pareamento'),
          findsOneWidget,
        );

        // Cancela -> PcStore intacto
        await tester.tap(find.text('Cancelar'));
        await tester.pumpAndSettle();
        expect((await PcStore.load()).length, 2);

        // Confirma -> remove sem pedir PIN pois guard está desativado
        await tester.tap(find.byType(PopupMenuButton<String>).first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Esquecer este PC'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('btn_confirm_forget_pc')));
        await tester.pumpAndSettle();

        expect(find.text('Guardião de Segurança'), findsNothing);
        final remaining = await PcStore.load();
        expect(remaining.length, 1);
        expect(remaining.first.name, 'Notebook Sala');
      },
    );

    testWidgets(
      'com PIN Guard ativo, cancelar PIN bloqueia remoção e PIN válido remove o PC',
      (tester) async {
        await seedTwoPcs();
        final guard = BiometricGuardService();
        await guard.setPin('4829');
        await guard.setGuardEnabled(true);

        await tester.pumpWidget(
          MaterialApp(home: ConfigPage(guardService: guard)),
        );
        await tester.pumpAndSettle();

        // 1) Confirma diálogo mas cancela PIN -> PcStore intacto
        await tester.tap(find.byType(PopupMenuButton<String>).first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Esquecer este PC'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('btn_confirm_forget_pc')));
        await tester.pumpAndSettle();

        expect(find.text('Guardião de Segurança'), findsOneWidget);
        await tester.tap(find.text('Cancelar'));
        await tester.pumpAndSettle();
        expect((await PcStore.load()).length, 2);

        // 2) Confirma diálogo e fornece PIN válido -> PC removido
        await tester.tap(find.byType(PopupMenuButton<String>).first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Esquecer este PC'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('btn_confirm_forget_pc')));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('field_pin_verify')),
          '4829',
        );
        await tester.tap(find.text('Autorizar'));
        await tester.pumpAndSettle();

        final remaining = await PcStore.load();
        expect(remaining.length, 1);
        expect(remaining.first.name, 'Notebook Sala');
      },
    );
  });

  group('DockDashboardPage._handleLockPc PIN Guard enforcement', () {
    testWidgets(
      'exige PIN ao bloquear PC quando guard está ativo e bloqueia ao cancelar',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final guard = BiometricGuardService();
        await guard.setPin('2468');
        await guard.setGuardEnabled(true);

        var lockCalls = 0;
        await tester.pumpWidget(
          MaterialApp(
            home: DockDashboardPage(
              pcName: 'WORKSTATION',
              guardService: guard,
              onLockPc: () => lockCalls++,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1) Confirma diálogo de sessão, mas cancela PIN -> não bloqueia
        await tester.tap(find.byKey(const ValueKey('dock_btn_lock')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Confirmar Agora'));
        await tester.pumpAndSettle();

        expect(find.text('Guardião de Segurança'), findsOneWidget);
        await tester.tap(find.text('Cancelar'));
        await tester.pumpAndSettle();
        expect(lockCalls, 0);

        // 2) Confirma diálogo e informa PIN válido -> bloqueia PC
        await tester.tap(find.byKey(const ValueKey('dock_btn_lock')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Confirmar Agora'));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('field_pin_verify')),
          '2468',
        );
        await tester.tap(find.text('Autorizar'));
        await tester.pumpAndSettle();
        expect(lockCalls, 1);
      },
    );
  });

  group('StreamDeckPage shutdown/restart PIN Guard enforcement', () {
    testWidgets(
      'exige confirmação e PIN para desligar e reiniciar quando guard está ativo',
      (tester) async {
        final client = _FakeDeckPowerClient();
        GetIt.I.registerSingleton<CommandClient>(client);
        GetIt.I.registerSingleton<SignalRService>(SignalRService());

        final guard = BiometricGuardService();
        await guard.setPin('1357');
        await guard.setGuardEnabled(true);

        await tester.pumpWidget(
          MaterialApp(
            home: StreamDeckPage(
              isFullscreen: false,
              onToggleFullscreen: () {},
              guardService: guard,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1) Shutdown: confirma diálogo e cancela PIN -> bloqueado
        await tester.tap(find.text('Desligar'));
        await tester.pumpAndSettle();
        expect(find.text('Desligar o PC'), findsOneWidget);
        await tester.tap(find.text('Confirmar'));
        await tester.pumpAndSettle();
        expect(find.text('Guardião de Segurança'), findsOneWidget);

        await tester.tap(find.text('Cancelar'));
        await tester.pumpAndSettle();
        expect(client.executedButtonIds, isEmpty);

        // 2) Shutdown: confirma diálogo e informa PIN válido -> executa
        await tester.tap(find.text('Desligar'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Confirmar'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('field_pin_verify')),
          '1357',
        );
        await tester.tap(find.text('Autorizar'));
        await tester.pumpAndSettle();
        expect(client.executedButtonIds, ['btn-shutdown']);
        expect(client.executedConfirmedFlags, [true]);

        // 3) Restart: confirma diálogo e cancela PIN -> bloqueado
        await tester.tap(find.text('Reiniciar'));
        await tester.pumpAndSettle();
        expect(find.text('Reiniciar o PC'), findsOneWidget);
        await tester.tap(find.text('Confirmar'));
        await tester.pumpAndSettle();
        expect(find.text('Guardião de Segurança'), findsOneWidget);
        await tester.tap(find.text('Cancelar'));
        await tester.pumpAndSettle();
        expect(client.executedButtonIds, ['btn-shutdown']);

        // 4) Restart: confirma diálogo e informa PIN válido -> executa
        await tester.tap(find.text('Reiniciar'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Confirmar'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('field_pin_verify')),
          '1357',
        );
        await tester.tap(find.text('Autorizar'));
        await tester.pumpAndSettle();
        expect(client.executedButtonIds, ['btn-shutdown', 'btn-restart']);
      },
    );

    testWidgets(
      'com guard desativado, shutdown ainda exige confirmação sem pedir PIN',
      (tester) async {
        final client = _FakeDeckPowerClient();
        GetIt.I.registerSingleton<CommandClient>(client);
        GetIt.I.registerSingleton<SignalRService>(SignalRService());

        final guard = BiometricGuardService();

        await tester.pumpWidget(
          MaterialApp(
            home: StreamDeckPage(
              isFullscreen: false,
              onToggleFullscreen: () {},
              guardService: guard,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Desligar'));
        await tester.pumpAndSettle();
        expect(find.text('Desligar o PC'), findsOneWidget);
        await tester.tap(find.text('Confirmar'));
        await tester.pumpAndSettle();

        expect(find.text('Guardião de Segurança'), findsNothing);
        expect(client.executedButtonIds, ['btn-shutdown']);
      },
    );
  });

  group('LocalQuickCommandBar PIN Guard enforcement', () {
    testWidgets(
      'exige PIN para app.kill quando guard está ativo, mas não para ações não destrutivas',
      (tester) async {
        final guard = BiometricGuardService();
        await guard.setPin('9090');
        await guard.setGuardEnabled(true);

        final executed = <QuickCommandAction>[];
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Center(
                child: LocalQuickCommandBar(
                  targetPcName: 'BOOKFAEL',
                  guardService: guard,
                  onTriggerAction: (action) async => executed.add(action),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1) Ação não destrutiva ("abrir notepad") -> confirmação sem PIN
        await tester.enterText(find.byType(TextField), 'abrir notepad');
        await tester.tap(find.byIcon(Icons.arrow_forward_rounded));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Executar Agora'));
        await tester.pumpAndSettle();
        expect(find.text('Guardião de Segurança'), findsNothing);
        expect(executed.map((a) => a.actionType), ['app.launch']);

        // 2) Ação destrutiva ("encerrar notepad" -> app.kill): cancelar PIN bloqueia
        await tester.enterText(find.byType(TextField), 'encerrar notepad');
        await tester.tap(find.byIcon(Icons.arrow_forward_rounded));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Executar Agora'));
        await tester.pumpAndSettle();

        expect(find.text('Guardião de Segurança'), findsOneWidget);
        await tester.tap(find.text('Cancelar'));
        await tester.pumpAndSettle();
        expect(executed.length, 1);

        // 3) Ação destrutiva com PIN correto -> executa
        await tester.enterText(find.byType(TextField), 'encerrar notepad');
        await tester.tap(find.byIcon(Icons.arrow_forward_rounded));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Executar Agora'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('field_pin_verify')),
          '9090',
        );
        await tester.tap(find.text('Autorizar'));
        await tester.pumpAndSettle();
        expect(executed.map((a) => a.actionType), ['app.launch', 'app.kill']);
      },
    );
  });

  group('PIN Recovery Code & Two-Step Reset', () {
    testWidgets(
      'gera código de recuperação único, armazena apenas hash com salt e permite redefinir PIN',
      (tester) async {
        final guard = BiometricGuardService();

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: SecurityCenterCard(guardService: guard),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Ativa switch -> exibe diálogo de setup com código de recuperação
        await tester.tap(find.byKey(const Key('switch_biometric_guard')));
        await tester.pumpAndSettle();

        final codeWidget = tester.widget<SelectableText>(
          find.byKey(const Key('recovery_code_display')),
        );
        final recoveryCode = codeWidget.data!;
        expect(recoveryCode, matches(RegExp(r'^[A-Z2-9]{4}-[A-Z2-9]{4}$')));

        await tester.enterText(find.byKey(const Key('field_pin_new')), '3579');
        await tester.enterText(
          find.byKey(const Key('field_pin_confirm')),
          '3579',
        );
        await tester.tap(find.byKey(const Key('btn_pin_setup_confirm')));
        await tester.pumpAndSettle();

        expect(guard.isGuardEnabled, isTrue);
        expect(guard.hasRecoveryCode, isTrue);

        // Verifica que o código em texto puro NÃO foi salvo em SharedPreferences nem SecureStorage
        final prefs = await SharedPreferences.getInstance();
        for (final key in prefs.getKeys()) {
          expect('${prefs.get(key)}', isNot(contains(recoveryCode)));
        }
        const storage = FlutterSecureStorage();
        final storedHash = await storage.read(
          key: BiometricGuardService.recoveryCodeHashStorageKey,
        );
        final storedSalt = await storage.read(
          key: BiometricGuardService.recoveryCodeSaltStorageKey,
        );
        expect(storedHash, isNotNull);
        expect(storedSalt, isNotNull);
        expect(storedHash, isNot(contains(recoveryCode)));

        // Abre recuperação em SecurityCenterCard
        await tester.tap(find.byKey(const Key('btn_reset_pin_guard')));
        await tester.pumpAndSettle();

        // Código inválido mostra erro e mantém guard ativo
        await tester.enterText(
          find.byKey(const Key('field_recovery_code')),
          'AAAA-BBBB',
        );
        await tester.tap(find.byKey(const Key('btn_recovery_code_submit')));
        await tester.pumpAndSettle();
        expect(
          find.text('Código de recuperação inválido. Tente novamente.'),
          findsOneWidget,
        );
        expect(guard.isGuardEnabled, isTrue);

        // Código válido (mesmo em minúsculas/sem hífen) redefine guard e limpa chaves
        await tester.enterText(
          find.byKey(const Key('field_recovery_code')),
          recoveryCode.toLowerCase().replaceAll('-', ''),
        );
        await tester.tap(find.byKey(const Key('btn_recovery_code_submit')));
        await tester.pumpAndSettle();

        expect(guard.isGuardEnabled, isFalse);
        expect(guard.hasPin, isFalse);
        expect(guard.hasRecoveryCode, isFalse);
        expect(
          await storage.read(key: BiometricGuardService.pinHashStorageKey),
          isNull,
        );
        expect(
          await storage.read(
            key: BiometricGuardService.recoveryCodeHashStorageKey,
          ),
          isNull,
        );
      },
    );

    testWidgets(
      'redefinição em duas etapas sem código funciona em SecurityCenterCard e _PinVerifyDialog',
      (tester) async {
        final guard = BiometricGuardService();
        await guard.setPin('6420');
        await guard.setGuardEnabled(true);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: SecurityCenterCard(guardService: guard),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Tenta desativar pelo switch -> abre _PinVerifyDialog -> toca "Esqueci meu PIN"
        await tester.tap(find.byKey(const Key('switch_biometric_guard')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('btn_forgot_pin')), findsOneWidget);

        await tester.tap(find.byKey(const Key('btn_forgot_pin')));
        await tester.pumpAndSettle();

        // Inicia redefinição sem código -> Etapa 1 -> Etapa 2 -> Confirmar
        await tester.tap(find.byKey(const Key('btn_reset_guard_step1')));
        await tester.pumpAndSettle();
        expect(find.text('Etapa 1 de 2: Aviso de segurança'), findsOneWidget);

        await tester.tap(find.byKey(const Key('btn_reset_guard_step2')));
        await tester.pumpAndSettle();
        expect(find.text('Etapa 2 de 2: Confirmação final'), findsOneWidget);

        await tester.tap(find.byKey(const Key('btn_reset_guard_confirm')));
        await tester.pumpAndSettle();

        expect(guard.isGuardEnabled, isFalse);
        expect(guard.hasPin, isFalse);
        const storage = FlutterSecureStorage();
        expect(
          await storage.read(key: BiometricGuardService.pinHashStorageKey),
          isNull,
        );
      },
    );
  });

  group('English localization for SecurityCenterCard & PIN dialogs', () {
    testWidgets(
      'exibe SecurityCenterCard, _PinSetupDialog, _PinVerifyDialog e _PinRecoveryDialog totalmente em inglês',
      (tester) async {
        AppLanguage.choice.value = 'en';
        final guard = BiometricGuardService();

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: SecurityCenterCard(guardService: guard),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // SecurityCenterCard em inglês
        expect(find.text('Security & Integrity Center'), findsOneWidget);
        expect(find.text('Require PIN for Critical Actions'), findsOneWidget);
        expect(
          find.text('Protects session commands, backups, and routines'),
          findsOneWidget,
        );
        expect(find.text('Encrypted Backup (AES-256)'), findsOneWidget);
        expect(find.text('Check Updates and Stability'), findsOneWidget);
        expect(find.text('Centro de Segurança e Integridade'), findsNothing);
        expect(find.text('Exigir PIN em Ações Críticas'), findsNothing);

        // _PinSetupDialog em inglês
        await tester.tap(find.byKey(const Key('switch_biometric_guard')));
        await tester.pumpAndSettle();

        expect(find.text('Set up Security PIN'), findsOneWidget);
        expect(find.text('Save and Enable'), findsOneWidget);
        expect(find.text('Recovery code (one-time)'), findsOneWidget);
        expect(find.text('Cancel'), findsOneWidget);
        expect(find.text('Configurar PIN de Segurança'), findsNothing);
        expect(find.text('Cancelar'), findsNothing);

        await tester.enterText(find.byKey(const Key('field_pin_new')), '1111');
        await tester.enterText(
          find.byKey(const Key('field_pin_confirm')),
          '1111',
        );
        await tester.tap(find.byKey(const Key('btn_pin_setup_confirm')));
        await tester.pumpAndSettle();

        expect(find.text('Change PIN'), findsOneWidget);
        expect(find.text('Reset PIN Guard'), findsOneWidget);
        expect(find.text('Alterar PIN'), findsNothing);

        // _PinVerifyDialog em inglês
        await tester.tap(find.byKey(const Key('switch_biometric_guard')));
        await tester.pumpAndSettle();

        expect(find.text('Security Guard'), findsOneWidget);
        expect(
          find.text('Protected action: Disable PIN protection'),
          findsOneWidget,
        );
        expect(find.text('Forgot my PIN'), findsOneWidget);
        expect(find.text('Authorize'), findsOneWidget);
        expect(find.text('Guardião de Segurança'), findsNothing);
        expect(find.text('Autorizar'), findsNothing);

        // _PinRecoveryDialog em inglês
        await tester.tap(find.byKey(const Key('btn_forgot_pin')));
        await tester.pumpAndSettle();

        expect(find.text('Recover PIN Guard'), findsOneWidget);
        expect(find.text('Reset with code'), findsOneWidget);
        expect(find.text('Recuperar Guardião de PIN'), findsNothing);
      },
    );
  });
}
