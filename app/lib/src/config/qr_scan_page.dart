import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

/// Tela genérica de leitura de QR. Retorna (via Navigator.pop) a string crua do
/// primeiro QR cujo conteúdo começa com um dos [acceptPrefixes]. Usada tanto pro
/// pareamento (`command://...` e o esquema antigo) quanto QR do OBS (`obsws://...`).
class QrScanPage extends StatefulWidget {
  /// Prefixos aceitos (case-insensitive). Padrão: QR de pareamento.
  final List<String> acceptPrefixes;
  /// Título e dica em português; a tela traduz com [tr].
  final String title;
  final String hint;
  /// Quando informado, substitui [hint] já traduzido (ex.: nome de um PC descoberto).
  final String? hintOverride;

  const QrScanPage({
    super.key,
    this.acceptPrefixes = const ['command://', 'droiddeck://'],
    this.title = 'Parear — aponte para o QR',
    this.hint = 'Abra "Parear dispositivo (QR)" na bandeja do PC',
    this.hintOverride,
  });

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

  @override
  Widget build(BuildContext context) {
    final colors = CommandColors.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(tr(widget.title))),
      body: Stack(
        alignment: Alignment.center,
        children: [
          MobileScanner(onDetect: _onDetect),
          // Moldura simples de mira
          Container(
            width: 240,
            height: 240,
            decoration: BoxDecoration(
              border: Border.all(color: colors.warning, width: 3),
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          Positioned(
            bottom: 40,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              color: colors.scrim,
              child: Text(
                widget.hintOverride ?? tr(widget.hint),
                textAlign: TextAlign.center,
                style: TextStyle(color: colors.onScrim),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
