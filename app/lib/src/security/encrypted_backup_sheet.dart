import 'dart:convert';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:command/core/core.dart';
import 'package:command/src/stream_deck/backup/backup_file.dart';
import 'package:command/src/stream_deck/backup/backup_import_flow.dart';
import 'package:command/src/stream_deck/backup/backup_restore_preview_dialog.dart';
import '../home/friendly_pc_error.dart';
import 'local_backups_tab.dart';

typedef SaveEncryptedBackupFile =
    Future<void> Function(List<int> bytes, String name, {String mimeType});

typedef PickEncryptedBackupFile = Future<List<int>?> Function();

/// Modal BottomSheet para Exportação e Restauração de Backups Criptografados (Onda P1).
class EncryptedBackupSheet extends StatefulWidget {
  final CommandClient client;
  final SaveEncryptedBackupFile? saveFile;
  final PickEncryptedBackupFile? pickFile;
  final int initialTabIndex;

  const EncryptedBackupSheet({
    super.key,
    required this.client,
    this.saveFile,
    this.pickFile,
    this.initialTabIndex = 0,
  });

  static Future<void> show(
    BuildContext context,
    CommandClient client, {
    int initialTabIndex = 0,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => EncryptedBackupSheet(
        client: client,
        initialTabIndex: initialTabIndex,
      ),
    );
  }

  @override
  State<EncryptedBackupSheet> createState() => _EncryptedBackupSheetState();
}

class _EncryptedBackupSheetState extends State<EncryptedBackupSheet> {
  final TextEditingController _exportPassphraseCtrl = TextEditingController();
  final TextEditingController _restoreEnvelopeCtrl = TextEditingController();
  final TextEditingController _restorePassphraseCtrl = TextEditingController();

  bool _isProcessing = false;
  bool _isSharingFile = false;
  bool _obscureExportPassword = true;
  bool _obscureRestorePassword = true;
  String? _exportJsonResult;
  String? _exportError;
  String? _loadedFileSummary;
  EncryptedBackupRestoreResultModel? _restoreResult;
  String? _restoreError;
  bool _isRollingBack = false;
  String? _rollbackSuccessMessage;

  @override
  void dispose() {
    _exportPassphraseCtrl.dispose();
    _restoreEnvelopeCtrl.dispose();
    _restorePassphraseCtrl.dispose();
    super.dispose();
  }

  String _backupFileName() {
    final now = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    return 'Command-Backup-${now.year}-${two(now.month)}-${two(now.day)}.command.json';
  }

  Future<void> _handleExport() async {
    final passphrase = _exportPassphraseCtrl.text.trim();
    if (passphrase.length < 6) {
      setState(() {
        _exportError = tr(
          'A senha do backup deve ter pelo menos 6 caracteres.',
        );
        _exportJsonResult = null;
      });
      return;
    }

    setState(() {
      _isProcessing = true;
      _exportError = null;
      _exportJsonResult = null;
    });

    String? jsonStr;
    try {
      final envelope = await widget.client.exportEncryptedBackup(passphrase);
      jsonStr = const JsonEncoder.withIndent('  ').convert(envelope.toJson());
      if (!mounted) return;
      setState(() {
        _exportJsonResult = jsonStr;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _exportError = tr('Erro ao exportar backup: {e}', {
            'e': friendlyPcError(e),
          });
          _isProcessing = false;
        });
      }
      return;
    }

