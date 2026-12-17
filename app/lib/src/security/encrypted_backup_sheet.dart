import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:command/core/core.dart';
import '../home/friendly_pc_error.dart';

/// Modal BottomSheet para Exportação e Restauração de Backups Criptografados (Onda P1).
class EncryptedBackupSheet extends StatefulWidget {
  final CommandClient client;

  const EncryptedBackupSheet({super.key, required this.client});

  static Future<void> show(BuildContext context, CommandClient client) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => EncryptedBackupSheet(client: client),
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
  String? _exportJsonResult;
  String? _exportError;
  String? _restoreStatus;
  String? _restoreError;

  @override
  void dispose() {
    _exportPassphraseCtrl.dispose();
    _restoreEnvelopeCtrl.dispose();
    _restorePassphraseCtrl.dispose();
    super.dispose();
  }

  Future<void> _handleExport() async {
    final passphrase = _exportPassphraseCtrl.text.trim();
    if (passphrase.length < 6) {
      setState(() {
        _exportError = tr('A senha mestra deve conter ao menos 6 caracteres.');
        _exportJsonResult = null;
      });
      return;
    }

    setState(() {
      _isProcessing = true;
      _exportError = null;
      _exportJsonResult = null;
    });

    try {
      final envelope = await widget.client.exportEncryptedBackup(passphrase);
      final jsonStr = const JsonEncoder.withIndent(
        '  ',
      ).convert(envelope.toJson());
      if (mounted) {
        setState(() {
          _exportJsonResult = jsonStr;
          _isProcessing = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _exportError = tr('Erro ao exportar backup: {e}', {'e': friendlyPcError(e)});
          _isProcessing = false;
        });
      }
    }
  }

