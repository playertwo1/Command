import 'dart:async';
import 'dart:io';

import 'package:command/core/core.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../connection/pc_store.dart';
import '../connection/reconnection_fallback_service.dart';
import '../services/android_background_bridge.dart';
import '../services/android_shortcut_service.dart';
import '../services/health_alert_service.dart';
import '../services/signalr_service.dart';
import '../services/wake_on_lan_service.dart';
import '../transfers/share_receiver_sheet.dart';
import 'friendly_pc_error.dart';
import 'pc_dashboard_card.dart';
import 'pc_detail_page.dart';
import 'pc_overview_controller.dart';
import 'pc_switcher_modal.dart';
import 'status_health_alerts_banner.dart';
import 'thermal_color.dart';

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

  @override
  State<StatusPage> createState() => _StatusPageState();
}

class _StatusPageState extends State<StatusPage> {
  static const _shareUpload = MethodChannel('command/share_upload');

  PcOverviewController? _ownedController;
  void Function()? _healthAlertCleanup;
  bool _shareReady = false;
  bool _shortcutReady = false;

  PcOverviewController get _controller =>
      widget.controller ?? _ownedController!;

  void _registerHealthAlertEffect() {
    _healthAlertCleanup?.call();
    _healthAlertCleanup = null;
    final signalR = _controller.signalR;
    if (signalR == null) return;
    _healthAlertCleanup = effect(() {
      if (signalR.connectionStatus.value != 'Connected') return;
      final stats = signalR.systemStats.value;
      untracked(() {
        if (mounted) {
          _controller.healthAlertService.evaluate(stats);
        }
      });
    });
  }

