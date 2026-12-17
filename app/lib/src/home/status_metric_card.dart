import 'package:command/core/core.dart';
import 'package:flutter/material.dart';

import 'thermal_color.dart';

/// Card displaying a single hardware metric (CPU, RAM, Disk, GPU) with progress
/// bar and optional temperature badge.
class StatusMetricCard extends StatelessWidget {
  final String title;
  final String value;
  final String subvalue;
  final double progress;
  final IconData icon;
  final double? tempC;
  final bool showTempBadge;

  const StatusMetricCard({
    super.key,
    required this.title,
    required this.value,
    required this.subvalue,
    required this.progress,
    required this.icon,
    this.tempC,
    this.showTempBadge = false,
  });

  Color _progressColor(double p, CommandTheme cmd) {
    if (p >= 0.9) return cmd.danger;
    if (p >= 0.7) return cmd.warning;
    return cmd.success;
  }

  Widget _buildTempBadge(double? temp, CommandTheme cmd) {
    final String text = temp != null ? '${temp.toStringAsFixed(0)}°C' : 'N/D';
    final Color color = thermalColor(temp);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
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
            style: cmd.telemetryStyle.copyWith(
              fontSize: 10,
              fontWeight: FontWeight.bold,
              color: color,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cmd = CommandTheme.of(context);
    return Card(
      elevation: 0,
      color: cmd.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: cmd.border),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    if (showTempBadge) ...[
                      const SizedBox(width: 6),
                      _buildTempBadge(tempC, cmd),
                    ],
                  ],
                ),
                Icon(icon, size: 18, color: theme.colorScheme.primary),
              ],
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  value,
                  style: cmd.telemetryStyle.copyWith(
                    fontSize: theme.textTheme.headlineSmall?.fontSize ?? 24,
                    color: theme.colorScheme.onSurface,
                    fontWeight: FontWeight.bold,
                    letterSpacing: -0.5,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subvalue,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: cmd.muted,
                    fontSize: 11,
                  ),
                ),
              ],
            ),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 5,
                backgroundColor: cmd.elevated,
                valueColor: AlwaysStoppedAnimation<Color>(
                  _progressColor(progress, cmd),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
