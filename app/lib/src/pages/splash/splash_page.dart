import 'dart:async';
import 'package:command/src/connection/pc_client_config.dart';
import 'package:command/src/connection/pc_connections.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:command/core/core.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

class SplashPage extends StatefulWidget {
  const SplashPage({super.key});

  @override
  SplashPageState createState() => SplashPageState();
}

class SplashPageState extends State<SplashPage> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkConfig());
  }

  Future<void> _checkConfig() async {
    if (kIsWeb) {
      // O web é servido pelo próprio PC: pega a chave via loopback (sem QR).
      final client = Injector.get<CommandClient>();
      final signalR = Injector.get<SignalRService>();
      final origin = Uri.base.origin;
      client.setBaseUrl(origin);
      try {
        final resp = await Dio().get('$origin/api/pairing/local-key');
        final key = (resp.data is Map) ? resp.data['key'] as String? : null;
        client.setApiKey(key);
        await signalR.init(origin, apiKey: key);
      } catch (_) {
        // Aberto fora do localhost (LAN): sem chave automática.
        await signalR.init(origin);
      }
      if (mounted) Navigator.of(context).pushReplacementNamed('/home');
      return;
    }
    // Lista de PCs pareados (migra o PC único das versões antigas).
    SavedPc? currentPc;
    try {
      currentPc = await PcStore.current();
    } catch (_) {
      // Não trava na splash se o armazenamento local falhar após atualização.
    }

    if (!mounted) return;

    if (currentPc != null && currentPc.ip.isNotEmpty) {
      if (!currentPc.hasPinnedControl) {
        // Perfil legado sem pin de certificado/credencial por dispositivo:
        // não envia X-API-KEY em HTTP puro; guia o usuário para re-parear via QR.
        Navigator.of(context).pushReplacementNamed('/config');
        return;
      }

      final client = Injector.get<CommandClient>();
      configureCommandClientForPc(client, currentPc);

      // Conecta em segundo plano para não prender a splash quando o PC está offline.
      final signalR = Injector.get<SignalRService>();
      unawaited(
        signalR.init(
          currentPc.baseUrl,
          bearerToken: currentPc.controlCredential,
          certificatePin: currentPc.controlCertificatePin,
        ),
      );
      unawaited(
        Injector.get<PcConnections>().restore(),
      ); // 2º PC não atrasa a abertura.

      if (!mounted) return; // o widget pode ter sido descartado durante o await
      Navigator.of(context).pushReplacementNamed('/home');
    } else {
      // Ainda não pareou: explica que precisa do Command no PC antes de pedir o IP.
      Navigator.of(context).pushReplacementNamed('/welcome');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AccessibleImage.asset(
              'assets/images/logo.png',
              semanticLabel: tr('Logotipo do Command'),
              width: 150,
              height: 150,
            ),
            const SizedBox(height: 16),
            const Text(
              'Command',
              style: TextStyle(
                fontSize: 32,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.5,
              ),
            ),
            const SizedBox(height: 200),
            LoadingAnimationWidget.staggeredDotsWave(
              color: Theme.of(context).colorScheme.primary,
              size: 50,
            ),
          ],
        ),
      ),
    );
  }
}
