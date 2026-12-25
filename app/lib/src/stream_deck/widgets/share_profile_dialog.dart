import 'dart:convert';

import 'package:command/core/core.dart';
import 'package:command/src/config/qr_scan_page.dart';
import 'package:command/src/stream_deck/stream_deck_controller.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb, visibleForTesting;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Dialog que gera e exibe o código compacto (`CMD1:...`) e QR code de um perfil.
class ShareProfileDialog extends StatefulWidget {
  final StreamDeckController controller;
  final DeckProfile profile;

  const ShareProfileDialog({
    super.key,
    required this.controller,
    required this.profile,
  });

  static Future<void> show(
    BuildContext context, {
    required StreamDeckController controller,
    required DeckProfile profile,
  }) => showDialog<void>(
    context: context,
    builder: (_) =>
        ShareProfileDialog(controller: controller, profile: profile),
  );

  @override
  State<ShareProfileDialog> createState() => _ShareProfileDialogState();
}

class _ShareProfileDialogState extends State<ShareProfileDialog> {
  SharedProfileCode? _encoded;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (mounted && !_loading) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    final result = await widget.controller.encodeSharedProfile(
      widget.profile.id,
    );
    if (!mounted) return;
    setState(() {
      _loading = false;
      _encoded = result;
      _error = result == null
          ? (widget.controller.actionFailure.value ??
                tr('Não foi possível gerar o código de compartilhamento.'))
          : null;
    });
  }

  Uint8List? _tryDecodeQr(String? rawBase64) {
    if (rawBase64 == null || rawBase64.isEmpty) return null;
    try {
      return base64Decode(rawBase64);
    } catch (_) {
      return null;
    }
  }

  Future<void> _copyCode() async {
    final code = _encoded?.code;
    if (code == null || code.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: code));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(tr('Código copiado para a área de transferência.')),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final qrBytes = _tryDecodeQr(_encoded?.qrPngBase64);
    final qrOmittedForSize =
        _encoded != null &&
        (_encoded!.qrPngBase64 == null || _encoded!.qrPngBase64!.isEmpty);

    return AlertDialog(
      title: Text(tr('Compartilhar perfil')),
      content: SizedBox(
        width: 360,
        child: _loading
            ? AccessibleStatusRegion(
                announcement: tr('Carregando...'),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 24),
                  child: Center(
                    child: CircularProgressIndicator(
                      semanticsLabel: tr('Carregando...'),
                    ),
                  ),
                ),
              )
            : _error != null
            ? AccessibleStatusRegion(
                announcement: _error!,
                assertiveness: Assertiveness.assertive,
                child: Text(_error!, style: TextStyle(color: scheme.error)),
              )
            : SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      widget.profile.name,
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 8),
                    if (qrBytes != null) ...[
                      Center(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: AccessibleImage.memory(
                            qrBytes,
                            semanticLabel: tr('QR code do perfil'),
                            width: 200,
                            height: 200,
                            fit: BoxFit.contain,
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                    ] else if (qrOmittedForSize) ...[
                      Container(
                        key: const ValueKey('share_qr_size_notice'),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: scheme.surfaceContainerHighest.withValues(
                            alpha: 0.6,
                          ),
                          border: Border.all(color: scheme.outlineVariant),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              Icons.info_outline,
                              size: 18,
                              color: scheme.onSurfaceVariant,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                tr(
                                  'Este perfil é grande demais para gerar um QR code. Você ainda pode compartilhá-lo copiando o código de texto abaixo.',
                                ),
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(color: scheme.onSurfaceVariant),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (_encoded!.strippedSecrets)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(
                          tr(
                            'Segredos e credenciais foram removidos automaticamente.',
                          ),
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: scheme.onSurfaceVariant),
                        ),
                      ),
                    SelectableText(
                      _encoded!.code,
                      maxLines: 4,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        fontFamily: 'JetBrains Mono',
                      ),
                    ),
                  ],
                ),
              ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(tr('Fechar')),
        ),
        if (_error != null)
          FilledButton.icon(
            key: const ValueKey('share_retry_button'),
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh, size: 18),
            label: Text(tr('Tentar novamente')),
          ),
        if (_encoded != null)
          FilledButton.icon(
            onPressed: _copyCode,
            icon: const Icon(Icons.copy, size: 18),
            label: Text(tr('Copiar código')),
          ),
      ],
    );
  }
}

/// Dialog para colar ou escanear (no celular), pré-visualizar e importar um código de perfil compartilhado (`CMD1:...`).
class ImportSharedProfileDialog extends StatefulWidget {
  final StreamDeckController controller;

  @visibleForTesting
  final bool? canScanQr;

  /// Optional test hook overriding the mobile QR scan flow.
  @visibleForTesting
  final Future<String?> Function()? onScanQr;

  const ImportSharedProfileDialog({
    super.key,
    required this.controller,
    this.canScanQr,
    this.onScanQr,
  });

  static Future<DeckProfile?> show(
    BuildContext context, {
    required StreamDeckController controller,
    Future<String?> Function()? onScanQr,
  }) => showDialog<DeckProfile?>(
    context: context,
    builder: (_) =>
        ImportSharedProfileDialog(controller: controller, onScanQr: onScanQr),
  );

  @override
  State<ImportSharedProfileDialog> createState() =>
      _ImportSharedProfileDialogState();
}

