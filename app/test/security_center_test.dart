import 'package:command/core/core.dart';
import 'package:command/src/security/pin_guard_prompts.dart';
import 'package:command/src/security/security_center_card.dart';
import 'package:command/src/services/biometric_guard_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakeSecurityClient extends CommandClient {
  int updateStatusCalls = 0;
  int systemStabilityCalls = 0;
  int exportBackupCalls = 0;
  int getPairedDevicesCalls = 0;
  final List<String> revokedDeviceIds = [];
  final Map<String, String> updatedRoles = {};
  List<PairedDeviceModel> pairedDevices;
  Exception? updateStatusError;

  FakeSecurityClient({
    this.updateStatusError,
    List<PairedDeviceModel>? pairedDevices,
  }) : pairedDevices =
           pairedDevices ??
           [
             const PairedDeviceModel(
               deviceId: '11111111-2222-3333-4444-555555555555',
               deviceName: 'Pixel 9 Pro',
               platform: 'Android',
               role: 'FullControl',
               createdAtUtc: '2026-04-10T10:00:00Z',
               lastSeenAtUtc: '2026-04-12T15:30:00Z',
               isSessionActive: true,
             ),
             const PairedDeviceModel(
               deviceId: 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee',
               role: 'ViewerOnly',
               createdAtUtc: '2026-01-15T09:00:00Z',
             ),
           ],
       super(baseUrl: 'http://localhost:4787');

  @override
  Future<List<PairedDeviceModel>> getPairedDevices() async {
    getPairedDevicesCalls++;
    return List<PairedDeviceModel>.from(pairedDevices);
  }

  @override
  Future<void> revokePairedDevice(String deviceId) async {
    revokedDeviceIds.add(deviceId);
    pairedDevices = pairedDevices.where((d) => d.deviceId != deviceId).toList();
  }

  @override
  Future<DevicePermissionModel> setDeviceRole(
    String deviceId,
    String role,
  ) async {
    updatedRoles[deviceId] = role;
    pairedDevices = pairedDevices
        .map((d) => d.deviceId == deviceId ? d.copyWith(role: role) : d)
        .toList();
    return DevicePermissionModel(
      deviceId: deviceId,
      role: role,
      updatedAtUtc: '2026-04-12T16:00:00Z',
    );
  }

  @override
  Future<UpdateStatusModel> getUpdateStatus() async {
    updateStatusCalls++;
    if (updateStatusError != null) {
      throw updateStatusError!;
    }
    return const UpdateStatusModel(
      currentVersion: '1.15.1',
      channel: 'stable',
      updateAvailable: false,
      isVelopackReady: true,
      checkedAtUtc: '2026-10-18T16:00:00Z',
    );
  }

  @override
  Future<SystemStabilityModel> getSystemStability() async {
    systemStabilityCalls++;
    return const SystemStabilityModel(
      workingSetMb: 128.5,
      handleCount: 1024,
      threadCount: 32,
      bridgeUptimeSeconds: 7200.0,
      healthStatus: 'Healthy',
      timestampUtc: '2026-10-18T16:00:00Z',
    );
  }

  @override
  Future<EncryptedBackupEnvelopeModel> exportEncryptedBackup(
    String passphrase,
  ) async {
    exportBackupCalls++;
    return const EncryptedBackupEnvelopeModel(
      createdAtUtc: '2026-10-18T16:00:00Z',
      saltBase64: 'c2FsdA==',
      nonceBase64: 'bm9uY2U=',
      tagBase64: 'dGFn',
      ciphertextBase64: 'Y2lwaGVy',
      plaintextSha256: 'sha256',
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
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
  });

  tearDown(() {
    AppLanguage.choice.value = 'pt';
  });

  group('BiometricGuardService', () {
    late BiometricGuardService service;

    setUp(() {
      service = BiometricGuardService();
    });

    test('Inicia desabilitado e sem PIN padrão hardcoded', () async {
      await service.load();
      expect(service.isGuardEnabled, isFalse);
      expect(service.hasPin, isFalse);
      expect(service.verifyPin('1234'), isFalse);
    });

    test(
      'Persiste estado e hash com salt do PIN entre reinicializações',
      () async {
        await service.setPin('4829');
        await service.setGuardEnabled(true);

        // Verifica que o PIN em texto puro não foi salvo em SharedPreferences nem SecureStorage
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getBool(BiometricGuardService.enabledPrefKey), isTrue);
        for (final key in prefs.getKeys()) {
          expect('${prefs.get(key)}', isNot(contains('4829')));
        }

        const storage = FlutterSecureStorage();
        final storedHash = await storage.read(
          key: BiometricGuardService.pinHashStorageKey,
        );
        final storedSalt = await storage.read(
          key: BiometricGuardService.pinSaltStorageKey,
        );
        expect(storedHash, isNotNull);
        expect(storedSalt, isNotNull);
        expect(storedHash, isNot('4829'));
        expect(storedHash, isNot(contains('4829')));

        // Simula reinicialização do app criando nova instância
        final restartedService = BiometricGuardService();
        await restartedService.load();

        expect(restartedService.isGuardEnabled, isTrue);
        expect(restartedService.hasPin, isTrue);
        expect(restartedService.verifyPin('4829'), isTrue);
        expect(restartedService.verifyPin('1234'), isFalse);
      },
    );

    testWidgets(
      'Solicita e valida PIN personalizado quando o guard estiver ativado',
      (tester) async {
        await service.setPin('7391');
        await service.setGuardEnabled(true);

        bool? authorized;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () async {
                    authorized = await service.confirmCriticalAction(
                      context,
                      actionTitle: 'Teste Crítico',
                    );
                  },
                  child: const Text('Disparar Ação'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Disparar Ação'));
        await tester.pumpAndSettle();

        expect(find.text('Guardião de Segurança'), findsOneWidget);
        expect(find.text('Ação protegida: Teste Crítico'), findsOneWidget);

        // Digita PIN incorreto (inclusive o antigo padrão 1234)
        await tester.enterText(
          find.byKey(const Key('field_pin_verify')),
          '1234',
        );
        await tester.tap(find.text('Autorizar'));
        await tester.pumpAndSettle();

        expect(find.text('PIN incorreto. Tente novamente.'), findsOneWidget);

        // Digita PIN correto
        await tester.enterText(
          find.byKey(const Key('field_pin_verify')),
          '7391',
        );
        await tester.tap(find.text('Autorizar'));
        await tester.pumpAndSettle();

        expect(authorized, isTrue);
      },
    );

    testWidgets('Cancela autorização de PIN', (tester) async {
      await service.setPin('7391');
      await service.setGuardEnabled(true);

      bool? authorized;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  authorized = await service.confirmCriticalAction(
                    context,
                    actionTitle: 'Cancelar Ação',
                  );
                },
                child: const Text('Disparar Ação'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Disparar Ação'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();

      expect(authorized, isFalse);
    });
  });

  group('SecurityCenterCard Widget Tests', () {
    late FakeSecurityClient fakeClient;
    late BiometricGuardService guardService;

    setUp(() {
      fakeClient = FakeSecurityClient();
      guardService = BiometricGuardService();
    });

    testWidgets(
      'Renderiza versão dinâmica via PackageInfo e não faz rede no initState',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: SecurityCenterCard(
                  client: fakeClient,
                  guardService: guardService,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Centro de Segurança e Integridade'), findsOneWidget);
        expect(find.text('Command v1.15.1'), findsOneWidget);
        expect(find.text('Command v1.0.0 (Stable)'), findsNothing);
        expect(fakeClient.updateStatusCalls, 0);
        expect(fakeClient.systemStabilityCalls, 0);
      },
    );

    testWidgets(
      'Ativar switch sem PIN exige criação e confirmação; cancelar mantém desativado',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: SecurityCenterCard(
                  client: fakeClient,
                  guardService: guardService,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final switchFinder = find.byKey(const Key('switch_biometric_guard'));
        expect(guardService.isGuardEnabled, isFalse);
        expect(find.byKey(const Key('btn_change_pin')), findsNothing);

        // Toca no switch e cancela criação do PIN
        await tester.tap(switchFinder);
        await tester.pumpAndSettle();
        expect(find.text('Configurar PIN de Segurança'), findsOneWidget);

        await tester.tap(find.text('Cancelar'));
        await tester.pumpAndSettle();
        expect(guardService.isGuardEnabled, isFalse);
        expect(guardService.hasPin, isFalse);

        // Toca novamente e informa PINs divergentes
        await tester.tap(switchFinder);
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(const Key('field_pin_new')), '2468');
        await tester.enterText(
          find.byKey(const Key('field_pin_confirm')),
          '2469',
        );
        await tester.tap(find.byKey(const Key('btn_pin_setup_confirm')));
        await tester.pumpAndSettle();
        expect(find.text('Os PINs não coincidem.'), findsOneWidget);
        expect(guardService.isGuardEnabled, isFalse);

        // Informa PINs iguais e confirma
        await tester.enterText(
          find.byKey(const Key('field_pin_confirm')),
          '2468',
        );
        await tester.tap(find.byKey(const Key('btn_pin_setup_confirm')));
        await tester.pumpAndSettle();

        expect(guardService.isGuardEnabled, isTrue);
        expect(guardService.hasPin, isTrue);
        expect(guardService.verifyPin('2468'), isTrue);
        expect(find.byKey(const Key('btn_change_pin')), findsOneWidget);
        expect(find.text('Alterar PIN'), findsOneWidget);
      },
    );

    testWidgets(
      'Desativar switch exige PIN atual e mantém proteção se incorreto',
      (tester) async {
        await guardService.setPin('5511');
        await guardService.setGuardEnabled(true);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: SecurityCenterCard(
                  client: fakeClient,
                  guardService: guardService,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('btn_change_pin')), findsOneWidget);

        // Tenta desativar com PIN incorreto
        await tester.tap(find.byKey(const Key('switch_biometric_guard')));
        await tester.pumpAndSettle();
        expect(find.text('Guardião de Segurança'), findsOneWidget);

        await tester.enterText(
          find.byKey(const Key('field_pin_verify')),
          '0000',
        );
        await tester.tap(find.text('Autorizar'));
        await tester.pumpAndSettle();

        expect(find.text('PIN incorreto. Tente novamente.'), findsOneWidget);
        expect(guardService.isGuardEnabled, isTrue);

        // Agora informa o PIN correto
        await tester.enterText(
          find.byKey(const Key('field_pin_verify')),
          '5511',
        );
        await tester.tap(find.text('Autorizar'));
        await tester.pumpAndSettle();

        expect(guardService.isGuardEnabled, isFalse);
        expect(find.byKey(const Key('btn_change_pin')), findsNothing);
      },
    );

    testWidgets(
      'Alterar PIN exige verificação do PIN atual antes de salvar novo PIN',
      (tester) async {
        await guardService.setPin('1122');
        await guardService.setGuardEnabled(true);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: SecurityCenterCard(
                  client: fakeClient,
                  guardService: guardService,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('btn_change_pin')));
        await tester.pumpAndSettle();

        // Verifica PIN atual
        await tester.enterText(
          find.byKey(const Key('field_pin_verify')),
          '1122',
        );
        await tester.tap(find.text('Autorizar'));
        await tester.pumpAndSettle();

        // Define e confirma novo PIN
        await tester.enterText(find.byKey(const Key('field_pin_new')), '8899');
        await tester.enterText(
          find.byKey(const Key('field_pin_confirm')),
          '8899',
        );
        await tester.tap(find.byKey(const Key('btn_pin_setup_confirm')));
        await tester.pumpAndSettle();

        expect(guardService.verifyPin('1122'), isFalse);
        expect(guardService.verifyPin('8899'), isTrue);
      },
    );

    testWidgets('Consulta estabilidade e atualizações sob demanda', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: SecurityCenterCard(
                client: fakeClient,
                guardService: guardService,
              ),
            ),
          ),
        ),
      );

      final checkBtn = find.byKey(const Key('btn_check_system_stability'));
      expect(checkBtn, findsOneWidget);

      await tester.tap(checkBtn);
      await tester.pumpAndSettle();

      expect(fakeClient.updateStatusCalls, 1);
      expect(fakeClient.systemStabilityCalls, 1);
      expect(
        find.textContaining('Bridge atualizada: 1.15.1 (stable)'),
        findsOneWidget,
      );
      expect(find.textContaining('Status: Healthy'), findsOneWidget);
      expect(find.textContaining('Mem: 128.5 MB'), findsOneWidget);
    });

    testWidgets(
      'Exibe mensagem amigável via friendlyPcError quando Bridge falha',
      (tester) async {
        final failingClient = FakeSecurityClient(
          updateStatusError: DioException(
            requestOptions: RequestOptions(path: '/api/system/updates'),
            type: DioExceptionType.connectionTimeout,
            message: 'SocketException: Connection timed out',
          ),
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: SecurityCenterCard(
                  client: failingClient,
                  guardService: guardService,
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.byKey(const Key('btn_check_system_stability')));
        await tester.pumpAndSettle();

        expect(
          find.text(
            'O PC não respondeu. Confira se o Command está aberto nele e se os dois estão na mesma rede.',
          ),
          findsOneWidget,
        );
        expect(find.textContaining('DioException'), findsNothing);
        expect(find.textContaining('SocketException'), findsNothing);
      },
    );

    testWidgets('Abre Backup Criptografado quando acionado', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: SecurityCenterCard(
                client: fakeClient,
                guardService: guardService,
              ),
            ),
          ),
        ),
      );

      final backupBtn = find.byKey(const Key('btn_open_encrypted_backup'));
      await tester.tap(backupBtn);
      await tester.pumpAndSettle();

      expect(find.text('Backup Protegido por Senha'), findsOneWidget);
      expect(find.text('Exportar'), findsOneWidget);
      expect(find.text('Restaurar'), findsOneWidget);
    });

    testWidgets(
      'Exibe banner de erro quando Backup é acionado com bridge desconectada',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: SecurityCenterCard(
                  client: null,
                  guardService: guardService,
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.byKey(const Key('btn_open_encrypted_backup')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('security_center_error_banner')),
          findsOneWidget,
        );
        expect(find.text('Bridge não conectada.'), findsOneWidget);
        expect(find.text('Backup Protegido por Senha'), findsNothing);
      },
    );

    testWidgets(
      'Exibe erro amigável sem exceção crua e permite tentar novamente',
      (tester) async {
        fakeClient.updateStatusError = DioException(
          requestOptions: RequestOptions(path: '/api/v1/system/update'),
          type: DioExceptionType.connectionError,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: SecurityCenterCard(
                  client: fakeClient,
                  guardService: guardService,
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.byKey(const Key('btn_check_system_stability')));
        await tester.pumpAndSettle();

        expect(find.textContaining('O PC não respondeu'), findsOneWidget);
        expect(find.textContaining('DioException'), findsNothing);

        final retryBtn = find.byKey(const Key('btn_retry_system_stability'));
        expect(retryBtn, findsOneWidget);

        // Recupera na nova tentativa
        fakeClient.updateStatusError = null;
        await tester.tap(retryBtn);
        await tester.pumpAndSettle();

        expect(fakeClient.updateStatusCalls, 2);
        expect(
          find.byKey(const Key('btn_retry_system_stability')),
          findsNothing,
        );
        expect(
          find.textContaining('Bridge atualizada: 1.15.1 (stable)'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'Renderiza SecurityCenterCard e diálogos de PIN integralmente em inglês',
      (tester) async {
        AppLanguage.choice.value = 'en';

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: SecurityCenterCard(
                  client: fakeClient,
                  guardService: guardService,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Security & Integrity Center'), findsOneWidget);
        expect(find.text('Require PIN for Critical Actions'), findsOneWidget);
        expect(
          find.text('Protects session commands, backups, and routines'),
          findsOneWidget,
        );
        expect(find.text('Encrypted Backup (AES-256)'), findsOneWidget);
        expect(find.text('Check Updates and Stability'), findsOneWidget);
        expect(find.text('Centro de Segurança e Integridade'), findsNothing);

        // Setup PIN dialog in English
        await tester.tap(find.byKey(const Key('switch_biometric_guard')));
        await tester.pumpAndSettle();

        expect(find.text('Set up Security PIN'), findsOneWidget);
        expect(find.text('New PIN (4 digits)'), findsOneWidget);
        expect(find.text('Confirm PIN'), findsOneWidget);
        expect(find.text('Save and Enable'), findsOneWidget);
        expect(find.text('Cancel'), findsOneWidget);

        await tester.enterText(find.byKey(const Key('field_pin_new')), '1234');
        await tester.enterText(
          find.byKey(const Key('field_pin_confirm')),
          '9999',
        );
        await tester.tap(find.byKey(const Key('btn_pin_setup_confirm')));
        await tester.pumpAndSettle();
        expect(find.text('PINs do not match.'), findsOneWidget);

        await tester.enterText(
          find.byKey(const Key('field_pin_confirm')),
          '1234',
        );
        await tester.tap(find.byKey(const Key('btn_pin_setup_confirm')));
        await tester.pumpAndSettle();

        expect(find.text('Change PIN'), findsOneWidget);
        expect(find.text('Custom PIN securely saved'), findsOneWidget);

        // Change PIN verify dialog in English
        await tester.tap(find.byKey(const Key('btn_change_pin')));
        await tester.pumpAndSettle();

        expect(find.text('Security Guard'), findsOneWidget);
        expect(find.text('Protected action: Change PIN'), findsOneWidget);
        expect(find.text('Authorize'), findsOneWidget);

        await tester.enterText(
          find.byKey(const Key('field_pin_verify')),
          '0000',
        );
        await tester.tap(find.text('Authorize'));
        await tester.pumpAndSettle();
        expect(find.text('Incorrect PIN. Try again.'), findsOneWidget);

        await tester.enterText(
          find.byKey(const Key('field_pin_verify')),
          '1234',
        );
        await tester.tap(find.text('Authorize'));
        await tester.pumpAndSettle();

        expect(find.text('Save PIN'), findsOneWidget);
        await tester.enterText(find.byKey(const Key('field_pin_new')), '5678');
        await tester.enterText(
          find.byKey(const Key('field_pin_confirm')),
          '5678',
        );
        await tester.tap(find.byKey(const Key('btn_pin_setup_confirm')));
        await tester.pumpAndSettle();

        expect(find.text('PIN updated successfully.'), findsOneWidget);

        // Check updates in English
        await tester.tap(find.byKey(const Key('btn_check_system_stability')));
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Bridge up to date: 1.15.1 (stable)'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'Dispositivos Pareados não faz rede no initState, exige PIN quando ativo e permite alterar papel e revogar',
      (tester) async {
        await guardService.setPin('4321');
        await guardService.setGuardEnabled(true);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: SecurityCenterCard(
                  client: fakeClient,
                  guardService: guardService,
                  currentDeviceId: '11111111-2222-3333-4444-555555555555',
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Nenhuma chamada de rede no initState
        expect(fakeClient.getPairedDevicesCalls, 0);

        // Abre sheet -> deve exigir PIN
        await tester.tap(find.byKey(const Key('btn_open_paired_devices')));
        await tester.pumpAndSettle();
        expect(find.text('Guardião de Segurança'), findsOneWidget);
        expect(fakeClient.getPairedDevicesCalls, 0);

        // Autoriza com PIN correto
        await tester.enterText(
          find.byKey(const Key('field_pin_verify')),
          '4321',
        );
        await tester.tap(find.text('Autorizar'));
        await tester.pumpAndSettle();

        // Carregou dispositivos sob demanda
        expect(fakeClient.getPairedDevicesCalls, 1);
        expect(find.text('Pixel 9 Pro'), findsOneWidget);
        expect(find.text('Este dispositivo'), findsOneWidget);
        expect(find.text('Sessão ativa'), findsOneWidget);
        // Dispositivo legado sem nome exibe fallback legível com shortId e data
        expect(find.textContaining('Dispositivo aaaaaaaa'), findsOneWidget);

        // Revogar dispositivo legado exibe confirmação sem aviso de auto-revogação
        final revokeLegacyBtn = find.byKey(
          const Key('btn_revoke_device_aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee'),
        );
        await tester.ensureVisible(revokeLegacyBtn);
        await tester.pumpAndSettle();
        await tester.tap(revokeLegacyBtn);
        await tester.pumpAndSettle();
        expect(find.text('Revogar dispositivo pareado?'), findsOneWidget);
        expect(
          find.byKey(const Key('self_revoke_warning_banner')),
          findsNothing,
        );

        await tester.tap(find.byKey(const Key('btn_confirm_revoke_device')));
        await tester.pumpAndSettle();

        expect(
          fakeClient.revokedDeviceIds,
          contains('aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee'),
        );
        expect(
          find.byKey(
            const Key(
              'paired_device_tile_aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee',
            ),
          ),
          findsNothing,
        );

        // Tentar revogar o próprio dispositivo exibe aviso claro de auto-revogação
        final revokeSelfBtn = find.byKey(
          const Key('btn_revoke_device_11111111-2222-3333-4444-555555555555'),
        );
        await tester.ensureVisible(revokeSelfBtn);
        await tester.pumpAndSettle();
        await tester.tap(revokeSelfBtn);
        await tester.pumpAndSettle();
        expect(find.text('Revogar este dispositivo?'), findsOneWidget);
        expect(
          find.byKey(const Key('self_revoke_warning_banner')),
          findsOneWidget,
        );

        // Cancela a auto-revogação
        await tester.tap(find.text('Cancelar'));
        await tester.pumpAndSettle();
        expect(
          fakeClient.revokedDeviceIds,
          isNot(contains('11111111-2222-3333-4444-555555555555')),
        );
      },
    );

    testWidgets(
      'Altera papel do dispositivo entre FullControl e ViewerOnly no sheet de Dispositivos Pareados',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: SecurityCenterCard(
                  client: fakeClient,
                  guardService: guardService,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('btn_open_paired_devices')));
        await tester.pumpAndSettle();

        expect(find.textContaining('FullControl'), findsNothing);
        expect(find.textContaining('ViewerOnly'), findsNothing);

        await tester.tap(
          find.byKey(
            const Key(
              'role_option_11111111-2222-3333-4444-555555555555_ViewerOnly',
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          fakeClient.updatedRoles['11111111-2222-3333-4444-555555555555'],
          'ViewerOnly',
        );
      },
    );

    testWidgets(
      'role_selector expõe semanticLabel com contexto do dispositivo',
      (tester) async {
        final handle = tester.ensureSemantics();
        final previousLang = AppLanguage.choice.value;
        addTearDown(() => AppLanguage.choice.value = previousLang);
        AppLanguage.choice.value = 'en';

        try {
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: SingleChildScrollView(
                  child: SecurityCenterCard(
                    client: fakeClient,
                    guardService: guardService,
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          await tester.tap(find.byKey(const Key('btn_open_paired_devices')));
          await tester.pumpAndSettle();

          const selectorKey = Key(
            'role_selector_11111111-2222-3333-4444-555555555555',
          );
          expect(find.byKey(selectorKey), findsOneWidget);

          final semantics = tester.getSemantics(find.byKey(selectorKey));
          expect(
            semantics.label,
            contains('Device permission for Pixel 9 Pro'),
          );
        } finally {
          handle.dispose();
        }
      },
    );

    testWidgets(
      'Renderiza botão de Dispositivos Pareados, erro offline e confirmação de PIN em inglês',
      (tester) async {
        AppLanguage.choice.value = 'en';

        // Offline state (client == null)
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: SecurityCenterCard(
                  client: null,
                  guardService: guardService,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Paired Devices'), findsOneWidget);
        expect(find.text('Dispositivos Pareados'), findsNothing);

        await tester.tap(find.byKey(const Key('btn_open_paired_devices')));
        await tester.pumpAndSettle();

        expect(find.text('Bridge not connected.'), findsOneWidget);
        expect(find.text('Bridge não conectada.'), findsNothing);

        // Connected state with PIN guard enabled
        await guardService.setPin('4321');
        await guardService.setGuardEnabled(true);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: SecurityCenterCard(
                  client: fakeClient,
                  guardService: guardService,
                  currentDeviceId: '11111111-2222-3333-4444-555555555555',
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('btn_open_paired_devices')));
        await tester.pumpAndSettle();

        expect(
          find.text('Protected action: Manage Paired Devices'),
          findsOneWidget,
        );
        expect(find.textContaining('Gerenciar Dispositivos'), findsNothing);
      },
    );

    testWidgets(
      'Renderiza PairedDevicesSheet em inglês sem nomes de enum nem overflow em 390x844',
      (tester) async {
        AppLanguage.choice.value = 'en';
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: SecurityCenterCard(
                  client: fakeClient,
                  guardService: guardService,
                  currentDeviceId: '11111111-2222-3333-4444-555555555555',
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('btn_open_paired_devices')));
        await tester.pumpAndSettle();

        // Localized header, subtitle, badges, metadata, segmented role chips, revoke, footer
        expect(find.text('Paired Devices'), findsWidgets);
        expect(
          find.text(
            'Audit devices with access to this PC, adjust control roles, or revoke lost devices.',
          ),
          findsOneWidget,
        );
        expect(find.text('Pixel 9 Pro'), findsOneWidget);
        expect(find.text('This device'), findsOneWidget);
        expect(find.text('Active session'), findsOneWidget);
        expect(find.textContaining('Device aaaaaaaa'), findsOneWidget);
        expect(find.textContaining('Unknown platform'), findsOneWidget);
        expect(find.textContaining('Paired: '), findsWidgets);
        expect(find.textContaining('Last seen: '), findsWidgets);
        expect(find.textContaining('Never'), findsOneWidget);
        expect(find.text('Full control'), findsNWidgets(2));
        expect(find.text('Viewer only'), findsNWidgets(2));
        expect(find.text('Revoke'), findsNWidgets(2));
        expect(
          find.text(
            'Revoking a device invalidates its credential and ends its active session without disconnecting other paired devices.',
          ),
          findsOneWidget,
        );

        // No raw C# enum names or Portuguese strings leaked
        expect(find.textContaining('FullControl'), findsNothing);
        expect(find.textContaining('ViewerOnly'), findsNothing);
        expect(find.text('Dispositivos Pareados'), findsNothing);
        expect(find.text('Este dispositivo'), findsNothing);
        expect(find.text('Sessão ativa'), findsNothing);
        expect(find.text('Controle total'), findsNothing);
        expect(find.text('Somente leitura'), findsNothing);
        expect(find.text('Revogar'), findsNothing);
        expect(find.textContaining('Pareado:'), findsNothing);
        expect(find.textContaining('Último acesso:'), findsNothing);
        expect(find.textContaining('Dispositivo aaaaaaaa'), findsNothing);

        // Role toggle maps cleanly to API wire values
        await tester.tap(
          find.byKey(
            const Key(
              'role_option_11111111-2222-3333-4444-555555555555_ViewerOnly',
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          fakeClient.updatedRoles['11111111-2222-3333-4444-555555555555'],
          'ViewerOnly',
        );

        await tester.tap(
          find.byKey(
            const Key(
              'role_option_11111111-2222-3333-4444-555555555555_FullControl',
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          fakeClient.updatedRoles['11111111-2222-3333-4444-555555555555'],
          'FullControl',
        );

        // Self-revoke dialog in English
        final revokeSelfBtn = find.byKey(
          const Key('btn_revoke_device_11111111-2222-3333-4444-555555555555'),
        );
        await tester.ensureVisible(revokeSelfBtn);
        await tester.pumpAndSettle();
        await tester.tap(revokeSelfBtn);
        await tester.pumpAndSettle();

        expect(find.text('Revoke this device?'), findsOneWidget);
        expect(
          find.text(
            'Warning: this is the device currently in use. Revoking it will end your remote control of this PC until you pair again via QR.',
          ),
          findsOneWidget,
        );
        expect(find.text('Cancel'), findsOneWidget);

        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();

        // Revoke legacy device dialog & SnackBar in English
        final revokeLegacyBtn = find.byKey(
          const Key('btn_revoke_device_aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee'),
        );
        await tester.ensureVisible(revokeLegacyBtn);
        await tester.pumpAndSettle();
        await tester.tap(revokeLegacyBtn);
        await tester.pumpAndSettle();

        expect(find.text('Revoke paired device?'), findsOneWidget);
        await tester.tap(find.byKey(const Key('btn_confirm_revoke_device')));
        await tester.pumpAndSettle();

        expect(find.textContaining('revoked.'), findsOneWidget);
        expect(find.textContaining('revogado.'), findsNothing);
      },
    );

    testWidgets('Renderiza estado vazio do PairedDevicesSheet em inglês', (
      tester,
    ) async {
      AppLanguage.choice.value = 'en';
      final emptyClient = FakeSecurityClient(pairedDevices: const []);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: SecurityCenterCard(
                client: emptyClient,
                guardService: guardService,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('btn_open_paired_devices')));
      await tester.pumpAndSettle();

      expect(find.text('No paired devices found.'), findsOneWidget);
      expect(find.text('Nenhum dispositivo pareado encontrado.'), findsNothing);
    });
  });
}
