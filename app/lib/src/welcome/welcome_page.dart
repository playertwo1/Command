import 'package:command/core/core.dart';
import 'package:command/src/config/pairing_flow.dart';
import 'package:command/src/config/pin_pairing_sheet.dart';
import 'package:command/src/config/qr_scan_page.dart';
import 'package:command/src/connection/constants.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

/// Primeira tela de quem ainda não pareou. O app sozinho não faz nada: precisa do
/// Command rodando no PC. Boa parte das instalações chega pelo APK solto, sem passar
/// pelo README, e caía direto numa tela pedindo "IP do Servidor".
class WelcomePage extends StatelessWidget {
  final Future<String?> Function(BuildContext context)? scanQr;
  final PairingFlow pairingFlow;

  const WelcomePage({
    super.key,
    this.scanQr,
    this.pairingFlow = const PairingFlow(),
  });

  static String get _shareText =>
      tr('Baixe o Command para Windows: {url}', {'url': Constants.siteUrl});

  Future<void> _goToPairing(BuildContext context) async {
    final result = scanQr != null
        ? await scanQr!(context)
        : await Navigator.of(
            context,
          ).push<String>(MaterialPageRoute(builder: (_) => const QrScanPage()));
    if (result == null || !context.mounted) return;
    if (result == QrScanPage.pinFallbackResult) {
      await _openPinPairing(context);
      return;
    }
    await pairingFlow.handleScannedQr(context, result);
  }

  Future<void> _openPinPairing(BuildContext context) async {
    await showPinPairingSheet(context, pairingFlow: pairingFlow);
  }

  void _goToManualConfig(BuildContext context) {
    // Aberta a partir da configuração, só volta; no primeiro uso, segue para ela.
    final nav = Navigator.of(context);
    if (nav.canPop()) {
      nav.pop();
    } else {
      nav.pushReplacementNamed('/config');
    }
  }

  Future<void> _openSite(BuildContext context) async {
    final ok = await launchUrl(
      Uri.parse(Constants.siteUrl),
      mode: LaunchMode.externalApplication,
    );
    if (!ok && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('Não foi possível abrir o navegador.'))),
      );
    }
  }

  Future<void> _copyLink(BuildContext context) async {
    await Clipboard.setData(const ClipboardData(text: Constants.siteUrl));
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(tr('Link copiado.'))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final canPop = Navigator.of(context).canPop();
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
    );

    return Scaffold(
      appBar: canPop
          ? AppBar(
              backgroundColor: Colors.transparent,
              elevation: 0,
              scrolledUnderElevation: 0,
            )
          : null,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 32, 24, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AccessibleImage.asset(
                'assets/images/logo.png',
                semanticLabel: tr('Logotipo do Command'),
                height: 88,
              ),
              const SizedBox(height: 24),
              Text(
                tr('Bem-vindo ao Command'),
                textAlign: TextAlign.center,
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                tr(
                  'Este celular vira um painel de controle e telemetria para o seu PC. Para '
                  'funcionar, ele precisa do Command rodando no '
                  'computador (Windows 10 ou 11).',
                ),
                textAlign: TextAlign.center,
                style: muted,
              ),
              const SizedBox(height: 28),
              _Step(
                number: 1,
                title: tr('No PC, baixe o Command'),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      tr('Abra este endereço no navegador do computador:'),
                      style: muted,
                    ),
                    const SizedBox(height: 10),
                    _SiteBox(onTap: () => _copyLink(context)),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () => SharePlus.instance.share(
                              ShareParams(text: _shareText),
                            ),
                            icon: const Icon(Icons.share, size: 18),
                            label: Text(tr('Enviar link')),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () => _copyLink(context),
                            icon: const Icon(Icons.copy, size: 18),
                            label: Text(tr('Copiar')),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      tr(
                        'Dica: "Enviar link" manda pelo WhatsApp ou e-mail para '
                        'você abrir no PC.',
                      ),
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              _Step(
                number: 2,
                title: tr('Abra o Command'),
                child: Text(
                  tr(
                    'Execute o Command-Setup.exe ou abra o Command. Ele não abre '
                    'janela: fica como um ícone na bandeja, perto do relógio.',
                  ),
                  style: muted,
                ),
              ),
              _Step(
                number: 3,
                title: tr('Pareie este celular'),
                child: Text(
                  tr(
                    'Clique com o botão direito no ícone do Command → '
                    '"Parear dispositivo (QR)" e escaneie o código aqui no app. '
                    'Celular e PC precisam estar na mesma rede Wi-Fi.',
                  ),
                  style: muted,
                ),
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: () => _goToPairing(context),
                icon: const Icon(Icons.qr_code_scanner),
                label: Text(tr('Já instalei no PC: parear')),
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  textStyle: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                key: const ValueKey('welcome_pair_pin_button'),
                onPressed: () => _openPinPairing(context),
                icon: const Icon(Icons.pin),
                label: Text(tr('Parear com PIN ou código')),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
              ),
              const SizedBox(height: 4),
              if (kIsWeb)
                TextButton(
                  onPressed: () => _goToManualConfig(context),
                  child: Text(tr('Configurar IP manualmente')),
                )
              else if (canPop)
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(tr('Voltar')),
                ),
              TextButton(
                onPressed: () => _openSite(context),
                child: Text(tr('Ver o site neste celular')),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Step extends StatelessWidget {
  final int number;
  final String title;
  final Widget child;

  const _Step({required this.number, required this.title, required this.child});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: 14,
            backgroundColor: theme.colorScheme.primary,
            child: Text(
              '$number',
              style: TextStyle(
                color: theme.colorScheme.onPrimary,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 3, bottom: 6),
                  child: Text(
                    title,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                child,
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// O endereço em destaque, fácil de ler e digitar no PC. Tocar copia.
class _SiteBox extends StatelessWidget {
  final VoidCallback onTap;

  const _SiteBox({required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.12),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(
          color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.6),
        ),
      ),
      child: AccessibleSurface(
        enableInkSplash: true,
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: const Padding(
          padding: EdgeInsets.symmetric(vertical: 14, horizontal: 12),
          child: Text(
            Constants.siteDisplay,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.bold,
              letterSpacing: 0.3,
            ),
          ),
        ),
      ),
    );
  }
}
