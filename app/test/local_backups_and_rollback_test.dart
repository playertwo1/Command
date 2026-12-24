import 'dart:convert';

import 'package:command/core/core.dart';
import 'package:command/src/security/encrypted_backup_sheet.dart';
import 'package:command/src/security/local_backups_tab.dart';
import 'package:command/src/stream_deck/backup/backup_import_flow.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:material_ui/material_ui.dart';

class FakeLocalBackupClient extends CommandClient {
  BackupRestorePreviewModel? nextEncryptedPreview;
  BackupRestorePreviewModel? nextImportPreview;
  BackupRestorePreviewModel? nextLocalPreview;

  LocalBackupScheduleSettingsModel settings =
      const LocalBackupScheduleSettingsModel(
        cadence: 'daily',
        keepLatest: 10,
        runOnStartup: false,
      );

  List<LocalBackupSnapshotModel> snapshots = [
    const LocalBackupSnapshotModel(
      id: 'snap-scheduled-1',
      kind: 'scheduled',
      createdAtUtc: '2026-10-18T10:00:00Z',
      sizeBytes: 4096,
      profileCount: 2,
      routineCount: 3,
      permissionCount: 1,
      isPinned: false,
      note: 'Daily Backup',
    ),
    const LocalBackupSnapshotModel(
      id: 'snap-safety-1',
      kind: 'pre_restore',
      createdAtUtc: '2026-10-18T11:00:00Z',
      sizeBytes: 3072,
      profileCount: 1,
      routineCount: 2,
      permissionCount: 1,
      isPinned: false,
      note: 'Pre-restore safety',
    ),
  ];

  bool encryptedRestoreCalled = false;
  bool importDetailedCalled = false;
  bool triggerLocalBackupCalled = false;
  bool failCatalogLoad = false;
  final List<String> deletedIds = [];
  LocalBackupScheduleSettingsModel? lastSavedSettings;
  String? lastRestoredLocalSnapshotId;
  String? lastRollbackSnapshotId;

  FakeLocalBackupClient() : super(baseUrl: 'http://localhost:4787');

  @override
  Future<BackupRestorePreviewModel> previewEncryptedBackupRestore(
    EncryptedBackupEnvelopeModel envelope,
    String passphrase, {
    bool stripPrivileged = false,
  }) async {
    return nextEncryptedPreview ??
        const BackupRestorePreviewModel(
          success: true,
          profilesAdded: 2,
          profilesReplaced: 1,
          routinesAdded: 3,
          routinesReplaced: 0,
          permissionsAdded: 1,
          permissionsReplaced: 0,
          addedProfileNames: ['Streaming', 'Produtividade'],
          replacedProfileNames: ['Gaming'],
        );
  }

  @override
  Future<EncryptedBackupRestoreResultModel> restoreEncryptedBackup(
    EncryptedBackupEnvelopeModel envelope,
    String passphrase, {
    bool stripPrivileged = false,
  }) async {
    encryptedRestoreCalled = true;
    return const EncryptedBackupRestoreResultModel(
      success: true,
      restoredProfilesCount: 3,
      restoredRoutinesCount: 3,
      restoredPermissionsCount: 1,
      safetySnapshotId: 'safety-enc-1',
    );
  }

  @override
  Future<BackupRestorePreviewModel> previewBackupImport(List<int> bytes) async {
    return nextImportPreview ??
        const BackupRestorePreviewModel(
          success: true,
          profilesAdded: 1,
          profilesReplaced: 2,
          addedProfileNames: ['Games'],
          replacedProfileNames: ['Main', 'OBS'],
        );
  }

  @override
  Future<BackupImportResult> importBackupDetailed(
    List<int> bytes, {
    bool stripPrivileged = false,
  }) async {
    importDetailedCalled = true;
    return const BackupImportResult(
      imported: 3,
      safetySnapshotId: 'safety-zip-1',
    );
  }

  @override
  Future<LocalBackupCatalogModel> getLocalBackupCatalog() async {
    if (failCatalogLoad) {
      throw Exception('offline');
    }
    return LocalBackupCatalogModel(
      settings: settings,
      snapshots: List.of(snapshots),
      latestSafetySnapshotId: snapshots
          .where((s) => s.kind == 'pre_restore')
          .map((s) => s.id)
          .firstOrNull,
    );
  }

