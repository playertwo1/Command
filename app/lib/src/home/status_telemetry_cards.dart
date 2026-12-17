import 'package:command/core/core.dart';
import 'package:flutter/material.dart';

import '../services/signalr_service.dart';

/// Card listing all mounted disk volumes and their usage progress bars.
class StatusDiskVolumesCard extends StatelessWidget {
  final List<DiskVolume> disks;

  const StatusDiskVolumesCard({
    super.key,
    required this.disks,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cmd = CommandTheme.of(context);
    final scheme = theme.colorScheme;
    return Card(
      elevation: 0,
      color: cmd.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: cmd.border),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.dns_outlined,
                  size: 20,
                  color: scheme.primary,
                ),
                const SizedBox(width: 8),
                Text(
                  tr('Volumes de Disco'),
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            for (final disk in disks) ...[
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: scheme.primary.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          disk.name,
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 11,
                            color: scheme.primary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        disk.label.isNotEmpty ? disk.label : disk.name,
                        style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                  Text(
                    '${disk.usagePercent.toStringAsFixed(1)}% (${(disk.totalGb - disk.availableGb).toStringAsFixed(0)}/${disk.totalGb.toStringAsFixed(0)} GB)',
                    style: cmd.telemetryStyle.copyWith(
                      color: cmd.muted,
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: (disk.usagePercent / 100.0).clamp(0.0, 1.0),
                  minHeight: 5,
                  backgroundColor: cmd.elevated,
                  valueColor: AlwaysStoppedAnimation<Color>(
                    disk.usagePercent >= 90
                        ? cmd.danger
                        : (disk.usagePercent >= 75
                              ? cmd.warning
                              : cmd.success),
                  ),
                ),
              ),
              if (disk != disks.last) const SizedBox(height: 12),
            ],
          ],
        ),
      ),
    );
  }
}

/// Card displaying real-time network download and upload throughput.
class StatusNetworkCard extends StatelessWidget {
  final double netDown;
  final double netUp;

  const StatusNetworkCard({
    super.key,
    required this.netDown,
    required this.netUp,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cmd = CommandTheme.of(context);
    return Card(
      elevation: 0,
      color: cmd.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: cmd.border),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          children: [
            const Icon(Icons.speed, size: 24),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                tr('Rede'),
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.arrow_downward,
                      size: 14,
                      color: cmd.success,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      '${netDown.toStringAsFixed(1)} KB/s',
                      style: cmd.telemetryStyle.copyWith(
                        color: theme.colorScheme.onSurface,
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Row(
                  children: [
                    const Icon(
                      Icons.arrow_upward,
                      size: 14,
                      color: Color(0xFF42A5F5),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      '${netUp.toStringAsFixed(1)} KB/s',
                      style: cmd.telemetryStyle.copyWith(
                        color: theme.colorScheme.onSurface,
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Card displaying formatted PC uptime.
class StatusUptimeCard extends StatelessWidget {
  final String formattedUptime;

  const StatusUptimeCard({
    super.key,
    required this.formattedUptime,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cmd = CommandTheme.of(context);
    return Card(
      elevation: 0,
      color: cmd.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: cmd.border),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          children: [
            const Icon(Icons.timer_outlined, size: 24),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                tr('Tempo ligado'),
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            Text(
              formattedUptime,
              style: cmd.telemetryStyle.copyWith(
                color: theme.colorScheme.onSurface,
                fontWeight: FontWeight.bold,
                fontSize: 14,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
