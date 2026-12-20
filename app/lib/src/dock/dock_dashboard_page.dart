import 'dart:async';

import 'package:command/core/core.dart';
import 'package:command/src/home/friendly_pc_error.dart';
import 'package:command/src/security/pin_guard_prompts.dart';
import 'package:command/src/services/biometric_guard_service.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:material_ui/material_ui.dart';

enum _DockAction { lock, capture }

enum _DockFeedbackTone { success, error }

class _DockFeedback {
  final _DockFeedbackTone tone;
  final String message;

  const _DockFeedback({required this.tone, required this.message});
}

enum _FreshnessState { live, stale, offline, staticMode }

/// Painel horizontal compacto de alto contraste para uso do celular em dock/mesa (Onda v0.6 - W3).
class DockDashboardPage extends StatefulWidget {
  final SystemStats? _stats;
  final SystemStats? initialStats;
  final String pcName;
  final SignalRService? signalRService;
  final FutureOr<void> Function()? onLockPc;
  final FutureOr<void> Function()? onCaptureScreen;
  final DateTime Function()? nowProvider;
  final BiometricGuardService? guardService;

  const DockDashboardPage({
    super.key,
    SystemStats? stats,
    this.initialStats,
    required this.pcName,
    this.signalRService,
    this.onLockPc,
    this.onCaptureScreen,
    this.nowProvider,
    this.guardService,
  }) : _stats = stats;

  SystemStats get stats => initialStats ?? _stats ?? SystemStats();

  static const Duration staleThreshold = Duration(seconds: 10);

  static const Color primaryContainer = Color(0xFFB76DFF);
  static const Color darkBackground = Color(0xFF050408);
  static const Color metricCardBg = Color(0xFF1A1625);
  static const Color surfaceContainer = Color(0xFF211E29);
  static const Color buttonBg = Color(0xFF271E35);
  static const Color borderColor = Color(0xFF352B45);
  static const Color mutedText = Color(0xFFA99FB8);

  static Color _onDark(Color token) => ensureMinContrast(
    token,
    surfaceContainer,
    minRatio: kWcagMinNormalTextContrast,
  );
  static Color accentOf(BuildContext context) =>
      _onDark(StatusTheme.of(context).accent);
  static Color successOf(BuildContext context) =>
      _onDark(StatusTheme.of(context).success);
  static Color warningOf(BuildContext context) =>
      _onDark(StatusTheme.of(context).warning);
  static Color dangerOf(BuildContext context) =>
      _onDark(StatusTheme.of(context).error);

  @override
  State<DockDashboardPage> createState() => _DockDashboardPageState();
}

class _DockDashboardPageState extends State<DockDashboardPage> {
  SignalRService? _signalR;
  Timer? _clockTimer;
  late DateTime _now;
  _DockAction? _runningAction;
  _DockFeedback? _feedback;

  BiometricGuardService get _guard =>
      widget.guardService ?? BiometricGuardService.instance;

  DateTime _currentTime() => widget.nowProvider?.call() ?? DateTime.now();

  SignalRService? _resolveSignalR() {
    if (widget.signalRService != null) return widget.signalRService;
    try {
      return Injector.get<SignalRService>();
    } catch (_) {
      return null;
    }
  }