  @override
  Future<void> deleteLocalBackup(String snapshotId) async {
    deletedIds.add(snapshotId);
    snapshots = snapshots.where((s) => s.id != snapshotId).toList();
  }

  @override
  Future<LocalBackupScheduleSettingsModel> updateLocalBackupSettings(
    LocalBackupScheduleSettingsModel nextSettings,
  ) async {
    settings = nextSettings;
    lastSavedSettings = settings;
    return settings;
  }

  @override
  Future<LocalBackupSnapshotModel> triggerLocalBackup({String? note}) async {
    triggerLocalBackupCalled = true;
    final created = LocalBackupSnapshotModel(
      id: 'snap-manual-new',
      kind: 'manual',
      createdAtUtc: '2026-10-18T12:00:00Z',
      sizeBytes: 2048,
      profileCount: 2,
      routineCount: 1,
      permissionCount: 1,
      isPinned: false,
      note: note ?? 'Manual',
    );
    snapshots = [created, ...snapshots];
    return created;
  }

  @override
  Future<BackupRestorePreviewModel> previewLocalBackupRestore(
    String snapshotId, {
    bool stripPrivileged = false,
  }) async {
    return nextLocalPreview ??
        const BackupRestorePreviewModel(
          success: true,
          profilesAdded: 1,
          profilesReplaced: 1,
          routinesAdded: 2,
          routinesReplaced: 1,
          permissionsAdded: 0,
          permissionsReplaced: 1,
        );
  }

  @override
  Future<EncryptedBackupRestoreResultModel> restoreLocalBackup(
    String snapshotId, {
    bool stripPrivileged = false,
  }) async {
    lastRestoredLocalSnapshotId = snapshotId;
    return const EncryptedBackupRestoreResultModel(
      success: true,
      restoredProfilesCount: 2,
      restoredRoutinesCount: 3,
      restoredPermissionsCount: 1,
      safetySnapshotId: 'safety-local-1',
    );
  }

