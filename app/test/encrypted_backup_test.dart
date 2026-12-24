import 'dart:convert';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:command/core/core.dart';
import 'package:command/src/security/encrypted_backup_sheet.dart';

class FakeBackupClient extends CommandClient {
  String? lastExportPassphrase;
  EncryptedBackupEnvelopeModel? lastRestoreEnvelope;
  String? lastRestorePassphrase;
  bool? lastStripPrivileged;
  bool blockPrivilegedFirstCall = false;

  FakeBackupClient() : super(baseUrl: 'http://localhost:4787');

  @override
  Future<EncryptedBackupEnvelopeModel> exportEncryptedBackup(
    String passphrase,
  ) async {
    lastExportPassphrase = passphrase;
    return const EncryptedBackupEnvelopeModel(
      formatVersion: 2,
      app: 'Command',
      version: '1.0.0',
      createdAtUtc: '2026-10-18T16:00:00Z',
      saltBase64: 'c2FsdA==',
      nonceBase64: 'bm9uY2U=',
      tagBase64: 'dGFn',
      ciphertextBase64: 'Y2lwaGVy',
      plaintextSha256: 'a1b2c3d4e5f6',
    );
  }

  @override
  Future<EncryptedBackupRestoreResultModel> restoreEncryptedBackup(
    EncryptedBackupEnvelopeModel envelope,
    String passphrase, {
    bool stripPrivileged = false,
  }) async {
    lastRestoreEnvelope = envelope;
    lastRestorePassphrase = passphrase;
    lastStripPrivileged = stripPrivileged;

    if (passphrase == 'wrong_pass') {
      return const EncryptedBackupRestoreResultModel(
        success: false,
        errorCode: 'DECRYPTION_FAILED',
        errorMessage: 'Senha incorreta ou tag de autenticação corrompida.',
      );
    }

    if (blockPrivilegedFirstCall && !stripPrivileged) {
      return const EncryptedBackupRestoreResultModel(
        success: false,
        errorCode: 'PRIVILEGED_ACTIONS_BLOCKED',
        errorMessage: 'O backup tem botões que abrem programas.',
        canStripPrivileged: true,
        privilegedCount: 1,
        safeButtonCount: 3,
        privilegedButtons: ['Abrir Terminal'],
      );
    }

    if (blockPrivilegedFirstCall && stripPrivileged) {
      return const EncryptedBackupRestoreResultModel(
        success: true,
        restoredProfilesCount: 2,
        restoredRoutinesCount: 4,
        restoredPermissionsCount: 2,
        strippedPrivilegedCount: 1,
        skippedActions: [
          SkippedImportItem(
            profileName: 'Streaming',
            buttonLabel: 'Abrir Terminal',
            actionType: 'launchapp',
            reason: 'privileged_remote_stripped',
          ),
        ],
      );
    }

    return const EncryptedBackupRestoreResultModel(
      success: true,
      restoredProfilesCount: 3,
      restoredRoutinesCount: 4,
      restoredPermissionsCount: 2,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Modelos de Segurança e Backup (Unit Tests)', () {
    test(
      'DevicePermissionModel: serialização e parsing camelCase e PascalCase',
      () {
        const model = DevicePermissionModel(
          deviceId: 'dev_123',
          role: 'admin',
          updatedAtUtc: '2026-10-18T12:00:00Z',
        );

        final json = model.toJson();
        expect(json['deviceId'], 'dev_123');
        expect(json['role'], 'admin');

        final fromCamel = DevicePermissionModel.fromJson(json);
        expect(fromCamel.deviceId, 'dev_123');
        expect(fromCamel.role, 'admin');

        final fromPascal = DevicePermissionModel.fromJson({
          'DeviceId': 'dev_456',
          'Role': 'operator',
          'UpdatedAtUtc': '2026-10-18T13:00:00Z',
        });
        expect(fromPascal.deviceId, 'dev_456');
        expect(fromPascal.role, 'operator');
      },
    );

    test('SecurityAuditEntryModel: serialização e parsing', () {
      const entry = SecurityAuditEntryModel(
        id: 'audit_1',
        deviceId: 'dev_123',
        actionType: 'power.sleep',
        allowed: true,
        reason: 'Authorized operator',
        timestampUtc: '2026-10-18T14:00:00Z',
      );

      final json = entry.toJson();
      expect(json['allowed'], isTrue);
      expect(json['reason'], 'Authorized operator');

      final parsed = SecurityAuditEntryModel.fromJson(json);
      expect(parsed.id, 'audit_1');
      expect(parsed.actionType, 'power.sleep');
      expect(parsed.allowed, isTrue);

      final pascal = SecurityAuditEntryModel.fromJson({
        'Id': 'audit_2',
        'DeviceId': 'dev_999',
        'ActionType': 'transfer.download',
        'Allowed': false,
        'Reason': 'Blocked path traversal',
        'TimestampUtc': '2026-10-18T15:00:00Z',
      });
      expect(pascal.allowed, isFalse);
      expect(pascal.reason, 'Blocked path traversal');
    });

    test('EncryptedBackupEnvelopeModel: integridade do envelope', () {
      const envelope = EncryptedBackupEnvelopeModel(
        formatVersion: 1,
        app: 'Command',
        version: '1.0.0',
        createdAtUtc: '2026-10-18T16:00:00Z',
        saltBase64: 'c2FsdA==',
        nonceBase64: 'bm9uY2U=',
        tagBase64: 'dGFn',
        ciphertextBase64: 'Y2lwaGVy',
        plaintextSha256: 'abcdef',
      );

      final json = envelope.toJson();
      final parsed = EncryptedBackupEnvelopeModel.fromJson(json);

      expect(parsed.formatVersion, 1);
      expect(parsed.app, 'Command');
      expect(parsed.ciphertextBase64, 'Y2lwaGVy');
      expect(parsed.plaintextSha256, 'abcdef');
    });

    test('EncryptedBackupRestoreResultModel: parsing de sucesso e erro', () {
      const successResult = EncryptedBackupRestoreResultModel(
        success: true,
        restoredRoutinesCount: 5,
        restoredPermissionsCount: 3,
      );
      final jsonSuccess = successResult.toJson();
      final parsedSuccess = EncryptedBackupRestoreResultModel.fromJson(
        jsonSuccess,
      );
      expect(parsedSuccess.success, isTrue);
      expect(parsedSuccess.restoredRoutinesCount, 5);
      expect(parsedSuccess.restoredPermissionsCount, 3);

      final parsedError = EncryptedBackupRestoreResultModel.fromJson({
        'Success': false,
        'ErrorCode': 'INVALID_TAG',
        'ErrorMessage': 'Falha de autenticação',
      });
      expect(parsedError.success, isFalse);
      expect(parsedError.errorCode, 'INVALID_TAG');
    });

    test('UpdateStatusModel e SystemStabilityModel: parsing correto', () {
      final update = UpdateStatusModel.fromJson({
        'CurrentVersion': '1.0.0',
        'Channel': 'stable',
        'UpdateAvailable': true,
        'LatestVersion': '1.1.0',
        'IsVelopackReady': true,
        'BinarySha256': 'hash123',
        'CheckedAtUtc': '2026-10-18T17:00:00Z',
      });
      expect(update.updateAvailable, isTrue);
      expect(update.latestVersion, '1.1.0');
      expect(update.isVelopackReady, isTrue);

      final stability = SystemStabilityModel.fromJson({
        'WorkingSetMb': 95.5,
        'HandleCount': 420,
        'ThreadCount': 18,
        'BridgeUptimeSeconds': 3600.0,
        'HealthStatus': 'Degraded',
        'TimestampUtc': '2026-10-18T17:00:00Z',
      });
      expect(stability.workingSetMb, 95.5);
      expect(stability.healthStatus, 'Degraded');
    });
  });

