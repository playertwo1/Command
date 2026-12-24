import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';

import '../services/signalr_service.dart';

/// Compact card displaying live network throughput and PC uptime.
class StatusNetworkUptimeStrip extends StatelessWidget {
  final SystemStats stats;

  const StatusNetworkUptimeStrip({super.key, required this.stats});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cmd = CommandTheme.of(context);
    final status = StatusTheme.of(context);

    final networkSection = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          tr('Rede'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.labelMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 12,
          runSpacing: 4,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.arrow_downward, size: 14, color: status.success),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    '${stats.netDown.toStringAsFixed(1)} KB/s',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: cmd.telemetryStyle.copyWith(
                      fontWeight: FontWeight.w600,
                      fontSize: 12.5,
                    ),
                  ),
                ),
              ],
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.arrow_upward, size: 14, color: status.accent),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    '${stats.netUp.toStringAsFixed(1)} KB/s',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: cmd.telemetryStyle.copyWith(
                      fontWeight: FontWeight.w600,
                      fontSize: 12.5,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ],
    );

    Widget buildUptimeSection(CrossAxisAlignment alignment) => Column(
      crossAxisAlignment: alignment,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text(
          tr('Tempo ligado'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.labelMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          stats.formattedUptime,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: cmd.telemetryStyle.copyWith(
            fontWeight: FontWeight.w600,
            fontSize: 13,
          ),
        ),
      ],
    );

    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: cmd.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: cmd.border),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final textScale = MediaQuery.textScalerOf(context).scale(1.0);
            final stackVertically =
                constraints.maxWidth < 300 || textScale >= 1.3;
            if (stackVertically) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  networkSection,
                  Divider(height: 20, color: cmd.border),
                  buildUptimeSection(CrossAxisAlignment.start),
                ],
              );
            }
            return IntrinsicHeight(
              child: Row(
                children: [
                  Expanded(flex: 3, child: networkSection),
                  Container(
                    width: 1,
                    margin: const EdgeInsets.symmetric(horizontal: 12),
                    color: cmd.border,
                  ),
                  Flexible(
                    flex: 2,
                    child: buildUptimeSection(CrossAxisAlignment.end),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}
