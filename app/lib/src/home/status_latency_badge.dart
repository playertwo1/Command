import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';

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
    final fgColor = StatusTheme.onTintedSurface(
      badgeColor,
      surface,
      tintAlpha: 0.15,
    );
    final borderColor = ensureMinContrast(
      badgeColor.withValues(alpha: 0.4),
      surface,
      minRatio: kWcagMinNonTextContrast,
    );

    final jitterText = jitterMs != null ? ' (±$jitterMs)' : '';
    final tooltipMessage = 'RTT: ${latencyMs}ms | Jitter: ${jitterMs ?? 0}ms';

    return Tooltip(
      message: tooltipMessage,
      child: AccessibleSurface(
        onTap: onTap,
        minWidth: 24,
        minHeight: 24,
        borderRadius: BorderRadius.circular(12),
        semanticLabel: tooltipMessage,
        excludeSemantics: true,
        child: Container(
          key: const ValueKey('latency_badge'),
          constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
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
              Icon(Icons.wifi, size: 12, color: fgColor),
              const SizedBox(width: 4),
              Text(
                '$latencyMs ms$jitterText',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: fgColor,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
