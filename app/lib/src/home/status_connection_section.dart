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
  final SystemStats stats;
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
    required this.stats,
    required this.canSwitchPc,
    required this.latencyMs,
    required this.jitterMs,
    required this.onReconnect,
    required this.onOpenSettings,
    required this.onOpenPcSwitcher,
    required this.onMeasureLatency,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!isConnected) ...[
          Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFF87171).withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: const Color(0xFFF87171).withValues(alpha: 0.4),
                width: 1.0,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Icon(
                      Icons.wifi_off,
                      color: Color(0xFFF87171),
                      size: 24,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            tr('Command Bridge Desconectado'),
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 13,
                              color: Color(0xFFF87171),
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
                        foregroundColor: const Color(0xFFA78BFA),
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
              color: isConnected
                  ? const Color(0xFF34D5A0).withValues(alpha: 0.6)
                  : const Color(0xFFF87171).withValues(alpha: 0.6),
              width: 1.5,
            ),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: canSwitchPc ? onOpenPcSwitcher : null,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: LayoutBuilder(
                builder: (context, cardConstraints) {
                  final textScale =
                      MediaQuery.textScalerOf(context).scale(1.0);
                  final stackBadges =
                      cardConstraints.maxWidth < 300 || textScale >= 1.3;

                  final pcIcon = Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: isConnected
                          ? const Color(0xFF34D5A0).withValues(alpha: 0.15)
                          : const Color(0xFFF87171).withValues(alpha: 0.15),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.computer,
                      color: isConnected
                          ? const Color(0xFF34D5A0)
                          : const Color(0xFFF87171),
                      size: 26,
                    ),
                  );

                  final pcInfo = Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                activePc?.name ?? tr('PC Conectado'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.bold,
                                ),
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
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  );

                  final statusPill = Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: isConnected
                          ? const Color(0xFF34D5A0).withValues(alpha: 0.2)
                          : const Color(0xFFF87171).withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            color: isConnected
                                ? const Color(0xFF34D5A0)
                                : const Color(0xFFF87171),
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          isConnected ? tr('Online') : tr('Offline'),
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: isConnected
                                ? const Color(0xFF34D5A0)
                                : const Color(0xFFF87171),
                          ),
                        ),
                      ],
                    ),
                  );

                  final batteryPill =
                      (stats.hasBattery && stats.batteryPercent != null)
                      ? Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color:
                                (stats.isCharging == true
                                        ? const Color(0xFF34D5A0)
                                        : const Color(0xFFA78BFA))
                                    .withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color:
                                  (stats.isCharging == true
                                          ? const Color(0xFF34D5A0)
                                          : const Color(0xFFA78BFA))
                                      .withValues(alpha: 0.35),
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
                                color: stats.isCharging == true
                                    ? const Color(0xFF34D5A0)
                                    : (stats.batteryPercent! <= 20
                                          ? const Color(0xFFF87171)
                                          : const Color(0xFFA78BFA)),
                              ),
                              const SizedBox(width: 3),
                              Text(
                                '${stats.batteryPercent}%',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                  color: stats.isCharging == true
                                      ? const Color(0xFF34D5A0)
                                      : (stats.batteryPercent! <= 20
                                            ? const Color(0xFFF87171)
                                            : const Color(0xFFA78BFA)),
                                ),
                              ),
                            ],
                          ),
                        )
                      : null;

                  if (stackBadges) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            pcIcon,
                            const SizedBox(width: 14),
                            pcInfo,
                          ],
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            statusPill,
                            if (batteryPill != null) batteryPill,
                            if (isConnected && latencyMs != null)
                              StatusLatencyBadge(
                                latencyMs: latencyMs!,
                                jitterMs: jitterMs,
                                onTap: onMeasureLatency,
                              ),
                          ],
                        ),
                      ],
                    );
                  }

                  return Row(
                    children: [
                      pcIcon,
                      const SizedBox(width: 14),
                      pcInfo,
                      const SizedBox(width: 8),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              statusPill,
                              if (batteryPill != null) ...[
                                const SizedBox(width: 6),
                                batteryPill,
                              ],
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
                  );
                },
              ),
            ),
          ),
        ),
      ],
    );
  }
}
