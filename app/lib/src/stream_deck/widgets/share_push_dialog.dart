import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';

/// Formulário no configurador web para enviar um link http/https ou um arquivo local do PC
/// diretamente para o celular pareado via SignalR.
class SharePushDialog extends StatefulWidget {
  final CommandClient? client;

  const SharePushDialog({super.key, this.client});

  static Future<void> show(BuildContext context, {CommandClient? client}) =>
      showDialog<void>(
        context: context,
        builder: (_) => SharePushDialog(client: client),
      );

  @override
  State<SharePushDialog> createState() => _SharePushDialogState();
}

enum _SharePushMode { url, file }

class _SharePushDialogState extends State<SharePushDialog> {
  _SharePushMode _mode = _SharePushMode.url;
  final TextEditingController _urlController = TextEditingController();
  final TextEditingController _filePathController = TextEditingController();
  final TextEditingController _deviceIdController = TextEditingController();

  bool _submitting = false;
  String? _errorMessage;
  String? _successMessage;

  CommandClient get _client => widget.client ?? Injector.get<CommandClient>();

  @override
  void dispose() {
    _urlController.dispose();
    _filePathController.dispose();
    _deviceIdController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting) return;

    final deviceId = _deviceIdController.text.trim();
    final isUrl = _mode == _SharePushMode.url;

    if (isUrl) {
      final rawUrl = _urlController.text.trim();
      final uri = Uri.tryParse(rawUrl);
      final validScheme = uri != null &&
          uri.hasScheme &&
          uri.host.isNotEmpty &&
          (uri.scheme.toLowerCase() == 'http' ||
              uri.scheme.toLowerCase() == 'https');
      if (!validScheme) {
        setState(() {
          _errorMessage = tr('Informe uma URL válida iniciada com http:// ou https://.');
          _successMessage = null;
        });
        return;
      }
    } else {
      if (_filePathController.text.trim().isEmpty) {
        setState(() {
          _errorMessage = tr('Informe o caminho completo de um arquivo neste PC.');
          _successMessage = null;
        });
        return;
      }
    }

    setState(() {
      _submitting = true;
      _errorMessage = null;
      _successMessage = null;
    });

    try {
      final payload = await _client.pushShareToPhone(
        kind: isUrl ? 'url' : 'file',
        url: isUrl ? _urlController.text.trim() : null,
        filePath: isUrl ? null : _filePathController.text.trim(),
        deviceId: deviceId.isEmpty ? null : deviceId,
      );
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _successMessage = payload.isFile
            ? tr('Arquivo "{name}" enviado para o celular (válido por 10 min).', {
                'name': payload.fileName ?? '',
              })
            : tr('Link enviado para o celular.');
      });
    } catch (error) {
      if (!mounted) return;
      String message = tr('Não foi possível enviar para o celular.');
      if (error is DioException) {
        final data = error.response?.data;
        if (error.response?.statusCode == 403) {
          message = tr('O envio para o celular só pode ser iniciado localmente neste PC.');
        } else if (data is Map && data['message'] is String) {
          message = data['message'] as String;
        }
      }
      setState(() {
        _submitting = false;
        _errorMessage = message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final status = StatusTheme.of(context);

    return AlertDialog(
      title: Row(
        children: [
          const Icon(Icons.send_to_mobile, size: 22),
          const SizedBox(width: 8),
          Text(tr('Enviar para o celular')),
        ],
      ),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SegmentedButton<_SharePushMode>(
              segments: [
                ButtonSegment<_SharePushMode>(
                  value: _SharePushMode.url,
                  icon: const Icon(Icons.link, size: 18),
                  label: Text(tr('Link (URL)')),
                ),
                ButtonSegment<_SharePushMode>(
                  value: _SharePushMode.file,
                  icon: const Icon(Icons.insert_drive_file_outlined, size: 18),
                  label: Text(tr('Arquivo local')),
                ),
              ],
              selected: {_mode},
              onSelectionChanged: (selection) {
                setState(() {
                  _mode = selection.first;
                  _errorMessage = null;
                  _successMessage = null;
                });
              },
            ),
            const SizedBox(height: 16),
            if (_mode == _SharePushMode.url)
              TextField(
                key: const ValueKey('share-push-url-input'),
                controller: _urlController,
                decoration: InputDecoration(
                  labelText: tr('Endereço (http ou https)'),
                  hintText: 'https://example.com',
                  border: const OutlineInputBorder(),
                ),
                onSubmitted: (_) => _submit(),
              )
            else
              TextField(
                key: const ValueKey('share-push-file-input'),
                controller: _filePathController,
                decoration: InputDecoration(
                  labelText: tr('Caminho local do arquivo no PC'),
                  hintText: r'C:\Users\...\documento.pdf',
                  helperText: tr('Validado com SHA-256 e token temporário de 10 minutos.'),
                  border: const OutlineInputBorder(),
                ),
                onSubmitted: (_) => _submit(),
              ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('share-push-device-input'),
              controller: _deviceIdController,
              decoration: InputDecoration(
                labelText: tr('ID do dispositivo (opcional)'),
                hintText: tr('Deixe vazio para todos os celulares conectados'),
                border: const OutlineInputBorder(),
              ),
            ),
            if (_errorMessage != null) ...[
              const SizedBox(height: 12),
              Text(
                _errorMessage!,
                style: TextStyle(color: status.error, fontSize: 13),
              ),
            ],
            if (_successMessage != null) ...[
              const SizedBox(height: 12),
              Text(
                _successMessage!,
                style: TextStyle(color: status.success, fontSize: 13),
              ),
            ],
            const SizedBox(height: 8),
            Text(
              tr('Requer o navegador aberto localmente neste PC (loopback).'),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _submitting ? null : () => Navigator.of(context).pop(),
          child: Text(tr('Fechar')),
        ),
        FilledButton.icon(
          key: const ValueKey('share-push-submit-button'),
          onPressed: _submitting ? null : _submit,
          icon: _submitting
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.send, size: 18),
          label: Text(tr('Enviar agora')),
        ),
      ],
    );
  }
}
