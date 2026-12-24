import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';

import '../services/signalr_service.dart';
import 'status_metric_card.dart';

/// Adaptive 1-, 2-, or 4-column hardware metrics grid (CPU, RAM, Disk, GPU).
class StatusMetricsGrid extends StatelessWidget {
  final SystemStats stats;
  final bool isConnected;
  final DateTime? lastUpdatedAt;

  const StatusMetricsGrid({
    super.key,
    required this.stats,
    required this.isConnected,
    this.lastUpdatedAt,
  });

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final textScale = MediaQuery.textScalerOf(context).scale(14.0) / 14.0;
    final isCompactLandscape = size.width > size.height && size.height < 600;

    return LayoutBuilder(
      builder: (context, constraints) {
        final int columns;
        if (isCompactLandscape) {
          columns = size.width < 600 && textScale >= 1.6 ? 2 : 4;
        } else if (constraints.maxWidth < 320 ||
            (size.width < 600 && textScale >= 1.3)) {
          columns = 1;
        } else {
          columns = 2;
        }

        final cards = <Widget>[
          StatusMetricCard(
            title: 'CPU',
            value: '${stats.cpuUsage.toStringAsFixed(1)}%',
            subvalue: tr('Uso do processador'),
            progress: (stats.cpuUsage / 100.0).clamp(0.0, 1.0),
            icon: Icons.memory,
            tempC: stats.cpuTempC,
            showTempBadge: true,
            isConnected: isConnected,
            lastUpdatedAt: lastUpdatedAt,
          ),
          StatusMetricCard(
            title: 'RAM',
            value: '${stats.ramUsedPercent.toStringAsFixed(1)}%',
            subvalue:
                '${stats.ramUsedGb.toStringAsFixed(1)} / ${stats.ramTotalGb.toStringAsFixed(1)} GB',
            progress: (stats.ramUsedPercent / 100.0).clamp(0.0, 1.0),
            icon: Icons.storage,
            isConnected: isConnected,
            lastUpdatedAt: lastUpdatedAt,
          ),
          StatusMetricCard(
            title: tr('Disco'),
            value: '${stats.diskUsage.toStringAsFixed(1)}%',
            subvalue:
                '${(stats.diskTotalGb - stats.diskAvailableGb).toStringAsFixed(0)} / ${stats.diskTotalGb.toStringAsFixed(0)} GB',
            progress: (stats.diskUsage / 100.0).clamp(0.0, 1.0),
            icon: Icons.disc_full_outlined,
            isConnected: isConnected,
            lastUpdatedAt: lastUpdatedAt,
          ),
          StatusMetricCard(
            title: 'GPU',
            value: '${stats.gpuUsage.toStringAsFixed(1)}%',
            subvalue: tr('Vídeo / 3D Engine'),
            progress: (stats.gpuUsage / 100.0).clamp(0.0, 1.0),
            icon: Icons.videogame_asset_outlined,
            tempC: stats.gpuTempC,
            showTempBadge: true,
            isConnected: isConnected,
            lastUpdatedAt: lastUpdatedAt,
          ),
        ];

        final rows = <Widget>[];
        for (var i = 0; i < cards.length; i += columns) {
          final rowCards = cards.sublist(
            i,
            (i + columns).clamp(0, cards.length),
          );
          if (rows.isNotEmpty) {
            rows.add(const SizedBox(height: 12));
          }
          if (columns == 1) {
            rows.add(rowCards.first);
          } else {
            rows.add(
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var j = 0; j < rowCards.length; j++) ...[
                      if (j > 0) const SizedBox(width: 12),
                      Expanded(child: rowCards[j]),
                    ],
                    for (var j = rowCards.length; j < columns; j++) ...[
                      const SizedBox(width: 12),
                      const Expanded(child: SizedBox.shrink()),
                    ],
                  ],
                ),
              ),
            );
          }
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: rows,
        );
      },
    );
  }
}
