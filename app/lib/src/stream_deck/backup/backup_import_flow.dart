import 'package:command/core/core.dart';
import 'package:command/src/stream_deck/backup/backup_file.dart';
import 'package:material_ui/material_ui.dart';

/// Executa o fluxo completo de importação de backup (.command, .droiddeck, .zip)
/// ou perfil Elgato (.streamDeckProfile), incluindo o aviso de ações privilegiadas
/// no celular com opção de importar apenas os botões seguros e o resumo final.
Future<BackupImportResult?> runBackupImportFlow(
  BuildContext context, {
  Future<List<int>?> Function()? pickFile,
  VoidCallback? onImported,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final client = Injector.get<CommandClient>();

  List<int>? bytes;
  try {
    bytes = await (pickFile ?? pickBackupFile)();
  } on FormatException catch (e) {
    if (context.mounted) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
    return null;
  } catch (e) {
    if (context.mounted) {
      messenger.showSnackBar(SnackBar(content: Text(_errorText(e))));
    }
    return null;
  }

  if (bytes == null || !context.mounted) return null;

  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(tr('Importar perfil ou backup?')),
      content: Text(
        tr(
          'Aceita backups do Command (.command), DroidDeck (.droiddeck) e perfis Elgato (.streamDeckProfile). '
          'Um perfil que já existe aqui com o mesmo ID é substituído pela versão do arquivo.',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: Text(tr('Cancelar')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(tr('Importar')),
        ),
      ],
    ),
  );
  if (ok != true || !context.mounted) return null;

  BackupImportResult result;
  try {
    result = await runWithBlockingProgress(
      context,
      message: tr('Importando backup para o PC...'),
      icon: Icons.upload_file_rounded,
      action: () => client.importBackupDetailed(bytes!),
    );
  } on PrivilegedImportBlockedException catch (blocked) {
    if (!context.mounted) return null;
    if (!blocked.canStripPrivileged) {
      messenger.showSnackBar(SnackBar(content: Text(blocked.message)));
      return null;
    }
    final stripSafe = await showPrivilegedBackupWarningDialog(
      context,
      privilegedCount: blocked.privilegedCount,
      safeButtonCount: blocked.safeButtonCount,
      privilegedButtons: blocked.privilegedButtons,
    );
    if (stripSafe != true || !context.mounted) return null;
    try {
      result = await runWithBlockingProgress(
        context,
        message: tr('Importando botões seguros para o PC...'),
        icon: Icons.upload_file_rounded,
        action: () => client.importBackupDetailed(bytes!, stripPrivileged: true),
      );
    } catch (e) {
      if (context.mounted) {
        messenger.showSnackBar(SnackBar(content: Text(_errorText(e))));
      }
      return null;
    }
  } catch (e) {
    if (context.mounted) {
      messenger.showSnackBar(SnackBar(content: Text(_errorText(e))));
    }
    return null;
  }

  onImported?.call();

  if (!context.mounted) return result;

  if (result.skippedActions.isNotEmpty ||
      result.strippedPrivileged > 0 ||
      result.format == 'elgato') {
    await _showImportReportDialog(context, result);
  } else {
    final msg = result.imported == 1
        ? tr('1 perfil importado.')
        : tr('{n} perfis importados.', {'n': result.imported});
    messenger.showSnackBar(SnackBar(content: Text(msg)));
  }

  return result;
}

/// Exibe o diálogo de aviso quando um backup contém ações privilegiadas
/// que só podem ser importadas pelo configurador no PC.
Future<bool?> showPrivilegedBackupWarningDialog(
  BuildContext context, {
  required int privilegedCount,
  required int safeButtonCount,
  required List<String> privilegedButtons,
  Key? confirmButtonKey,
}) {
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
                  {'priv': privilegedCount},
                ),
              ),
              const SizedBox(height: 10),
              Text(
                tr(
                  'Você pode importar apenas os {safe} botão(ões) seguros agora e completar o restante no PC.',
                  {'safe': safeButtonCount},
                ),
                style: TextStyle(color: muted),
              ),
              if (privilegedButtons.isNotEmpty) ...[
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
                    for (final label in privilegedButtons.take(8))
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
          key: confirmButtonKey,
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(tr('Importar só os seguros')),
        ),
      ],
    ),
  );
}

Future<void> _showImportReportDialog(
  BuildContext context,
  BackupImportResult result,
) {
  final muted = Theme.of(context).colorScheme.onSurfaceVariant;
  return showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(tr('Resumo da importação')),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                tr('Perfis importados: {n}', {'n': result.imported}),
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 4),
              Text(tr('Botões convertidos: {n}', {'n': result.convertedButtons})),
              if (result.strippedPrivileged > 0) ...[
                const SizedBox(height: 4),
                Text(
                  tr('Botões privilegiados ignorados (use o PC para importar): {n}', {
                    'n': result.strippedPrivileged,
                  }),
                  style: TextStyle(color: muted),
                ),
              ],
              if (result.skippedActions.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  tr('Ações ignoradas ou não suportadas ({n}):', {
                    'n': result.skippedActions.length,
                  }),
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 6),
                for (final item in result.skippedActions.take(12))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(
                      '• ${item.buttonLabel.isNotEmpty ? item.buttonLabel : item.profileName}: ${item.actionType}',
                      style: TextStyle(fontSize: 12, color: muted),
                    ),
                  ),
                if (result.skippedActions.length > 12)
                  Text(
                    tr('… e mais {n}.', {'n': result.skippedActions.length - 12}),
                    style: TextStyle(fontSize: 12, color: muted),
                  ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(ctx),
          child: Text(tr('Fechar')),
        ),
      ],
    ),
  );
}

String _errorText(Object e) {
  if (e is DioException) {
    final data = e.response?.data;
    if (data is Map && data['error'] is String) {
      return data['error'] as String;
    }
    if (e.response == null) return tr('O PC não respondeu.');
  }
  return tr('Não deu certo: {error}', {'error': e});
}