    try {
      final bytes = utf8.encode(jsonStr);
      final saver = widget.saveFile ?? saveBackupFile;
      await saver(bytes, _backupFileName(), mimeType: 'application/json');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              tr('Arquivo de backup pronto para salvar ou compartilhar.'),
            ),
            duration: const Duration(seconds: 2),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _exportError = tr('Erro ao salvar arquivo de backup: {e}', {
            'e': e.toString(),
          });
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _isProcessing = false;
        });
      }
    }
  }

  Future<void> _handleShareFile() async {
    final jsonStr = _exportJsonResult;
    if (jsonStr == null || _isSharingFile) return;

    setState(() {
      _isSharingFile = true;
      _exportError = null;
    });

    try {
      final bytes = utf8.encode(jsonStr);
      final saver = widget.saveFile ?? saveBackupFile;
      await saver(bytes, _backupFileName(), mimeType: 'application/json');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              tr('Arquivo de backup pronto para salvar ou compartilhar.'),
            ),
            duration: const Duration(seconds: 2),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _exportError = tr('Erro ao salvar arquivo de backup: {e}', {
            'e': e.toString(),
          });
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _isSharingFile = false;
        });
      }
    }
  }

  Future<void> _handlePickFile() async {
    setState(() {
      _restoreError = null;
      _restoreResult = null;
    });

    try {
      final picker = widget.pickFile ?? pickBackupFile;
      final bytes = await picker();
      if (bytes == null || !mounted) return;

      if (bytes.length > maxBackupFileBytes) {
        setState(() {
          _restoreError = tr('Arquivo grande demais (máximo 50 MB).');
          _loadedFileSummary = null;
        });
        return;
      }

      final text = utf8.decode(bytes);
      final parsed = jsonDecode(text);
      if (parsed is! Map<String, dynamic>) {
        setState(() {
          _restoreError = tr(
            'O arquivo selecionado não é um backup criptografado válido.',
          );
          _loadedFileSummary = null;
        });
        return;
      }

      final envelope = EncryptedBackupEnvelopeModel.fromJson(parsed);
      final sizeKb = (bytes.length / 1024).toStringAsFixed(1);
      setState(() {
        _restoreEnvelopeCtrl.text = text;
        _loadedFileSummary = tr('Arquivo carregado (formato v{v} · {kb} KB)', {
          'v': envelope.formatVersion,
          'kb': sizeKb,
        });
        _restoreError = null;
      });
    } on FormatException catch (e) {
      if (mounted) {
        setState(() {
          _restoreError = e.message;
          _loadedFileSummary = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _restoreError = tr('Não foi possível ler o arquivo de backup: {e}', {
            'e': e.toString(),
          });
          _loadedFileSummary = null;
        });
      }
    }
  }

  Future<void> _handleRestore() async {
    final rawJson = _restoreEnvelopeCtrl.text.trim();
    final passphrase = _restorePassphraseCtrl.text.trim();

    if (rawJson.isEmpty) {
      setState(() {
        _restoreError = tr(
          'Selecione um arquivo de backup ou cole o texto JSON nas opções avançadas.',
        );
        _restoreResult = null;
      });
      return;
    }

    if (passphrase.isEmpty) {
      setState(() {
        _restoreError = tr('Digite a senha do backup.');
        _restoreResult = null;
      });
      return;
    }

    setState(() {
      _isProcessing = true;
      _restoreError = null;
      _restoreResult = null;
      _rollbackSuccessMessage = null;
    });

    try {
      final Map<String, dynamic> parsed =
          jsonDecode(rawJson) as Map<String, dynamic>;
      final envelope = EncryptedBackupEnvelopeModel.fromJson(parsed);

      BackupRestorePreviewModel? preview;
      try {
        final candidate = await widget.client.previewEncryptedBackupRestore(
          envelope,
          passphrase,
        );
        if (!candidate.success) {
          if (mounted) {
            setState(() {
              _isProcessing = false;
              _restoreError =
                  candidate.errorMessage ??
                  tr('Falha na restauração do backup.');
            });
          }
          return;
        }
        preview = candidate;
      } on DioException {
        // Bridge antiga ou cliente fake sem endpoint de prévia: segue diretamente.
      }

      if (preview != null && mounted) {
        setState(() => _isProcessing = false);
        final confirmed = await showBackupRestorePreviewDialog(
          context,
          preview: preview,
          title: tr('Confirmar restauração?'),
          confirmButtonKey: const Key('btn_confirm_encrypted_restore_preview'),
        );
        if (confirmed != true || !mounted) {
          return;
        }
        setState(() => _isProcessing = true);
      }

      var result = await widget.client.restoreEncryptedBackup(
        envelope,
        passphrase,
      );

      if (!result.success &&
          result.errorCode == 'PRIVILEGED_ACTIONS_BLOCKED' &&
          result.canStripPrivileged &&
          mounted) {
        setState(() => _isProcessing = false);
        final stripSafe = await showPrivilegedBackupWarningDialog(
          context,
          privilegedCount: result.privilegedCount,
          safeButtonCount: result.safeButtonCount,
          privilegedButtons: result.privilegedButtons,
          confirmButtonKey: const Key('btn_confirm_strip_privileged_restore'),
        );
        if (stripSafe != true || !mounted) {
          setState(() {
            _restoreError = result.errorMessage ?? tr('Restauração cancelada.');
          });
          return;
        }
        setState(() => _isProcessing = true);
        result = await widget.client.restoreEncryptedBackup(
          envelope,
          passphrase,
          stripPrivileged: true,
        );
      }

      if (mounted) {
        setState(() {
          _isProcessing = false;
          if (result.success) {
            _restoreResult = result;
          } else {
            _restoreError =
                result.errorMessage ?? tr('Falha na restauração do backup.');
          }
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isProcessing = false;
          _restoreError = tr('Formato inválido ou erro de decodificação: {e}', {
            'e': friendlyPcError(e),
          });
        });
      }
    }
  }

  Future<void> _handleRollback(String safetySnapshotId) async {
    setState(() {
      _isRollingBack = true;
      _restoreError = null;
      _rollbackSuccessMessage = null;
    });
    try {
      var result = await widget.client.rollbackLocalBackup(
        snapshotId: safetySnapshotId,
      );
      if (!result.success &&
          result.errorCode == 'PRIVILEGED_ACTIONS_BLOCKED' &&
          result.canStripPrivileged &&
          mounted) {
        setState(() => _isRollingBack = false);
        final stripSafe = await showPrivilegedBackupWarningDialog(
          context,
          privilegedCount: result.privilegedCount,
          safeButtonCount: result.safeButtonCount,
          privilegedButtons: result.privilegedButtons,
        );
        if (stripSafe != true || !mounted) return;
        setState(() => _isRollingBack = true);
        result = await widget.client.rollbackLocalBackup(
          snapshotId: safetySnapshotId,
          stripPrivileged: true,
        );
      }

      if (!mounted) return;
      setState(() {
        _isRollingBack = false;
        if (result.success) {
          _rollbackSuccessMessage = tr(
            'Configuração revertida para o ponto de segurança.',
          );
        } else {
          _restoreError =
              result.errorMessage ??
              tr('Falha ao reverter para o ponto de segurança.');
        }
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _isRollingBack = false;
          _restoreError = friendlyPcError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final cmd = CommandTheme.of(context);
    final tabLabelStyle = theme.textTheme.titleMedium;

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.88,
      ),
      margin: EdgeInsets.only(bottom: bottomInset),
      decoration: BoxDecoration(
        color: cmd.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(
          top: BorderSide(color: cmd.border, width: 1.5),
          left: BorderSide(color: cmd.border, width: 1.5),
          right: BorderSide(color: cmd.border, width: 1.5),
        ),
      ),
      child: DefaultTabController(
        length: 3,
        initialIndex: widget.initialTabIndex.clamp(0, 2),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 12),
            Center(
              child: Container(
                width: 48,
                height: 5,
                decoration: BoxDecoration(
                  color: cmd.border,
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: AccessibleSectionHeader.sheet(
                title: tr('Backup Protegido por Senha'),
                headingLevel: 2,
                leadingSpacing: 12,
                leading: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: scheme.primary.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    Icons.lock_outline,
                    color: scheme.primary,
                    size: 22,
                  ),
                ),
                titleStyle: TextStyle(
                  color: scheme.onSurface,
                  fontWeight: FontWeight.bold,
                  fontSize: 17,
                ),
              ),
            ),
            const SizedBox(height: 12),
            TabBar(
              indicatorColor: scheme.primary,
              indicatorWeight: 3,
              labelColor: scheme.primary,
              unselectedLabelColor: cmd.muted,
              labelStyle: tabLabelStyle?.copyWith(fontWeight: FontWeight.w600),
              unselectedLabelStyle: tabLabelStyle,
              labelPadding: const EdgeInsets.symmetric(horizontal: 8),
              tabs: [
                Tab(text: tr('Exportar')),
                Tab(text: tr('Restaurar')),
                Tab(text: tr('Locais')),
              ],
            ),
            Flexible(
              child: TabBarView(
                children: [
                  _buildExportTab(),
                  _buildRestoreTab(),
                  LocalBackupsTab(client: widget.client),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildExportTab() {
    final scheme = Theme.of(context).colorScheme;
    final cmd = CommandTheme.of(context);

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            tr(
              'Salve seus perfis, ícones, rotinas e permissões em um arquivo protegido por senha.',
            ),
            style: TextStyle(color: cmd.muted, fontSize: 13.5, height: 1.4),
          ),
          const SizedBox(height: 16),
          TextField(
            key: const Key('input_export_passphrase'),
            controller: _exportPassphraseCtrl,
            obscureText: _obscureExportPassword,
            style: TextStyle(color: scheme.onSurface),
            decoration: InputDecoration(
              labelText: tr('Senha do backup (mínimo 6 caracteres)'),
              labelStyle: TextStyle(color: cmd.muted, fontSize: 13.5),
              filled: true,
              fillColor: cmd.elevated,
              prefixIcon: Icon(Icons.lock_outline, color: scheme.primary),
              suffixIcon: AccessibleIconButton(
                icon: Icon(
                  _obscureExportPassword
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined,
                  color: cmd.muted,
                ),
                tooltip: _obscureExportPassword
                    ? tr('Mostrar senha')
                    : tr('Ocultar senha'),
                onPressed: () {
                  setState(() {
                    _obscureExportPassword = !_obscureExportPassword;
                  });
                },
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: cmd.border),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: cmd.border),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: scheme.primary, width: 2),
              ),
            ),
          ),
          if (_exportError != null) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                Icon(Icons.error_outline, color: cmd.danger, size: 16),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    _exportError!,
                    style: TextStyle(color: cmd.danger, fontSize: 12),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 16),
          ElevatedButton.icon(
            key: const Key('btn_generate_encrypted_backup'),
            style: ElevatedButton.styleFrom(
              backgroundColor: scheme.primary,
              foregroundColor: scheme.onPrimary,
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            onPressed: _isProcessing ? null : _handleExport,
            icon: _isProcessing
                ? const ExcludeSemantics(
                    child: SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                : const Icon(Icons.verified_user_outlined),
            label: Text(
              _isProcessing
                  ? tr('Preparando backup...')
                  : tr('Salvar Backup Protegido'),
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
          const SizedBox(height: 12),
          ExpansionTile(
            key: const Key('export_advanced_json_disclosure'),
            initiallyExpanded: false,
            tilePadding: EdgeInsets.zero,
            childrenPadding: const EdgeInsets.only(top: 8, bottom: 4),
            iconColor: cmd.muted,
            collapsedIconColor: cmd.muted,
            shape: const Border(),
            collapsedShape: const Border(),
            title: Text(
              tr('Opções avançadas (texto JSON)'),
              style: TextStyle(color: cmd.muted, fontSize: 13),
            ),
            children: [
              if (_exportJsonResult == null)
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    tr(
                      'Salve o backup primeiro para visualizar ou copiar o texto JSON.',
                    ),
                    style: TextStyle(color: cmd.muted, fontSize: 12),
                  ),
                )
              else ...[
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      tr('Texto do backup (JSON):'),
                      style: TextStyle(
                        color: scheme.onSurface,
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                      ),
                    ),
                    TextButton.icon(
                      key: const Key('btn_copy_backup_json'),
                      onPressed: () async {
                        await Clipboard.setData(
                          ClipboardData(text: _exportJsonResult!),
                        );
                        if (!mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              tr(
                                'Texto JSON copiado para a área de transferência.',
                              ),
                            ),
                            duration: const Duration(seconds: 2),
                          ),
                        );
                      },
                      icon: Icon(Icons.copy, size: 16, color: scheme.primary),
                      label: Text(
                        tr('Copiar JSON'),
                        style: TextStyle(color: scheme.primary, fontSize: 12),
                      ),
                    ),
                  ],
                ),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: cmd.elevated,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: cmd.border),
                  ),
                  child: Text(
                    _exportJsonResult!,
                    style: cmd.telemetryStyle.copyWith(
                      color: scheme.onSurface,
                      fontSize: 12,
                    ),
                    maxLines: 6,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    key: const Key('btn_share_backup_file'),
                    style: OutlinedButton.styleFrom(
                      backgroundColor: cmd.elevated,
                      foregroundColor: scheme.onSurface,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      side: BorderSide(color: scheme.primary),
                    ),
                    onPressed: _isSharingFile ? null : _handleShareFile,
                    icon: _isSharingFile
                        ? const ExcludeSemantics(
                            child: SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                          )
                        : Icon(Icons.ios_share, color: scheme.primary),
                    label: Text(
                      tr('Salvar / Compartilhar Arquivo'),
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 12),
          Text(
            tr('Protegido pelo Guardião de PIN'),
            textAlign: TextAlign.center,
            style: TextStyle(color: cmd.muted, fontSize: 12),
          ),
        ],
      ),
    );
  }

  Widget _buildRestoreTab() {
    final scheme = Theme.of(context).colorScheme;
    final cmd = CommandTheme.of(context);

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            tr(
              'Selecione um arquivo de backup e informe a senha para restaurar seus perfis e rotinas.',
            ),
            style: TextStyle(color: cmd.muted, fontSize: 13.5, height: 1.4),
          ),
          const SizedBox(height: 14),
          if (canPickBackup) ...[
            OutlinedButton.icon(
              key: const Key('btn_pick_encrypted_backup_file'),
              style: OutlinedButton.styleFrom(
                foregroundColor: scheme.onSurface,
                backgroundColor: cmd.elevated,
                side: BorderSide(color: scheme.primary),
                padding: const EdgeInsets.symmetric(
                  vertical: 14,
                  horizontal: 16,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              onPressed: _isProcessing ? null : _handlePickFile,
              icon: Icon(Icons.folder_open, color: scheme.primary),
              label: Text(
                tr('Selecionar Arquivo de Backup'),
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
            if (_loadedFileSummary != null) ...[
              const SizedBox(height: 8),
              Container(
                key: const Key('loaded_backup_file_badge'),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: scheme.primary.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: scheme.primary.withValues(alpha: 0.5),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.description_outlined,
                      color: scheme.primary,
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _loadedFileSummary!,
                        style: TextStyle(color: scheme.onSurface, fontSize: 12),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 12),
          ],
          TextField(
            key: const Key('input_restore_passphrase'),
            controller: _restorePassphraseCtrl,
            obscureText: _obscureRestorePassword,
            style: TextStyle(color: scheme.onSurface),
            decoration: InputDecoration(
              labelText: tr('Senha do backup'),
              labelStyle: TextStyle(color: cmd.muted),
              filled: true,
              fillColor: cmd.elevated,
              prefixIcon: Icon(Icons.lock_outline, color: scheme.primary),
              suffixIcon: AccessibleIconButton(
                icon: Icon(
                  _obscureRestorePassword
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined,
                  color: cmd.muted,
                ),
                tooltip: _obscureRestorePassword
                    ? tr('Mostrar senha')
                    : tr('Ocultar senha'),
                onPressed: () {
                  setState(() {
                    _obscureRestorePassword = !_obscureRestorePassword;
                  });
                },
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: cmd.border),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: cmd.border),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: scheme.primary, width: 2),
              ),
            ),
          ),
          if (_restoreError != null) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                Icon(Icons.error_outline, color: cmd.danger, size: 16),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    _restoreError!,
                    style: TextStyle(color: cmd.danger, fontSize: 12),
                  ),
                ),
              ],
            ),
          ],
          if (_restoreResult != null && _restoreResult!.success) ...[
            const SizedBox(height: 12),
            _buildRestoreSummaryCard(_restoreResult!),
          ],
          const SizedBox(height: 16),
          ElevatedButton.icon(
            key: const Key('btn_execute_encrypted_restore'),
            style: ElevatedButton.styleFrom(
              backgroundColor: scheme.primary,
              foregroundColor: scheme.onPrimary,
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            onPressed: _isProcessing ? null : _handleRestore,
            icon: _isProcessing
                ? const ExcludeSemantics(
                    child: SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                : const Icon(Icons.verified_user_outlined),
            label: Text(
              _isProcessing
                  ? tr('Restaurando backup...')
                  : tr('Restaurar Backup Protegido'),
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
          const SizedBox(height: 12),
          ExpansionTile(
            key: const Key('restore_advanced_json_disclosure'),
            initiallyExpanded: false,
            tilePadding: EdgeInsets.zero,
            childrenPadding: const EdgeInsets.only(top: 8, bottom: 4),
            iconColor: cmd.muted,
            collapsedIconColor: cmd.muted,
            shape: const Border(),
            collapsedShape: const Border(),
            title: Text(
              tr('Opções avançadas (colar texto JSON)'),
              style: TextStyle(color: cmd.muted, fontSize: 13),
            ),
            children: [
              TextField(
                key: const Key('input_restore_envelope_json'),
                controller: _restoreEnvelopeCtrl,
                maxLines: 3,
                style: cmd.telemetryStyle.copyWith(
                  color: scheme.onSurface,
                  fontSize: 12,
                ),
                decoration: InputDecoration(
                  labelText: tr('Texto do backup (JSON)'),
                  labelStyle: TextStyle(color: cmd.muted),
                  alignLabelWithHint: true,
                  filled: true,
                  fillColor: cmd.elevated,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: cmd.border),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: cmd.border),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: scheme.primary, width: 2),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            tr('Protegido pelo Guardião de PIN'),
            textAlign: TextAlign.center,
            style: TextStyle(color: cmd.muted, fontSize: 12),
          ),
        ],
      ),
    );
  }

  Widget _buildRestoreSummaryCard(EncryptedBackupRestoreResultModel result) {
    final cmd = CommandTheme.of(context);
    return Container(
      key: const Key('encrypted_restore_summary_card'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: cmd.success.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cmd.success.withValues(alpha: 0.7)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.check_circle_outline, color: cmd.success, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  tr('Restauração concluída com sucesso!'),
                  style: TextStyle(
                    color: cmd.success,
                    fontWeight: FontWeight.bold,
                    fontSize: 13,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _buildSummaryRow(
            Icons.dashboard_customize_outlined,
            tr('Perfis restaurados: {count}', {
              'count': result.restoredProfilesCount,
            }),
          ),
          const SizedBox(height: 6),
          _buildSummaryRow(
            Icons.auto_fix_high_outlined,
            tr('Rotinas restauradas: {count}', {
              'count': result.restoredRoutinesCount,
            }),
          ),
          const SizedBox(height: 6),
          _buildSummaryRow(
            Icons.admin_panel_settings_outlined,
            tr('Permissões restauradas: {count}', {
              'count': result.restoredPermissionsCount,
            }),
          ),
          if (result.strippedPrivilegedCount > 0 ||
              result.skippedActions.isNotEmpty) ...[
            Divider(height: 18, color: cmd.border),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.warning_amber_rounded, color: cmd.warning, size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    tr(
                      'Botões privilegiados removidos (use o PC para restaurar): {n}',
                      {'n': result.strippedPrivilegedCount},
                    ),
                    style: TextStyle(
                      color: cmd.warning,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            if (result.skippedActions.isNotEmpty) ...[
              const SizedBox(height: 6),
              for (final item in result.skippedActions.take(8))
                Padding(
                  padding: const EdgeInsets.only(left: 26, bottom: 2),
                  child: Text(
                    '• ${item.buttonLabel.isNotEmpty ? item.buttonLabel : item.profileName}: ${item.actionType}',
                    style: TextStyle(color: cmd.muted, fontSize: 12),
                  ),
                ),
              if (result.skippedActions.length > 8)
                Padding(
                  padding: const EdgeInsets.only(left: 26),
                  child: Text(
                    tr('… e mais {n}.', {
                      'n': result.skippedActions.length - 8,
                    }),
                    style: TextStyle(color: cmd.muted, fontSize: 12),
                  ),
                ),
            ],
          ],
          if (result.safetySnapshotId != null) ...[
            Divider(height: 18, color: cmd.border),
            if (_rollbackSuccessMessage != null)
              Text(
                _rollbackSuccessMessage!,
                key: const Key('encrypted_rollback_success_text'),
                style: TextStyle(
                  color: cmd.success,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              )
            else
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  key: const Key('btn_rollback_encrypted_restore'),
                  onPressed: _isRollingBack
                      ? null
                      : () => _handleRollback(result.safetySnapshotId!),
                  icon: _isRollingBack
                      ? const ExcludeSemantics(
                          child: SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        )
                      : const Icon(Icons.undo_rounded, size: 18),
                  label: Text(tr('Reverter restauração')),
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _buildSummaryRow(IconData icon, String label) {
    final scheme = Theme.of(context).colorScheme;
    final cmd = CommandTheme.of(context);
    return Row(
      children: [
        Icon(icon, color: cmd.success, size: 16),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            label,
            style: TextStyle(color: scheme.onSurface, fontSize: 12.5),
          ),
        ),
      ],
    );
  }
}