  @override
  Future<EncryptedBackupRestoreResultModel> rollbackLocalBackup({
    String? snapshotId,
    bool stripPrivileged = false,
  }) async {
    lastRollbackSnapshotId = snapshotId ?? 'latest';
    return const EncryptedBackupRestoreResultModel(
      success: true,
      restoredProfilesCount: 1,
      restoredRoutinesCount: 2,
      restoredPermissionsCount: 1,
      rolledBack: true,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() async {
    AppLanguage.choice.value = 'auto';
    await GetIt.I.reset();
  });

  group('Modelos de Backup Local e Prévia', () {
    test(
      'BackupRestorePreviewModel e LocalBackupCatalogModel parsing JSON',
      () {
        final preview = BackupRestorePreviewModel.fromJson({
          'success': true,
          'profilesAdded': 2,
          'profilesReplaced': 1,
          'routinesAdded': 3,
          'routinesReplaced': 1,
          'permissionsAdded': 1,
          'permissionsReplaced': 2,
          'privilegedCount': 1,
          'safeButtonCount': 5,
          'addedProfileNames': ['Main', 'OBS'],
          'replacedProfileNames': ['Gaming'],
        });
        expect(preview.success, isTrue);
        expect(preview.profilesAdded, 2);
        expect(preview.profilesReplaced, 1);
        expect(preview.routinesAdded, 3);
        expect(preview.permissionsReplaced, 2);
        expect(preview.addedProfileNames, ['Main', 'OBS']);
        expect(preview.replacedProfileNames, ['Gaming']);

        final catalog = LocalBackupCatalogModel.fromJson({
          'settings': {
            'cadence': 'weekly',
            'keepLatest': 5,
            'runOnStartup': true,
          },
          'snapshots': [
            {
              'id': 'snap-1',
              'kind': 'scheduled',
              'createdAtUtc': '2026-10-18T10:00:00Z',
              'sizeBytes': 512,
              'profileCount': 2,
              'routineCount': 1,
              'permissionCount': 1,
              'isPinned': true,
            },
          ],
          'latestSafetySnapshotId': 'snap-safety',
        });
        expect(catalog.settings.cadence, 'weekly');
        expect(catalog.settings.keepLatest, 5);
        expect(catalog.settings.runOnStartup, isTrue);
        expect(catalog.snapshots, hasLength(1));
        expect(catalog.snapshots.first.isPinned, isTrue);
        expect(catalog.latestSafetySnapshotId, 'snap-safety');
      },
    );
  });

  group('EncryptedBackupSheet: Prévia Dry-Run, Rollback e Aba Locais', () {
    testWidgets(
      'mostra prévia dry-run antes de restaurar e oferece rollback de 1 clique após restaurar',
      (tester) async {
        final fakeClient = FakeLocalBackupClient();

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(body: EncryptedBackupSheet(client: fakeClient)),
          ),
        );

        await tester.tap(find.text(tr('Restaurar')));
        await tester.pumpAndSettle();

        final validJson = jsonEncode({
          'formatVersion': 2,
          'app': 'Command',
          'version': '1.0.0',
          'createdAtUtc': '2026-10-18T16:00:00Z',
          'saltBase64': 'c2FsdA==',
          'nonceBase64': 'bm9uY2U=',
          'tagBase64': 'dGFn',
          'ciphertextBase64': 'Y2lwaGVy',
          'plaintextSha256': 'a1b2c3d4e5f6',
        });

        final advancedToggle = find.byKey(
          const Key('restore_advanced_json_disclosure'),
        );
        await tester.ensureVisible(advancedToggle);
        await tester.tap(advancedToggle);
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('input_restore_envelope_json')),
          validJson,
        );
        await tester.enterText(
          find.byKey(const Key('input_restore_passphrase')),
          'senha123',
        );

        final restoreBtn = find.byKey(
          const Key('btn_execute_encrypted_restore'),
        );
        await tester.ensureVisible(restoreBtn);
        await tester.tap(restoreBtn);
        await tester.pumpAndSettle();

        // Diálogo de prévia dry-run deve aparecer antes da restauração
        expect(
          find.byKey(const Key('backup_restore_preview_dialog')),
          findsOneWidget,
        );
        expect(fakeClient.encryptedRestoreCalled, isFalse);

        await tester.tap(
          find.byKey(const Key('btn_confirm_encrypted_restore_preview')),
        );
        await tester.pumpAndSettle();

        expect(fakeClient.encryptedRestoreCalled, isTrue);

        // Botão de rollback 1-clique aparece no cartão de resumo
        final rollbackBtn = find.byKey(
          const Key('btn_rollback_encrypted_restore'),
        );
        expect(rollbackBtn, findsOneWidget);

        await tester.ensureVisible(rollbackBtn);
        await tester.tap(rollbackBtn);
        await tester.pumpAndSettle();

        expect(fakeClient.lastRollbackSnapshotId, 'safety-enc-1');
      },
    );

    testWidgets(
      'aba Locais permite atualizar agenda/retenção, criar backup local, restaurar com prévia e reverter',
      (tester) async {
        final fakeClient = FakeLocalBackupClient();

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(body: EncryptedBackupSheet(client: fakeClient)),
          ),
        );

        await tester.tap(find.text(tr('Locais')));
        await tester.pumpAndSettle();

        // Carregou snapshots e banner de ponto de segurança
        expect(
          find.byKey(const Key('btn_rollback_latest_safety')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('btn_restore_snapshot_snap-scheduled-1')),
          findsOneWidget,
        );

        // Atualizar agenda e retenção
        await tester.tap(find.byKey(const Key('btn_keep_latest_inc')));
        await tester.pump();
        await tester.tap(find.byKey(const Key('switch_backup_on_startup')));
        await tester.pump();

        final saveBtn = find.byKey(const Key('btn_save_local_backup_settings'));
        await tester.ensureVisible(saveBtn);
        await tester.tap(saveBtn);
        await tester.pumpAndSettle();

        expect(fakeClient.lastSavedSettings, isNotNull);
        expect(fakeClient.lastSavedSettings!.keepLatest, 11);
        expect(fakeClient.lastSavedSettings!.runOnStartup, isTrue);

        // Criar backup local agora
        final triggerBtn = find.byKey(const Key('btn_trigger_local_backup'));
        await tester.ensureVisible(triggerBtn);
        await tester.tap(triggerBtn);
        await tester.pumpAndSettle();
        expect(fakeClient.triggerLocalBackupCalled, isTrue);

        // Restaurar snapshot com prévia dry-run
        final restoreSnapBtn = find.byKey(
          const Key('btn_restore_snapshot_snap-scheduled-1'),
        );
        await tester.ensureVisible(restoreSnapBtn);
        await tester.tap(restoreSnapBtn);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('backup_restore_preview_dialog')),
          findsOneWidget,
        );
        expect(fakeClient.lastRestoredLocalSnapshotId, isNull);

        await tester.tap(
          find.byKey(const Key('btn_confirm_local_snapshot_restore')),
        );
        await tester.pumpAndSettle();
        expect(fakeClient.lastRestoredLocalSnapshotId, 'snap-scheduled-1');

        // Rollback pelo banner de segurança (agora exige confirmação explícita)
        final rollbackBannerBtn = find.byKey(
          const Key('btn_rollback_latest_safety'),
        );
        await tester.ensureVisible(rollbackBannerBtn);
        await tester.tap(rollbackBannerBtn);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('btn_confirm_rollback_safety')),
          findsOneWidget,
        );
        expect(fakeClient.lastRollbackSnapshotId, isNull);
        await tester.tap(find.byKey(const Key('btn_confirm_rollback_safety')));
        await tester.pumpAndSettle();
        expect(fakeClient.lastRollbackSnapshotId, 'snap-safety-1');
      },
    );

    testWidgets(
      'LocalBackupsTab exige confirmação antes de excluir ou reverter e exibe erro com Tentar novamente quando carga inicial falha',
      (tester) async {
        final failingClient = FakeLocalBackupClient()..failCatalogLoad = true;

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(),
            home: Scaffold(body: LocalBackupsTab(client: failingClient)),
          ),
        );
        await tester.pumpAndSettle();

        // Erro de carga inicial exibido via SectionStateView (sem formulário vazio)
        expect(
          find.byKey(const Key('local_backups_load_error')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('btn_trigger_local_backup')), findsNothing);

        // Retry recupera e carrega catálogo
        failingClient.failCatalogLoad = false;
        await tester.tap(find.text(tr('Tentar novamente')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('local_backups_load_error')), findsNothing);
        expect(
          find.byKey(const Key('btn_trigger_local_backup')),
          findsOneWidget,
        );

        // Cancelar exclusão não chama deleteLocalBackup
        final deleteBtn = find.byIcon(Icons.delete_outline).first;
        await tester.scrollUntilVisible(
          deleteBtn,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(deleteBtn);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('btn_cancel_delete_snapshot')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const Key('btn_cancel_delete_snapshot')));
        await tester.pumpAndSettle();
        expect(failingClient.deletedIds, isEmpty);

        // Cancelar rollback não chama rollback
        final rollbackBtn = find.byKey(const Key('btn_rollback_latest_safety'));
        await tester.ensureVisible(rollbackBtn);
        await tester.tap(rollbackBtn);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('btn_confirm_rollback_safety')),
          findsOneWidget,
        );
        await tester.tap(find.text(tr('Cancelar')));
        await tester.pumpAndSettle();
        expect(failingClient.lastRollbackSnapshotId, isNull);
      },
    );
  });

  group('runBackupImportFlow: Prévia Dry-Run e Rollback', () {
    testWidgets(
      'mostra prévia de perfis no diálogo de confirmação e permite desfazer via SnackBar',
      (tester) async {
        final fakeClient = FakeLocalBackupClient();
        GetIt.I.registerSingleton<CommandClient>(fakeClient);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => FilledButton(
                  onPressed: () {
                    runBackupImportFlow(
                      context,
                      pickFile: () async => [1, 2, 3, 4],
                    );
                  },
                  child: const Text('Start Import'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Start Import'));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('backup_import_preview_summary')),
          findsOneWidget,
        );
        expect(fakeClient.importDetailedCalled, isFalse);

        await tester.tap(find.text(tr('Importar')));
        await tester.pumpAndSettle();

        expect(fakeClient.importDetailedCalled, isTrue);

        // SnackBar deve oferecer ação Reverter que dispara rollback
        final undoFinder = find.text(tr('Reverter'));
        expect(undoFinder, findsOneWidget);
        await tester.tap(undoFinder);
        await tester.pumpAndSettle();

        expect(fakeClient.lastRollbackSnapshotId, 'safety-zip-1');
      },
    );
  });
}
