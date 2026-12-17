import 'package:command/core/core.dart';
import 'package:flutter/material.dart';

import '../connection/pc_store.dart';
import '../services/signalr_service.dart';
import 'status_latency_badge.dart';

/// Displays the optional disconnected warning banner and the active PC
/// connection status card (including battery pill and latency badge).
class StatusConnectionSection extends StatelessWidget {
  final bool isConnected;
  final SavedPc? activePc;
  final String currentUrl;
  final SystemStats? stats;
  final Widget? batteryBadge;
  final bool canSwitchPc;
  final int? latencyMs;
  final int? jitterMs;
  final VoidCallback onReconnect;
  final VoidCallback onOpenSettings;
  final VoidCallback? onOpenPcSwitcher;
  final VoidCallback onMeasureLatency;

  const StatusConnectionSection({
    super.key,
    required this.isConnected,
    required this.activePc,
    required this.currentUrl,
    this.stats,
    this.batteryBadge,
    required this.canSwitchPc,
    required this.latencyMs,
    required this.jitterMs,
    required this.onReconnect,
    required this.onOpenSettings,
    required this.onOpenPcSwitcher,
    required this.onMeasureLatency,
  });

  /// Builds the optional battery percentage pill for [stats], returning an
  /// empty [SizedBox] when battery telemetry is unavailable.
  static Widget buildBatteryBadge(SystemStats stats) {
    if (!stats.hasBattery || stats.batteryPercent == null) {
      return const SizedBox.shrink();
    }
    return Builder(
      builder: (context) {
        final colors = CommandColors.of(context);
        final primary = Theme.of(context).colorScheme.primary;
        final pillColor = stats.isCharging == true ? colors.success : primary;
        final contentColor = stats.isCharging == true
            ? colors.success
            : (stats.batteryPercent! <= 20 ? colors.danger : primary);
        return Padding(
          padding: const EdgeInsets.only(left: 6),
          child: Container(
            padding: const EdgeInsets.symmetric(
              horizontal: 8,
              vertical: 4,
            ),
            decoration: BoxDecoration(
              color: pillColor.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: pillColor.withValues(alpha: 0.35),
                width: 0.8,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  stats.isCharging == true
                      ? Icons.bolt
                      : (stats.batteryPercent! <= 20
                            ? Icons.battery_alert
                            : Icons.battery_std),
                  size: 13,
                  color: contentColor,
                ),
                const SizedBox(width: 3),
                Text(
                  '${stats.batteryPercent}%',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: contentColor,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = CommandColors.of(context);
    final primary = theme.colorScheme.primary;
    final statusColor = isConnected ? colors.success : colors.danger;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!isConnected) ...[
          Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: colors.danger.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: colors.danger.withValues(alpha: 0.4),
                width: 1.0,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.wifi_off,
                      color: colors.danger,
                      size: 24,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            tr('Command Bridge Desconectado'),
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 13,
                              color: colors.danger,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            tr(
                              'Tentando reconectar automaticamente. Verifique se o aplicativo está aberto no PC ou abra as configurações.',
                            ),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    TextButton.icon(
                      style: TextButton.styleFrom(
                        foregroundColor: theme.colorScheme.onSurfaceVariant,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                      onPressed: onOpenSettings,
                      icon: const Icon(Icons.settings_outlined, size: 16),
                      label: Text(tr('Configurações')),
                    ),
                    TextButton.icon(
                      style: TextButton.styleFrom(
                        foregroundColor: primary,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                      onPressed: onReconnect,
                      icon: const Icon(Icons.refresh, size: 16),
                      label: Text(tr('Reconectar')),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
        Card(
          elevation: 0,
          color: theme.colorScheme.surfaceContainerHighest.withValues(
            alpha: 0.4,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(
              color: statusColor.withValues(alpha: 0.6),
              width: 1.5,
            ),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: canSwitchPc ? onOpenPcSwitcher : null,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: statusColor.withValues(alpha: 0.15),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.computer,
                      color: statusColor,
                      size: 26,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(
                              activePc?.name ?? tr('PC Conectado'),
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            if (canSwitchPc) ...[
                              const SizedBox(width: 4),
                              Icon(
                                Icons.arrow_drop_down,
                                size: 20,
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          activePc != null
                              ? '${activePc!.ip}:${activePc!.port}'
                              : (currentUrl.isNotEmpty &&
                                    currentUrl != 'Not Initialized')
                              ? currentUrl
                              : '127.0.0.1:4787',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: statusColor.withValues(alpha: 0.2),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 8,
                                  height: 8,
                                  decoration: BoxDecoration(
                                    color: statusColor,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  isConnected ? tr('Online') : tr('Offline'),
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: statusColor,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (batteryBadge != null)
                            batteryBadge!
                          else if (stats != null)
                            buildBatteryBadge(stats!),
                        ],
                      ),
                      if (isConnected && latencyMs != null) ...[
                        const SizedBox(height: 5),
                        StatusLatencyBadge(
                          latencyMs: latencyMs!,
                          jitterMs: jitterMs,
                          onTap: onMeasureLatency,
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}
