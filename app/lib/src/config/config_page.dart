import 'dart:async';

import 'package:command/src/connection/connection_troubleshooter_service.dart';
import 'package:command/src/connection/connection_troubleshooter_sheet.dart';
import 'package:command/src/connection/constants.dart';
import 'package:command/src/security/pin_guard_prompts.dart';
import 'package:command/src/services/biometric_guard_service.dart';
import 'package:command/src/services/mdns_discovery_service.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:command/core/core.dart';
import 'package:command/src/config/integrations_page.dart';
import 'package:command/src/config/pc_switcher.dart';
import 'package:command/src/connection/pc_client_config.dart';
import 'package:command/src/connection/pc_reachability_controller.dart';
import 'package:command/src/connection/pc_reachability_widgets.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/connection/pc_connections.dart';
import 'package:command/src/connection/reconnection_fallback_service.dart';
import 'package:command/src/security/encrypted_backup_sheet.dart';
import 'package:command/src/security/security_center_card.dart';
import 'package:command/src/stream_deck/backup/backup_buttons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kIsWeb, visibleForTesting;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'app_update_checker.dart';
import 'pairing_flow.dart';
import 'pin_pairing_sheet.dart';
import 'qr_scan_page.dart';
import 'appearance_settings_page.dart';
import 'health_alert_settings_page.dart';
import 'call_audio_settings_page.dart';
import 'notification_mirroring_settings_page.dart';
import '../home/friendly_pc_error.dart';
import '../transfers/share_push_handler.dart';
import '../welcome/welcome_page.dart';

class ConfigPage extends StatefulWidget {
  final Future<List<DiscoveredCommandDevice>> Function()? discoverDevices;
  final Future<String?> Function(BuildContext context, {String? hintOverride})?
      scanQr;
  final PairingFlow pairingFlow;
  final ConnectionTroubleshooterService? troubleshooterService;
  final BiometricGuardService? guardService;
  final CommandClient? client;
  final ReconnectionFallbackService? reconnectionService;
  final PcReachabilityController? reachabilityController;

  const ConfigPage({
    super.key,
    this.discoverDevices,
    this.scanQr,
    this.pairingFlow = const PairingFlow(),
    this.troubleshooterService,
    this.guardService,
    this.client,
    this.reconnectionService,
    this.reachabilityController,
  });

  @override
  ConfigPageState createState() => ConfigPageState();
}

class ConfigPageState extends State<ConfigPage> {
  final _ipController = TextEditingController();
  bool _isLoading = false;
  bool _isCheckingAppUpdate = false;
  String? _appUpdateStatus;
  bool _autoOpenSharedUrls = false;
  List<DiscoveredCommandDevice> _discoveredDevices = [];
  bool _scanReturnedEmpty = false;

  BiometricGuardService get _guard =>
      widget.guardService ?? BiometricGuardService.instance;

  CommandClient? _resolveCommandClient() {
    if (widget.client != null) return widget.client;
    try {
      return Injector.get<CommandClient>();
    } catch (_) {
      return null;
    }
  }

  PcReachabilityController? _resolveReachability() =>
      widget.reachabilityController ?? tryResolvePcReachabilityController();

  @override
  void initState() {
    super.initState();
    _loadIP();
    _loadAutoOpenSharedUrls();
  }

  Future<void> _loadAutoOpenSharedUrls() async {
    if (kIsWeb) return;
    final enabled = await SharePushHandler.isAutoOpenUrlsEnabled();
    if (!mounted) return;
    setState(() => _autoOpenSharedUrls = enabled);
  }

  List<SavedPc> _pcs = [];

  Future<void> _loadIP() async {
    final prefs = await SharedPreferences.getInstance();
    var pcs = await PcStore.load();
    // PC migrado da versão antiga ainda sem nome: pergunta ao PC em uso.
    final current = pcs.where((p) => p.id == PcStore.currentId).firstOrNull;
    if (current != null &&
        (current.name == 'PC' || current.name == current.ip)) {
      await fetchPcName(current);
      pcs = await PcStore.load();
    }
    if (!mounted) return;
    setState(() {
      _pcs = pcs;
      _ipController.text = prefs.getString(Constants.ipAddrKey) ?? '';
    });
    unawaited(_resolveReachability()?.refresh(pcs));
  }

