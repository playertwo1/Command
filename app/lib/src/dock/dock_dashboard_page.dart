import 'package:command/src/services/signalr_service.dart';
import 'package:flutter/material.dart';
import 'package:command/core/core.dart';

/// Painel horizontal compacto de alto contraste para uso do celular em dock/mesa (Onda v0.6 - W3).
class DockDashboardPage extends StatelessWidget {
  final SystemStats stats;
  final String pcName;
  final VoidCallback? onLockPc;
  final VoidCallback? onCaptureScreen;

  const DockDashboardPage({
    super.key,
    required this.stats,
    required this.pcName,
    this.onLockPc,
    this.onCaptureScreen,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = CommandColors.of(context);
    final primary = theme.colorScheme.primary;
    final now = TimeOfDay.now();
    final timeStr = '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';

    return Scaffold(
      backgroundColor: colors.canvas,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Barra Superior: Nome do PC, Relógio e Uptime
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(
                          color: primary.withValues(alpha: 0.2),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Icon(Icons.dock_outlined, color: primary, size: 20),
                      ),
                      const SizedBox(width: 10),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            pcName.isNotEmpty ? pcName : 'Command PC',
                            style: TextStyle(
                              color: colors.foreground,
                              fontWeight: FontWeight.bold,
                              fontSize: 16,
                            ),
                          ),
                          Text(
                            'Uptime: ${stats.formattedUptime}',
                            style: TextStyle(color: colors.muted, fontSize: 11),
                          ),
                        ],
                      ),
                    ],
                  ),
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: colors.surface,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: primary.withValues(alpha: 0.3)),
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.access_time, color: primary, size: 16),
                            const SizedBox(width: 6),
                            Text(
                              timeStr,
                              style: TextStyle(
                                color: colors.foreground,
                                fontWeight: FontWeight.bold,
                                fontSize: 15,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      IconButton(
                        icon: Icon(Icons.fullscreen_exit, color: colors.muted),
                        tooltip: tr('Sair do Dock'),
                        onPressed: () => Navigator.of(context).maybePop(),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 14),

              // 4 Gauges Grandes de Telemetria
              Expanded(
                child: Row(
                  children: [
                    Expanded(
                      child: _buildMetricTile(
                        colors: colors,
                        primary: primary,
                        label: 'CPU',
                        value: '${stats.cpuUsage.toStringAsFixed(1)}%',
                        icon: Icons.memory,
                        ratio: (stats.cpuUsage / 100.0).clamp(0.0, 1.0),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _buildMetricTile(
                        colors: colors,
                        primary: primary,
                        label: 'RAM',
                        value: '${stats.ramUsedPercent.toStringAsFixed(1)}%',
                        icon: Icons.storage,
                        ratio: (stats.ramUsedPercent / 100.0).clamp(0.0, 1.0),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _buildMetricTile(
                        colors: colors,
                        primary: primary,
                        label: 'GPU',
                        value: '${stats.gpuUsage.toStringAsFixed(1)}%',
                        icon: Icons.tv,
                        ratio: (stats.gpuUsage / 100.0).clamp(0.0, 1.0),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _buildMetricTile(
                        colors: colors,
                        primary: primary,
                        label: 'TEMP',
                        value: stats.cpuTempC != null
                            ? '${stats.cpuTempC!.toStringAsFixed(0)}°C'
                            : (stats.gpuTempC != null
                                ? '${stats.gpuTempC!.toStringAsFixed(0)}°C'
                                : 'N/A'),
                        icon: Icons.thermostat,
                        ratio: stats.cpuTempC != null
                            ? (stats.cpuTempC! / 100.0).clamp(0.0, 1.0)
                            : 0.5,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),

              // 4 Botões Rápidos de Ação
              Row(
                children: [
                  Expanded(
                    child: ElevatedButton.icon(
                      icon: const Icon(Icons.lock_outline, size: 16),
                      label: Text(tr('Bloquear PC')),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: colors.elevated,
                        foregroundColor: colors.foreground,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                          side: BorderSide(color: colors.border),
                        ),
                        textStyle: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                      ),
                      onPressed: onLockPc,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ElevatedButton.icon(
                      icon: const Icon(Icons.screenshot, size: 16),
                      label: Text(tr('Capturar Tela')),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: colors.elevated,
                        foregroundColor: colors.foreground,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                          side: BorderSide(color: colors.border),
                        ),
                        textStyle: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                      ),
                      onPressed: onCaptureScreen,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ElevatedButton.icon(
                      icon: const Icon(Icons.close, size: 16),
                      label: Text(tr('Sair do Dock')),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: colors.surface,
                        foregroundColor: colors.muted,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                          side: BorderSide(color: colors.border),
                        ),
                        textStyle: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                      ),
                      onPressed: () => Navigator.of(context).maybePop(),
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

  Widget _buildMetricTile({
    required CommandColors colors,
    required Color primary,
    required String label,
    required String value,
    required IconData icon,
    required double ratio,
  }) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: primary.withValues(alpha: 0.2)),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, color: primary, size: 24),
          const SizedBox(height: 8),
          Text(
            label,
            style: TextStyle(
              color: colors.muted,
              fontSize: 12,
              fontWeight: FontWeight.w600,
              letterSpacing: 1.1,
            ),
          ),
          const SizedBox(height: 6),
          FittedBox(
            child: Text(
              value,
              style: TextStyle(
                color: colors.foreground,
                fontSize: 26,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          const SizedBox(height: 8),
          LinearProgressIndicator(
            value: ratio,
            backgroundColor: colors.border.withValues(alpha: 0.5),
            color: ratio > 0.85
                ? colors.danger
                : ratio > 0.7
                    ? colors.warning
                    : primary,
            minHeight: 4,
            borderRadius: BorderRadius.circular(2),
          ),
        ],
      ),
    );
  }
}
