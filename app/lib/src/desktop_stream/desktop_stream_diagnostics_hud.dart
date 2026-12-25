import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';

import 'desktop_stream_controller.dart';

/// Overlay compacto de diagnóstico em tempo real do stream de tela (resolução,
/// transporte, bitrate, FPS recebido/renderizado e intervalo entre frames).
class DesktopStreamDiagnosticsHud extends StatelessWidget {
  const DesktopStreamDiagnosticsHud({super.key, required this.controller});

  final DesktopStreamController controller;

  String _formatBitrate(int kbps) {
    if (kbps >= 1000) {
      return '${(kbps / 1000).toStringAsFixed(1)} Mbps';
    }
    return '$kbps kbps';
  }

  @override
  Widget build(BuildContext context) {
    final colors = CommandColors.of(context);
    return IgnorePointer(
      child: ValueListenableBuilder<DesktopStreamStats>(
        valueListenable: controller.statsListenable,
        builder: (context, stats, _) {
          return Semantics(
            label: tr('Diagnóstico do stream'),
            child: Container(
              key: const ValueKey('desktop_stream_diagnostics_hud'),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: colors.scrim,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: colors.onScrimMuted.withValues(alpha: 0.25),
                ),
              ),
              child: DefaultTextStyle(
                style: TextStyle(
                  color: colors.onScrim,
                  fontSize: 12,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.monitor_heart_outlined,
                          size: 13,
                          color: colors.onScrimSuccess,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          '${stats.transport} · ${stats.resolutionLabel}',
                          style: TextStyle(
                            color: colors.onScrim,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      'FPS: ${stats.receivedFps} rx / ${stats.renderedFps} ren',
                      style: TextStyle(color: colors.onScrimMuted),
                    ),
                    Text(
                      '${tr('Taxa')}: ${_formatBitrate(stats.bitrateKbps)} · ${stats.frameIntervalMs} ms',
                      style: TextStyle(color: colors.onScrimMuted),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