  Future<void> _refreshPcs() async {
    await _loadIP();
    await _resolveReachability()?.refresh(_pcs, force: true);
  }

  Future<void> _wakeOrConfigurePc(SavedPc pc) async {
    final reachability = _resolveReachability();
    if (pc.hasWakeOnLan) {
      await wakePcWithFeedback(
        context: context,
        pc: pc,
        reachabilityController: reachability,
      );
      return;
    }
    await configureAndOptionallyWakePc(
      context: context,
      pc: pc,
      reachabilityController: reachability,
      onPcUpdated: (_) => _loadIP(),
    );
  }

  String? _effectiveLanIp(SavedPc pc) {
    final explicit = pc.lanIp?.trim();
    if (explicit != null && explicit.isNotEmpty) return explicit;
    final fallback = pc.ip.trim();
    if (fallback.isNotEmpty &&
        !ReconnectionFallbackService.isTailscaleIp(fallback)) {
      return fallback;
    }
    return null;
  }

  String? _effectiveTailscaleIp(SavedPc pc) {
    final explicit = pc.tailscaleIp?.trim();
    if (explicit != null && explicit.isNotEmpty) return explicit;
    final fallback = pc.ip.trim();
    if (fallback.isNotEmpty &&
        ReconnectionFallbackService.isTailscaleIp(fallback)) {
      return fallback;
    }
    return null;
  }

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