  @override
  void initState() {
    super.initState();
    _signalR = _resolveSignalR();
    _now = _currentTime();
    _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() {
        _now = _currentTime();
      });
    });
  }

  @override
  void didUpdateWidget(covariant DockDashboardPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.signalRService != widget.signalRService) {
      _signalR = _resolveSignalR();
    }
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    super.dispose();
  }

  bool _isEmptyStats(SystemStats s) {
    return s.cpuUsage == 0 &&
        s.ramUsage == 0 &&
        s.ramTotal == 0 &&
        s.gpuUsage == 0 &&
        s.uptimeSeconds == 0 &&
        s.cpuTempC == null &&
        s.gpuTempC == null;
  }

  String _formatClock(DateTime dt) {
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '$hh:$mm';
  }

  String get _effectivePcName =>
      widget.pcName.trim().isNotEmpty ? widget.pcName.trim() : 'Command PC';

  Future<void> _handleLockPc() async {
    final callback = widget.onLockPc;
    if (callback == null || _runningAction != null) return;

    final actionName = tr('Bloquear PC');
    final authorized = await _guard.confirmAndAuthorizeCriticalAction(
      context,
      actionTitle: actionName,
      confirmDialog: (dialogHostContext) async {
        final confirmed = await showDialog<bool>(
          context: dialogHostContext,
          builder: (ctx) => AlertDialog(
            backgroundColor: const Color(0xFF1A1829),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
            title: Text(
              tr('Confirmar Controle de Sessão'),
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.bold,
              ),
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tr(
                    'PC-alvo: {pcName}\nDeseja realmente executar "{actionName}"?',
                    {'pcName': _effectivePcName, 'actionName': actionName},
                  ),
                  style: TextStyle(
                    color: DockDashboardPage.accentOf(ctx),
                    fontWeight: FontWeight.bold,
                    fontSize: 14,
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  tr(
                    'Atenção: Ao bloquear ou suspender o PC, a captura de tela ficará indisponível até o desbloqueio local.',
                  ),
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 13,
                    height: 1.3,
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: Text(
                  tr('Cancelar'),
                  style: const TextStyle(color: Colors.white60),
                ),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: DockDashboardPage.accentOf(ctx),
                  foregroundColor: Colors.black,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                onPressed: () => Navigator.of(ctx).pop(true),
                child: Text(
                  tr('Confirmar Agora'),
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
        );
        return confirmed == true;
      },
    );

    if (!authorized || !mounted) return;

    setState(() {
      _runningAction = _DockAction.lock;
      _feedback = null;
    });

    try {
      await callback();
      if (!mounted) return;
      final timestamp = _formatClock(_currentTime());
      setState(() {
        _feedback = _DockFeedback(
          tone: _DockFeedbackTone.success,
          message: tr('PC bloqueado com sucesso · {time}', {'time': timestamp}),
        );
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _feedback = _DockFeedback(
          tone: _DockFeedbackTone.error,
          message: tr('Falha ao bloquear PC: {error}', {
            'error': friendlyPcError(e),
          }),
        );
      });
    } finally {
      if (mounted) {
        setState(() {
          _runningAction = null;
        });
      }
    }
  }

  Future<void> _handleCaptureScreen() async {
    final callback = widget.onCaptureScreen;
    if (callback == null || _runningAction != null) return;

    setState(() {
      _runningAction = _DockAction.capture;
      _feedback = null;
    });

    try {
      await callback();
      if (!mounted) return;
      final timestamp = _formatClock(_currentTime());
      setState(() {
        _feedback = _DockFeedback(
          tone: _DockFeedbackTone.success,
          message: tr('Captura de tela salva · {time}', {'time': timestamp}),
        );
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _feedback = _DockFeedback(
          tone: _DockFeedbackTone.error,
          message: friendlyScreenshotError(e),
        );
      });
    } finally {
      if (mounted) {
        setState(() {
          _runningAction = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: DockDashboardPage.darkBackground,
      body: SafeArea(
        child: Watch((context) {
          final fallbackStats = widget.initialStats ?? widget._stats;
          final signalR = _signalR;

          late final SystemStats stats;
          late final _FreshnessState freshnessState;
          Duration? sampleAge;

          if (signalR != null) {
            final liveStats = signalR.systemStats.value;
            final status = signalR.connectionStatus.value;
            final lastSeen = signalR.lastSeen.value;
            final isConnected = status == 'Connected';

            if (lastSeen != null) {
              final diff = _now.difference(lastSeen);
              sampleAge = diff.isNegative ? Duration.zero : diff;
            }

            final useFallback =
                lastSeen == null &&
                _isEmptyStats(liveStats) &&
                fallbackStats != null;
            stats = useFallback ? fallbackStats : liveStats;

            if (!isConnected) {
              freshnessState = _FreshnessState.offline;
            } else if (sampleAge == null ||
                sampleAge > DockDashboardPage.staleThreshold) {
              freshnessState = _FreshnessState.stale;
            } else {
              freshnessState = _FreshnessState.live;
            }
          } else {
            stats = fallbackStats ?? SystemStats();
            freshnessState = _FreshnessState.staticMode;
          }

          final isDisconnected = freshnessState == _FreshnessState.offline;
          final isStale =
              freshnessState == _FreshnessState.stale || isDisconnected;
          final isRunning = _runningAction != null;
          final canLock =
              !isRunning && !isDisconnected && widget.onLockPc != null;
          final canCapture =
              !isRunning && !isDisconnected && widget.onCaptureScreen != null;

          final timeStr = _formatClock(_now);
          final sourceFooter = _buildSourceFooter(freshnessState, sampleAge);
          final ramFooter = stats.ramTotalGb > 0
              ? '${stats.ramUsedGb.toStringAsFixed(1)} / ${stats.ramTotalGb.toStringAsFixed(0)} GB'
              : sourceFooter;

          final double? activeTemp = stats.cpuTempC ?? stats.gpuTempC;
          final bool hasTemp = activeTemp != null;
          final String tempValue = hasTemp
              ? '${activeTemp.toStringAsFixed(0)}°C'
              : 'N/A';
          final double tempRatio = hasTemp
              ? (activeTemp / 100.0).clamp(0.0, 1.0)
              : 0.0;
          final String tempFooter = stats.cpuTempC != null
              ? tr('Sensor CPU')
              : (stats.gpuTempC != null ? tr('Sensor GPU') : tr('Sem sensor'));

          final String? disabledReason = isDisconnected
              ? tr('PC desconectado. Ações indisponíveis até a reconexão.')
              : (widget.onLockPc == null && widget.onCaptureScreen == null)
              ? tr('Nenhum PC conectado está selecionado.')
              : null;

          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 1. Top Bar: PC Name, Uptime, Freshness Pill, Clock Pill & Exit
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(7),
                      decoration: BoxDecoration(
                        color: DockDashboardPage.accentOf(context).withValues(
                          alpha: 0.16,
                        ),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: DockDashboardPage.accentOf(context).withValues(
                            alpha: 0.35,
                          ),
                        ),
                      ),
                      child: Icon(
                        Icons.dock_outlined,
                        color: DockDashboardPage.accentOf(context),
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _effectivePcName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.bold,
                              fontSize: 16,
                            ),
                          ),
                          Text(
                            'Uptime: ${stats.formattedUptime}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: DockDashboardPage.mutedText,
                              fontSize: 11,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    _buildFreshnessPill(freshnessState, sampleAge),
                    const SizedBox(width: 8),
                    Container(
                      key: const ValueKey('dock_clock_pill'),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: DockDashboardPage.surfaceContainer,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: DockDashboardPage.borderColor,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.schedule,
                            color: DockDashboardPage.mutedText,
                            size: 14,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            timeStr,
                            key: const ValueKey('dock_clock_text'),
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w600,
                              fontSize: 13,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    IconButton(
                      icon: const Icon(
                        Icons.fullscreen_exit,
                        color: Colors.white70,
                        size: 20,
                      ),
                      tooltip: tr('Sair do Dock'),
                      style: IconButton.styleFrom(
                        backgroundColor: DockDashboardPage.surfaceContainer,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                          side: const BorderSide(
                            color: DockDashboardPage.borderColor,
                          ),
                        ),
                      ),
                      onPressed: () => Navigator.of(context).maybePop(),
                    ),
                  ],
                ),
                const SizedBox(height: 12),

                // 2. Main Center Area: Four Horizontal Telemetry Cards
                Expanded(
                  child: Row(
                    children: [
                      Expanded(
                        child: _buildMetricTile(
                          key: const ValueKey('dock_tile_cpu'),
                          label: 'CPU',
                          value: '${stats.cpuUsage.toStringAsFixed(1)}%',
                          icon: Icons.memory,
                          ratio: (stats.cpuUsage / 100.0).clamp(0.0, 1.0),
                          footer: sourceFooter,
                          isStale: isStale,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _buildMetricTile(
                          key: const ValueKey('dock_tile_ram'),
                          label: 'RAM',
                          value: '${stats.ramUsedPercent.toStringAsFixed(1)}%',
                          icon: Icons.storage,
                          ratio: (stats.ramUsedPercent / 100.0).clamp(0.0, 1.0),
                          footer: isStale ? sourceFooter : ramFooter,
                          isStale: isStale,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _buildMetricTile(
                          key: const ValueKey('dock_tile_gpu'),
                          label: 'GPU',
                          value: '${stats.gpuUsage.toStringAsFixed(1)}%',
                          icon: Icons.monitor,
                          ratio: (stats.gpuUsage / 100.0).clamp(0.0, 1.0),
                          footer: sourceFooter,
                          isStale: isStale,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _buildMetricTile(
                          key: const ValueKey('dock_tile_temp'),
                          label: 'TEMP',
                          value: tempValue,
                          icon: Icons.thermostat,
                          ratio: tempRatio,
                          footer: tempFooter,
                          isStale: isStale || !hasTemp,
                          progressKey: const ValueKey('dock_temp_progress'),
                        ),
                      ),
                    ],
                  ),
                ),

                // 3. Slim Inline Status / Action Feedback Strip
                if (_runningAction != null ||
                    _feedback != null ||
                    disabledReason != null) ...[
                  const SizedBox(height: 10),
                  _buildStatusStrip(disabledReason: disabledReason),
                ],
                const SizedBox(height: 10),

                // 4. Bottom Action Bar (3 buttons)
                Row(
                  children: [
                    Expanded(
                      child: ElevatedButton.icon(
                        key: const ValueKey('dock_btn_lock'),
                        icon: _runningAction == _DockAction.lock
                            ? SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: DockDashboardPage.accentOf(context),
                                ),
                              )
                            : const Icon(Icons.lock_outline, size: 18),
                        label: Text(
                          _runningAction == _DockAction.lock
                              ? tr('Bloqueando...')
                              : tr('Bloquear PC'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: DockDashboardPage.buttonBg,
                          foregroundColor: Colors.white,
                          disabledBackgroundColor:
                              DockDashboardPage.surfaceContainer,
                          disabledForegroundColor: Colors.white38,
                          padding: const EdgeInsets.symmetric(
                            vertical: 12,
                            horizontal: 8,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                            side: BorderSide(
                              color: canLock
                                  ? DockDashboardPage.accentOf(context)
                                  : DockDashboardPage.borderColor,
                            ),
                          ),
                          textStyle: const TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 13,
                          ),
                        ),
                        onPressed: canLock ? _handleLockPc : null,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: ElevatedButton.icon(
                        key: const ValueKey('dock_btn_capture'),
                        icon: _runningAction == _DockAction.capture
                            ? SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: DockDashboardPage.accentOf(context),
                                ),
                              )
                            : const Icon(Icons.screenshot_monitor, size: 18),
                        label: Text(
                          _runningAction == _DockAction.capture
                              ? tr('Capturando...')
                              : tr('Capturar Tela'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: DockDashboardPage.buttonBg,
                          foregroundColor: Colors.white,
                          disabledBackgroundColor:
                              DockDashboardPage.surfaceContainer,
                          disabledForegroundColor: Colors.white38,
                          padding: const EdgeInsets.symmetric(
                            vertical: 12,
                            horizontal: 8,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                            side: const BorderSide(
                              color: DockDashboardPage.borderColor,
                            ),
                          ),
                          textStyle: const TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 13,
                          ),
                        ),
                        onPressed: canCapture ? _handleCaptureScreen : null,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: ElevatedButton.icon(
                        key: const ValueKey('dock_btn_exit'),
                        icon: const Icon(Icons.close, size: 18),
                        label: Text(
                          tr('Sair do Dock'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: DockDashboardPage.surfaceContainer,
                          foregroundColor: DockDashboardPage.mutedText,
                          padding: const EdgeInsets.symmetric(
                            vertical: 12,
                            horizontal: 8,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                            side: BorderSide(
                              color: DockDashboardPage.borderColor.withValues(
                                alpha: 0.7,
                              ),
                            ),
                          ),
                          textStyle: const TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 13,
                          ),
                        ),
                        onPressed: () => Navigator.of(context).maybePop(),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          );
        }),
      ),
    );
  }

  String _buildSourceFooter(_FreshnessState state, Duration? age) {
    switch (state) {
      case _FreshnessState.live:
        final secs = age?.inSeconds ?? 0;
        return 'SignalR · ${secs}s';
      case _FreshnessState.stale:
        return age != null
            ? tr('Desatualizado · {s}s', {'s': age.inSeconds})
            : tr('Aguardando dados');
      case _FreshnessState.offline:
        return age != null
            ? tr('Offline · {s}s', {'s': age.inSeconds})
            : tr('Offline');
      case _FreshnessState.staticMode:
        return tr('Modo estático');
    }
  }

  Widget _buildFreshnessPill(_FreshnessState state, Duration? age) {
    late final Color accent;
    late final IconData icon;
    late final String label;

    switch (state) {
      case _FreshnessState.live:
        accent = DockDashboardPage.successOf(context);
        icon = Icons.check_circle;
        final secs = age?.inSeconds ?? 0;
        label = secs == 0
            ? tr('Ao vivo · agora')
            : tr('Ao vivo · há {s}s', {'s': secs});
      case _FreshnessState.stale:
        accent = DockDashboardPage.warningOf(context);
        icon = Icons.warning_amber_rounded;
        label = age != null
            ? tr('Desatualizado · há {s}s', {'s': age.inSeconds})
            : tr('Aguardando dados');
      case _FreshnessState.offline:
        accent = DockDashboardPage.dangerOf(context);
        icon = Icons.cloud_off_rounded;
        label = age != null
            ? tr('Offline · há {s}s', {'s': age.inSeconds})
            : tr('Offline');
      case _FreshnessState.staticMode:
        accent = DockDashboardPage.mutedText;
        icon = Icons.sensors_off_outlined;
        label = tr('Modo estático');
    }

    return Container(
      key: const ValueKey('dock_freshness_pill'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: DockDashboardPage.surfaceContainer,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: accent.withValues(alpha: 0.4)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: accent, size: 14),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(
              color: accent,
              fontSize: 11,
              fontWeight: FontWeight.w600,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStatusStrip({String? disabledReason}) {
    final String announcement;
    final Assertiveness assertiveness;
    final Widget strip;

    if (_runningAction != null) {
      final runningText = _runningAction == _DockAction.lock
          ? tr('Bloqueando PC...')
          : tr('Capturando tela...');
      announcement = runningText;
      assertiveness = Assertiveness.polite;
      strip = Container(
        key: const ValueKey('dock_feedback_strip'),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: DockDashboardPage.surfaceContainer,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: DockDashboardPage.accentOf(context).withValues(alpha: 0.45),
          ),
        ),
        child: Row(
          children: [
            SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: DockDashboardPage.accentOf(context),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                runningText,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      );
    } else if (_feedback != null) {
      final feedback = _feedback!;
      final isSuccess = feedback.tone == _DockFeedbackTone.success;
      final accent = isSuccess
          ? DockDashboardPage.successOf(context)
          : DockDashboardPage.dangerOf(context);
      final icon = isSuccess ? Icons.check_circle : Icons.error_outline;
      announcement = feedback.message;
      assertiveness = isSuccess ? Assertiveness.polite : Assertiveness.assertive;
      strip = Container(
        key: const ValueKey('dock_feedback_strip'),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: DockDashboardPage.surfaceContainer,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: accent.withValues(alpha: 0.45)),
        ),
        child: Row(
          children: [
            Icon(icon, color: accent, size: 16),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                feedback.message,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            const SizedBox(width: 4),
            AccessibleIconButton(
              key: const ValueKey('dock_feedback_dismiss'),
              icon: const Icon(
                Icons.close,
                color: DockDashboardPage.mutedText,
              ),
              iconSize: 18,
              tooltip: tr('Fechar aviso'),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(
                minWidth: 44,
                minHeight: 44,
              ),
              style: IconButton.styleFrom(
                minimumSize: const Size(44, 44),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: () => setState(() => _feedback = null),
            ),
          ],
        ),
      );
    } else {
      announcement = disabledReason!;
      assertiveness = Assertiveness.polite;
      strip = Container(
        key: const ValueKey('dock_feedback_strip'),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: DockDashboardPage.surfaceContainer,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: DockDashboardPage.warningOf(context).withValues(alpha: 0.45),
          ),
        ),
        child: Row(
          children: [
            Icon(
              Icons.info_outline,
              color: DockDashboardPage.warningOf(context),
              size: 16,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                disabledReason,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white70,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      );
    }

    return AccessibleStatusRegion(
      announcement: announcement,
      assertiveness: assertiveness,
      child: strip,
    );
  }

  Widget _buildMetricTile({
    Key? key,
    Key? progressKey,
    required String label,
    required String value,
    required IconData icon,
    required double ratio,
    required String footer,
    required bool isStale,
  }) {
    final Color barColor = isStale
        ? DockDashboardPage.mutedText.withValues(alpha: 0.4)
        : ratio > 0.85
        ? DockDashboardPage.dangerOf(context)
        : ratio > 0.7
        ? DockDashboardPage.warningOf(context)
        : DockDashboardPage.primaryContainer;

    final Color iconColor = isStale
        ? DockDashboardPage.mutedText.withValues(alpha: 0.55)
        : DockDashboardPage.accentOf(context);

    final Color valueColor = isStale
        ? DockDashboardPage.mutedText
        : Colors.white;

    final Color tileBorderColor = isStale
        ? DockDashboardPage.borderColor.withValues(alpha: 0.5)
        : DockDashboardPage.borderColor;

    return Container(
      key: key,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isStale
            ? DockDashboardPage.metricCardBg.withValues(alpha: 0.55)
            : DockDashboardPage.metricCardBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: tileBorderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: DockDashboardPage.mutedText,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 1.0,
                  ),
                ),
              ),
              Icon(icon, color: iconColor, size: 20),
            ],
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  value,
                  style: TextStyle(
                    color: valueColor,
                    fontSize: 28,
                    fontWeight: FontWeight.bold,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              LinearProgressIndicator(
                key: progressKey,
                value: ratio,
                backgroundColor: Colors.white.withValues(alpha: 0.08),
                color: barColor,
                minHeight: 5,
                borderRadius: BorderRadius.circular(3),
              ),
            ],
          ),
          Text(
            footer,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: isStale
                  ? DockDashboardPage.mutedText.withValues(alpha: 0.7)
                  : DockDashboardPage.mutedText,
              fontSize: 11,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}
