import 'dart:async';

import 'package:command/core/core.dart';
import 'package:command/src/config/dual_ip_edit_dialog.dart';
import 'package:command/src/config/pc_switcher.dart';
import 'package:command/src/connection/pc_client_config.dart';
import 'package:command/src/connection/pc_connections.dart';
import 'package:command/src/connection/pc_reachability_controller.dart';
import 'package:command/src/connection/pc_reachability_widgets.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/connection/reconnection_fallback_service.dart';
import 'package:command/src/security/pin_guard_prompts.dart';
import 'package:command/src/services/biometric_guard_service.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';

/// Resolves the effective LAN IP address for a [SavedPc], falling back to
/// [SavedPc.ip] when it is neither a Tailscale nor a loopback address.
String? effectiveLanIpForPc(SavedPc pc) {
  final explicit = pc.lanIp?.trim();
  if (explicit != null &&
      explicit.isNotEmpty &&
      !ReconnectionFallbackService.isLoopbackIp(explicit)) {
    return explicit;
  }
  final fallback = pc.ip.trim();
  if (fallback.isNotEmpty &&
      !ReconnectionFallbackService.isTailscaleIp(fallback) &&
      !ReconnectionFallbackService.isLoopbackIp(fallback)) {
    return fallback;
  }
  return null;
}

/// Resolves the effective Tailscale IP address for a [SavedPc], falling back
/// to [SavedPc.ip] when it is a Tailscale address.
String? effectiveTailscaleIpForPc(SavedPc pc) {
  final explicit = pc.tailscaleIp?.trim();
  if (explicit != null && explicit.isNotEmpty) return explicit;
  final fallback = pc.ip.trim();
  if (fallback.isNotEmpty &&
      ReconnectionFallbackService.isTailscaleIp(fallback)) {
    return fallback;
  }
  return null;
}

/// Warning banner displayed when one or more saved PCs still use legacy
/// unpinned HTTP credentials on native platforms.
class LegacyRePairingBanner extends StatelessWidget {
  final VoidCallback onRepairWithQr;