  @override
  void initState() {
    super.initState();
    if (widget.controller == null) {
      _ownedController = PcOverviewController(
        signalRServiceOverride: widget.signalRService,
        clientOverride: widget.client,
        clientForPc: widget.clientForPc,
        healthAlertService: widget.healthAlertService,
        fallbackServiceOverride: widget.fallbackService,
      );
    }
    widget.shortcutRequestNotifier?.addListener(_onShortcutRequestChanged);
    _registerHealthAlertEffect();
    if (!kIsWeb && Platform.isAndroid) {
      _shareUpload.setMethodCallHandler((call) async {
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
      oldWidget.shortcutRequestNotifier?.removeListener(_onShortcutRequestChanged);
      widget.shortcutRequestNotifier?.addListener(_onShortcutRequestChanged);
      if (_shortcutReady) _consumePendingShortcutRequest();
    }
  }

  Future<void> _initialize() async {
    await _controller.initialize();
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
    if (!kIsWeb && Platform.isAndroid) _shareUpload.setMethodCallHandler(null);
    _ownedController?.dispose();
    super.dispose();
  }

  void _onShortcutRequestChanged() {
    if (!_shortcutReady) return;
    _consumePendingShortcutRequest();
  }

  void _consumePendingShortcutRequest() {
    final notifier = widget.shortcutRequestNotifier;
    final request = notifier?.value;
    if (request == null || !mounted) return;
    notifier!.value = null;
    unawaited(_executeShortcutRequest(request));
  }

  Future<void> _executeShortcutRequest(AndroidShortcutRequest request) async {
    if (!mounted) return;
    switch (request.action) {
      case AndroidShortcutAction.statusPc:
        await _controller.loadPc();
        await _controller.loadAppsAndJobs();
        return;
      case AndroidShortcutAction.captureScreen:
        if (_controller.targetClient == null) {
          _showShareError(tr('Nenhum PC conectado está selecionado.'));
          return;
        }
        await _controller.captureScreenshot();
        return;
      case AndroidShortcutAction.workMode:
        await _executeWorkModeShortcut(routineId: request.routineId);
        return;
      case AndroidShortcutAction.wakeOnLan:
        await _executeWakeOnLanShortcut();
        return;
    }
  }

  Future<void> _executeWorkModeShortcut({String? routineId}) async {
    final client = _controller.targetClient;
    if (client == null) {
      _showShareError(tr('Nenhum PC pareado para executar a rotina.'));
      return;
    }
    try {
      final routines = await client.getRoutines();
      if (routines.isEmpty) {
        _showShareError(tr('Nenhuma rotina salva encontrada no PC.'));
        return;
      }
      final target = BackgroundActionExecutor.selectWorkModeRoutine(
        routines,
        preferredId: routineId,
      );
      await client.executeRoutine(
        target.id,
        confirmed: true,
        deviceId: _controller.targetPc?.id,
      );
      _showShareError(tr('Rotina "{name}" executada.', {'name': target.name}));
      unawaited(_controller.fetchJobs());
    } catch (e) {
      _showShareError(
        tr('Falha ao executar rotina: {error}', {'error': friendlyPcError(e)}),
      );
    }
  }

  Future<void> _executeWakeOnLanShortcut() async {
    final pc = _controller.targetPc;
    if (pc == null) {
      _showShareError(tr('Nenhum PC pareado para enviar Wake-on-LAN.'));
      return;
    }
    final wol = pc.wolConfig;
    if (wol == null || !wol.isConfigured) {
      _showShareError(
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
      _showShareError(
        sent
            ? tr('Pacote Wake-on-LAN enviado para {name}.', {'name': pc.name})
            : tr('Falha ao enviar Wake-on-LAN para {name}.', {'name': pc.name}),
      );
    } catch (e) {
      _showShareError(
        tr('Falha ao enviar Wake-on-LAN para {name}.', {'name': pc.name}),
      );
    }
  }
  void _showShareError(String message) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message)),
      );
    }
  }

  Stream<List<int>> _readSharedFile(
    String id,
    int size,
    int start,
    int end,
  ) async* {
    while (start < end) {
      final length = end - start > 1048576 ? 1048576 : end - start;
      final bytes = await _shareUpload.invokeMethod<Uint8List>('read', {
        'id': id,
        'size': size,
        'offset': start,
        'length': length,
      });
      if (bytes == null || bytes.length != length) {
        throw const FormatException('O arquivo compartilhado foi alterado.');
      }
      yield bytes;
      start += length;
    }
  }

  Future<void> _receiveSharedFiles() async {
    if (!mounted || _controller.uploadingInbound) return;
    _controller.setUploadingInbound(true);
    try {
      while (mounted) {
        final source = await _shareUpload.invokeMapMethod<String, dynamic>(
          'next',
        );
        if (source == null) break;
        final client = _controller.targetClient;
        if (client == null) {
          await _shareUpload.invokeMethod<void>('release', {
            'id': source['id'],
          });
          _showShareError(tr('Pareie um PC e compartilhe o arquivo novamente.'));
        } else {
          final id = source['id'] as String;
          final size = source['length'] as int;
          try {
            if (!mounted) return;
            await showModalBottomSheet<void>(
              context: context,
              isScrollControlled: true,
              backgroundColor: Colors.transparent,
              builder: (_) => ShareReceiverSheet(
                fileName: source['name'] as String,
                fileSize: size,
                openRead: (start, end) =>
                    _readSharedFile(id, size, start, end),
                client: client,
                targetPc: _controller.targetPc,
                onCompleted: _controller.fetchJobs,
              ),
            );
          } finally {
            await _shareUpload.invokeMethod<void>('release', {'id': id});
          }
        }
      }
    } on MissingPluginException {
      // Android-only share receiver.
    } on PlatformException {
      _showShareError(
        tr(
          'A origem não permite retomar a leitura. Salve uma cópia local e escolha-a no Command.',
        ),
      );
    } finally {
      if (mounted) _controller.setUploadingInbound(false);
    }
  }

  Future<void> _handleSwitchPc(SavedPc pc) async {
    final switched = await _controller.switchPc(pc);
    if (switched && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr('Alternado com sucesso para "{name}".', {'name': pc.name}),
          ),
          backgroundColor: const Color(0xFF34D5A0),
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  void _openPcSwitcher(BuildContext context) {
    showPcSwitcherModal(
      context: context,
      savedPcs: _controller.savedPcs,
      currentPc: _controller.currentPc,
      onSelectPc: _handleSwitchPc,
      onManagePcs: () => Navigator.of(context).pushNamed('/config'),
    );
  }

  Widget _buildNetworkAndUptimeStrip(SystemStats stats, ThemeData theme) {
    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.35),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.4),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: IntrinsicHeight(
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tr('Rede'),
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
                            const Icon(
                              Icons.arrow_downward,
                              size: 14,
                              color: Color(0xFF34D5A0),
                            ),
                            const SizedBox(width: 4),
                            Text(
                              '${stats.netDown.toStringAsFixed(1)} KB/s',
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: 12.5,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                          ],
                        ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.arrow_upward,
                              size: 14,
                              color: Color(0xFFA78BFA),
                            ),
                            const SizedBox(width: 4),
                            Text(
                              '${stats.netUp.toStringAsFixed(1)} KB/s',
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: 12.5,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              Container(
                width: 1,
                margin: const EdgeInsets.symmetric(horizontal: 12),
                color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    tr('Tempo ligado'),
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    stats.formattedUptime,
                    style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPcDetailsEntryCard(BuildContext context, ThemeData theme) {
    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.35),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.4),
        ),
      ),
      child: InkWell(
        key: const ValueKey('pc_details_entry_card'),
        borderRadius: BorderRadius.circular(16),
        onTap: () {
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => PcDetailPage(controller: _controller),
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
                      tr('Gráficos 60s, volumes de disco, processos e diagnóstico'),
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

  @override
  Widget build(BuildContext context) {
    final signalR = _controller.signalR ?? Injector.get<SignalRService>();
    final theme = Theme.of(context);

    return Scaffold(
      floatingActionButton: FloatingActionButton(
        onPressed: widget.onToggleFullscreen,
        mini: true,
        backgroundColor: theme.colorScheme.surfaceContainerHighest.withValues(
          alpha: 0.7,
        ),
        foregroundColor: theme.colorScheme.onSurface,
        child: Icon(
          widget.isFullscreen ? Icons.fullscreen_exit : Icons.fullscreen,
        ),
      ),
      appBar: widget.isFullscreen
          ? null
          : AppBar(
              title: Text(
                tr('Início'),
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
                    await _controller.loadPc();
                  },
                ),
              ],
            ),
      body: ListenableBuilder(
        listenable: _controller,
        builder: (context, _) {
          return RefreshIndicator(
            onRefresh: _controller.refreshAll,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(16),
              children: [
                // 1. Unified PC status and target switcher card
                PcDashboardCard(
                  primaryPc: _controller.currentPc,
                  secondaryPc: _controller.secondaryPc,
                  primaryConnection: signalR,
                  secondaryConnection: _controller.secondaryConnection,
                  targetPcId: _controller.targetPc?.id,
                  onTargetSelected: _handleSwitchPc,
                  latencyMs: _controller.latencyMs,
                  jitterMs: _controller.jitterMs,
                  onMeasureLatency: _controller.measureLatency,
                  showInlineTelemetry: false,
                  totalSavedPcs: _controller.savedPcs.length,
                  onOpenAllPcs: _controller.savedPcs.length > 2
                      ? () => _openPcSwitcher(context)
                      : null,
                ),
                // 2. Conditional disconnected banner
                Watch((context) {
                  final isConnected =
                      signalR.connectionStatus.value == 'Connected';
                  if (isConnected) return const SizedBox.shrink();
                  return Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF87171).withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: const Color(0xFFF87171).withValues(alpha: 0.4),
                          width: 1.0,
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              const Icon(
                                Icons.wifi_off,
                                color: Color(0xFFF87171),
                                size: 24,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      tr('Command Bridge Desconectado'),
                                      style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 13,
                                        color: Color(0xFFF87171),
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      tr(
                                        'Tentando reconectar automaticamente. Verifique se o aplicativo está aberto no PC ou abra as configurações.',
                                      ),
                                      style: theme.textTheme.bodySmall?.copyWith(
                                        color:
                                            theme.colorScheme.onSurfaceVariant,
                                        fontSize: 11,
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
                                  await _controller.loadPc();
                                },
                                icon: const Icon(
                                  Icons.settings_outlined,
                                  size: 16,
                                ),
                                label: Text(tr('Configurações')),
                              ),
                              TextButton.icon(
                                style: TextButton.styleFrom(
                                  foregroundColor: const Color(0xFFA78BFA),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                  ),
                                ),
                                onPressed: _controller.reconnect,
                                icon: const Icon(Icons.refresh, size: 16),
                                label: Text(tr('Reconectar')),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  );
                }),

                // 3. Conditional active health alerts banner
                ListenableBuilder(
                  listenable: _controller.healthAlertService,
                  builder: (context, _) {
                    final alerts = _controller.healthAlertService.activeAlerts;
                    if (alerts.isEmpty) return const SizedBox.shrink();
                    return Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: StatusHealthAlertsBanner(
                        alerts: alerts,
                        onDismiss: _controller.healthAlertService.dismissAlert,
                      ),
                    );
                  },
                ),

                const SizedBox(height: 16),

                // 4. 2x2 Hardware Metrics Grid (CPU, RAM, Disco, GPU)
                Watch((context) {
                  final stats = signalR.systemStats.value;
                  return GridView.count(
                    crossAxisCount: 2,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    mainAxisSpacing: 12,
                    crossAxisSpacing: 12,
                    childAspectRatio: 1.25,
                    children: [
                      _MetricCard(
                        title: 'CPU',
                        value: '${stats.cpuUsage.toStringAsFixed(1)}%',
                        subvalue: tr('Uso do processador'),
                        progress: (stats.cpuUsage / 100.0).clamp(0.0, 1.0),
                        icon: Icons.memory,
                        theme: theme,
                        tempC: stats.cpuTempC,
                        showTempBadge: true,
                      ),
                      _MetricCard(
                        title: 'RAM',
                        value: '${stats.ramUsedPercent.toStringAsFixed(1)}%',
                        subvalue:
                            '${stats.ramUsedGb.toStringAsFixed(1)} / ${stats.ramTotalGb.toStringAsFixed(1)} GB',
                        progress: (stats.ramUsedPercent / 100.0).clamp(
                          0.0,
                          1.0,
                        ),
                        icon: Icons.storage,
                        theme: theme,
                      ),
                      _MetricCard(
                        title: tr('Disco'),
                        value: '${stats.diskUsage.toStringAsFixed(1)}%',
                        subvalue:
                            '${(stats.diskTotalGb - stats.diskAvailableGb).toStringAsFixed(0)} / ${stats.diskTotalGb.toStringAsFixed(0)} GB',
                        progress: (stats.diskUsage / 100.0).clamp(0.0, 1.0),
                        icon: Icons.disc_full_outlined,
                        theme: theme,
                      ),
                      _MetricCard(
                        title: 'GPU',
                        value: '${stats.gpuUsage.toStringAsFixed(1)}%',
                        subvalue: tr('Vídeo / 3D Engine'),
                        progress: (stats.gpuUsage / 100.0).clamp(0.0, 1.0),
                        icon: Icons.videogame_asset_outlined,
                        theme: theme,
                        tempC: stats.gpuTempC,
                        showTempBadge: true,
                      ),
                    ],
                  );
                }),

                const SizedBox(height: 16),

                // 5. Combined compact network & uptime strip
                Watch(
                  (context) => _buildNetworkAndUptimeStrip(
                    signalR.systemStats.value,
                    theme,
                  ),
                ),

                const SizedBox(height: 16),

                // 6. Detalhes do PC navigation entry
                _buildPcDetailsEntryCard(context, theme),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _MetricCard extends StatelessWidget {
  const _MetricCard({
    required this.title,
    required this.value,
    required this.subvalue,
    required this.progress,
    required this.icon,
    required this.theme,
    this.tempC,
    this.showTempBadge = false,
  });

  final String title;
  final String value;
  final String subvalue;
  final double progress;
  final IconData icon;
  final ThemeData theme;
  final double? tempC;
  final bool showTempBadge;

  Color _progressColor(double p) {
    if (p >= 0.9) return const Color(0xFFF87171);
    if (p >= 0.7) return const Color(0xFFF0B65F);
    return const Color(0xFFA78BFA);
  }

  Widget _buildTempBadge(double? temp) {
    final String text = temp != null ? '${temp.toStringAsFixed(0)}°C' : 'N/D';
    final Color color = thermalColor(temp);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withValues(alpha: 0.4), width: 0.8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.thermostat, size: 10, color: color),
          const SizedBox(width: 2),
          Text(
            text,
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.bold,
              color: color,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.35),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.4),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  title,
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (showTempBadge)
                  _buildTempBadge(tempC)
                else
                  Icon(icon, size: 16, color: theme.colorScheme.primary),
              ],
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  value,
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                    letterSpacing: -0.5,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subvalue,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    fontSize: 11,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 5,
                backgroundColor: theme.colorScheme.surfaceContainerHighest,
                valueColor: AlwaysStoppedAnimation<Color>(
                  _progressColor(progress),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
