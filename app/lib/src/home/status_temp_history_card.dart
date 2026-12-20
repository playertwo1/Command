import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';

import '../services/signalr_service.dart';
import 'metric_sparkline.dart';
import 'thermal_color.dart';

/// Card displaying 60-second CPU and GPU temperature sparklines.
class StatusTempHistoryCard extends StatelessWidget {
  final SystemStats stats;

  const StatusTempHistoryCard({
    super.key,
    required this.stats,
  });

  List<double> _series(double? Function(MetricSample s) pick) =>
      stats.history.map(pick).whereType<double>().toList();

  Widget _buildMetric(
    ThemeData theme,
    CommandColors colors,
    String label,
    double? now,
    List<double> values,
  ) {
    final color = thermalColor(now, colors);
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Icon(Icons.thermostat, size: 14, color: color),
                  const SizedBox(width: 4),
                  Text(
                    label,
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 12,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
              Text(
                now == null ? 'N/D' : '${now.toStringAsFixed(0)}°C',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 12,
                  color: color,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          values.length < 2
              ? const SizedBox(height: 38)
              : MetricSparkline(
                  values: values,
                  lineColor: color,
                  minY: 20,
                  maxY: 100,
                  height: 38,
                  metricLabel: label,
                  unit: '°C',
                  fractionDigits: 0,
                ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = CommandColors.of(context);
    return Card(
      elevation: 0,
      color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.35),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.4),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.device_thermostat,
                  size: 20,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Text(
                  tr('Histórico de Temperatura (60s)'),
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                _buildMetric(theme, colors, 'CPU', stats.cpuTempC, _series((s) => s.cpuTempC)),
                const SizedBox(width: 16),
                _buildMetric(theme, colors, 'GPU', stats.gpuTempC, _series((s) => s.gpuTempC)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
