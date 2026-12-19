import 'dart:convert';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:command/core/core.dart';
import 'package:command/src/stream_deck/backup/backup_file.dart';
import '../home/friendly_pc_error.dart';

typedef SaveEncryptedBackupFile = Future<void> Function(
  List<int> bytes,
  String name, {
  String mimeType,
});

typedef PickEncryptedBackupFile = Future<List<int>?> Function();

/// Modal BottomSheet para Exportação e Restauração de Backups Criptografados (Onda P1).
class EncryptedBackupSheet extends StatefulWidget {
  final CommandClient client;
  final SaveEncryptedBackupFile? saveFile;
  final PickEncryptedBackupFile? pickFile;

  const EncryptedBackupSheet({
    super.key,
    required this.client,
    this.saveFile,
    this.pickFile,
  });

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
  static const Color sheetBg = Color(0xFF161424);
  static const Color surfaceBg = Color(0xFF1E1B2E);
  static const Color borderColor = Color(0xFF2E2A4A);

  Color _accentOn(BuildContext context, Color bg) => ensureMinContrast(
        StatusTheme.of(context).accent,
        bg,
        minRatio: kWcagMinNormalTextContrast,
      );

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
        _exportError = tr('A senha do backup deve ter pelo menos 6 caracteres.');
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
          _exportError =
              tr('Erro ao exportar backup: {e}', {'e': friendlyPcError(e)});
          _isProcessing = false;
        });
      }
      return;
    }

    try {
      final bytes = utf8.encode(jsonStr);
      final saver = widget.saveFile ?? saveBackupFile;
      await saver(
        bytes,
        _backupFileName(),
        mimeType: 'application/json',
      );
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
          _exportError =
              tr('Erro ao salvar arquivo de backup: {e}', {'e': e.toString()});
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
      await saver(
        bytes,
        _backupFileName(),
        mimeType: 'application/json',
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(tr('Arquivo de backup pronto para salvar ou compartilhar.')),
            duration: const Duration(seconds: 2),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _exportError = tr('Erro ao salvar arquivo de backup: {e}', {'e': e.toString()});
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
          _restoreError = tr('O arquivo selecionado não é um backup criptografado válido.');
          _loadedFileSummary = null;
        });
        return;
      }

      final envelope = EncryptedBackupEnvelopeModel.fromJson(parsed);
      final sizeKb = (bytes.length / 1024).toStringAsFixed(1);
      setState(() {
        _restoreEnvelopeCtrl.text = text;
        _loadedFileSummary = tr(
          'Arquivo carregado (formato v{v} · {kb} KB)',
          {'v': envelope.formatVersion, 'kb': sizeKb},
        );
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
          _restoreError = tr('Não foi possível ler o arquivo de backup: {e}', {'e': e.toString()});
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
    });

    try {
      final Map<String, dynamic> parsed =
          jsonDecode(rawJson) as Map<String, dynamic>;
      final envelope = EncryptedBackupEnvelopeModel.fromJson(parsed);

      var result = await widget.client.restoreEncryptedBackup(
        envelope,
        passphrase,
      );

      if (!result.success &&
          result.errorCode == 'PRIVILEGED_ACTIONS_BLOCKED' &&
          result.canStripPrivileged &&
          mounted) {
        setState(() => _isProcessing = false);
        final stripSafe = await _showPrivilegedWarningDialog(result);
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
          _restoreError = tr('Formato inválido ou erro de decodificação: {e}', {'e': friendlyPcError(e)});
        });
      }
    }
  }

  Future<bool?> _showPrivilegedWarningDialog(
    EncryptedBackupRestoreResultModel blocked,
  ) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Botões que exigem o PC')),
        content: SizedBox(
          width: 440,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tr(
                    'Este arquivo tem {priv} botão(ões) que abrem programas, atalhos avançados ou requisições HTTP. '
                    'Por segurança, esses botões só podem ser importados pelo configurador no PC (http://localhost:4787).',
                    {'priv': blocked.privilegedCount},
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  tr(
                    'Você pode importar apenas os {safe} botão(ões) seguros agora e completar o restante no PC.',
                    {'safe': blocked.safeButtonCount},
                  ),
                  style: TextStyle(color: muted),
                ),
                if (blocked.privilegedButtons.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text(
                    tr('Botões bloqueados:'),
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final label in blocked.privilegedButtons.take(8))
                        Chip(
                          label: Text(label),
                          visualDensity: VisualDensity.compact,
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr('Cancelar')),
          ),
          FilledButton(
            key: const Key('btn_confirm_strip_privileged_restore'),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr('Importar só os seguros')),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final tabLabelStyle = Theme.of(context).textTheme.titleMedium;

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.88,
      ),
      margin: EdgeInsets.only(bottom: bottomInset),
      decoration: const BoxDecoration(
        color: sheetBg,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(
          top: BorderSide(color: borderColor, width: 1.5),
          left: BorderSide(color: borderColor, width: 1.5),
          right: BorderSide(color: borderColor, width: 1.5),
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
                  color: Colors.white24,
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
                      color: _accentOn(context, sheetBg).withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      Icons.lock_outline,
                      color: _accentOn(context, sheetBg),
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      tr('Backup Protegido por Senha'),
                      style: const TextStyle(
                        color: Colors.white,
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
              indicatorColor: _accentOn(context, sheetBg),
              indicatorWeight: 3,
              labelColor: _accentOn(context, sheetBg),
              unselectedLabelColor: Colors.white60,
              labelStyle: tabLabelStyle?.copyWith(fontWeight: FontWeight.w600),
              unselectedLabelStyle: tabLabelStyle,
              labelPadding: const EdgeInsets.symmetric(horizontal: 8),
              tabs: [
                Tab(text: tr('Exportar')),
                Tab(text: tr('Restaurar')),
              ],
            ),
            Flexible(
              child: TabBarView(
                children: [_buildExportTab(), _buildRestoreTab()],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildExportTab() {
    final accent = _accentOn(context, surfaceBg);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            tr(
              'Salve seus perfis, ícones, rotinas e permissões em um arquivo protegido por senha.',
            ),
            style: const TextStyle(
              color: Colors.white70,
              fontSize: 13.5,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            key: const Key('input_export_passphrase'),
            controller: _exportPassphraseCtrl,
            obscureText: _obscureExportPassword,
            style: const TextStyle(color: Colors.white),
            decoration: InputDecoration(
              labelText: tr('Senha do backup (mínimo 6 caracteres)'),
              labelStyle: const TextStyle(color: Colors.white70, fontSize: 13.5),
              filled: true,
              fillColor: surfaceBg,
              prefixIcon: Icon(Icons.lock_outline, color: accent),
              suffixIcon: AccessibleIconButton(
                icon: Icon(
                  _obscureExportPassword
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined,
                  color: Colors.white70,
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
                borderSide: const BorderSide(color: borderColor),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: accent, width: 2),
              ),
            ),
          ),
          if (_exportError != null) ...[
            const SizedBox(height: 10),
            Text(
              _exportError!,
              style: const TextStyle(color: Colors.redAccent, fontSize: 12),
            ),
          ],
          const SizedBox(height: 16),
          ElevatedButton.icon(
            key: const Key('btn_generate_encrypted_backup'),
            style: ElevatedButton.styleFrom(
              backgroundColor: accent,
              foregroundColor: bestForegroundColor(accent),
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
            iconColor: Colors.white70,
            collapsedIconColor: Colors.white60,
            shape: const Border(),
            collapsedShape: const Border(),
            title: Text(
              tr('Opções avançadas (texto JSON)'),
              style: const TextStyle(
                color: Colors.white70,
                fontSize: 13,
              ),
            ),
            children: [
              if (_exportJsonResult == null)
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    tr(
                      'Salve o backup primeiro para visualizar ou copiar o texto JSON.',
                    ),
                    style: const TextStyle(
                      color: Colors.white54,
                      fontSize: 12,
                    ),
                  ),
                )
              else ...[
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      tr('Texto do backup (JSON):'),
                      style: const TextStyle(
                        color: Colors.white,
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
                              tr('Texto JSON copiado para a área de transferência.'),
                            ),
                            duration: const Duration(seconds: 2),
                          ),
                        );
                      },
                      icon: Icon(Icons.copy, size: 16, color: accent),
                      label: Text(
                        tr('Copiar JSON'),
                        style: TextStyle(color: accent, fontSize: 12),
                      ),
                    ),
                  ],
                ),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: surfaceBg,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: borderColor),
                  ),
                  child: Text(
                    _exportJsonResult!,
                    style: const TextStyle(
                      color: Colors.white70,
                      fontFamily: 'monospace',
                      fontSize: 11,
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
                      backgroundColor: surfaceBg,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      side: BorderSide(color: accent),
                    ),
                    onPressed: _isSharingFile ? null : _handleShareFile,
                    icon: _isSharingFile
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Icon(Icons.ios_share, color: accent),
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
            style: const TextStyle(
              color: Colors.white54,
              fontSize: 11.5,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRestoreTab() {
    final accent = _accentOn(context, surfaceBg);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            tr(
              'Selecione um arquivo de backup e informe a senha para restaurar seus perfis e rotinas.',
            ),
            style: const TextStyle(
              color: Colors.white70,
              fontSize: 13.5,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 14),
          if (canPickBackup) ...[
            OutlinedButton.icon(
              key: const Key('btn_pick_encrypted_backup_file'),
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.white,
                backgroundColor: surfaceBg,
                side: BorderSide(color: accent),
                padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              onPressed: _isProcessing ? null : _handlePickFile,
              icon: Icon(Icons.folder_open, color: accent),
              label: Text(
                tr('Selecionar Arquivo de Backup'),
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
            if (_loadedFileSummary != null) ...[
              const SizedBox(height: 8),
              Container(
                key: const Key('loaded_backup_file_badge'),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: accent.withValues(alpha: 0.5)),
                ),
                child: Row(
                  children: [
                    Icon(Icons.description_outlined, color: accent, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _loadedFileSummary!,
                        style: const TextStyle(color: Colors.white, fontSize: 12),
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
            style: const TextStyle(color: Colors.white),
            decoration: InputDecoration(
              labelText: tr('Senha do backup'),
              labelStyle: const TextStyle(color: Colors.white70),
              filled: true,
              fillColor: surfaceBg,
              prefixIcon: Icon(Icons.lock_outline, color: accent),
              suffixIcon: AccessibleIconButton(
                icon: Icon(
                  _obscureRestorePassword
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined,
                  color: Colors.white70,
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
                borderSide: const BorderSide(color: borderColor),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: accent, width: 2),
              ),
            ),
          ),
          if (_restoreError != null) ...[
            const SizedBox(height: 10),
            Text(
              _restoreError!,
              style: const TextStyle(color: Colors.redAccent, fontSize: 12),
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
              backgroundColor: accent,
              foregroundColor: bestForegroundColor(accent),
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
            iconColor: Colors.white70,
            collapsedIconColor: Colors.white60,
            shape: const Border(),
            collapsedShape: const Border(),
            title: Text(
              tr('Opções avançadas (colar texto JSON)'),
              style: const TextStyle(
                color: Colors.white70,
                fontSize: 13,
              ),
            ),
            children: [
              TextField(
                key: const Key('input_restore_envelope_json'),
                controller: _restoreEnvelopeCtrl,
                maxLines: 3,
                style: const TextStyle(
                  color: Colors.white,
                  fontFamily: 'monospace',
                  fontSize: 12,
                ),
                decoration: InputDecoration(
                  labelText: tr('Texto do backup (JSON)'),
                  labelStyle: const TextStyle(color: Colors.white70),
                  alignLabelWithHint: true,
                  filled: true,
                  fillColor: surfaceBg,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: const BorderSide(color: borderColor),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: accent, width: 2),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            tr('Protegido pelo Guardião de PIN'),
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.white54,
              fontSize: 11.5,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRestoreSummaryCard(EncryptedBackupRestoreResultModel result) {
    return Container(
      key: const Key('encrypted_restore_summary_card'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.green.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.greenAccent.withValues(alpha: 0.7)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.check_circle_outline, color: Colors.greenAccent, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  tr('Restauração concluída com sucesso!'),
                  style: const TextStyle(
                    color: Colors.greenAccent,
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
            tr('Perfis restaurados: {count}', {'count': result.restoredProfilesCount}),
          ),
          const SizedBox(height: 6),
          _buildSummaryRow(
            Icons.auto_fix_high_outlined,
            tr('Rotinas restauradas: {count}', {'count': result.restoredRoutinesCount}),
          ),
          const SizedBox(height: 6),
          _buildSummaryRow(
            Icons.admin_panel_settings_outlined,
            tr('Permissões restauradas: {count}', {'count': result.restoredPermissionsCount}),
          ),
          if (result.strippedPrivilegedCount > 0 || result.skippedActions.isNotEmpty) ...[
            const Divider(height: 18, color: Colors.white24),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.warning_amber_rounded, color: Colors.amberAccent, size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    tr(
                      'Botões privilegiados removidos (use o PC para restaurar): {n}',
                      {'n': result.strippedPrivilegedCount},
                    ),
                    style: const TextStyle(
                      color: Colors.amberAccent,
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
                    style: const TextStyle(color: Colors.white70, fontSize: 11),
                  ),
                ),
              if (result.skippedActions.length > 8)
                Padding(
                  padding: const EdgeInsets.only(left: 26),
                  child: Text(
                    tr('… e mais {n}.', {'n': result.skippedActions.length - 8}),
                    style: const TextStyle(color: Colors.white60, fontSize: 11),
                  ),
                ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _buildSummaryRow(IconData icon, String label) {
    return Row(
      children: [
        Icon(icon, color: Colors.greenAccent, size: 16),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            label,
            style: const TextStyle(color: Colors.white, fontSize: 12.5),
          ),
        ),
      ],
    );
  }
}