  group('EncryptedBackupSheet Widget Tests', () {
    late FakeBackupClient fakeClient;

    setUp(() {
      fakeClient = FakeBackupClient();
    });

    testWidgets('Valida senha mínima na aba de exportação', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: EncryptedBackupSheet(client: fakeClient)),
        ),
      );

      // Não exibe jargão técnico nem prévia JSON por padrão
      expect(find.textContaining('AES-256-GCM'), findsNothing);
      expect(find.textContaining('PBKDF2/Argon2'), findsNothing);
      expect(find.byKey(const Key('btn_copy_backup_json')), findsNothing);

      // Tenta exportar com senha curta (< 6 caracteres)
      final input = find.byKey(const Key('input_export_passphrase'));
      await tester.enterText(input, '123');
      final exportBtn = find.byKey(const Key('btn_generate_encrypted_backup'));
      await tester.tap(exportBtn);
      await tester.pumpAndSettle();

      expect(
        find.text('A senha do backup deve ter pelo menos 6 caracteres.'),
        findsOneWidget,
      );
      expect(fakeClient.lastExportPassphrase, isNull);
    });

    testWidgets(
      'Exporta e inicia salvamento em um toque e mantém JSON colapsado em opções avançadas',
      (tester) async {
        List<int>? savedBytes;
        String? savedName;
        String? savedMime;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: EncryptedBackupSheet(
                client: fakeClient,
                saveFile:
                    (bytes, name, {String mimeType = 'application/zip'}) async {
                      savedBytes = bytes;
                      savedName = name;
                      savedMime = mimeType;
                    },
              ),
            ),
          ),
        );

        final input = find.byKey(const Key('input_export_passphrase'));
        await tester.enterText(input, 'minha_senha_super_segura');
        final exportBtn = find.byKey(
          const Key('btn_generate_encrypted_backup'),
        );
        await tester.tap(exportBtn);
        await tester.pumpAndSettle();

        expect(fakeClient.lastExportPassphrase, 'minha_senha_super_segura');
        expect(savedBytes, isNotNull);
        expect(savedName, endsWith('.command.json'));
        expect(savedMime, 'application/json');
        expect(
          find.text('Arquivo de backup pronto para salvar ou compartilhar.'),
          findsOneWidget,
        );

        // JSON permanece oculto até expandir opções avançadas
        expect(find.byKey(const Key('btn_copy_backup_json')), findsNothing);
        await tester.tap(
          find.byKey(const Key('export_advanced_json_disclosure')),
        );
        await tester.pumpAndSettle();

        expect(find.text('Texto do backup (JSON):'), findsOneWidget);
        expect(find.byKey(const Key('btn_copy_backup_json')), findsOneWidget);
      },
    );

    testWidgets(
      'Restaura backup colando JSON nas opções avançadas na aba Restaurar',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(body: EncryptedBackupSheet(client: fakeClient)),
          ),
        );

        // Clica na aba Restaurar
        await tester.tap(find.text('Restaurar'));
        await tester.pumpAndSettle();

        // Campo de colar JSON começa colapsado
        expect(
          find.byKey(const Key('input_restore_envelope_json')),
          findsNothing,
        );
        await tester.tap(
          find.byKey(const Key('restore_advanced_json_disclosure')),
        );
        await tester.pumpAndSettle();

        const sampleEnvelope = EncryptedBackupEnvelopeModel(
          createdAtUtc: '2026-10-18T16:00:00Z',
          saltBase64: 'c2FsdA==',
          nonceBase64: 'bm9uY2U=',
          tagBase64: 'dGFn',
          ciphertextBase64: 'Y2lwaGVy',
          plaintextSha256: 'sha256',
        );
        final jsonStr = jsonEncode(sampleEnvelope.toJson());

        await tester.enterText(
          find.byKey(const Key('input_restore_envelope_json')),
          jsonStr,
        );
        await tester.enterText(
          find.byKey(const Key('input_restore_passphrase')),
          'senha_correta',
        );

        final restoreBtn = find.byKey(
          const Key('btn_execute_encrypted_restore'),
        );
        await tester.ensureVisible(restoreBtn);
        await tester.tap(restoreBtn);
        await tester.pumpAndSettle();

        expect(fakeClient.lastRestorePassphrase, 'senha_correta');
        expect(
          find.textContaining('Restauração concluída com sucesso!'),
          findsOneWidget,
        );
        expect(find.textContaining('Perfis restaurados: 3'), findsOneWidget);
        expect(find.textContaining('Rotinas restauradas: 4'), findsOneWidget);
        expect(
          find.textContaining('Permissões restauradas: 2'),
          findsOneWidget,
        );
      },
    );

    test(
      'EncryptedBackupRestoreResultModel: parsing de perfis e botões privilegiados removidos',
      () {
        final parsed = EncryptedBackupRestoreResultModel.fromJson({
          'Success': true,
          'RestoredProfilesCount': 2,
          'RestoredRoutinesCount': 3,
          'RestoredPermissionsCount': 1,
          'StrippedPrivilegedCount': 2,
          'CanStripPrivileged': false,
          'SkippedActions': [
            {
              'ProfileName': 'Gaming',
              'ButtonLabel': 'Abrir CMD',
              'ActionType': 'launchapp',
              'Reason': 'privileged_remote_stripped',
            },
          ],
        });

        expect(parsed.success, isTrue);
        expect(parsed.restoredProfilesCount, 2);
        expect(parsed.restoredRoutinesCount, 3);
        expect(parsed.restoredPermissionsCount, 1);
        expect(parsed.strippedPrivilegedCount, 2);
        expect(parsed.skippedActions, hasLength(1));
        expect(parsed.skippedActions.first.buttonLabel, 'Abrir CMD');
      },
    );

    testWidgets(
      'Exporta backup criptografado como arquivo com MIME application/json em um toque',
      (tester) async {
        List<int>? savedBytes;
        String? savedName;
        String? savedMime;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: EncryptedBackupSheet(
                client: fakeClient,
                saveFile:
                    (bytes, name, {String mimeType = 'application/zip'}) async {
                      savedBytes = bytes;
                      savedName = name;
                      savedMime = mimeType;
                    },
              ),
            ),
          ),
        );

        await tester.enterText(
          find.byKey(const Key('input_export_passphrase')),
          'senha_export_2026',
        );
        await tester.tap(
          find.byKey(const Key('btn_generate_encrypted_backup')),
        );
        await tester.pumpAndSettle();

        expect(savedBytes, isNotNull);
        expect(savedName, endsWith('.command.json'));
        expect(savedMime, 'application/json');
        final decoded =
            jsonDecode(utf8.decode(savedBytes!)) as Map<String, dynamic>;
        expect(decoded['formatVersion'], 2);
      },
    );

    testWidgets(
      'Importa backup criptografado via arquivo e exibe resumo estruturado',
      (tester) async {
        const sampleEnvelope = EncryptedBackupEnvelopeModel(
          formatVersion: 2,
          createdAtUtc: '2026-10-18T16:00:00Z',
          saltBase64: 'c2FsdA==',
          nonceBase64: 'bm9uY2U=',
          tagBase64: 'dGFn',
          ciphertextBase64: 'Y2lwaGVy',
          plaintextSha256: 'sha256',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: EncryptedBackupSheet(
                client: fakeClient,
                pickFile: () async =>
                    utf8.encode(jsonEncode(sampleEnvelope.toJson())),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Restaurar'));
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('btn_pick_encrypted_backup_file')),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('loaded_backup_file_badge')),
          findsOneWidget,
        );
        expect(find.textContaining('formato v2'), findsOneWidget);

        await tester.enterText(
          find.byKey(const Key('input_restore_passphrase')),
          'senha_correta',
        );
        final restoreBtn = find.byKey(
          const Key('btn_execute_encrypted_restore'),
        );
        await tester.ensureVisible(restoreBtn);
        await tester.tap(restoreBtn);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('encrypted_restore_summary_card')),
          findsOneWidget,
        );
        expect(find.textContaining('Perfis restaurados: 3'), findsOneWidget);
        expect(find.textContaining('Rotinas restauradas: 4'), findsOneWidget);
        expect(
          find.textContaining('Permissões restauradas: 2'),
          findsOneWidget,
        );
      },
    );

    testWidgets('Rejeita arquivo maior que 50 MB com erro localizado', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EncryptedBackupSheet(
              client: fakeClient,
              pickFile: () async => throw const FormatException(
                'Arquivo grande demais (máximo 50 MB).',
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Restaurar'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('btn_pick_encrypted_backup_file')));
      await tester.pumpAndSettle();

      expect(
        find.text('Arquivo grande demais (máximo 50 MB).'),
        findsOneWidget,
      );
    });

    testWidgets(
      'Exibe aviso de botões privilegiados e permite restaurar apenas botões seguros',
      (tester) async {
        fakeClient.blockPrivilegedFirstCall = true;
        const sampleEnvelope = EncryptedBackupEnvelopeModel(
          formatVersion: 2,
          createdAtUtc: '2026-10-18T16:00:00Z',
          saltBase64: 'c2FsdA==',
          nonceBase64: 'bm9uY2U=',
          tagBase64: 'dGFn',
          ciphertextBase64: 'Y2lwaGVy',
          plaintextSha256: 'sha256',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: EncryptedBackupSheet(
                client: fakeClient,
                pickFile: () async =>
                    utf8.encode(jsonEncode(sampleEnvelope.toJson())),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Restaurar'));
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('btn_pick_encrypted_backup_file')),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('input_restore_passphrase')),
          'senha_correta',
        );
        final restoreBtn = find.byKey(
          const Key('btn_execute_encrypted_restore'),
        );
        await tester.ensureVisible(restoreBtn);
        await tester.tap(restoreBtn);
        await tester.pumpAndSettle();

        // Dialog de aviso de botões privilegiados
        expect(find.text('Botões que exigem o PC'), findsOneWidget);
        expect(find.text('Abrir Terminal'), findsOneWidget);

        await tester.tap(
          find.byKey(const Key('btn_confirm_strip_privileged_restore')),
        );
        await tester.pumpAndSettle();

        expect(fakeClient.lastStripPrivileged, isTrue);
        expect(
          find.byKey(const Key('encrypted_restore_summary_card')),
          findsOneWidget,
        );
        expect(find.textContaining('Perfis restaurados: 2'), findsOneWidget);
        expect(
          find.textContaining(
            'Botões privilegiados removidos (use o PC para restaurar): 1',
          ),
          findsOneWidget,
        );
        expect(
          find.textContaining('Abrir Terminal: launchapp'),
          findsOneWidget,
        );
      },
    );
  });
}
