import 'dart:async';

import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_client_config.dart';
import 'package:command/src/connection/pc_reachability_controller.dart';
import 'package:command/src/connection/pc_reachability_widgets.dart';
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

Widget _buildPcSwitcherTile({
  required BuildContext context,
  required SavedPc pc,
  required PcReachabilityController? reachability,
  required VoidCallback onWake,
  required VoidCallback onConfigureWol,
  VoidCallback? onTap,
}) {
  return Watch((itemContext) {
    final isLegacy = !kIsWeb && !pc.hasPinnedControl;
    final status = reachability?.statusFor(pc);
    final isWaking = status == PcReachabilityStatus.waking;
    final canWakeOrConfigure =
        !isLegacy && status == PcReachabilityStatus.offline;
    final theme = Theme.of(itemContext);
    final isCurrent = pc.id == PcStore.currentId;

    Widget? trailing;
    if (isWaking) {
      trailing = Semantics(
        label: tr('Acordando {name}…', {'name': pc.name}),
        child: ExcludeSemantics(
          child: SizedBox(
            key: ValueKey('pc-menu-waking-${pc.id}'),
            width: 20,
            height: 20,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: theme.colorScheme.primary,
            ),
          ),
        ),
      );
    } else if (canWakeOrConfigure && pc.hasWakeOnLan) {
      trailing = AccessibleIconButton(
        key: ValueKey('pc-menu-wake-${pc.id}'),
        icon: Icon(
          Icons.power_settings_new,
          size: 18,
          color: theme.colorScheme.primary,
        ),
        tooltip: tr('Acordar {name}', {'name': pc.name}),
        onPressed: onWake,
      );
    } else if (canWakeOrConfigure && !pc.hasWakeOnLan) {
      trailing = AccessibleIconButton(
        key: ValueKey('pc-menu-config-wol-${pc.id}'),
        icon: Icon(
          Icons.settings_power,
          size: 18,
          color: theme.colorScheme.onSurfaceVariant,
        ),
        tooltip: tr('Configurar WoL para {name}', {'name': pc.name}),
        onPressed: onConfigureWol,
      );
    }

    return Semantics(
      selected: isCurrent,
      child: ListTile(
        contentPadding: EdgeInsets.zero,
        dense: true,
        onTap: onTap,
        leading: Icon(
          isCurrent ? Icons.radio_button_checked : Icons.radio_button_unchecked,
          color: isCurrent ? theme.colorScheme.primary : null,
        ),
        title: Wrap(
          spacing: 6,
          runSpacing: 2,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              pc.name,
              style: isCurrent
                  ? const TextStyle(fontWeight: FontWeight.w600)
                  : null,
            ),
            if (status != null)
              PcReachabilityBadge(
                key: ValueKey('pc-menu-status-${pc.id}'),
                status: status,
                compact: true,
              ),
          ],
        ),
        subtitle: Text(pc.ip),
        trailing: trailing,
      ),
    );
  });
}

/// Abre o seletor de PCs pareados em uma bottom sheet (usado no menu compacto do deck).
Future<void> showPcSwitcherSheet(
  BuildContext context, {
  PcReachabilityController? reachabilityController,
  Future<void> Function(SavedPc pc)? onSelectPc,
}) async {
  var pcs = await PcStore.load();
  if (pcs.length < 2 || !context.mounted) return;
  final reachability =
      reachabilityController ?? tryResolvePcReachabilityController();
  unawaited(reachability?.refresh(pcs));

  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) {
      return StatefulBuilder(
        builder: (sheetContext, setSheetState) {
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AccessibleSectionHeader.sheet(
                    title: tr('Trocar de PC'),
                    headingLevel: 2,
                  ),
                  const SizedBox(height: 8),
                  for (final pc in pcs)
                    _buildPcSwitcherTile(
                      context: sheetContext,
                      pc: pc,
                      reachability: reachability,
                      onWake: () {
                        unawaited(
                          wakePcWithFeedback(
                            context: context,
                            pc: pc,
                            reachabilityController: reachability,
                          ),
                        );
                      },
                      onConfigureWol: () async {
                        Navigator.of(sheetContext).pop();
                        if (!context.mounted) return;
                        await configureAndOptionallyWakePc(
                          context: context,
                          pc: pc,
                          reachabilityController: reachability,
                          onPcUpdated: (_) async {
                            pcs = await PcStore.load();
                            if (sheetContext.mounted) {
                              setSheetState(() {});
                            }
                          },
                        );
                      },
                      onTap: () async {
                        Navigator.of(sheetContext).pop();
                        if (pc.id == PcStore.currentId) return;
                        if (onSelectPc != null) {
                          await onSelectPc(pc);
                        } else if (context.mounted) {
                          await switchToPc(context, pc);
                        }
                      },
                    ),
                ],
              ),
            ),
          );
        },
      );
    },
  );
}

/// Botão da barra do deck para trocar de PC. Só aparece com mais de um PC pareado.
class PcMenuButton extends StatefulWidget {
  const PcMenuButton({super.key, this.reachabilityController, this.onSelectPc});

  final PcReachabilityController? reachabilityController;
  final Future<void> Function(SavedPc pc)? onSelectPc;

  @override
  State<PcMenuButton> createState() => _PcMenuButtonState();
}

class _PcMenuButtonState extends State<PcMenuButton> {
  List<SavedPc> _pcs = [];

  PcReachabilityController? get _reachability =>
      widget.reachabilityController ?? tryResolvePcReachabilityController();

  @override
  void initState() {
    super.initState();
    _loadPcs();
  }

  Future<void> _loadPcs() async {
    final list = await PcStore.load();
    if (mounted) setState(() => _pcs = list);
  }

  Future<void> _handleSelect(SavedPc pc) async {
    if (pc.id == PcStore.currentId) return;
    if (widget.onSelectPc != null) {
      await widget.onSelectPc!(pc);
    } else if (mounted) {
      await switchToPc(context, pc);
    }
  }

  Future<void> _handleWake(SavedPc pc) async {
    await wakePcWithFeedback(
      context: context,
      pc: pc,
      reachabilityController: _reachability,
    );
  }

  Future<void> _handleConfigureWol(BuildContext menuContext, SavedPc pc) async {
    Navigator.of(menuContext).pop();
    if (!mounted) return;
    await configureAndOptionallyWakePc(
      context: context,
      pc: pc,
      reachabilityController: _reachability,
      onPcUpdated: (_) => _loadPcs(),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_pcs.length < 2) return const SizedBox.shrink();
    final reachability = _reachability;
    return PopupMenuButton<SavedPc>(
      icon: const Icon(Icons.computer),
      tooltip: tr('Trocar de PC'),
      onOpened: () {
        unawaited(reachability?.refresh(_pcs));
      },
      onSelected: _handleSelect,
      itemBuilder: (menuContext) => [
        for (final pc in _pcs)
          PopupMenuItem<SavedPc>(
            value: pc,
            child: _buildPcSwitcherTile(
              context: menuContext,
              pc: pc,
              reachability: reachability,
              onWake: () => _handleWake(pc),
              onConfigureWol: () => _handleConfigureWol(menuContext, pc),
            ),
          ),
      ],
    );
  }
}
