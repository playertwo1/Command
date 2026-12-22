import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_client_config.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/connection/pc_connections.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';

/// Troca o PC em uso e reabre o app nele (deck, catálogo e estados vêm do novo PC).
Future<void> switchToPc(BuildContext context, SavedPc pc) async {
  if (!kIsWeb && !pc.hasPinnedControl) {
    await PcStore.select(pc);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr(
              'Este PC usa uma conexão antiga sem HTTPS. Re-pareie pelo QR para continuar com segurança.',
            ),
          ),
        ),
      );
      Navigator.of(context).pushNamed('/config');
    }
    return;
  }

  final previous = await PcStore.current();
  await PcStore.select(pc);
  final client = Injector.get<CommandClient>();
  configureCommandClientForPc(client, pc);
  if (pc.hasPinnedControl) {
    await Injector.get<SignalRService>().updateUrl(
      pc.baseUrl,
      bearerToken: pc.controlCredential,
      certificatePin: pc.controlCertificatePin,
    );
  } else {
    await Injector.get<SignalRService>().updateUrl(
      pc.baseUrl,
      apiKey: pc.apiKey,
    );
  }
  await Injector.get<PcConnections>().onFocusChanged(previous);
  if (context.mounted) {
    Navigator.of(context).pushNamedAndRemoveUntil('/home', (_) => false);
  }
}

/// Pede o nome e os endereços conhecidos do PC (`GET /api/system/info`), atualizando
/// o nome provisório (se aplicável) e os campos `lanIp` / `tailscaleIp` via pin validado.
Future<void> fetchPcName(SavedPc pc, {Dio? dioClient}) async {
  if (!kIsWeb && !pc.hasPinnedControl) return;

  final shouldRename = pc.name == pc.ip || pc.name == 'PC';
  Dio? ownedDio;
  try {
    final Dio dio;
    if (dioClient != null) {
      dio = dioClient;
    } else {
      final options = BaseOptions(
        connectTimeout: const Duration(seconds: 3),
        receiveTimeout: const Duration(seconds: 3),
        headers: pc.hasPinnedControl
            ? {'Authorization': 'Bearer ${pc.controlCredential}'}
            : {if (pc.apiKey != null) 'X-API-Key': pc.apiKey},
      );
      if (!kIsWeb && pc.hasPinnedControl) {
        final config = PinnedTlsConfig.tryFromBaseUrl(
          pc.baseUrl,
          pc.controlCertificatePin,
        );
        if (config == null) return;
        ownedDio = createPinnedDio(config, options: options);
      } else {
        ownedDio = Dio(options);
      }
      dio = ownedDio;
    }
    final r = await dio.get('${pc.baseUrl}/api/system/info');
    if (r.data is! Map) return;
    final data = Map<String, dynamic>.from(r.data as Map);
    final name = data['name'] as String?;
    if (shouldRename && name != null && name.isNotEmpty) {
      await PcStore.rename(pc.id, name);
    }
    final lanIp = data['lanIp'] as String?;
    final tailscaleIp = data['tailscaleIp'] as String?;
    if ((lanIp != null && lanIp.trim().isNotEmpty) ||
        (tailscaleIp != null && tailscaleIp.trim().isNotEmpty)) {
      await PcStore.refreshAddressesIfIdentityMatches(
        pcId: pc.id,
        certPin: pc.controlCertificatePin,
        lanIp: lanIp,
        tailscaleIp: tailscaleIp,
      );
    }
  } catch (_) {
  } finally {
    ownedDio?.close(force: true);
  }
}

/// Botão da barra do deck para trocar de PC. Só aparece com mais de um PC pareado.
class PcMenuButton extends StatefulWidget {
  const PcMenuButton({super.key});

  @override
  State<PcMenuButton> createState() => _PcMenuButtonState();
}

class _PcMenuButtonState extends State<PcMenuButton> {
  List<SavedPc> _pcs = [];

  @override
  void initState() {
    super.initState();
    PcStore.load().then((list) {
      if (mounted) setState(() => _pcs = list);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_pcs.length < 2) return const SizedBox.shrink();
    return PopupMenuButton<SavedPc>(
      icon: const Icon(Icons.computer),
      tooltip: tr('Trocar de PC'),
      onSelected: (pc) {
        if (pc.id != PcStore.currentId) switchToPc(context, pc);
      },
      itemBuilder: (_) => [
        for (final pc in _pcs)
          PopupMenuItem(
            value: pc,
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(pc.id == PcStore.currentId
                  ? Icons.radio_button_checked
                  : Icons.radio_button_unchecked),
              title: Text(pc.name),
              subtitle: Text(pc.ip),
            ),
          ),
      ],
    );
  }
}
