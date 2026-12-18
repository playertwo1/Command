import 'package:command/core/core.dart';
import 'package:flutter/material.dart';

/// Compact badge showing network RTT latency and optional jitter, tappable to
/// trigger a fresh ping measurement.
class StatusLatencyBadge extends StatelessWidget {
  final int latencyMs;
  final int? jitterMs;
  final VoidCallback? onTap;

  const StatusLatencyBadge({
    super.key,
    required this.latencyMs,
    this.jitterMs,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final status = StatusTheme.of(context);
    final surface = Theme.of(context).colorScheme.surface;
    final Color badgeColor;
    if (latencyMs <= 50) {
      badgeColor = status.success;
    } else if (latencyMs <= 150) {
      badgeColor = status.warning;
    } else {
      badgeColor = status.error;
    }

    final foregroundColor = StatusTheme.onTintedSurface(
      badgeColor,
      surface,
      tintAlpha: 0.15,
      minRatio: kWcagMinNormalTextContrast,
    );
    final borderColor = ensureMinContrast(
      badgeColor.withValues(alpha: 0.4),
      surface,
      minRatio: kWcagMinNonTextContrast,
    );

    final jitterText = jitterMs != null ? ' (±$jitterMs)' : '';

    return Tooltip(
      message: 'RTT: ${latencyMs}ms | Jitter: ${jitterMs ?? 0}ms',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          key: const ValueKey('latency_badge'),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: badgeColor.withValues(alpha: 0.15),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: borderColor,
              width: 0.8,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.wifi, size: 12, color: foregroundColor),
              const SizedBox(width: 4),
              Text(
                '$latencyMs ms$jitterText',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: foregroundColor,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