  /// PCs pareados: tocar troca de PC; o menu renomeia, acorda ou esquece.
  Widget _buildPcList() {
    final connections = Injector.get<PcConnections>();
    final reachability = _resolveReachability();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AccessibleSectionHeader.section(title: tr('PCs pareados')),
        const SizedBox(height: 4),
        for (final pc in _pcs)
          Watch((context) {
            final isCurrent = pc.id == PcStore.currentId;
            final service = connections.forPc(pc.id);
            final status = service?.connectionStatus.watch(context);
            final lastSeen = service?.lastSeen.watch(context);
            final stats = service?.systemStats.watch(context);
            final revoked = service?.isRevoked.watch(context) == true;
            final isLegacy = !kIsWeb && !pc.hasPinnedControl;
            final parallel = !isCurrent && service != null;

            final PcReachabilityStatus reachabilityStatus;
            if (reachability != null) {
              reachabilityStatus = reachability.statusFor(pc);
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
            final lanAddress = _effectiveLanIp(pc);
            final tailscaleAddress = _effectiveTailscaleIp(pc);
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
                    isActive: lanAddress != null && lanAddress == activeIp,
                  ),
                  _buildPcAddressRow(
                    context,
                    rowKey: Key('pc_tailscale_row_${pc.id}'),
                    icon: Icons.vpn_lock_outlined,
                    label: tr('Tailscale'),
                    address: tailscaleAddress,
                    port: displayPort,
                    isActive:
                        tailscaleAddress != null &&
                        tailscaleAddress == activeIp,
                  ),
                ],
              ),
              onTap: isCurrent ? null : () => switchToPc(context, pc),
              trailing: PopupMenuButton<String>(
                onSelected: (v) async {
                  if (v == 'rename') await _renamePc(pc);
                  if (v == 'update_ip') await _updatePcIp(pc);
                  if (v == 'wake') await _wakeOrConfigurePc(pc);
                  if (v == 'remove') await _removePc(pc);
                  if (v == 'connect') await connections.connectSecondary(pc);
                  if (v == 'disconnect') await connections.onPcRemoved(pc.id);
                  if (mounted) setState(() {});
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

  Future<void> _renamePc(SavedPc pc) async {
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
    if (name == null || name.isEmpty) return;
    await PcStore.rename(pc.id, name);
    unawaited(_loadIP());
  }

  Future<void> _updatePcIp(SavedPc pc) async {
    if (kIsWeb || !pc.hasPinnedControl) return;

    final initialLan = _effectiveLanIp(pc);
    final initialTailscale = _effectiveTailscaleIp(pc);

    final result = await showDialog<({String? lanIp, String? tailscaleIp})>(
      context: context,
      builder: (_) => _DualIpEditDialog(
        pcName: pc.name,
        initialLanIp: initialLan,
        initialTailscaleIp: initialTailscale,
      ),
    );
    if (result == null || !mounted) return;

    if (result.lanIp == initialLan && result.tailscaleIp == initialTailscale) {
      return;
    }

    final addressesToProbe = <String>[
      if (result.lanIp != null && result.lanIp != initialLan) result.lanIp!,
      if (result.tailscaleIp != null && result.tailscaleIp != initialTailscale)
        result.tailscaleIp!,
    ];

    if (addressesToProbe.isNotEmpty) {
      setState(() => _isLoading = true);
      String? failedIp;
      try {
        final fallback =
            widget.reconnectionService ?? ReconnectionFallbackService();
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
        if (mounted) {
          setState(() => _isLoading = false);
        }
      }

      if (!mounted) return;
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
      if (mounted) {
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

    final pcs = await PcStore.load();
    final activeWasTailscale = ReconnectionFallbackService.isTailscaleIp(pc.ip);
    final fallbackNextIp = activeWasTailscale
        ? (result.tailscaleIp ?? result.lanIp!)
        : (result.lanIp ?? result.tailscaleIp!);
    final updatedPc =
        pcs.where((p) => p.id == pc.id).firstOrNull ??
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
        final client = _resolveCommandClient();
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

    await _loadIP();
    if (mounted) {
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

  Future<void> _removePc(SavedPc pc) async {
    final authorized = await _guard.confirmAndAuthorizeCriticalAction(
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
    if (!authorized || !mounted) return;

    final wasCurrent = pc.id == PcStore.currentId;
    await PcStore.remove(pc.id);
    await Injector.get<PcConnections>().onPcRemoved(pc.id);
    _resolveReachability()?.onPcRemoved(pc.id);
    final next = await PcStore.current();
    if (!mounted) return;
    if (wasCurrent && next != null) {
      await switchToPc(context, next);
    } else {
      unawaited(_loadIP());
    }
  }

  Future<void> _openEncryptedBackup() async {
    final authorized = await _guard.confirmCriticalAction(
      context,
      actionTitle: tr('Acessar Backup Criptografado'),
    );
    if (!authorized || !mounted) return;
    final client = _resolveCommandClient();
    if (client == null) return;
    await EncryptedBackupSheet.show(context, client);
  }

  Future<void> _findServer() async {
    setState(() => _isLoading = true);
    try {
      final devices = widget.discoverDevices != null
          ? await widget.discoverDevices!()
          : await MdnsDiscoveryService()
              .discoverDevices(timeout: const Duration(seconds: 3));
      if (!mounted) return;
      setState(() {
        _discoveredDevices = devices;
        _scanReturnedEmpty = devices.isEmpty;
      });

      if (devices.isNotEmpty) {
        final first = devices.first;
        final isPaired = _findPairedPcForDevice(first) != null;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isPaired
                  ? tr('Encontrado: {server} ({ip})', {
                      'server': first.name,
                      'ip': first.ip,
                    })
                  : tr('Encontrado: {server} ({ip}) — toque para parear via QR', {
                      'server': first.name,
                      'ip': first.ip,
                    }),
            ),
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(tr('Nenhum PC Command encontrado na rede')),
            action: SnackBarAction(
              label: tr('Diagnosticar'),
              onPressed: _openTroubleshooter,
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(friendlyPcError(e))),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  SavedPc? _findPairedPcForDevice(DiscoveredCommandDevice dev) {
    for (final pc in _pcs) {
      if ((pc.ip == dev.ip || pc.lanIp == dev.ip) &&
          pc.apiKey != null &&
          pc.apiKey!.isNotEmpty) {
        return pc;
      }
    }
    return null;
  }

  void _openTroubleshooter() {
    final activePc = _pcs.where((p) => p.id == PcStore.currentId).firstOrNull;
    final typedIp = kIsWeb ? _ipController.text.trim() : '';
    showConnectionTroubleshooterSheet(
      context: context,
      pc: activePc,
      targetIp: typedIp.isNotEmpty ? typedIp : activePc?.ip,
      service: widget.troubleshooterService,
      onRepairWithQr: () => _pairWithQr(
        hintOverride: tr(
          'Escaneie o novo QR no PC para atualizar o certificado e a credencial',
        ),
      ),
    );
  }

  Future<void> _checkAppUpdate() async {
    if (_isCheckingAppUpdate) return;
    setState(() => _isCheckingAppUpdate = true);
    try {
      final update = await checkForAppUpdate();
      if (!mounted) return;
      if (!update.isAvailable) {
        final message = tr('Você já está na versão mais recente ({version}).', {
          'version': update.currentVersion,
        });
        setState(() => _appUpdateStatus = message);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(message)));
        return;
      }

      setState(() {
        _appUpdateStatus = tr('Atualização disponível: {version}', {
          'version': update.latestVersion,
        });
      });
      final shouldDownload = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(tr('Atualização disponível')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                tr('Versão atual: {version}', {
                  'version': update.currentVersion,
                }),
              ),
              Text(
                tr('Nova versão: {version}', {'version': update.latestVersion}),
              ),
              const SizedBox(height: 12),
              Text(
                tr(
                  'O APK será baixado no navegador. Ao terminar, abra o arquivo baixado e confirme a instalação.',
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(tr('Cancelar')),
            ),
            FilledButton.icon(
              onPressed: () => Navigator.pop(dialogContext, true),
              icon: const Icon(Icons.download),
              label: Text(tr('Baixar APK')),
            ),
          ],
        ),
      );
      if (shouldDownload != true || !mounted) return;
      try {
        final opened = await launchUrl(
          update.apkUrl,
          mode: LaunchMode.externalApplication,
        );
        if (!opened && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(tr('Não foi possível abrir o download do APK.')),
            ),
          );
        }
      } catch (_) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(tr('Não foi possível abrir o download do APK.')),
            ),
          );
        }
      }
    } catch (_) {
      if (!mounted) return;
      final message = tr('Não foi possível verificar atualizações agora.');
      setState(() => _appUpdateStatus = message);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    } finally {
      if (mounted) setState(() => _isCheckingAppUpdate = false);
    }
  }

