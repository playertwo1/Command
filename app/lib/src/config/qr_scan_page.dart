import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

/// Tela genérica de leitura de QR. Retorna (via Navigator.pop) a string crua do
/// primeiro QR cujo conteúdo começa com um dos [acceptPrefixes]. Usada tanto pro
/// pareamento (`command://...` e o esquema antigo) quanto QR do OBS (`obsws://...`).
class QrScanPage extends StatefulWidget {
  /// Resultado especial retornado via [Navigator.pop] quando o usuário escolhe
  /// alternar para o pareamento sem câmera (PIN de 6 dígitos ou código copiado).
  static const String pinFallbackResult = '__pair_with_pin__';

  /// Prefixos aceitos (case-insensitive). Padrão: QR de pareamento.
  final List<String> acceptPrefixes;
  /// Título e dica em português; a tela traduz com [tr].
  final String title;
  final String hint;
  /// Quando informado, substitui [hint] já traduzido (ex.: nome de um PC descoberto).
  final String? hintOverride;
  /// Exibe botão de fallback para pareamento por PIN (padrão: ativo para `command://`).
  final bool? showPinFallback;

  @visibleForTesting
  final Widget Function(
    BuildContext context,
    void Function(BarcodeCapture) onDetect,
    Widget Function(BuildContext, MobileScannerException) errorBuilder,
  )? scannerBuilder;

  const QrScanPage({
    super.key,
    this.acceptPrefixes = const ['command://', 'droiddeck://'],
    this.title = 'Parear — aponte para o QR',
    this.hint = 'Abra "Parear dispositivo (QR)" na bandeja do PC',
    this.hintOverride,
    this.showPinFallback,
    this.scannerBuilder,
  });

  bool get isPinFallbackEnabled =>
      showPinFallback ??
      acceptPrefixes.any((p) => p.toLowerCase().startsWith('command://'));

  @override
  State<QrScanPage> createState() => _QrScanPageState();
}

class _QrScanPageState extends State<QrScanPage> {
  bool _handled = false;

  void _onDetect(BarcodeCapture capture) {
    if (_handled) return;
    for (final barcode in capture.barcodes) {
      final value = barcode.rawValue;
      if (value == null) continue;
      final lower = value.toLowerCase();
      final ok = widget.acceptPrefixes.any((p) => lower.startsWith(p.toLowerCase()));
      if (ok) {
        _handled = true;
        Navigator.of(context).pop(value);
        return;
      }
    }
  }

  void _switchToPinFallback() {
    if (_handled) return;
    _handled = true;
    Navigator.of(context).pop(QrScanPage.pinFallbackResult);
  }

  Widget _buildCameraError(
    BuildContext context,
    MobileScannerException error,
  ) {
    final theme = Theme.of(context);
    final isPermissionDenied =
        error.errorCode == MobileScannerErrorCode.permissionDenied;
    final message = widget.isPinFallbackEnabled
        ? (isPermissionDenied
            ? tr(
                'Permissão da câmera negada. Você pode parear sem câmera usando o PIN de 6 dígitos exibido no PC.',
              )
            : tr(
                'Não foi possível acessar a câmera deste dispositivo. Use o PIN de 6 dígitos exibido no PC para parear.',
              ))
        : (isPermissionDenied
            ? tr(
                'Permissão da câmera negada. Volte e cole o código de compartilhamento manualmente.',
              )
            : tr(
                'Não foi possível acessar a câmera deste dispositivo. Volte e cole o código de compartilhamento manualmente.',
              ));

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: AccessibleStatusRegion(
          announcement: '${tr('Câmera indisponível')}. $message',
          assertiveness: Assertiveness.assertive,
          child: Card(
            key: const ValueKey('qr_camera_error_card'),
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.no_photography_outlined,
                    size: 48,
                    color: theme.colorScheme.error,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    tr('Câmera indisponível'),
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    message,
                    style: theme.textTheme.bodyMedium,
                    textAlign: TextAlign.center,
                  ),
                  if (widget.isPinFallbackEnabled) ...[
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      key: const ValueKey('qr_error_pair_pin_button'),
                      onPressed: _switchToPinFallback,
                      icon: const Icon(Icons.pin),
                      label: Text(tr('Parear com PIN')),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = CommandColors.of(context);
    final showPin = widget.isPinFallbackEnabled;

    return Scaffold(
      appBar: AppBar(title: Text(tr(widget.title))),
      body: Stack(
        alignment: Alignment.center,
        children: [
          if (widget.scannerBuilder != null)
            widget.scannerBuilder!(context, _onDetect, _buildCameraError)
          else
            MobileScanner(
              onDetect: _onDetect,
              errorBuilder: _buildCameraError,
            ),
          // Moldura simples de mira
          IgnorePointer(
            child: Container(
              width: 240,
              height: 240,
              decoration: BoxDecoration(
                border: Border.all(color: colors.warning, width: 3),
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ),
          Positioned(
            left: 16,
            right: 16,
            bottom: 28,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  color: colors.scrim,
                  child: Text(
                    widget.hintOverride ?? tr(widget.hint),
                    textAlign: TextAlign.center,
                    style: TextStyle(color: colors.onScrim),
                  ),
                ),
                if (showPin) ...[
                  const SizedBox(height: 12),
                  FilledButton.tonalIcon(
                    key: const ValueKey('qr_bottom_pair_pin_button'),
                    onPressed: _switchToPinFallback,
                    icon: const Icon(Icons.pin),
                    label: Text(tr('Parear com PIN')),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
