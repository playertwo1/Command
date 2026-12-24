import 'dart:math' as math;

import 'package:command/src/stream_deck/widgets/deck_grid_button.dart';
import 'package:command/src/stream_deck/widgets/display_brightness_slider_deck_button.dart';
import 'package:command/src/stream_deck/widgets/mixer_slider_deck_button.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';

import '../buttons/colors.dart';
import 'info_deck_button.dart';

class DynamicDeckButton extends StatelessWidget {
  final DeckButton button;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback? onDoubleTap;
  final VoidCallback? onHoldStart;
  final VoidCallback? onHoldEnd;
  final String? onLongPressHint;
  final String? onDoubleTapHint;
  final bool failed;

  const DynamicDeckButton({
    super.key,
    required this.button,
    required this.onTap,
    required this.onLongPress,
    this.onDoubleTap,
    this.onHoldStart,
    this.onHoldEnd,
    this.onLongPressHint,
    this.onDoubleTapHint,
    this.failed = false,
  });

  @override
  Widget build(BuildContext context) {
    // If no dynamic type, render standard button
    if (button.dynamicType == null ||
        button.dynamicType!.isEmpty ||
        button.dynamicType == 'none') {
      return DeckGridButton(
        button: button,
        onTap: onTap,
        onLongPress: onLongPress,
        onDoubleTap: onDoubleTap,
        onHoldStart: onHoldStart,
        onHoldEnd: onHoldEnd,
        onLongPressHint: onLongPressHint,
        onDoubleTapHint: onDoubleTapHint,
        failed: failed,
      );
    }

    if (button.dynamicType == 'mixer_slider' ||
        button.dynamicType == 'slider' ||
        button.dynamicType == 'display_brightness') {
      final parameters = button.dynamicParameters ?? const <String, String>{};
      return MixerSliderDeckButton(
        key: ValueKey(
          '${PcStore.currentId}:${button.id}:${button.dynamicType}:'
          '${parameters['deviceKind'] ?? parameters['targetKind']}:'
          '${parameters['deviceId'] ?? parameters['targetId']}',
        ),
        button: button,
        onTap: onTap,
        onLongPress: onLongPress,
        onDoubleTap: onDoubleTap,
        onLongPressHint: onLongPressHint,
        onDoubleTapHint: onDoubleTapHint,
        failed: failed,
      );
    }

    if (button.dynamicType == 'display_brightness_slider') {
      final parameters = button.dynamicParameters ?? const <String, String>{};
      return DisplayBrightnessSliderDeckButton(
        key: ValueKey(
          '${PcStore.currentId}:${button.id}:${parameters['monitorId'] ?? 'all'}',
        ),
        button: button,
        onTap: onTap,
        onLongPress: onLongPress,
        onDoubleTap: onDoubleTap,
        onLongPressHint: onLongPressHint,
        onDoubleTapHint: onDoubleTapHint,
        failed: failed,
      );
    }

    // Relógio, clima, tocando agora, comando e URL.
    if (infoTypes.contains(button.dynamicType)) {
      return InfoDeckButton(
        button: button,
        onTap: onTap,
        onLongPress: onLongPress,
        onDoubleTap: onDoubleTap,
        onLongPressHint: onLongPressHint,
        onDoubleTapHint: onDoubleTapHint,
        color: parseHexColor(button.backgroundColor),
        failed: failed,
      );
    }

    // Dynamic Rendering
    final signalR = Injector.get<SignalRService>();
    final stats = signalR.systemStats.watch(context);

    return DeckTile(
      color: parseHexColor(button.backgroundColor),
      failed: failed,
      onTap: onTap,
      onLongPress: onLongPress,
      onDoubleTap: onDoubleTap,
      onLongPressHint: onLongPressHint,
      onDoubleTapHint: onDoubleTapHint,
      radius: button.cornerRadius?.toDouble(),
      borderWidth: button.borderWidth?.toDouble(),
      borderColor: parseHexColor(button.borderColor),
      haptic: button.haptic,
      child: _buildDynamicContent(context, stats, button.dynamicType!),
    );
  }

  Widget _buildDynamicContent(
    BuildContext context,
    SystemStats stats,
    String type,
  ) {
    switch (type) {
      case 'cpu_monitor':
        return _buildCpuMonitor(stats);
      case 'memory_monitor':
        return _buildMemoryMonitor(stats);
      case 'gpu_monitor':
        return _buildGpuMonitor(stats);
      case 'network_monitor':
        return _buildNetworkMonitor(context, stats);
      case 'temp_monitor':
        return _buildTempMonitor(stats);
      default:
        return Center(child: Text(tr('Desconhecido: {type}', {'type': type})));
    }
  }