class _ImportSharedProfileDialogState extends State<ImportSharedProfileDialog> {
  final _codeController = TextEditingController();
  final _nameController = TextEditingController();
  SharedProfilePreview? _preview;
  String? _error;
  bool _busy = false;

  bool get _supportsQrScan =>
      widget.canScanQr ??
      (widget.onScanQr != null ||
          (!kIsWeb &&
              (defaultTargetPlatform == TargetPlatform.android ||
                  defaultTargetPlatform == TargetPlatform.iOS)));

  @override
  void dispose() {
    _codeController.dispose();
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _scanQrCode() async {
    if (_busy) return;
    final String? scanned;
    if (widget.onScanQr != null) {
      scanned = await widget.onScanQr!();
    } else {
      scanned = await Navigator.of(context).push<String>(
        MaterialPageRoute(
          builder: (_) => const QrScanPage(
            acceptPrefixes: ['CMD1:'],
            showPinFallback: false,
            title: 'Escanear QR do perfil',
            hint: 'Aponte a câmera para o QR code do perfil compartilhado',
          ),
        ),
      );
    }
    if (!mounted || scanned == null || scanned.trim().isEmpty) return;
    _codeController.text = scanned.trim();
    setState(() {
      _preview = null;
      _error = null;
    });
    await _previewCode();
  }

  Future<void> _previewCode() async {
    final code = _codeController.text.trim();
    if (code.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final result = await widget.controller.previewSharedProfile(code);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _preview = result;
      if (result != null) {
        _nameController.text = result.name;
      } else {
        _error =
            widget.controller.actionFailure.value ??
            tr('Código de compartilhamento inválido.');
      }
    });
  }

  Future<void> _import() async {
    final code = _codeController.text.trim();
    if (code.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final imported = await widget.controller.importSharedProfile(
      code,
      name: _nameController.text.trim(),
    );
    if (!mounted) return;
    if (imported != null) {
      Navigator.of(context).pop(imported);
    } else {
      setState(() {
        _busy = false;
        _error =
            widget.controller.actionFailure.value ??
            tr('Não foi possível importar o perfil.');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final colors = CommandColors.of(context);
    return AlertDialog(
      title: Text(tr('Importar perfil por código')),
      content: SizedBox(
        width: 380,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_supportsQrScan) ...[
                FilledButton.tonalIcon(
                  key: const ValueKey('import_scan_qr_button'),
                  onPressed: _busy ? null : _scanQrCode,
                  icon: const Icon(Icons.qr_code_scanner, size: 20),
                  label: Text(tr('Escanear QR code')),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(double.infinity, 44),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(child: Divider(color: scheme.outlineVariant)),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Text(
                        tr('ou cole o código'),
                        style: Theme.of(context).textTheme.labelMedium
                            ?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ),
                    Expanded(child: Divider(color: scheme.outlineVariant)),
                  ],
                ),
                const SizedBox(height: 12),
              ],
              TextField(
                controller: _codeController,
                enabled: !_busy,
                maxLines: 3,
                minLines: 2,
                style: Theme.of(
                  context,
                ).textTheme.bodyMedium?.copyWith(fontFamily: 'JetBrains Mono'),
                decoration: InputDecoration(
                  labelText: tr('Código de compartilhamento'),
                  hintText: 'CMD1:...',
                  border: const OutlineInputBorder(),
                ),
                onChanged: (_) {
                  if (_preview != null || _error != null) {
                    setState(() {
                      _preview = null;
                      _error = null;
                    });
                  }
                },
              ),
              const SizedBox(height: 12),
              if (_busy)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: AccessibleStatusRegion(
                    announcement: tr('Carregando...'),
                    child: Row(
                      key: const ValueKey('import_busy_indicator'),
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.2,
                            semanticsLabel: tr('Carregando...'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Text(
                          tr('Carregando...'),
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: scheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: AccessibleStatusRegion(
                    announcement: _error!,
                    assertiveness: Assertiveness.assertive,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(_error!, style: TextStyle(color: scheme.error)),
                        const SizedBox(height: 4),
                        TextButton.icon(
                          key: const ValueKey('import_profile_retry_button'),
                          onPressed: _busy
                              ? null
                              : (_preview == null ? _previewCode : _import),
                          icon: const Icon(Icons.refresh, size: 16),
                          label: Text(tr('Tentar novamente')),
                        ),
                      ],
                    ),
                  ),
                ),
              if (_preview != null) ...[
                TextField(
                  controller: _nameController,
                  enabled: !_busy,
                  decoration: InputDecoration(
                    labelText: tr('Nome do perfil'),
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  tr('{buttons} botão(ões) · {rows}×{cols}', {
                    'buttons': _preview!.buttonCount,
                    'rows': _preview!.rows,
                    'cols': _preview!.columns,
                  }),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                if (_preview!.containsPrivilegedActions) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: colors.warning.withValues(alpha: 0.10),
                      border: Border.all(
                        color: colors.warning.withValues(alpha: 0.30),
                      ),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.warning_amber_rounded,
                          size: 18,
                          color: colors.warning,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            tr(
                              'Este perfil contém ações privilegiadas que exigem aprovação no PC.',
                            ),
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(color: colors.warning),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: Text(tr('Cancelar')),
        ),
        if (_preview == null)
          FilledButton(
            onPressed: _busy ? null : _previewCode,
            child: Text(tr('Pré-visualizar')),
          )
        else
          FilledButton(
            onPressed: _busy ? null : _import,
            child: Text(tr('Importar')),
          ),
      ],
    );
  }
}
