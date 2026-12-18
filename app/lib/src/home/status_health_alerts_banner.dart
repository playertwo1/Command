import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';

import '../services/health_alert_service.dart';

/// Banner list displaying active PC health alerts with individual dismiss buttons.
class StatusHealthAlertsBanner extends StatelessWidget {
  final List<HealthAlert> alerts;
  final void Function(String alertId) onDismiss;

  const StatusHealthAlertsBanner({
    super.key,
    required this.alerts,
    required this.onDismiss,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = StatusTheme.of(context);
    return Column(
      children: [
        for (final alert in alerts) ...[
          Builder(
            builder: (context) {
              final isCritical = alert.severity == AlertSeverity.critical;
              final tone = isCritical ? status.error : status.warning;
              final toneFg = StatusTheme.onTintedSurface(
                tone,
                theme.colorScheme.surface,
                tintAlpha: 0.15,
              );
              return AccessibleStatusRegion(
                key: ValueKey('health_alert_${alert.id}'),
                announcement: '${alert.title}. ${alert.message}',
                assertiveness: isCritical
                    ? Assertiveness.assertive
                    : Assertiveness.polite,
                child: Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  decoration: BoxDecoration(
                    color: tone.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: tone.withValues(alpha: 0.5),
                      width: 1.2,
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        isCritical
                            ? Icons.error_outline
                            : Icons.warning_amber_rounded,
                        color: toneFg,
                        size: 26,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              alert.title,
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 13,
                                color: toneFg,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              alert.message,
                              style: theme.textTheme.bodySmall?.copyWith(
                                fontSize: 11,
                                color: theme.colorScheme.onSurface,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close, size: 18),
                        tooltip: tr('Dispensar alerta'),
                        onPressed: () => onDismiss(alert.id),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ],
      ],
    );
  }
}