  const LegacyRePairingBanner({super.key, required this.onRepairWithQr});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return AccessibleStatusRegion(
      announcement: tr('Re-pareamento seguro necessário'),
      assertiveness: Assertiveness.assertive,
      child: Card(
        key: const Key('legacy_repair_banner'),
        color: colors.errorContainer,
        margin: const EdgeInsets.only(bottom: 16),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.security_update_warning,
                    color: colors.onErrorContainer,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      tr('Re-pareamento seguro necessário'),
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: colors.onErrorContainer,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                tr(
                  'Este perfil salvo usa uma conexão HTTP antiga sem certificado fixado. '
                  'Para proteger seus comandos e credenciais na rede local, abra "Parear dispositivo (QR)" no PC e escaneie o QR novamente.',
                ),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.onErrorContainer,
                ),
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: onRepairWithQr,
                icon: const Icon(Icons.qr_code_scanner),
                label: Text(tr('Re-parear com QR')),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Section listing all paired PCs with live reachability, LAN/Tailscale route
/// indicators, and per-PC management actions (rename, update IP, WoL, forget).
class SavedPcsSection extends StatelessWidget {
  final List<SavedPc> pcs;
  final PcReachabilityController? reachabilityController;
  final BiometricGuardService guard;
  final CommandClient? Function() resolveCommandClient;
  final ReconnectionFallbackService? reconnectionService;
  final Future<void> Function() onReloadPcs;
  final ValueChanged<bool> onLoadingChanged;
  final VoidCallback onStateChanged;

  const SavedPcsSection({
    super.key,
    required this.pcs,
    required this.reachabilityController,
    required this.guard,
    required this.resolveCommandClient,
    required this.reconnectionService,
    required this.onReloadPcs,
    required this.onLoadingChanged,
    required this.onStateChanged,
  });

  Widget _buildPcAddressRow(
    BuildContext context, {
    required Key rowKey,
    required IconData icon,
    required String label,
    required String? address,
    required String port,
    required bool isActive,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    final hasAddress = address != null && address.isNotEmpty;
    return Padding(
      key: rowKey,
      padding: const EdgeInsets.only(top: 4),
      child: Wrap(
        spacing: 6,
        runSpacing: 2,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 14,
                color: isActive
                    ? colorScheme.primary
                    : colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: 4),
              Text(
                '$label:',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: isActive
                      ? colorScheme.onSurface
                      : colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          Text(
            hasAddress ? '$address:$port' : tr('Não configurado'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              fontFamily: hasAddress ? 'monospace' : null,
              fontFeatures: hasAddress
                  ? const [FontFeature.tabularFigures()]
                  : null,
              fontStyle: hasAddress ? FontStyle.normal : FontStyle.italic,
              color: hasAddress
                  ? colorScheme.onSurface
                  : colorScheme.onSurfaceVariant,
            ),
          ),
          if (isActive)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
              decoration: BoxDecoration(
                color: colorScheme.primaryContainer,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.check_circle,
                    size: 12,
                    color: colorScheme.onPrimaryContainer,
                  ),
                  const SizedBox(width: 3),
                  Text(
                    tr('Ativo'),
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: colorScheme.onPrimaryContainer,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _renamePc(BuildContext context, SavedPc pc) async {
    final ctrl = TextEditingController(text: pc.name);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Nome do PC')),
        content: LabeledTextField(
          controller: ctrl,
          autofocus: true,
          labelText: tr('Nome do PC'),
          hintText: tr('Ex.: Notebook Sala'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(tr('Cancelar')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: Text(tr('Salvar')),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (name == null || name.isEmpty) return;
    await PcStore.rename(pc.id, name);
    unawaited(onReloadPcs());
  }

  Future<void> _wakeOrConfigurePc(BuildContext context, SavedPc pc) async {
    if (pc.hasWakeOnLan) {
      await wakePcWithFeedback(
        context: context,
        pc: pc,
        reachabilityController: reachabilityController,
      );
      return;
    }
    await configureAndOptionallyWakePc(
      context: context,
      pc: pc,
      reachabilityController: reachabilityController,
      onPcUpdated: (_) => onReloadPcs(),
    );
  }

  Future<void> _updatePcIp(BuildContext context, SavedPc pc) async {
    if (kIsWeb || !pc.hasPinnedControl) return;

    final initialLan = effectiveLanIpForPc(pc);
    final initialTailscale = effectiveTailscaleIpForPc(pc);

    final result = await showDialog<({String? lanIp, String? tailscaleIp})>(
      context: context,
      builder: (_) => DualIpEditDialog(
        pcName: pc.name,
        initialLanIp: initialLan,
        initialTailscaleIp: initialTailscale,
      ),
    );
    if (result == null || !context.mounted) return;

    if (result.lanIp == initialLan && result.tailscaleIp == initialTailscale) {
      return;
    }

    final addressesToProbe = <String>[
      if (result.lanIp != null && result.lanIp != initialLan) result.lanIp!,
      if (result.tailscaleIp != null && result.tailscaleIp != initialTailscale)
        result.tailscaleIp!,
    ];

    if (addressesToProbe.isNotEmpty) {
      onLoadingChanged(true);
      String? failedIp;
      try {
        final fallback = reconnectionService ?? ReconnectionFallbackService();
        for (final candidateIp in addressesToProbe) {
          final verified = await fallback.probeAddress(
            candidateIp,
            pc.controlPort,
            bearerToken: pc.controlCredential,
            certificatePin: pc.controlCertificatePin,
            timeout: const Duration(seconds: 3),
          );
          if (!verified) {
            failedIp = candidateIp;
            break;
          }
        }
      } finally {
        onLoadingChanged(false);
      }

      if (!context.mounted) return;
      if (failedIp != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              tr(
                'Não foi possível verificar o certificado em {ip}. O perfil não foi alterado. Se o PC foi reinstalado, pareie novamente pelo QR.',
                {'ip': failedIp},
              ),
            ),
          ),
        );
        return;
      }
    }

    final updated = await PcStore.updateAddressesIfIdentityMatches(
      pcId: pc.id,
      certPin: pc.controlCertificatePin,
      lanIp: result.lanIp,
      tailscaleIp: result.tailscaleIp,
      clearLanIp: result.lanIp == null,
      clearTailscaleIp: result.tailscaleIp == null,
    );
    if (!updated) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              tr(
                'Não foi possível atualizar o IP deste PC. Pareie novamente pelo QR.',
              ),
            ),
          ),
        );
      }
      return;
    }

    final latestPcs = await PcStore.load();
    final activeWasTailscale = ReconnectionFallbackService.isTailscaleIp(pc.ip);
    final fallbackNextIp = activeWasTailscale
        ? (result.tailscaleIp ?? result.lanIp!)
        : (result.lanIp ?? result.tailscaleIp!);
    final updatedPc =
        latestPcs.where((p) => p.id == pc.id).firstOrNull ??
        pc.copyWith(
          ip: fallbackNextIp,
          lanIp: result.lanIp,
          tailscaleIp: result.tailscaleIp,
          clearLanIp: result.lanIp == null,
          clearTailscaleIp: result.tailscaleIp == null,
        );

    final activeRouteChanged = updatedPc.ip != pc.ip;
    if (activeRouteChanged) {
      if (pc.id == PcStore.currentId) {
        final client = resolveCommandClient();
        if (client != null) {
          configureCommandClientForPc(client, updatedPc);
        }
        final signalR = Injector.get<SignalRService>();
        await signalR.updateUrl(
          updatedPc.baseUrl,
          bearerToken: updatedPc.controlCredential,
          certificatePin: updatedPc.controlCertificatePin,
        );
      } else {
        final connections = Injector.get<PcConnections>();
        if (connections.forPc(pc.id) != null) {
          await connections.onPcRemoved(pc.id);
          await connections.connectSecondary(updatedPc);
        }
      }
    }

    await onReloadPcs();
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            activeRouteChanged
                ? tr('IP atualizado para {ip} com sucesso.', {
                    'ip': updatedPc.ip,
                  })
                : tr('Endereços de "{pcName}" atualizados com sucesso.', {
                    'pcName': updatedPc.name,
                  }),
          ),
        ),
      );
    }
  }

  Future<void> _removePc(BuildContext context, SavedPc pc) async {
    final authorized = await guard.confirmAndAuthorizeCriticalAction(
      context,
      actionTitle: tr('Esquecer PC: {pcName}', {'pcName': pc.name}),
      confirmDialog: (ctx) async {
        final confirmed = await showDialog<bool>(
          context: ctx,
          builder: (dialogCtx) => AlertDialog(
            title: Text(tr('Esquecer este PC?')),
            content: Text(
              tr(
                'Deseja esquecer "{pcName}"? As credenciais de pareamento deste PC serão apagadas e será necessário parear novamente para reconectar.',
                {'pcName': pc.name},
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogCtx, false),
                child: Text(tr('Cancelar')),
              ),
              FilledButton(
                key: const Key('btn_confirm_forget_pc'),
                onPressed: () => Navigator.pop(dialogCtx, true),
                child: Text(tr('Esquecer este PC')),
              ),
            ],
          ),
        );
        return confirmed == true;
      },
    );
    if (!authorized || !context.mounted) return;

    final wasCurrent = pc.id == PcStore.currentId;
    await PcStore.remove(pc.id);
    await Injector.get<PcConnections>().onPcRemoved(pc.id);
    reachabilityController?.onPcRemoved(pc.id);
    final next = await PcStore.current();
    if (!context.mounted) return;
    if (wasCurrent && next != null) {
      await switchToPc(context, next);
    } else {
      unawaited(onReloadPcs());
    }
  }

  @override
  Widget build(BuildContext context) {
    PcConnections? connections;
    try {
      connections = Injector.get<PcConnections>();
    } catch (_) {
      connections = null;
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AccessibleSectionHeader.section(title: tr('PCs pareados')),
        const SizedBox(height: 4),
        for (final pc in pcs)
          Watch((context) {
            final isCurrent = pc.id == PcStore.currentId;
            final service = connections?.forPc(pc.id);
            final status = service?.connectionStatus.watch(context);
            final lastSeen = service?.lastSeen.watch(context);
            final stats = service?.systemStats.watch(context);
            final revoked = service?.isRevoked.watch(context) == true;
            final isLegacy = !kIsWeb && !pc.hasPinnedControl;
            final parallel = !isCurrent && service != null;

            final PcReachabilityStatus reachabilityStatus;
            if (reachabilityController != null) {
              reachabilityStatus = reachabilityController!.statusFor(pc);
            } else {
              reachabilityStatus = status == 'Connected'
                  ? PcReachabilityStatus.online
                  : revoked
                  ? PcReachabilityStatus.revoked
                  : PcReachabilityStatus.offline;
            }
            final online = reachabilityStatus == PcReachabilityStatus.online;
            final isRevoked =
                reachabilityStatus == PcReachabilityStatus.revoked || revoked;
            final displayPort = pc.hasPinnedControl ? pc.controlPort : pc.port;
            final lanAddress = effectiveLanIpForPc(pc);
            final tailscaleAddress = effectiveTailscaleIpForPc(pc);
            final activeIp = pc.ip.trim();
            final seenText = lastSeen == null
                ? tr('Nunca nesta sessão')
                : '${tr('Visto')} ${TimeOfDay.fromDateTime(lastSeen).format(context)}';
            final statusSummary = isLegacy
                ? tr('Requer re-pareamento (QR)')
                : '${pcReachabilityLabel(reachabilityStatus)}'
                      '${online && stats != null ? ' · CPU ${stats.cpuUsage.toStringAsFixed(0)}% · RAM ${stats.ramUsage.toStringAsFixed(0)}%' : ''}'
                      ' · $seenText';
            return ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                isCurrent
                    ? Icons.radio_button_checked
                    : Icons.radio_button_unchecked,
              ),
              title: Text(pc.name),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(statusSummary),
                  _buildPcAddressRow(
                    context,
                    rowKey: Key('pc_lan_row_${pc.id}'),
                    icon: Icons.lan_outlined,
                    label: tr('LAN'),
                    address: lanAddress,
                    port: displayPort,
                    isActive:
                        !pc.isUsbLoopback &&
                        lanAddress != null &&
                        lanAddress == activeIp,
                  ),
                  _buildPcAddressRow(
                    context,
                    rowKey: Key('pc_tailscale_row_${pc.id}'),
                    icon: Icons.vpn_lock_outlined,
                    label: tr('Tailscale'),
                    address: tailscaleAddress,
                    port: displayPort,
                    isActive:
                        !pc.isUsbLoopback &&
                        tailscaleAddress != null &&
                        tailscaleAddress == activeIp,
                  ),
                  if (pc.isUsbLoopback)
                    _buildPcAddressRow(
                      context,
                      rowKey: Key('pc_usb_row_${pc.id}'),
                      icon: Icons.usb,
                      label: tr('USB'),
                      address: activeIp,
                      port: pc.effectiveControlPort,
                      isActive: true,
                    ),
                ],
              ),
              onTap: isCurrent ? null : () => switchToPc(context, pc),
              trailing: PopupMenuButton<String>(
                onSelected: (v) async {
                  switch (v) {
                    case 'rename':
                      await _renamePc(context, pc);
                    case 'update_ip':
                      await _updatePcIp(context, pc);
                    case 'wake':
                      await _wakeOrConfigurePc(context, pc);
                    case 'remove':
                      await _removePc(context, pc);
                    case 'connect':
                      await connections?.connectSecondary(pc);
                    case 'disconnect':
                      await connections?.onPcRemoved(pc.id);
                  }
                  onStateChanged();
                },
                itemBuilder: (_) => [
                  PopupMenuItem(value: 'rename', child: Text(tr('Renomear'))),
                  if (!kIsWeb && pc.hasPinnedControl)
                    PopupMenuItem(
                      value: 'update_ip',
                      child: Text(tr('Atualizar IP')),
                    ),
                  if (!isLegacy && !online && !isRevoked)
                    PopupMenuItem(
                      value: 'wake',
                      child: Text(
                        pc.hasWakeOnLan
                            ? tr('Acordar (WoL)')
                            : tr('Configurar WoL'),
                      ),
                    ),
                  if (!isCurrent)
                    PopupMenuItem(
                      value: parallel ? 'disconnect' : 'connect',
                      child: Text(
                        parallel
                            ? tr('Desconectar paralelo')
                            : tr('Conectar em paralelo'),
                      ),
                    ),
                  PopupMenuItem(
                    value: 'remove',
                    child: Text(tr('Esquecer este PC')),
                  ),
                ],
              ),
            );
          }),
        Text(
          kIsWeb
              ? tr(
                  'Para acrescentar outro PC, pareie com o QR dele (ou digite o IP abaixo).',
                )
              : tr(
                  'Para acrescentar outro PC, pareie com o QR exibido na bandeja do Windows.',
                ),
          style: TextStyle(
            fontSize: 12,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}
