import 'dart:async';

import 'package:command/core/core.dart';
import 'package:command/src/config/config_settings_sections.dart';
import 'package:command/src/config/mdns_discovery_section.dart';
import 'package:command/src/config/pairing_flow.dart';
import 'package:command/src/config/pc_switcher.dart';
import 'package:command/src/config/pin_pairing_sheet.dart';
import 'package:command/src/config/qr_scan_page.dart';
import 'package:command/src/config/saved_pcs_section.dart';
import 'package:command/src/connection/connection_troubleshooter_service.dart';
import 'package:command/src/connection/connection_troubleshooter_sheet.dart';
import 'package:command/src/connection/constants.dart';
import 'package:command/src/connection/pc_client_config.dart';
import 'package:command/src/connection/pc_reachability_controller.dart';
import 'package:command/src/connection/pc_reachability_widgets.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/connection/reconnection_fallback_service.dart';
import 'package:command/src/home/friendly_pc_error.dart';
import 'package:command/src/security/encrypted_backup_sheet.dart';
import 'package:command/src/security/pin_guard_prompts.dart';
import 'package:command/src/services/biometric_guard_service.dart';
import 'package:command/src/services/mdns_discovery_service.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:command/src/transfers/share_push_handler.dart';
import 'package:command/src/welcome/welcome_page.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
  bool _autoOpenSharedUrls = false;
  List<DiscoveredCommandDevice> _discoveredDevices = [];
  bool _scanReturnedEmpty = false;
  List<SavedPc> _pcs = [];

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

  @override
  void dispose() {
    _ipController.dispose();
    super.dispose();
  }

  Future<void> _loadAutoOpenSharedUrls() async {
    if (kIsWeb) return;
    final enabled = await SharePushHandler.isAutoOpenUrlsEnabled();
    if (!mounted) return;
    setState(() => _autoOpenSharedUrls = enabled);
  }

  Future<void> _loadIP() async {
    final prefs = await SharedPreferences.getInstance();
    var pcs = await PcStore.load();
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

  Future<void> _openEncryptedBackup({int initialTabIndex = 0}) async {
    final authorized = await _guard.confirmCriticalAction(
      context,
      actionTitle: initialTabIndex == 2
          ? tr('Backups Locais Agendados')
          : tr('Acessar Backup Criptografado'),
    );
    if (!authorized || !mounted) return;
    final client = _resolveCommandClient();
    if (client == null) return;
    await EncryptedBackupSheet.show(
      context,
      client,
      initialTabIndex: initialTabIndex,
    );
  }

  Future<void> _findServer() async {
    setState(() => _isLoading = true);
    try {
      final devices = widget.discoverDevices != null
          ? await widget.discoverDevices!()
          : await MdnsDiscoveryService().discoverDevices(
              timeout: const Duration(seconds: 3),
            );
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
                  : tr(
                      'Encontrado: {server} ({ip}) — toque para parear via QR',
                      {'server': first.name, 'ip': first.ip},
                    ),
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
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(friendlyPcError(e))));
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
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

  @visibleForTesting
  Future<void> saveAndGoBack({String? ipOverride}) {
    if (ipOverride != null) _ipController.text = ipOverride;
    return _saveAndGoBack();
  }

  @visibleForTesting
  Future<void> saveManualIpForTest(String ip) {
    _ipController.text = ip;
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

    ip = ip.replaceAll('http://', '').replaceAll('https://', '');
    if (ip.endsWith('/')) ip = ip.substring(0, ip.length - 1);

    final String host;
    final String port;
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
      configureCommandClientForPc(Injector.get<CommandClient>(), matched);
      await Injector.get<SignalRService>().updateUrl(
        matched.baseUrl,
        bearerToken: matched.controlCredential,
        certificatePin: matched.controlCertificatePin,
      );
      if (mounted) Navigator.of(context).pushReplacementNamed('/home');
      return;
    }

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(Constants.ipAddrKey, ip);
    await prefs.setString(Constants.portKey, port);
    final apiKey = prefs.getString(Constants.apiKeyKey);
    final pc = await PcStore.upsert(ip: host, port: port, apiKey: apiKey);

    unawaited(fetchPcName(pc));
    configureCommandClientForPc(Injector.get<CommandClient>(), pc);
    final signalR = Injector.get<SignalRService>();
    if (pc.hasPinnedControl) {
      await signalR.updateUrl(
        pc.baseUrl,
        bearerToken: pc.controlCredential,
        certificatePin: pc.controlCertificatePin,
      );
    } else {
      await signalR.updateUrl(pc.baseUrl, apiKey: pc.apiKey);
    }
    if (mounted) Navigator.of(context).pushReplacementNamed('/home');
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
      discoverDevices: widget.discoverDevices,
      onUpdated: _loadIP,
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasLegacyProfile = !kIsWeb && _pcs.any((pc) => !pc.hasPinnedControl);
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
              if (hasLegacyProfile)
                LegacyRePairingBanner(
                  onRepairWithQr: () => _pairWithQr(
                    hintOverride: tr(
                      'Escaneie o novo QR no PC para ativar HTTPS',
                    ),
                  ),
                ),
              if (_pcs.isNotEmpty) ...[
                SavedPcsSection(
                  pcs: _pcs,
                  reachabilityController: _resolveReachability(),
                  guard: _guard,
                  resolveCommandClient: _resolveCommandClient,
                  reconnectionService: widget.reconnectionService,
                  onReloadPcs: _loadIP,
                  onLoadingChanged: (loading) {
                    if (mounted) setState(() => _isLoading = loading);
                  },
                  onStateChanged: () {
                    if (mounted) setState(() {});
                  },
                ),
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
                  ? SectionStateView(
                      kind: SectionStateKind.loading,
                      title: tr('Pesquisando servidor...'),
                      padding: const EdgeInsets.symmetric(vertical: 8),
                    )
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
              MdnsDiscoverySection(
                discoveredDevices: _discoveredDevices,
                scanReturnedEmpty: _scanReturnedEmpty,
                findPairedPc: _findPairedPcForDevice,
                onPairWithQr: _pairWithQr,
                onPairWithPin: _pairWithPin,
                onOpenTroubleshooter: _openTroubleshooter,
              ),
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
              ConfigSettingsSections(
                onOpenEncryptedBackup: () =>
                    _openEncryptedBackup(initialTabIndex: 0),
                onOpenLocalBackups: () =>
                    _openEncryptedBackup(initialTabIndex: 2),
                autoOpenSharedUrls: _autoOpenSharedUrls,
                onAutoOpenSharedUrlsChanged: (value) async {
                  setState(() => _autoOpenSharedUrls = value);
                  await SharePushHandler.setAutoOpenUrlsEnabled(value);
                },
                client: _resolveCommandClient(),
                guardService: widget.guardService,
                currentDeviceId: activePc?.controlDeviceId,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