  Widget _buildCpuMonitor(SystemStats stats) {
    double pct = stats.cpuUsage;
    if (pct.isNaN || pct.isInfinite) pct = 0;
    return _gauge(
      percent: pct,
      icon: Icons.memory,
      value: '${pct.toStringAsFixed(0)}%',
      label: 'CPU',
    );
  }

  Widget _buildMemoryMonitor(SystemStats stats) {
    double pct = stats.ramUsedPercent;
    if (pct.isNaN || pct.isInfinite) pct = 0;
    final detail = stats.ramTotal > 0
        ? '${stats.ramUsedGb.toStringAsFixed(1)}/${stats.ramTotalGb.toStringAsFixed(1)}G'
        : 'RAM';
    return _gauge(
      percent: pct,
      icon: Icons.memory_outlined,
      value: '${pct.toStringAsFixed(0)}%',
      label: detail,
    );
  }

  Widget _buildGpuMonitor(SystemStats stats) {
    double pct = stats.gpuUsage;
    if (pct.isNaN || pct.isInfinite) pct = 0;
    return _gauge(
      percent: pct,
      icon: Icons.videogame_asset,
      value: '${pct.toStringAsFixed(0)}%',
      label: 'GPU',
    );
  }

  Widget _buildNetworkMonitor(BuildContext context, SystemStats stats) {
    final colors = CommandColors.of(context);
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.swap_vert, size: 18),
          Text(
            '↓ ${_fmtRate(stats.netDown)}',
            style: TextStyle(
              color: colors.success,
              fontWeight: FontWeight.bold,
              fontSize: 12,
            ),
          ),
          Text(
            '↑ ${_fmtRate(stats.netUp)}',
            style: TextStyle(
              color: colors.info,
              fontWeight: FontWeight.bold,
              fontSize: 12,
            ),
          ),
          const Opacity(
            opacity: 0.7,
            child: Text('NET', style: TextStyle(fontSize: 12)),
          ),
        ],
      ),
    );
  }

  Widget _buildTempMonitor(SystemStats stats) {
    final cpu = stats.cpuTempC;
    final gpu = stats.gpuTempC;
    final shown = cpu ?? gpu;
    final value = shown == null ? 'N/D' : '${shown.toStringAsFixed(0)}°';
    final label = cpu != null && gpu != null
        ? 'CPU ${cpu.toStringAsFixed(0)} · GPU ${gpu.toStringAsFixed(0)}'
        : (cpu != null ? 'CPU' : 'GPU');
    return _gauge(
      percent: shown == null ? 0 : shown.clamp(0, 100).toDouble(),
      icon: Icons.thermostat,
      value: value,
      label: button.hideLabel ? '' : label,
      heat: true,
    );
  }

  String _fmtRate(double kbps) {
    if (kbps >= 1024) return '${(kbps / 1024).toStringAsFixed(1)}M';
    return '${kbps.toStringAsFixed(0)}K';
  }

  Color _usageColor(BuildContext context, double pct, {bool heat = false}) {
    final colors = CommandColors.of(context);
    if (heat) {
      if (pct > 80) return colors.danger;
      if (pct > 75) return colors.warning;
      if (pct <= 60) return colors.success;
      return colors.warning;
    }
    if (pct > 85) return colors.danger;
    if (pct > 60) return colors.warning;
    return colors.success;
  }

  /// Medidor circular: anel colorido pela faixa de uso + ícone/valor/label no centro.
  Widget _gauge({
    required double percent,
    required IconData icon,
    required String value,
    required String label,
    bool heat = false,
  }) {
    final p = (percent / 100).clamp(0.0, 1.0);
    return LayoutBuilder(
      builder: (context, c) {
        final color = _usageColor(context, percent, heat: heat);
        final fg = DeckTile.foregroundOf(context);
        final side = math.min(c.maxWidth, c.maxHeight);
        final small = side < 70;
        final diameter = math.max(0.0, side - 12).toDouble();
        return Stack(
          alignment: Alignment.center,
          children: [
            ExcludeSemantics(
              child: SizedBox.square(
                dimension: diameter,
                child: CircularProgressIndicator(
                  value: p,
                  strokeWidth: small ? 4 : 6,
                  backgroundColor: fg.withValues(alpha: 0.12),
                  valueColor: AlwaysStoppedAnimation<Color>(color),
                ),
              ),
            ),
            // Encolhe o texto para caber dentro do anel em botões pequenos.
            Padding(
              padding: EdgeInsets.all(small ? 10 : 14),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: small ? 14 : 18),
                    Text(
                      value,
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: small ? 12 : 15,
                      ),
                    ),
                    Text(
                      label,
                      style: TextStyle(
                        color: fg.withValues(alpha: 0.7),
                        fontSize: small ? 8 : 9,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.clip,
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
