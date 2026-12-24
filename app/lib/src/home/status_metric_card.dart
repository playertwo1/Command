import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';

import 'thermal_color.dart';

/// Card displaying a single hardware metric (CPU, RAM, Disk, GPU) with progress
/// bar (when online) or muted offline indicator (when disconnected), plus an
/// optional temperature badge.
class StatusMetricCard extends StatelessWidget {
  final String title;
  final String value;
  final String subvalue;
  final double progress;
  final IconData icon;
  final double? tempC;
  final bool showTempBadge;
  final bool isConnected;
  final DateTime? lastUpdatedAt;

  const StatusMetricCard({
    super.key,
    required this.title,
    required this.value,
    required this.subvalue,
    required this.progress,
    required this.icon,
    this.tempC,
    this.showTempBadge = false,
    this.isConnected = true,
    this.lastUpdatedAt,
  });

  Color _progressColor(double p, StatusTheme status) {
    if (p >= 0.9) return status.error; // Vermelho
    if (p >= 0.7) return status.warning; // Âmbar
    return status.success; // Verde
  }

  String _formatCollectedTime(DateTime dt) {
    final local = dt.toLocal();
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    final ss = local.second.toString().padLeft(2, '0');
    return '$hh:$mm:$ss';
  }

  Widget _buildTempBadge(
    ThemeData theme,
    CommandTheme cmd,
    StatusTheme status,
    double? temp, {
    required bool muted,
  }) {
    final effectiveTemp = (muted && lastUpdatedAt == null) ? null : temp;
    final String text = effectiveTemp != null
        ? '${effectiveTemp.toStringAsFixed(0)}°C'
        : 'N/D';
    final Color color = muted
        ? cmd.muted
        : thermalColor(effectiveTemp, status);
    final Color fgColor = StatusTheme.onTintedSurface(
      color,
      theme.colorScheme.surface,
      tintAlpha: 0.15,
      minRatio: kWcagMinNormalTextContrast,
    );

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: ensureMinContrast(
            color.withValues(alpha: 0.4),
            theme.colorScheme.surface,
            minRatio: kWcagMinNonTextContrast,
          ),
          width: 0.8,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.thermostat, size: 11, color: fgColor),
          const SizedBox(width: 2),
          Text(
            text,
            style: cmd.telemetryStyle.copyWith(
              fontSize: 12,
              fontWeight: FontWeight.bold,
              color: fgColor,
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
    final status = StatusTheme.of(context);
    final mutedColor = cmd.muted;
    final displayValue = (!isConnected && lastUpdatedAt == null) ? '--' : value;
    final offlineStatusText = lastUpdatedAt != null
        ? tr('Offline · {time}', {'time': _formatCollectedTime(lastUpdatedAt!)})
        : tr('Offline · Indisponível');
    final semanticLabel = isConnected
        ? '$title: $displayValue, $subvalue'
        : '$title: $displayValue, $offlineStatusText';

    return Semantics(
      container: true,
      label: semanticLabel,
      child: Card(
        margin: EdgeInsets.zero,
        elevation: 0,
        color: isConnected ? cmd.surface : theme.colorScheme.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(
            color: isConnected
                ? cmd.border
                : cmd.border.withValues(alpha: 0.5),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.bold,
                            color: isConnected ? null : mutedColor,
                          ),
                        ),
                        if (showTempBadge)
                          _buildTempBadge(
                            theme,
                            cmd,
                            status,
                            tempC,
                            muted: !isConnected,
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  Icon(
                    icon,
                    size: 18,
                    color: isConnected ? theme.colorScheme.primary : mutedColor,
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    displayValue,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: cmd.telemetryStyle.copyWith(
                      fontSize: theme.textTheme.headlineSmall?.fontSize ?? 24,
                      fontWeight: FontWeight.bold,
                      letterSpacing: -0.5,
                      color: isConnected
                          ? theme.colorScheme.onSurface
                          : mutedColor,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subvalue,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: mutedColor,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (isConnected)
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: progress,
                    minHeight: 5,
                    semanticsLabel: title,
                    semanticsValue: '${(progress * 100).round()}%',
                    backgroundColor: cmd.elevated,
                    valueColor: AlwaysStoppedAnimation<Color>(
                      _progressColor(progress, status),
                    ),
                  ),
                )
              else
                Row(
                  children: [
                    Icon(
                      lastUpdatedAt != null
                          ? Icons.history
                          : Icons.cloud_off_outlined,
                      size: 13,
                      color: mutedColor,
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        offlineStatusText,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: mutedColor,
                        ),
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
}