  Future<void> _handleRestore() async {
    final rawJson = _restoreEnvelopeCtrl.text.trim();
    final passphrase = _restorePassphraseCtrl.text.trim();

    if (rawJson.isEmpty) {
      setState(() {
        _restoreError = tr('Insira o JSON do envelope criptografado.');
        _restoreStatus = null;
      });
      return;
    }

    if (passphrase.isEmpty) {
      setState(() {
        _restoreError = tr('Digite a senha do backup.');
        _restoreStatus = null;
      });
      return;
    }

    setState(() {
      _isProcessing = true;
      _restoreError = null;
      _restoreStatus = null;
    });

    try {
      final Map<String, dynamic> parsed =
          jsonDecode(rawJson) as Map<String, dynamic>;
      final envelope = EncryptedBackupEnvelopeModel.fromJson(parsed);

      final result = await widget.client.restoreEncryptedBackup(
        envelope,
        passphrase,
      );
      if (mounted) {
        setState(() {
          _isProcessing = false;
          if (result.success) {
            _restoreStatus =
                tr('Restauração concluída com sucesso!\n• Rotinas restauradas: {restoredRoutinesCount}\n• Permissões restauradas: {restoredPermissionsCount}', {'restoredRoutinesCount': result.restoredRoutinesCount, 'restoredPermissionsCount': result.restoredPermissionsCount});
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
          _restoreError = tr('Formato inválido ou erro de decodificação: {e}', {'e': friendlyPcError(e)});
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = CommandColors.of(context);
    final primary = theme.colorScheme.primary;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final tabLabelStyle = theme.textTheme.titleMedium;

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.88,
      ),
      margin: EdgeInsets.only(bottom: bottomInset),
      decoration: BoxDecoration(
        color: colors.shell,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(
          top: BorderSide(color: colors.border, width: 1.5),
          left: BorderSide(color: colors.border, width: 1.5),
          right: BorderSide(color: colors.border, width: 1.5),
        ),
      ),
      child: DefaultTabController(
        length: 2,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 12),
            Center(
              child: Container(
                width: 48,
                height: 5,
                decoration: BoxDecoration(
                  color: colors.muted.withValues(alpha: 0.4),
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: primary.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      Icons.lock_outline,
                      color: primary,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      tr('Backup Criptografado (AES-256)'),
                      style: TextStyle(
                        color: colors.foreground,
                        fontWeight: FontWeight.bold,
                        fontSize: 17,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            TabBar(
              indicatorColor: primary,
              indicatorWeight: 3,
              labelColor: primary,
              unselectedLabelColor: colors.muted,
              labelStyle: tabLabelStyle?.copyWith(fontWeight: FontWeight.w600),
              unselectedLabelStyle: tabLabelStyle,
              labelPadding: const EdgeInsets.symmetric(horizontal: 8),
              tabs: [
                Tab(
                  height: 88,
                  icon: const Icon(Icons.security, size: 24),
                  text: tr('Exportar Backup'),
                ),
                Tab(
                  height: 88,
                  icon: const Icon(Icons.verified_user_outlined, size: 24),
                  text: tr('Restaurar Backup'),
                ),
              ],
            ),
            Flexible(
              child: TabBarView(
                children: [
                  _buildExportTab(theme, colors),
                  _buildRestoreTab(theme, colors),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildExportTab(ThemeData theme, CommandColors colors) {
    final primary = theme.colorScheme.primary;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            tr('Proteja rotinas, configurações e perfis com AES-256-GCM. A chave é derivada da senha por PBKDF2/Argon2.'),
            style: TextStyle(color: colors.muted, fontSize: 13, height: 1.4),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _exportPassphraseCtrl,
            obscureText: true,
            style: TextStyle(color: colors.foreground),
            decoration: InputDecoration(
              labelText: tr('Senha Mestra (mínimo 6 caracteres)'),
              labelStyle: TextStyle(color: colors.muted),
              filled: true,
              fillColor: colors.surface,
              prefixIcon: Icon(Icons.lock_outline, color: primary),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: colors.border),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: primary, width: 2),
              ),
            ),
          ),
          if (_exportError != null) ...[
            const SizedBox(height: 10),
            Text(
              _exportError!,
              style: TextStyle(color: colors.danger, fontSize: 12),
            ),
          ],
          const SizedBox(height: 16),
          ElevatedButton.icon(
            key: const Key('btn_generate_encrypted_backup'),
            style: ElevatedButton.styleFrom(
              backgroundColor: primary,
              foregroundColor: theme.colorScheme.onPrimary,
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            onPressed: _isProcessing ? null : _handleExport,
            icon: _isProcessing
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.shield_outlined),
            label: Text(
              _isProcessing
                  ? tr('Gerando Cifra...')
                  : tr('Gerar Envelope Criptografado'),
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
          if (_exportJsonResult != null) ...[
            const SizedBox(height: 20),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  tr('Envelope Gerado (JSON):'),
                  style: TextStyle(
                    color: colors.foreground,
                    fontWeight: FontWeight.bold,
                    fontSize: 13,
                  ),
                ),
                TextButton.icon(
                  key: const Key('btn_copy_backup_json'),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: _exportJsonResult!));
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          tr('Envelope copiado para a área de transferência!'),
                        ),
                        duration: const Duration(seconds: 2),
                      ),
                    );
                  },
                  icon: Icon(Icons.copy, size: 16, color: primary),
                  label: Text(
                    tr('Copiar JSON'),
                    style: TextStyle(color: primary, fontSize: 12),
                  ),
                ),
              ],
            ),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: colors.surface,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: colors.border),
              ),
              child: Text(
                _exportJsonResult!,
                style: TextStyle(
                  color: colors.muted,
                  fontFamily: 'monospace',
                  fontSize: 11,
                ),
                maxLines: 8,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildRestoreTab(ThemeData theme, CommandColors colors) {
    final primary = theme.colorScheme.primary;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            tr('Cole o envelope criptografado abaixo e digite a mesma senha utilizada no momento da exportação.'),
            style: TextStyle(color: colors.muted, fontSize: 13, height: 1.4),
          ),
          const SizedBox(height: 16),
          TextField(
            key: const Key('input_restore_envelope_json'),
            controller: _restoreEnvelopeCtrl,
            maxLines: 4,
            style: TextStyle(
              color: colors.foreground,
              fontFamily: 'monospace',
              fontSize: 12,
            ),
            decoration: InputDecoration(
              labelText: tr('JSON do Envelope Criptografado'),
              labelStyle: TextStyle(color: colors.muted),
              alignLabelWithHint: true,
              filled: true,
              fillColor: colors.surface,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: colors.border),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: primary, width: 2),
              ),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('input_restore_passphrase'),
            controller: _restorePassphraseCtrl,
            obscureText: true,
            style: TextStyle(color: colors.foreground),
            decoration: InputDecoration(
              labelText: tr('Senha Mestra de Descriptografia'),
              labelStyle: TextStyle(color: colors.muted),
              filled: true,
              fillColor: colors.surface,
              prefixIcon: Icon(Icons.lock_outline, color: primary),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: colors.border),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: primary, width: 2),
              ),
            ),
          ),
          if (_restoreError != null) ...[
            const SizedBox(height: 10),
            Text(
              _restoreError!,
              style: TextStyle(color: colors.danger, fontSize: 12),
            ),
          ],
          if (_restoreStatus != null) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: colors.successContainer,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: colors.success),
              ),
              child: Text(
                _restoreStatus!,
                style: TextStyle(color: colors.success, fontSize: 13),
              ),
            ),
          ],
          const SizedBox(height: 16),
          ElevatedButton.icon(
            key: const Key('btn_execute_encrypted_restore'),
            style: ElevatedButton.styleFrom(
              backgroundColor: primary,
              foregroundColor: theme.colorScheme.onPrimary,
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            onPressed: _isProcessing ? null : _handleRestore,
            icon: _isProcessing
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.verified_user_outlined),
            label: Text(
              _isProcessing
                  ? tr('Validando Integridade...')
                  : tr('Restaurar Dados Seguros'),
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
  }
}
