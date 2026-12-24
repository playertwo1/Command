import 'dart:async';

import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';

import '../config/pairing_flow.dart';
import '../config/qr_scan_page.dart';
import '../connection/pc_reachability_widgets.dart';
import '../connection/pc_store.dart';
import '../connection/reconnection_fallback_service.dart';
import '../services/health_alert_service.dart';
import '../services/signalr_service.dart';
import 'pc_overview_controller.dart';
import 'pc_overview_controller_owner_mixin.dart';
import 'status_android_bridge_coordinator.dart';
import 'status_sections.dart';

export 'friendly_pc_error.dart' show friendlyPcError;

/// Focused Início tab (Command overview):
/// 1. Unified PC status & switcher card
/// 2. Conditional disconnected banner
/// 3. Conditional active health alerts banner
/// 4. 2x2 hardware metrics grid (CPU, RAM, Disco, GPU)
/// 5. Combined compact network & uptime strip
/// 6. Detalhes do PC drill-down entry
class StatusPage extends StatefulWidget {
  const StatusPage({
    super.key,
    required this.isFullscreen,
    required this.onToggleFullscreen,
    this.controller,
    this.signalRService,
    this.client,
    this.clientForPc,
    this.healthAlertService,
    this.shortcutRequestNotifier,
    this.wakePacketSender,
    this.fallbackService,
    this.guardService,
    this.onOpenActionsTab,
  });

  final bool isFullscreen;
  final VoidCallback onToggleFullscreen;
  final PcOverviewController? controller;
  final SignalRService? signalRService;
  final CommandClient? client;
  final CommandClient Function(SavedPc pc)? clientForPc;
  final HealthAlertService? healthAlertService;
  final ValueNotifier<AndroidShortcutRequest?>? shortcutRequestNotifier;
  final WakePacketSender? wakePacketSender;
  final ReconnectionFallbackService? fallbackService;
  final BiometricGuardService? guardService;
  final void Function({bool promptRoutineBinding})? onOpenActionsTab;

  @override
  State<StatusPage> createState() => _StatusPageState();
}

class _StatusPageState extends State<StatusPage>
    with PcOverviewControllerOwnerMixin<StatusPage> {
  void Function()? _healthAlertCleanup;
  late final StatusAndroidBridgeCoordinator _androidBridge;

  @override
  PcOverviewController? get externalOverviewController => widget.controller;

  @override
  SignalRService? get overviewSignalRService => widget.signalRService;

  @override
  CommandClient? get overviewClient => widget.client;

  @override
  CommandClient Function(SavedPc pc)? get overviewClientForPc =>
      widget.clientForPc;

  @override
  HealthAlertService? get overviewHealthAlertService =>
      widget.healthAlertService;

  @override
  ReconnectionFallbackService? get overviewFallbackService =>
      widget.fallbackService;

  @override
  bool get autoInitializeOwnedController => false;

  void _registerHealthAlertEffect() {
    _healthAlertCleanup?.call();
    _healthAlertCleanup = null;
    final signalR = overviewController.signalR;
    if (signalR == null) return;
    _healthAlertCleanup = effect(() {
      if (signalR.connectionStatus.value != 'Connected') return;
      final stats = signalR.systemStats.value;
      untracked(() {
        if (mounted) overviewController.healthAlertService.evaluate(stats);
      });
    });
  }

  @override
  void initState() {
    super.initState();
    _androidBridge = StatusAndroidBridgeCoordinator(
      getOverviewController: () => overviewController,
      getContext: () => context,
      isMounted: () => mounted,
      shortcutRequestNotifier: widget.shortcutRequestNotifier,
      guardService: widget.guardService,
      wakePacketSender: widget.wakePacketSender,
      onOpenActionsTab: widget.onOpenActionsTab,
    )..attach();
    _registerHealthAlertEffect();
    _initialize();
  }

  @override
  void didUpdateWidget(covariant StatusPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller ||
        oldWidget.signalRService != widget.signalRService ||
        oldWidget.healthAlertService != widget.healthAlertService) {
      _registerHealthAlertEffect();
    }
    _androidBridge.updateConfig(
      shortcutRequestNotifier: widget.shortcutRequestNotifier,
      guardService: widget.guardService,
      wakePacketSender: widget.wakePacketSender,
      onOpenActionsTab: widget.onOpenActionsTab,
    );
  }

  Future<void> _initialize() async {
    await overviewController.initialize();
    unawaited(
      tryResolvePcReachabilityController()?.refresh(
        overviewController.savedPcs,
      ),
    );
    _androidBridge.markReady();
  }

  @override
  void dispose() {
    _androidBridge.detach();
    _healthAlertCleanup?.call();
    _healthAlertCleanup = null;
    super.dispose();
  }

  Future<void> _handleSwitchPc(SavedPc pc) async {
    final switched = await overviewController.switchPc(pc);
    if (switched && mounted) {
      final status = StatusTheme.of(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr('Alternado com sucesso para "{name}".', {'name': pc.name}),
            style: TextStyle(color: bestForegroundColor(status.success)),
          ),
          backgroundColor: status.success,
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  Future<void> _openSettings() async {
    await Navigator.of(context).pushNamed('/config');
    await overviewController.loadPc();
  }

  Future<void> _repairWithQr() async {
    final rawQr = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => QrScanPage(
          hintOverride: tr(
            'Escaneie o novo QR no PC para atualizar o certificado e a credencial',
          ),
        ),
      ),
    );
    if (rawQr == null || !mounted) return;
    await const PairingFlow().handleScannedQr(
      context,
      rawQr,
      onUpdated: overviewController.loadPc,
    );
  }

  @override
  Widget build(BuildContext context) {
    final signalR =
        overviewController.signalR ?? Injector.get<SignalRService>();
    final theme = Theme.of(context);

    return Scaffold(
      floatingActionButton: FullscreenToggleFab(
        isFullscreen: widget.isFullscreen,
        onPressed: widget.onToggleFullscreen,
      ),
      appBar: widget.isFullscreen
          ? null
          : AppBar(
              title: Text(
                tr('Início'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              actions: [
                IconButton(
                  icon: const Icon(Icons.settings),
                  tooltip: tr('Configurações'),
                  onPressed: _openSettings,
                ),
              ],
            ),
      body: ListenableBuilder(
        listenable: overviewController,
        builder: (context, _) => StatusOverviewList(
          controller: overviewController,
          signalR: signalR,
          onSwitchPc: _handleSwitchPc,
          onOpenSettings: _openSettings,
          onRepairWithQr: _repairWithQr,
        ),
      ),
    );
  }
}
