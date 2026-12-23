import 'dart:async';
import 'dart:io';

import 'package:command/core/core.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../config/pairing_flow.dart';
import '../config/qr_scan_page.dart';
import '../connection/connection_troubleshooter_sheet.dart';
import '../connection/pc_reachability_widgets.dart';
import '../connection/pc_store.dart';
import '../connection/reconnection_fallback_service.dart';
import '../routines/routine_execution_sheet.dart';
import '../routines/routine_shortcut_store.dart';
import '../services/android_background_bridge.dart';
import '../services/android_shortcut_service.dart';
import '../services/biometric_guard_service.dart';
import '../services/health_alert_service.dart';
import '../services/signalr_service.dart';
import '../services/wake_on_lan_service.dart';
import '../transfers/android_share_upload_helper.dart';
import '../transfers/share_text_sheet.dart';
import 'friendly_pc_error.dart';
import 'pc_dashboard_card.dart';
import 'pc_detail_page.dart';
import 'pc_overview_controller.dart';
import 'pc_overview_controller_owner_mixin.dart';
import 'pc_switcher_modal.dart';
import 'status_health_alerts_banner.dart';
import 'status_metric_card.dart';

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
  bool _shareReady = false;
  bool _shortcutReady = false;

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
        if (mounted) {
          overviewController.healthAlertService.evaluate(stats);
        }
      });
    });
  }

  @override
  void initState() {
    super.initState();
    widget.shortcutRequestNotifier?.addListener(_onShortcutRequestChanged);
    _registerHealthAlertEffect();
    if (!kIsWeb && Platform.isAndroid) {
      androidShareUploadChannel.setMethodCallHandler((call) async {
        if (call.method == 'pending' && _shareReady) {
          await _receiveSharedFiles();
        }
      });
    }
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
    if (oldWidget.shortcutRequestNotifier != widget.shortcutRequestNotifier) {
      oldWidget.shortcutRequestNotifier?.removeListener(
        _onShortcutRequestChanged,
      );
      widget.shortcutRequestNotifier?.addListener(_onShortcutRequestChanged);
      if (_shortcutReady) _consumePendingShortcutRequest();
    }
  }

  Future<void> _initialize() async {
    await overviewController.initialize();
    unawaited(
      tryResolvePcReachabilityController()?.refresh(
        overviewController.savedPcs,
      ),
    );
    _shareReady = true;
    _shortcutReady = true;
    if (!kIsWeb && Platform.isAndroid) {
      unawaited(_receiveSharedFiles());
    }
    _consumePendingShortcutRequest();
  }

  @override
  void dispose() {
    widget.shortcutRequestNotifier?.removeListener(_onShortcutRequestChanged);
    _healthAlertCleanup?.call();
    _healthAlertCleanup = null;
    if (!kIsWeb && Platform.isAndroid) {
      androidShareUploadChannel.setMethodCallHandler(null);
    }
    super.dispose();
  }

  void _onShortcutRequestChanged() {
    if (!_shortcutReady) return;
    _consumePendingShortcutRequest();
  }

  static bool _isStatusShortcut(AndroidShortcutAction action) =>
      action == AndroidShortcutAction.statusPc ||
      action == AndroidShortcutAction.workMode ||
      action == AndroidShortcutAction.wakeOnLan;

  void _consumePendingShortcutRequest() {
    final notifier = widget.shortcutRequestNotifier;
    final request = notifier?.value;
    if (request == null || !mounted || !_isStatusShortcut(request.action)) {
      return;
    }
    notifier!.value = null;
    unawaited(_executeShortcutRequest(request));
  }

  Future<void> _executeShortcutRequest(AndroidShortcutRequest request) async {
    if (!mounted) return;
    switch (request.action) {
      case AndroidShortcutAction.statusPc:
        await overviewController.loadPc();
        await overviewController.loadAppsAndJobs();
        return;
      case AndroidShortcutAction.workMode:
        await _executeWorkModeShortcut(routineId: request.routineId);
        return;
      case AndroidShortcutAction.wakeOnLan:
        await _executeWakeOnLanShortcut();
        return;
      case AndroidShortcutAction.captureScreen:
      case AndroidShortcutAction.openActions:
      case AndroidShortcutAction.openAudio:
      case AndroidShortcutAction.wolSetup:
      case AndroidShortcutAction.deckButton:
        return;
    }
  }

  Future<void> _executeWorkModeShortcut({String? routineId}) async {
    final client = overviewController.targetClient;
    if (client == null) {
      showShareErrorSnackBar(
        context,
        tr('Nenhum PC pareado para executar a rotina.'),
      );
      return;
    }

    final pcId = overviewController.targetPc?.id;
    final explicitId = routineId?.trim();
    final effectiveId = (explicitId != null && explicitId.isNotEmpty)
        ? explicitId
        : await RoutineShortcutStore.getBoundRoutineId(pcId: pcId);

    if (effectiveId == null || effectiveId.isEmpty) {
      widget.onOpenActionsTab?.call(promptRoutineBinding: true);
      if (mounted) {
        showShareErrorSnackBar(
          context,
          tr(
            'Nenhuma rotina vinculada ao Atalho Android. Escolha uma em Ações.',
          ),
        );
      }
      return;
    }

    try {
      final routines = await client.getRoutines();
      if (!mounted) return;
      final target = BackgroundActionExecutor.selectWorkModeRoutine(
        routines,
        preferredId: effectiveId,
      );
      if (target == null) {
        widget.onOpenActionsTab?.call(promptRoutineBinding: true);
        showShareErrorSnackBar(
          context,
          tr(
            'A rotina vinculada não foi encontrada no PC. Escolha outra em Ações.',
          ),
        );
        return;
      }

      final guard = widget.guardService ?? BiometricGuardService.instance;
      final result = await confirmAndExecuteRoutine(
        context: context,
        client: client,
        routine: target,
        guardService: guard,
        targetPcId: pcId,
        targetPcName: overviewController.targetPc?.name,
      );
      if (!mounted || result == null) return;

      showShareErrorSnackBar(
        context,
        tr('Rotina "{name}" executada.', {'name': target.name}),
      );
      unawaited(overviewController.fetchJobs());
    } catch (e) {
      if (mounted) {
        showShareErrorSnackBar(
          context,
          tr('Falha ao executar rotina: {error}', {
            'error': friendlyPcError(e),
          }),
        );
      }
    }
  }

  Future<void> _executeWakeOnLanShortcut() async {
    final pc = overviewController.targetPc;
    if (pc == null) {
      showShareErrorSnackBar(
        context,
        tr('Nenhum PC pareado para enviar Wake-on-LAN.'),
      );
      return;
    }
    final wol = pc.wolConfig;
    if (wol == null || !wol.isConfigured) {
      showShareErrorSnackBar(
        context,
        tr('Wake-on-LAN não configurado para {name}.', {'name': pc.name}),
      );
      return;
    }
    try {
      final sent = await WakeOnLanService.sendWakeOnLan(
        macAddress: wol.macAddress,
        broadcastIp: wol.broadcastIp,
        port: wol.wolPort,
        sender: widget.wakePacketSender,
      );
      if (mounted) {
        showShareErrorSnackBar(
          context,
          sent
              ? tr('Pacote Wake-on-LAN enviado para {name}.', {'name': pc.name})
              : tr('Falha ao enviar Wake-on-LAN para {name}.', {
                  'name': pc.name,
                }),
        );
      }
    } catch (e) {
      if (mounted) {
        showShareErrorSnackBar(
          context,
          tr('Falha ao enviar Wake-on-LAN para {name}.', {'name': pc.name}),
        );
      }
    }
  }

  Future<void> _receiveSharedFiles() async {
    if (!mounted || overviewController.uploadingInbound) return;
    overviewController.setUploadingInbound(true);
    try {
      while (mounted) {
        final source = await androidShareUploadChannel
            .invokeMapMethod<String, dynamic>('next');
        if (source == null) break;
        final isText = source['type'] == 'text';
        final client = overviewController.targetClient;
        if (client == null || !mounted) {
          if (!isText && source['id'] != null) {
            await releaseAndroidSharedFile(source['id'] as String);
          }
          if (client == null && mounted) {
            showShareErrorSnackBar(
              context,
              isText
                  ? tr('Pareie um PC e compartilhe o texto novamente.')
                  : tr('Pareie um PC e compartilhe o arquivo novamente.'),
            );
          }
          if (!mounted) return;
        } else if (isText) {
          final text = source['text'] as String? ?? '';
          if (text.isNotEmpty && mounted) {
            await _showTextShareSheet(
              client: client,
              target: overviewController.targetPc,
              text: text,
              subject: source['subject'] as String?,
            );
          }
        } else {
          await showAndroidShareUpload(
            context: context,
            source: source,
            client: client,
            targetPc: overviewController.targetPc,
            onCompleted: overviewController.fetchJobs,
          );
        }
      }
    } on MissingPluginException {
      // Android-only share receiver.
    } on PlatformException {
      if (mounted) {
        showShareErrorSnackBar(
          context,
          tr(
            'A origem não permite retomar a leitura. Salve uma cópia local e escolha-a no Command.',
          ),
        );
      }
    } finally {
      if (mounted) overviewController.setUploadingInbound(false);
    }
  }

  Future<void> _showTextShareSheet({
    required CommandClient client,
    required SavedPc? target,
    required String text,
    String? subject,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => ShareTextSheet(
        text: text,
        subject: subject,
        client: client,
        targetPc: target,
      ),
    );
  }

  Future<void> _handleSwitchPc(SavedPc pc) async {
    final switched = await overviewController.switchPc(pc);
    if (switched && mounted) {
      final status = StatusTheme.of(context);
      final snackFg = bestForegroundColor(status.success);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr('Alternado com sucesso para "{name}".', {'name': pc.name}),
            style: TextStyle(color: snackFg),
          ),
          backgroundColor: status.success,
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  void _openPcSwitcher(BuildContext context) {
    showPcSwitcherModal(
      context: context,
      savedPcs: overviewController.savedPcs,
      currentPc: overviewController.currentPc,
      onSelectPc: _handleSwitchPc,
      onPcUpdated: (_) => overviewController.loadPc(),
      onManagePcs: () => Navigator.of(context).pushNamed('/config'),
    );
  }

  Widget _buildNetworkAndUptimeStrip(
    SystemStats stats,
    ThemeData theme,
    CommandTheme cmd,
    StatusTheme status,
  ) {
    final networkSection = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          tr('Rede'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.labelMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 12,
          runSpacing: 4,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.arrow_downward, size: 14, color: status.success),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    '${stats.netDown.toStringAsFixed(1)} KB/s',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: cmd.telemetryStyle.copyWith(
                      fontWeight: FontWeight.w600,
                      fontSize: 12.5,
                    ),
                  ),
                ),
              ],
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.arrow_upward, size: 14, color: status.accent),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    '${stats.netUp.toStringAsFixed(1)} KB/s',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: cmd.telemetryStyle.copyWith(
                      fontWeight: FontWeight.w600,
                      fontSize: 12.5,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ],
    );

    Widget buildUptimeSection(CrossAxisAlignment alignment) => Column(
      crossAxisAlignment: alignment,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text(
          tr('Tempo ligado'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.labelMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          stats.formattedUptime,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: cmd.telemetryStyle.copyWith(
            fontWeight: FontWeight.w600,
            fontSize: 13,
          ),
        ),
      ],
    );
    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: cmd.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: cmd.border),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final textScale = MediaQuery.textScalerOf(context).scale(1.0);
            final stackVertically =
                constraints.maxWidth < 300 || textScale >= 1.3;
            if (stackVertically) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  networkSection,
                  Divider(height: 20, color: cmd.border),
                  buildUptimeSection(CrossAxisAlignment.start),
                ],
              );
            }
            return IntrinsicHeight(
              child: Row(
                children: [
                  Expanded(flex: 3, child: networkSection),
                  Container(
                    width: 1,
                    margin: const EdgeInsets.symmetric(horizontal: 12),
                    color: cmd.border,
                  ),
                  Flexible(
                    flex: 2,
                    child: buildUptimeSection(CrossAxisAlignment.end),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildPcDetailsEntryCard(
    BuildContext context,
    ThemeData theme,
    CommandTheme cmd,
  ) {
    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: cmd.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: cmd.border),
      ),
      child: AccessibleSurface(
        key: const ValueKey('pc_details_entry_card'),
        enableInkSplash: true,
        alignment: Alignment.centerLeft,
        borderRadius: BorderRadius.circular(16),
        onTap: () {
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => PcDetailPage(controller: overviewController),
            ),
          );
        },
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tr('Detalhes do PC'),
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      tr(
                        'Gráficos 60s, volumes de disco, processos e diagnóstico',
                      ),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                Icons.chevron_right,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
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
    final cmd = CommandTheme.of(context);
    final status = StatusTheme.of(context);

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
                  onPressed: () async {
                    await Navigator.of(context).pushNamed('/config');
                    await overviewController.loadPc();
                  },
                ),
              ],
            ),
      body: ListenableBuilder(
        listenable: overviewController,
        builder: (context, _) {
          return RefreshIndicator(
            onRefresh: () async {
              await overviewController.refreshAll();
              await tryResolvePcReachabilityController()?.refresh(
                overviewController.savedPcs,
                force: true,
              );
            },
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(16),
              children: [
                // 1. Unified PC status and target switcher card
                PcDashboardCard(
                  primaryPc: overviewController.currentPc,
                  secondaryPc: overviewController.secondaryPc,
                  primaryConnection: signalR,
                  secondaryConnection: overviewController.secondaryConnection,
                  targetPcId: overviewController.targetPc?.id,
                  onTargetSelected: _handleSwitchPc,
                  onConfigureWol: (pc) async {
                    await configureAndOptionallyWakePc(
                      context: context,
                      pc: pc,
                      onPcUpdated: (_) => overviewController.loadPc(),
                    );
                  },
                  latencyMs: overviewController.latencyMs,
                  jitterMs: overviewController.jitterMs,
                  onMeasureLatency: overviewController.measureLatency,
                  showInlineTelemetry: false,
                  totalSavedPcs: overviewController.savedPcs.length,
                  onOpenAllPcs: overviewController.savedPcs.length > 2
                      ? () => _openPcSwitcher(context)
                      : null,
                ),
                // 2. Conditional disconnected banner
                Watch((context) {
                  final isConnected =
                      signalR.connectionStatus.value == 'Connected';
                  if (isConnected) return const SizedBox.shrink();
                  final errorFg = StatusTheme.onTintedSurface(
                    status.error,
                    theme.colorScheme.surface,
                    tintAlpha: 0.12,
                  );
                  final troubleshootFg = StatusTheme.onTintedSurface(
                    status.warning,
                    theme.colorScheme.surface,
                    tintAlpha: 0.12,
                  );
                  final reconnectFg = StatusTheme.onTintedSurface(
                    status.accent,
                    theme.colorScheme.surface,
                    tintAlpha: 0.12,
                  );
                  final disconnectedTitle = tr('Command Bridge Desconectado');
                  final disconnectedDetail = tr(
                    'Tentando reconectar automaticamente. Verifique se o aplicativo está aberto no PC ou abra as configurações.',
                  );
                  return Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: AccessibleStatusRegion(
                      announcement: '$disconnectedTitle. $disconnectedDetail',
                      assertiveness: Assertiveness.assertive,
                      child: Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: status.error.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: status.error.withValues(alpha: 0.4),
                            width: 1.0,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                Icon(Icons.wifi_off, color: errorFg, size: 24),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        disconnectedTitle,
                                        style: TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 13,
                                          color: errorFg,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        disconnectedDetail,
                                        style: theme.textTheme.bodySmall
                                            ?.copyWith(
                                              color: theme
                                                  .colorScheme
                                                  .onSurfaceVariant,
                                              fontSize: 12,
                                            ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              alignment: WrapAlignment.end,
                              spacing: 8,
                              runSpacing: 4,
                              children: [
                                TextButton.icon(
                                  key: const ValueKey(
                                    'troubleshoot_bridge_button',
                                  ),
                                  style: TextButton.styleFrom(
                                    foregroundColor: troubleshootFg,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                    ),
                                  ),
                                  onPressed: () {
                                    showConnectionTroubleshooterSheet(
                                      context: context,
                                      pc:
                                          overviewController.targetPc ??
                                          overviewController.currentPc,
                                      onOpenSettings: () async {
                                        await Navigator.of(
                                          context,
                                        ).pushNamed('/config');
                                        await overviewController.loadPc();
                                      },
                                      onReconnect: overviewController.reconnect,
                                      onRepairWithQr: _repairWithQr,
                                    );
                                  },
                                  icon: const Icon(
                                    Icons.troubleshoot,
                                    size: 16,
                                  ),
                                  label: Text(tr('Diagnosticar')),
                                ),
                                TextButton.icon(
                                  style: TextButton.styleFrom(
                                    foregroundColor:
                                        theme.colorScheme.onSurfaceVariant,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                    ),
                                  ),
                                  onPressed: () async {
                                    await Navigator.of(
                                      context,
                                    ).pushNamed('/config');
                                    await overviewController.loadPc();
                                  },
                                  icon: const Icon(
                                    Icons.settings_outlined,
                                    size: 16,
                                  ),
                                  label: Text(tr('Configurações')),
                                ),
                                TextButton.icon(
                                  key: const ValueKey(
                                    'reconnect_bridge_button',
                                  ),
                                  style: TextButton.styleFrom(
                                    foregroundColor: reconnectFg,
                                    minimumSize: const Size(48, 48),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                    ),
                                  ),
                                  onPressed: overviewController.reconnect,
                                  icon: const Icon(Icons.refresh, size: 16),
                                  label: Text(tr('Reconectar')),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }),

                // 3. Conditional active health alerts banner
                ListenableBuilder(
                  listenable: overviewController.healthAlertService,
                  builder: (context, _) {
                    final alerts =
                        overviewController.healthAlertService.activeAlerts;
                    if (alerts.isEmpty) return const SizedBox.shrink();
                    return Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: StatusHealthAlertsBanner(
                        alerts: alerts,
                        onDismiss:
                            overviewController.healthAlertService.dismissAlert,
                      ),
                    );
                  },
                ),

                const SizedBox(height: 16),

                // 4. Adaptive Hardware Metrics Cards (CPU, RAM, Disco, GPU)
                Watch((context) {
                  final stats = signalR.systemStats.value;
                  final isConnected =
                      signalR.connectionStatus.value == 'Connected';
                  final lastUpdatedAt =
                      signalR.lastStatsAt.value ?? signalR.lastSeen.value;
                  final size = MediaQuery.sizeOf(context);
                  final textScale =
                      MediaQuery.textScalerOf(context).scale(14.0) / 14.0;
                  final isCompactLandscape =
                      size.width > size.height && size.height < 600;
                  return LayoutBuilder(
                    builder: (context, constraints) {
                      final int columns;
                      if (isCompactLandscape) {
                        columns = size.width < 600 && textScale >= 1.6 ? 2 : 4;
                      } else if (constraints.maxWidth < 320 ||
                          (size.width < 600 && textScale >= 1.3)) {
                        columns = 1;
                      } else {
                        columns = 2;
                      }
                      final cards = <Widget>[
                        StatusMetricCard(
                          title: 'CPU',
                          value: '${stats.cpuUsage.toStringAsFixed(1)}%',
                          subvalue: tr('Uso do processador'),
                          progress: (stats.cpuUsage / 100.0).clamp(0.0, 1.0),
                          icon: Icons.memory,
                          tempC: stats.cpuTempC,
                          showTempBadge: true,
                          isConnected: isConnected,
                          lastUpdatedAt: lastUpdatedAt,
                        ),
                        StatusMetricCard(
                          title: 'RAM',
                          value: '${stats.ramUsedPercent.toStringAsFixed(1)}%',
                          subvalue:
                              '${stats.ramUsedGb.toStringAsFixed(1)} / ${stats.ramTotalGb.toStringAsFixed(1)} GB',
                          progress: (stats.ramUsedPercent / 100.0).clamp(
                            0.0,
                            1.0,
                          ),
                          icon: Icons.storage,
                          isConnected: isConnected,
                          lastUpdatedAt: lastUpdatedAt,
                        ),
                        StatusMetricCard(
                          title: tr('Disco'),
                          value: '${stats.diskUsage.toStringAsFixed(1)}%',
                          subvalue:
                              '${(stats.diskTotalGb - stats.diskAvailableGb).toStringAsFixed(0)} / ${stats.diskTotalGb.toStringAsFixed(0)} GB',
                          progress: (stats.diskUsage / 100.0).clamp(0.0, 1.0),
                          icon: Icons.disc_full_outlined,
                          isConnected: isConnected,
                          lastUpdatedAt: lastUpdatedAt,
                        ),
                        StatusMetricCard(
                          title: 'GPU',
                          value: '${stats.gpuUsage.toStringAsFixed(1)}%',
                          subvalue: tr('Vídeo / 3D Engine'),
                          progress: (stats.gpuUsage / 100.0).clamp(0.0, 1.0),
                          icon: Icons.videogame_asset_outlined,
                          tempC: stats.gpuTempC,
                          showTempBadge: true,
                          isConnected: isConnected,
                          lastUpdatedAt: lastUpdatedAt,
                        ),
                      ];

                      final rows = <Widget>[];
                      for (var i = 0; i < cards.length; i += columns) {
                        final rowCards = cards.sublist(
                          i,
                          (i + columns).clamp(0, cards.length),
                        );
                        if (rows.isNotEmpty) {
                          rows.add(const SizedBox(height: 12));
                        }
                        if (columns == 1) {
                          rows.add(rowCards.first);
                        } else {
                          rows.add(
                            IntrinsicHeight(
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  for (var j = 0; j < rowCards.length; j++) ...[
                                    if (j > 0) const SizedBox(width: 12),
                                    Expanded(child: rowCards[j]),
                                  ],
                                  for (
                                    var j = rowCards.length;
                                    j < columns;
                                    j++
                                  ) ...[
                                    const SizedBox(width: 12),
                                    const Expanded(child: SizedBox.shrink()),
                                  ],
                                ],
                              ),
                            ),
                          );
                        }
                      }

                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: rows,
                      );
                    },
                  );
                }),

                const SizedBox(height: 16),

                // 5. Combined compact network & uptime strip
                Watch(
                  (context) => _buildNetworkAndUptimeStrip(
                    signalR.systemStats.value,
                    theme,
                    cmd,
                    status,
                  ),
                ),

                const SizedBox(height: 16),

                // 6. Detalhes do PC navigation entry
                _buildPcDetailsEntryCard(context, theme, cmd),
              ],
            ),
          );
        },
      ),
    );
  }
}