  @visibleForTesting
  Future<void> saveAndGoBack({String? ipOverride}) {
    if (ipOverride != null) {
      _ipController.text = ipOverride;
    }
    return _saveAndGoBack();
  }

  Future<void> _saveAndGoBack() async {
    var ip = _ipController.text.trim();
    if (ip.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('Por favor insira um IP válido'))),
      );
      return;
    }

    // Basic Sanitization
    ip = ip.replaceAll('http://', '').replaceAll('https://', '');
    if (ip.endsWith('/')) ip = ip.substring(0, ip.length - 1);

    // Check for port
    String port;
    String host;
    if (ip.contains(':')) {
      final sep = ip.indexOf(':');
      host = ip.substring(0, sep);
      port = ip.substring(sep + 1);
    } else {
      host = ip;
      port = Constants.defaultPort;
    }

    if (!kIsWeb) {
      final existing = await PcStore.load();
      final matched = existing
          .where(
            (p) =>
                (p.ip == host || p.lanIp == host || p.tailscaleIp == host) &&
                (p.port == port || p.controlPort == port) &&
                p.hasPinnedControl,
          )
          .firstOrNull;
      if (matched == null) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                tr(
                  'Pareie pelo QR no PC para ativar HTTPS seguro e credencial do dispositivo.',
                ),
              ),
            ),
          );
        }
        return;
      }

      await PcStore.select(matched);
      unawaited(fetchPcName(matched));

      final client = Injector.get<CommandClient>();
      configureCommandClientForPc(client, matched);

      final signalR = Injector.get<SignalRService>();
      await signalR.updateUrl(
        matched.baseUrl,
        bearerToken: matched.controlCredential,
        certificatePin: matched.controlCertificatePin,
      );

      if (mounted) {
        Navigator.of(context).pushReplacementNamed('/home');
      }
      return;
    }

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(Constants.ipAddrKey, ip); // Save raw IP for UI
    await prefs.setString(
      Constants.portKey,
      port,
    ); // persiste a porta p/ o splash
    final apiKey = prefs.getString(
      Constants.apiKeyKey,
    ); // mantém a chave do pareamento
    final pc = await PcStore.upsert(ip: host, port: port, apiKey: apiKey);

    unawaited(fetchPcName(pc));

    // Update Singletons immediately
    final client = Injector.get<CommandClient>();
    configureCommandClientForPc(client, pc);

    final signalR = Injector.get<SignalRService>();
    if (pc.hasPinnedControl) {
      await signalR.updateUrl(
        pc.baseUrl,
        bearerToken: pc.controlCredential,
        certificatePin: pc.controlCertificatePin,
      );
    } else {
      await signalR.updateUrl(
        pc.baseUrl,
        apiKey: pc.apiKey,
      );
    }

    if (mounted) {
      Navigator.of(context).pushReplacementNamed('/home');
    }
  }

  @visibleForTesting
  Future<void> saveManualIpForTest(String ip) {
    _ipController.text = ip;
    return _saveAndGoBack();
  }

  Future<void> _pairWithQr({
    String? hintOverride,
    String? fallbackHost,
    int? fallbackHttpPort,
    String? fallbackPcName,
  }) async {
    final result = widget.scanQr != null
        ? await widget.scanQr!(context, hintOverride: hintOverride)
        : await Navigator.of(context).push<String>(
            MaterialPageRoute(
              builder: (_) => QrScanPage(hintOverride: hintOverride),
            ),
          );
    if (result == null || !mounted) return;
    if (result == QrScanPage.pinFallbackResult) {
      await _pairWithPin(
        initialHost: fallbackHost,
        initialHttpPort: fallbackHttpPort,
        pcName: fallbackPcName,
      );
      return;
    }

    await widget.pairingFlow.handleScannedQr(
      context,
      result,
      onUpdated: _loadIP,
    );
  }

  Future<void> _pairWithPin({
    String? initialHost,
    int? initialHttpPort,
    String? pcName,
  }) async {
    await showPinPairingSheet(
      context,
      pairingFlow: widget.pairingFlow,
      initialHost: initialHost,
      initialHttpPort: initialHttpPort,
      pcName: pcName,
      discoveredDevices: _discoveredDevices,
      onUpdated: _loadIP,
    );
  }

  Widget _buildLegacyRePairingBanner() {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Card(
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
                Icon(Icons.security_update_warning, color: colors.onErrorContainer),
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
              onPressed: () => _pairWithQr(
                hintOverride: tr('Escaneie o novo QR no PC para ativar HTTPS'),
              ),
              icon: const Icon(Icons.qr_code_scanner),
              label: Text(tr('Re-parear com QR')),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasLegacyProfile =
        !kIsWeb && _pcs.any((pc) => !pc.hasPinnedControl);
    final activePc = _pcs.where((p) => p.id == PcStore.currentId).firstOrNull;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Configuração'))),
      body: RefreshIndicator(
        onRefresh: _refreshPcs,
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(16.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (hasLegacyProfile) _buildLegacyRePairingBanner(),
              if (_pcs.isNotEmpty) ...[
                _buildPcList(),
                const Divider(height: 24),
              ],
              if (kIsWeb) ...[
                TextField(
                  controller: _ipController,
                  decoration: InputDecoration(
                    labelText: tr('IP do Servidor'),
                    hintText: '192.168.x.x',
                  ),
                ),
                const SizedBox(height: 16),
              ],
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  key: const ValueKey('config_pair_qr_button'),
                  onPressed: _pairWithQr,
                  icon: const Icon(Icons.qr_code_scanner),
                  label: Text(
                    tr('Parear (QR)'),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  key: const ValueKey('config_pair_pin_button'),
                  onPressed: _pairWithPin,
                  icon: const Icon(Icons.pin),
                  label: Text(tr('Parear com PIN ou código')),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              _isLoading
                  ? const Center(child: CircularProgressIndicator())
                  : SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: _findServer,
                        icon: const Icon(Icons.search),
                        label: Text(tr('Pesquisar Servidor')),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 14),
                        ),
                      ),
                    ),
              if (kIsWeb) ...[
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: _saveAndGoBack,
                    child: Text(tr('Salvar')),
                  ),
                ),
              ],
              if (_discoveredDevices.isNotEmpty) ...[
                const SizedBox(height: 12),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    tr('PCs Encontrados na Rede (mDNS)'),
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold),
                  ),
                ),
                const SizedBox(height: 8),
                for (final dev in _discoveredDevices)
                  Builder(
                    builder: (context) {
                      final pairedPc = _findPairedPcForDevice(dev);
                      return Card(
                        margin: const EdgeInsets.only(bottom: 8),
                        child: ListTile(
                          dense: true,
                          leading: Icon(
                            Icons.computer,
                            color: Theme.of(context).colorScheme.primary,
                          ),
                          title: Text(
                            dev.name,
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                          subtitle: Text(
                            pairedPc != null
                                ? '${dev.ip}:${dev.port} · ${tr('Já pareado')}'
                                : '${dev.ip}:${dev.port} · ${tr('Escaneie o QR no PC para parear')}',
                          ),
                          onTap: () {
                            if (pairedPc != null) {
                              switchToPc(context, pairedPc);
                            } else {
                              _pairWithQr(
                                hintOverride: tr(
                                  'Escaneie o QR de pareamento exibido em {pc}',
                                  {'pc': dev.name},
                                ),
                                fallbackHost: dev.ip,
                                fallbackHttpPort: dev.port,
                                fallbackPcName: dev.name,
                              );
                            }
                          },
                          trailing: pairedPc != null
                              ? TextButton(
                                  onPressed: () => switchToPc(context, pairedPc),
                                  child: Text(tr('Usar')),
                                )
                              : Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    TextButton(
                                      key: ValueKey('mdns_pair_pin_${dev.ip}'),
                                      onPressed: () => _pairWithPin(
                                        initialHost: dev.ip,
                                        initialHttpPort: dev.port,
                                        pcName: dev.name,
                                      ),
                                      child: Text(tr('PIN')),
                                    ),
                                    TextButton(
                                      onPressed: () => _pairWithQr(
                                        hintOverride: tr(
                                          'Escaneie o QR de pareamento exibido em {pc}',
                                          {'pc': dev.name},
                                        ),
                                        fallbackHost: dev.ip,
                                        fallbackHttpPort: dev.port,
                                        fallbackPcName: dev.name,
                                      ),
                                      child: Text(tr('Parear (QR)')),
                                    ),
                                  ],
                                ),
                        ),
                      );
                    },
                  ),
              ],
              if (_scanReturnedEmpty && _discoveredDevices.isEmpty) ...[
                const SizedBox(height: 12),
                Builder(
                  builder: (context) {
                    final cmdColors = CommandColors.of(context);
                    return Card(
                      key: const ValueKey('empty_lan_scan_card'),
                      color: cmdColors.warning.withValues(alpha: 0.1),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                        side: BorderSide(
                          color: cmdColors.warning.withValues(alpha: 0.4),
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                Icon(
                                  Icons.wifi_find,
                                  color: cmdColors.warning,
                                  size: 20,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    tr('Nenhum PC encontrado na rede local'),
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 13,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              tr(
                                'Execute o diagnóstico guiado para verificar Wi-Fi, sub-rede, mDNS (UDP 5353) e portas da Bridge.',
                              ),
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                            const SizedBox(height: 8),
                            Align(
                              alignment: Alignment.centerRight,
                              child: FilledButton.tonalIcon(
                                key: const ValueKey(
                                  'run_diagnostics_empty_scan_button',
                                ),
                                onPressed: _openTroubleshooter,
                                icon: const Icon(Icons.troubleshoot, size: 16),
                                label: Text(tr('Executar Diagnóstico')),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ],
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  key: const ValueKey('config_troubleshooter_button'),
                  onPressed: _openTroubleshooter,
                  icon: const Icon(Icons.troubleshoot, size: 18),
                  label: Text(tr('Diagnóstico de Conexão')),
                ),
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const WelcomePage()),
                  ),
                  icon: const Icon(Icons.help_outline, size: 18),
                  label: Text(tr('Ainda não instalou no PC? Veja como')),
                ),
              ),
              const Divider(height: 32),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.palette_outlined),
                title: Text(tr('Aparência')),
                subtitle: Text(
                  tr('Tema, cores, estilo dos botões, vibração e idioma'),
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => const AppearanceSettingsPage(),
                  ),
                ),
              ),
              const Divider(height: 32),
              Text(
                tr('Backup'),
                style: Theme.of(context).textTheme.titleSmall,
              ),
              const SizedBox(height: 4),
              ListTile(
                key: const Key('config_encrypted_backup_tile'),
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.lock_outline),
                title: Text(tr('Backup Protegido por Senha')),
                subtitle: Text(
                  tr('Perfis, ícones, rotinas e permissões em um arquivo protegido por senha'),
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: _openEncryptedBackup,
              ),
              ExpansionTile(
                key: const Key('config_unencrypted_backup_disclosure'),
                initiallyExpanded: false,
                tilePadding: EdgeInsets.zero,
                childrenPadding: EdgeInsets.zero,
                shape: const Border(),
                collapsedShape: const Border(),
                title: Text(
                  tr('Backup sem senha (.command)'),
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                ),
                children: const [
                  BackupButtons(dense: false),
                ],
              ),
              const Divider(height: 32),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.extension_outlined),
                title: Text(tr('Integrações')),
                subtitle: Text(
                  tr(
                    'Discord, OBS, Twitch, YouTube, Spotify, Soundboard, Home Assistant e Tuya',
                  ),
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const IntegrationsPage()),
                ),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.notifications_active_outlined),
                title: Text(tr('Limiares de Alerta de Recursos')),
                subtitle: Text(
                  tr('Limites de CPU, RAM, temperatura, disco e bateria'),
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => const HealthAlertSettingsPage(),
                  ),
                ),
              ),
              if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
                ListTile(
                  key: const Key('config_notification_mirroring_tile'),
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.notifications_paused_outlined),
                  title: Text(tr('Espelhamento de Notificações')),
                  subtitle: Text(
                    tr('Enviar notificações de apps escolhidos para o Windows'),
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const NotificationMirroringSettingsPage(),
                    ),
                  ),
                ),
              if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
                ListTile(
                  key: const Key('config_call_audio_tile'),
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.phone_in_talk_outlined),
                  title: Text(tr('Pausar áudio do PC em ligações')),
                  subtitle: Text(
                    tr('Pausar mídia ou mutar o PC automaticamente ao receber ligações'),
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const CallAudioSettingsPage(),
                    ),
                  ),
                ),
              if (!kIsWeb)
                SwitchListTile(
                  key: const Key('config_auto_open_shared_urls_switch'),
                  contentPadding: EdgeInsets.zero,
                  secondary: const Icon(Icons.open_in_browser_outlined),
                  title: Text(tr('Abrir links recebidos automaticamente')),
                  subtitle: Text(
                    tr('Abre no navegador do celular assim que um link for enviado pelo PC'),
                  ),
                  value: _autoOpenSharedUrls,
                  onChanged: (value) async {
                    setState(() => _autoOpenSharedUrls = value);
                    await SharePushHandler.setAutoOpenUrlsEnabled(value);
                  },
                ),
              const Divider(height: 32),
              Align(
                alignment: Alignment.centerLeft,
                child: Semantics(
                  header: true,
                  child: Text(
                    tr('Segurança e Integridade'),
                    key: const Key('config_security_integrity_header'),
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              SecurityCenterCard(
                client: _resolveCommandClient(),
                guardService: widget.guardService,
                currentDeviceId: activePc?.controlDeviceId,
                showEncryptedBackupButton: false,
              ),
              if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) ...[
                const SizedBox(height: 12),
                ListTile(
                  key: const Key('config_app_updates_tile'),
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.system_update_alt),
                  title: Text(tr('Atualizações do aplicativo')),
                  subtitle: Text(
                    _appUpdateStatus ??
                        tr(
                          'Verifique e baixe a versão mais recente do Command.',
                        ),
                  ),
                  trailing: _isCheckingAppUpdate
                      ? const SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : TextButton(
                          onPressed: _checkAppUpdate,
                          child: Text(tr('Verificar agora')),
                        ),
                  onTap: _isCheckingAppUpdate ? null : _checkAppUpdate,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _ipController.dispose();
    super.dispose();
  }
}

class _DualIpEditDialog extends StatefulWidget {
  final String pcName;
  final String? initialLanIp;
  final String? initialTailscaleIp;

  const _DualIpEditDialog({
    required this.pcName,
    required this.initialLanIp,
    required this.initialTailscaleIp,
  });

  @override
  State<_DualIpEditDialog> createState() => _DualIpEditDialogState();
}

class _DualIpEditDialogState extends State<_DualIpEditDialog> {
  late final TextEditingController _lanCtrl;
  late final TextEditingController _tailscaleCtrl;
  String? _lanError;
  String? _tailscaleError;
  String? _formError;

  @override
  void initState() {
    super.initState();
    _lanCtrl = TextEditingController(text: widget.initialLanIp ?? '');
    _tailscaleCtrl = TextEditingController(
      text: widget.initialTailscaleIp ?? '',
    );
  }

  @override
  void dispose() {
    _lanCtrl.dispose();
    _tailscaleCtrl.dispose();
    super.dispose();
  }

  String _sanitizeIpInput(String raw) {
    var value = raw
        .trim()
        .replaceAll('http://', '')
        .replaceAll('https://', '');
    if (value.endsWith('/')) {
      value = value.substring(0, value.length - 1);
    }
    if (value.contains(':')) {
      value = value.substring(0, value.indexOf(':'));
    }
    return value.trim();
  }

  void _submit() {
    final lan = _sanitizeIpInput(_lanCtrl.text);
    final tailscale = _sanitizeIpInput(_tailscaleCtrl.text);

    String? lanError;
    String? tailscaleError;
    String? formError;

    if (lan.isEmpty && tailscale.isEmpty) {
      formError = tr('Informe pelo menos um endereço (LAN ou Tailscale).');
    } else {
      if (lan.isNotEmpty && ReconnectionFallbackService.isTailscaleIp(lan)) {
        lanError = tr(
          'Endereços Tailscale (100.64.0.0/10) devem ir no campo Tailscale.',
        );
      }
      if (tailscale.isNotEmpty &&
          !ReconnectionFallbackService.isTailscaleIp(tailscale)) {
        tailscaleError = tr(
          'Informe um endereço Tailscale válido (faixa 100.64.0.0/10).',
        );
      }
    }

    if (formError != null || lanError != null || tailscaleError != null) {
      setState(() {
        _formError = formError;
        _lanError = lanError;
        _tailscaleError = tailscaleError;
      });
      return;
    }

    Navigator.pop(context, (
      lanIp: lan.isEmpty ? null : lan,
      tailscaleIp: tailscale.isEmpty ? null : tailscale,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Text(tr('Atualizar IP')),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              tr(
                'Atualize ou limpe os endereços LAN e Tailscale de "{pcName}". Novos endereços têm o certificado fixado verificado antes de salvar.',
                {'pcName': widget.pcName},
              ),
            ),
            const SizedBox(height: 12),
            LabeledTextField(
              key: const Key('update_pc_lan_ip_field'),
              controller: _lanCtrl,
              autofocus: true,
              labelText: tr('IP LAN'),
              hintText: '192.168.x.x',
              style: const TextStyle(
                fontFamily: 'monospace',
                fontFeatures: [FontFeature.tabularFigures()],
              ),
              decoration: InputDecoration(
                errorText: _lanError,
                errorMaxLines: 2,
                suffixIcon: _lanCtrl.text.isEmpty
                    ? null
                    : AccessibleIconButton(
                        key: const Key('btn_clear_lan_ip'),
                        icon: const Icon(Icons.clear),
                        tooltip: tr('Limpar IP LAN'),
                        onPressed: () {
                          _lanCtrl.clear();
                          setState(() {
                            _lanError = null;
                            _formError = null;
                          });
                        },
                      ),
              ),
              onChanged: (_) => setState(() {
                _lanError = null;
                _formError = null;
              }),
            ),
            const SizedBox(height: 12),
            LabeledTextField(
              key: const Key('update_pc_tailscale_ip_field'),
              controller: _tailscaleCtrl,
              labelText: tr('IP Tailscale'),
              hintText: '100.64.x.x',
              style: const TextStyle(
                fontFamily: 'monospace',
                fontFeatures: [FontFeature.tabularFigures()],
              ),
              decoration: InputDecoration(
                errorText: _tailscaleError,
                errorMaxLines: 2,
                suffixIcon: _tailscaleCtrl.text.isEmpty
                    ? null
                    : AccessibleIconButton(
                        key: const Key('btn_clear_tailscale_ip'),
                        icon: const Icon(Icons.clear),
                        tooltip: tr('Limpar IP Tailscale'),
                        onPressed: () {
                          _tailscaleCtrl.clear();
                          setState(() {
                            _tailscaleError = null;
                            _formError = null;
                          });
                        },
                      ),
              ),
              onChanged: (_) => setState(() {
                _tailscaleError = null;
                _formError = null;
              }),
            ),
            if (_formError != null) ...[
              const SizedBox(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.error_outline,
                    size: 16,
                    color: colorScheme.error,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      _formError!,
                      style: TextStyle(
                        fontSize: 12,
                        color: colorScheme.error,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('Cancelar')),
        ),
        FilledButton(
          key: const Key('btn_confirm_update_pc_ip'),
          onPressed: _submit,
          child: Text(tr('Verificar e salvar')),
        ),
      ],
    );
  }
}
