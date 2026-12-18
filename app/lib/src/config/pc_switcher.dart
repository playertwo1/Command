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

/// Pede o nome do PC (nome do Windows) e guarda, se o PC ainda tem o nome provisório.
Future<void> fetchPcName(SavedPc pc) async {
  if (pc.name != pc.ip && pc.name != 'PC') return;
  if (!kIsWeb && !pc.hasPinnedControl) return;

  Dio? dio;
  try {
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
      dio = createPinnedDio(config, options: options);
    } else {
      dio = Dio(options);
    }
    final r = await dio.get('${pc.baseUrl}/api/system/info');
    final name = (r.data is Map) ? r.data['name'] as String? : null;
    if (name != null && name.isNotEmpty) await PcStore.rename(pc.id, name);
  } catch (_) {
  } finally {
    dio?.close(force: true);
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
