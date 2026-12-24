import 'dart:convert';
import 'package:material_ui/material_ui.dart';
import 'package:command/core/core.dart';
import '../connection/pc_store.dart';

class ShareTextSheet extends StatefulWidget {
  final String text;
  final String? subject;
  final CommandClient client;
  final SavedPc? targetPc;
  final VoidCallback? onCompleted;

  const ShareTextSheet({
    super.key,
    required this.text,
    this.subject,
    required this.client,
    this.targetPc,
    this.onCompleted,
  });

  @override
  State<ShareTextSheet> createState() => _ShareTextSheetState();
}

class _ShareTextSheetState extends State<ShareTextSheet> {
  bool _isSending = false;
  bool _isSuccess = false;
  bool _openedUrl = false;
  String? _errorMessage;

  late final int _utf8Bytes = utf8.encode(widget.text).length;
  late final String? _validUrl = extractValidWebUrl(widget.text);
  bool get _isTooLarge => _utf8Bytes > kMaxClipboardUtf8Bytes;

  String _formatSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    return '${(bytes / 1024).toStringAsFixed(1)} KiB';
  }

  Future<void> _send({required bool openUrl}) async {
    if (_isSending) return;
    if (_isTooLarge) {
      setState(() {
        _errorMessage = tr('O texto excede o limite de 64 KiB.');
      });
      return;
    }

    setState(() {
      _isSending = true;
      _errorMessage = null;
      _isSuccess = false;
      _openedUrl = false;
    });

    try {
      final payloadText = openUrl
          ? (_validUrl ?? widget.text.trim())
          : widget.text;
      final result = await widget.client.setClipboardText(
        payloadText,
        openUrl: openUrl,
      );
      if (!mounted) return;
      setState(() {
        _isSuccess = true;
        _openedUrl = result.openedUrl;
      });
      widget.onCompleted?.call();
    } on ClipboardTooLargeException {
      if (!mounted) return;
      setState(() {
        _errorMessage = tr('O texto excede o limite de 64 KiB.');
      });
    } on ClipboardInvalidUrlException {
      if (!mounted) return;
      setState(() {
        _errorMessage = tr(
          'Apenas links http e https podem ser abertos no PC.',
        );
      });
    } on ClipboardUnauthorizedException {
      if (!mounted) return;
      setState(() {
        _errorMessage = tr(
          'Permissão expirada. Confira o pareamento com o PC.',
        );
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _errorMessage = tr(
          'Não foi possível enviar o texto para o PC. Confira a conexão.',
        );
      });
    } finally {
      if (mounted) {
        setState(() => _isSending = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = StatusTheme.of(context);
    final surface = theme.colorScheme.surface;
    final accentOnTint = StatusTheme.onTintedSurface(
      status.accent,
      surface,
      tintAlpha: 0.15,
    );
    final errorOnTint = StatusTheme.onTintedSurface(
      status.error,
      surface,
      tintAlpha: 0.15,
    );
    final successOnTint = StatusTheme.onTintedSurface(
      status.success,
      surface,
      tintAlpha: 0.15,
    );
    final colors = CommandColors.of(context);
    final openCtaBg = colors.success;
    final openCtaFg = colors.onSuccess;
    final ctaBg = _isSuccess ? colors.success : theme.colorScheme.primary;
    final ctaFg = _isSuccess ? colors.onSuccess : theme.colorScheme.onPrimary;
    final pcName = widget.targetPc?.name ?? tr('PC Pareado (Command)');
    final subject = widget.subject?.trim();

    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: status.accent.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    _validUrl != null
                        ? Icons.link_rounded
                        : Icons.content_paste_go_rounded,
                    color: accentOnTint,
                    size: 24,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _validUrl != null
                            ? tr('Compartilhar Link com o PC')
                            : tr('Compartilhar Texto com o PC'),
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text(
                        tr('Destino: {pc}', {'pc': pcName}),
                        style: TextStyle(
                          fontSize: 12,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                AccessibleIconButton(
                  icon: const Icon(Icons.close),
                  tooltip: tr('Fechar'),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            const SizedBox(height: 16),

            // Prévia do texto compartilhado
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest.withValues(
                  alpha: 0.3,
                ),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: theme.colorScheme.outlineVariant.withValues(
                    alpha: 0.3,
                  ),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (subject != null && subject.isNotEmpty) ...[
                    Text(
                      subject,
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 6),
                  ],
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 140),
                    child: SingleChildScrollView(
                      child: SelectableText(
                        widget.text,
                        style: TextStyle(
                          fontSize: 13,
                          color: theme.colorScheme.onSurface,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        tr('{chars} caracteres', {
                          'chars': '${widget.text.length}',
                        }),
                        style: TextStyle(
                          fontSize: 12,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      Text(
                        '${_formatSize(_utf8Bytes)} / 64 KiB',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: _isTooLarge
                              ? status.error
                              : theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            if (_isTooLarge && _errorMessage == null) ...[
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: status.error.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: [
                    Icon(Icons.error_outline, color: errorOnTint, size: 20),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        tr('O texto excede o limite de 64 KiB.'),
                        style: TextStyle(color: errorOnTint, fontSize: 12),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
            ],

            if (_errorMessage != null) ...[
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: status.error.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: [
                    Icon(Icons.error_outline, color: errorOnTint, size: 20),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _errorMessage!,
                        style: TextStyle(color: errorOnTint, fontSize: 12),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
            ],

            if (_isSuccess) ...[
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: status.success.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: [
                    Icon(Icons.check_circle, color: successOnTint, size: 20),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _openedUrl
                            ? tr(
                                'Link aberto no navegador do PC e copiado para a área de transferência!',
                              )
                            : tr(
                                'Texto copiado para a área de transferência do PC!',
                              ),
                        style: TextStyle(
                          color: successOnTint,
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
            ],

            if (_validUrl != null && !_isSuccess) ...[
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  key: const Key('share-text-open-on-pc'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: openCtaBg,
                    foregroundColor: openCtaFg,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  icon: _isSending
                      ? ExcludeSemantics(
                          child: SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: openCtaFg,
                            ),
                          ),
                        )
                      : const Icon(Icons.open_in_browser_rounded),
                  label: Text(
                    tr('Abrir no PC'),
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  onPressed: _isSending || _isTooLarge
                      ? null
                      : () => _send(openUrl: true),
                ),
              ),
              const SizedBox(height: 10),
            ],

            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                key: const Key('share-text-copy-to-pc'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: ctaBg,
                  foregroundColor: ctaFg,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                icon: _isSending
                    ? ExcludeSemantics(
                        child: SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: ctaFg,
                          ),
                        ),
                      )
                    : Icon(
                        _isSuccess ? Icons.check : Icons.content_copy_rounded,
                      ),
                label: Text(
                  _isSuccess
                      ? tr('Concluído')
                      : tr('Copiar para a área de transferência do PC'),
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                onPressed: _isSending || (_isTooLarge && !_isSuccess)
                    ? null
                    : _isSuccess
                    ? () => Navigator.of(context).pop()
                    : () => _send(openUrl: false),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
