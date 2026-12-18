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
    final status = StatusTheme.of(context);
    final badgeFg = StatusTheme.onTintedSurface(
      status.accent,
      theme.colorScheme.surface,
      tintAlpha: 0.15,
    );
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
                  Icons.dns_outlined,
                  size: 20,
                  color: status.accent,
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
                          color: status.accent.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          disk.name,
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 11,
                            color: badgeFg,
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
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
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
                  backgroundColor: theme.colorScheme.surfaceContainerHighest,
                  valueColor: AlwaysStoppedAnimation<Color>(
                    disk.usagePercent >= 90
                        ? status.error
                        : (disk.usagePercent >= 75
                              ? status.warning
                              : status.success),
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
    final status = StatusTheme.of(context);
    return Card(
      elevation: 0,
      color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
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
                      color: status.success,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      '${netDown.toStringAsFixed(1)} KB/s',
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Row(
                  children: [
                    Icon(
                      Icons.arrow_upward,
                      size: 14,
                      color: status.info,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      '${netUp.toStringAsFixed(1)} KB/s',
                      style: const TextStyle(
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
    return Card(
      elevation: 0,
      color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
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
              style: const TextStyle(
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
