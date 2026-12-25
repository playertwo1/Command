import 'package:command/core/core.dart';
import 'package:command/src/stream_deck/backup/backup_file.dart';
import 'package:command/src/stream_deck/backup/backup_import_flow.dart';
import 'package:material_ui/material_ui.dart';

/// Exporta arquivos .command e importa também backups de versões anteriores.
class BackupButtons extends StatefulWidget {
  /// Chamado depois de importar, para a tela recarregar os perfis.
  final VoidCallback? onImported;

  /// Aparência compacta (barra lateral do configurador) ou em lista (configurações).
  final bool dense;

  /// Seletor de arquivo opcional (útil em testes de widget).
  final Future<List<int>?> Function()? pickFile;

  /// Salvamento de arquivo opcional (útil em testes de widget).
  final Future<void> Function(List<int> bytes, String name)? saveFile;

  const BackupButtons({
    super.key,
    this.onImported,
    this.dense = false,
    this.pickFile,
    this.saveFile,
  });

  @override
  State<BackupButtons> createState() => _BackupButtonsState();
}

enum _BackupBusyAction { export, import }

class _BackupButtonsState extends State<BackupButtons> {
  _BackupBusyAction? _busyAction;

  bool get _busy => _busyAction != null;

  CommandClient get _client => Injector.get<CommandClient>();

  Future<void> _run(
    _BackupBusyAction action,
    Future<String> Function() job,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busyAction = action);
    try {
      final message = await job();
      if (message.isNotEmpty) {
        messenger.showSnackBar(SnackBar(content: Text(message)));
      }
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(_errorText(e))));
    } finally {
      if (mounted) setState(() => _busyAction = null);
    }
  }

  static String _errorText(Object e) {
    if (e is DioException) {
      final data = e.response?.data;
      if (data is Map && data['error'] is String) {
        return data['error'] as String;
      }
      if (e.response == null) return tr('O PC não respondeu.');
    }
    return tr('Não deu certo: {error}', {'error': e});
  }

  Future<String> _export() async {
    final bytes = await _client.exportBackup();
    final now = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    final fileName =
        'Command-${now.year}-${two(now.month)}-${two(now.day)}.command';
    final saver = widget.saveFile ?? saveBackupFile;
    await saver(bytes, fileName);
    return tr('Backup salvo: {file}', {'file': fileName});
  }

  Future<String> _import() async {
    await runBackupImportFlow(
      context,
      pickFile: widget.pickFile,
      onImported: widget.onImported,
    );
    return '';
  }

  Widget _busySpinner({double size = 20}) => ExcludeSemantics(
    child: SizedBox(
      width: size,
      height: size,
      child: const CircularProgressIndicator(strokeWidth: 2),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    if (widget.dense) {
      Widget button(
        IconData icon,
        String label,
        _BackupBusyAction action,
        VoidCallback onTap,
      ) {
        final active = _busyAction == action;
        return Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 4),
          child: TextButton.icon(
            onPressed: _busy ? null : onTap,
            icon: active ? _busySpinner(size: 16) : Icon(icon, size: 18),
            label: Text(label),
            style: TextButton.styleFrom(
              alignment: Alignment.centerLeft,
              minimumSize: const Size(double.infinity, 38),
              foregroundColor: muted,
            ),
          ),
        );
      }

      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          button(
            Icons.download,
            tr('Exportar backup'),
            _BackupBusyAction.export,
            () => _run(_BackupBusyAction.export, _export),
          ),
          if (canPickBackup)
            button(
              Icons.upload,
              tr('Importar backup'),
              _BackupBusyAction.import,
              () => _run(_BackupBusyAction.import, _import),
            ),
        ],
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.save_alt),
          title: Text(tr('Exportar backup do deck')),
          subtitle: Text(
            tr(
              'Salva todos os perfis num arquivo .command. Backups antigos também podem ser importados no configurador do PC.',
            ),
          ),
          trailing: _busyAction == _BackupBusyAction.export
              ? _busySpinner()
              : null,
          onTap: _busy ? null : () => _run(_BackupBusyAction.export, _export),
        ),
        if (canPickBackup)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.upload_file),
            title: Text(tr('Importar backup')),
            trailing: _busyAction == _BackupBusyAction.import
                ? _busySpinner()
                : null,
            onTap: _busy ? null : () => _run(_BackupBusyAction.import, _import),
          ),
      ],
    );
  }
}
