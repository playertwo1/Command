import 'package:command/core/core.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:flutter/material.dart';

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
    final scheme = theme.colorScheme;
    final cmd = CommandTheme.of(context);
    final now = TimeOfDay.now();
    final timeStr = '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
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
                          color: scheme.primary.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Icon(Icons.dock_outlined, color: scheme.primary, size: 20),
                      ),
                      const SizedBox(width: 10),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            pcName.isNotEmpty ? pcName : 'Command PC',
                            style: TextStyle(
                              color: scheme.onSurface,
                              fontWeight: FontWeight.bold,
                              fontSize: 16,
                            ),
                          ),
                          Text(
                            'Uptime: ${stats.formattedUptime}',
                            style: TextStyle(color: cmd.muted, fontSize: 12),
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
                          color: cmd.surface,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: cmd.border),
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.access_time, color: scheme.primary, size: 16),
                            const SizedBox(width: 6),
                            Text(
                              timeStr,
                              style: cmd.telemetryStyle.copyWith(
                                color: scheme.onSurface,
                                fontWeight: FontWeight.bold,
                                fontSize: 15,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      IconButton(
                        icon: Icon(Icons.fullscreen_exit, color: cmd.muted),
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
                        context: context,
                        label: 'CPU',
                        value: '${stats.cpuUsage.toStringAsFixed(1)}%',
                        icon: Icons.memory,
                        ratio: (stats.cpuUsage / 100.0).clamp(0.0, 1.0),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _buildMetricTile(
                        context: context,
                        label: 'RAM',
                        value: '${stats.ramUsedPercent.toStringAsFixed(1)}%',
                        icon: Icons.storage,
                        ratio: (stats.ramUsedPercent / 100.0).clamp(0.0, 1.0),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _buildMetricTile(
                        context: context,
                        label: 'GPU',
                        value: '${stats.gpuUsage.toStringAsFixed(1)}%',
                        icon: Icons.tv,
                        ratio: (stats.gpuUsage / 100.0).clamp(0.0, 1.0),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _buildMetricTile(
                        context: context,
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
                        backgroundColor: cmd.elevated,
                        foregroundColor: scheme.onSurface,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                          side: BorderSide(color: cmd.border),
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
                        backgroundColor: cmd.elevated,
                        foregroundColor: scheme.onSurface,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                          side: BorderSide(color: cmd.border),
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
                        backgroundColor: cmd.elevated,
                        foregroundColor: cmd.muted,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                          side: BorderSide(color: cmd.border),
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
    required BuildContext context,
    required String label,
    required String value,
    required IconData icon,
    required double ratio,
  }) {
    final cmd = CommandTheme.of(context);
    final scheme = Theme.of(context).colorScheme;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: cmd.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: cmd.border),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, color: scheme.primary, size: 24),
          const SizedBox(height: 8),
          Text(
            label,
            style: TextStyle(
              color: cmd.muted,
              fontSize: 12,
              fontWeight: FontWeight.w600,
              letterSpacing: 1.1,
            ),
          ),
          const SizedBox(height: 6),
          FittedBox(
            child: Text(
              value,
              style: cmd.telemetryStyle.copyWith(
                color: scheme.onSurface,
                fontSize: 26,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          const SizedBox(height: 8),
          LinearProgressIndicator(
            value: ratio,
            backgroundColor: cmd.border,
            color: ratio > 0.85
                ? cmd.danger
                : ratio > 0.7
                    ? cmd.warning
                    : scheme.primary,
            minHeight: 4,
            borderRadius: BorderRadius.circular(2),
          ),
        ],
      ),
    );
  }
}
