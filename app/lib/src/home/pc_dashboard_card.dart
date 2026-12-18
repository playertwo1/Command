import 'package:command/core/core.dart';
import 'package:flutter/material.dart';

import '../connection/pc_store.dart';
import '../services/signalr_service.dart';
import 'thermal_color.dart';

/// Unified PC status and target switcher card.
/// Supports 2-PC side-by-side selection (matching the Início mockup) as well as
/// single-PC or unpaired fallback display without duplicating connection status.
class PcDashboardCard extends StatelessWidget {
  const PcDashboardCard({
    super.key,
    required this.primaryPc,
    required this.secondaryPc,
    required this.primaryConnection,
    required this.secondaryConnection,
    required this.targetPcId,
    required this.onTargetSelected,
    this.latencyMs,
    this.jitterMs,
    this.onMeasureLatency,
    this.showInlineTelemetry = true,
    this.totalSavedPcs = 0,
    this.onOpenAllPcs,
  });

  final SavedPc? primaryPc;
  final SavedPc? secondaryPc;
  final SignalRService? primaryConnection;
  final SignalRService? secondaryConnection;
  final String? targetPcId;
  final ValueChanged<SavedPc> onTargetSelected;
  final int? latencyMs;
  final int? jitterMs;
  final VoidCallback? onMeasureLatency;
  final bool showInlineTelemetry;
  final int totalSavedPcs;
  final VoidCallback? onOpenAllPcs;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = StatusTheme.of(context);
    final hasBoth = primaryPc != null && secondaryPc != null;
    final hasOnlyPrimary = primaryPc != null && secondaryPc == null;
    final hasNoSavedPcs = primaryPc == null && secondaryPc == null;

    final targetName = [primaryPc, secondaryPc]
        .whereType<SavedPc>()
        .where((pc) => pc.id == targetPcId)
        .map((pc) => pc.name)
        .firstOrNull;

    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.45),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (showInlineTelemetry && hasBoth) ...[
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          tr('Meus 2 PCs'),
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          targetName == null
                              ? tr('Escolha um PC-alvo')
                              : tr('PC-alvo: {targetName}', {
                                  'targetName': targetName,
                                }),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: status.accent,
                          ),
                        ),
                      ],
                    ),
                    if (totalSavedPcs > 2 && onOpenAllPcs != null)
                      TextButton(
                        onPressed: onOpenAllPcs,
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                        ),
                        child: Text(
                          tr('Ver todos ({n})', {'n': totalSavedPcs}),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
            ],
            if (hasNoSavedPcs)
              _fallbackPcCard(context, primaryConnection)
            else if (hasOnlyPrimary && !showInlineTelemetry)
              _pcCard(
                context,
                primaryPc,
                primaryConnection,
                isPrimarySlot: true,
              )
            else
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: _pcCard(
                        context,
                        primaryPc,
                        primaryConnection,
                        isPrimarySlot: true,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _pcCard(
                        context,
                        secondaryPc,
                        secondaryConnection,
                        isPrimarySlot: false,
                      ),
                    ),
                  ],
                ),
              ),
            if (!showInlineTelemetry &&
                totalSavedPcs > 2 &&
                onOpenAllPcs != null) ...[
              const SizedBox(height: 6),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: onOpenAllPcs,
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    foregroundColor: status.accent,
                  ),
                  icon: const Icon(Icons.devices_other, size: 15),
                  label: Text(
                    tr('Ver todos ({n})', {'n': totalSavedPcs}),
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  bool _critical(double? celsius) => celsius != null && celsius > 85;

  Widget _tempChip(String label, double? celsius, StatusTheme status) {
    final color = thermalColor(celsius, status);
    final text = celsius == null ? 'N/D' : '${celsius.toStringAsFixed(0)}°';
    return Text(
      '$label $text',
      style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.w600),
    );
  }

  Widget _buildStatusPill(
    BuildContext context, {
    required bool online,
    required bool revoked,
    bool showWolHint = false,
  }) {
    final status = StatusTheme.of(context);
    final surface = Theme.of(context).colorScheme.surface;
    final color = online ? status.success : status.error;
    final fgColor = StatusTheme.onTintedSurface(
      color,
      surface,
      tintAlpha: 0.14,
    );
    final label = online
        ? tr('Online')
        : revoked
        ? tr('Revogado')
        : tr('Offline');

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (online)
            Icon(Icons.check_circle, size: 13, color: fgColor)
          else
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(color: fgColor, shape: BoxShape.circle),
            ),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              color: fgColor,
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
          if (!online && !revoked && showWolHint) ...[
            Text(
              ' · WoL',
              style: TextStyle(
                color: fgColor,
                fontSize: 11,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildBatteryPill(BuildContext context, SystemStats stats) {
    final status = StatusTheme.of(context);
    final surface = Theme.of(context).colorScheme.surface;
    final isCharging = stats.isCharging == true;
    final pct = stats.batteryPercent!;
    final color = isCharging
        ? status.success
        : (pct <= 20 ? status.error : status.accent);
    final fgColor = StatusTheme.onTintedSurface(
      color,
      surface,
      tintAlpha: 0.15,
    );

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.35), width: 0.8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            isCharging
                ? Icons.bolt
                : (pct <= 20 ? Icons.battery_alert : Icons.battery_std),
            size: 12,
            color: fgColor,
          ),
          const SizedBox(width: 2),
          Text(
            '$pct%',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.bold,
              color: fgColor,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLatencyBadge(BuildContext context, int latency, int? jitter) {
    final status = StatusTheme.of(context);
    final surface = Theme.of(context).colorScheme.surface;
    final Color badgeColor;
    if (latency <= 50) {
      badgeColor = status.success;
    } else if (latency <= 150) {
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

    final jitterText = jitter != null ? ' (±$jitter)' : '';

    return Tooltip(
      message: 'RTT: ${latency}ms | Jitter: ${jitter ?? 0}ms',
      child: InkWell(
        onTap: onMeasureLatency,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          key: const ValueKey('latency_badge'),
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
          decoration: BoxDecoration(
            color: badgeColor.withValues(alpha: 0.15),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: borderColor,
              width: 0.8,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.wifi, size: 11, color: fgColor),
              const SizedBox(width: 3),
              Text(
                '$latency ms$jitterText',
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

  Widget _fallbackPcCard(BuildContext context, SignalRService? connection) {
    return Watch((context) {
      final status = connection?.connectionStatus.value;
      final revoked = connection?.isRevoked.value == true;
      final stats = connection?.systemStats.value;
      final currentUrl = connection?.currentUrl.value ?? '';
      final online = status == 'Connected';
      final theme = Theme.of(context);
      final statusTheme = StatusTheme.of(context);
      final endpoint =
          currentUrl.isNotEmpty && currentUrl != 'Not Initialized'
          ? currentUrl
          : '127.0.0.1:4787';

      return Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: theme.colorScheme.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: online
                ? statusTheme.accent.withValues(alpha: 0.55)
                : statusTheme.error.withValues(alpha: 0.55),
            width: 1.2,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    tr('PC Conectado'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                _buildStatusPill(context, online: online, revoked: revoked),
                if (stats != null &&
                    stats.hasBattery &&
                    stats.batteryPercent != null) ...[
                  const SizedBox(width: 6),
                  _buildBatteryPill(context, stats),
                ],
              ],
            ),
            const SizedBox(height: 10),
            Divider(
              height: 1,
              color: theme.colorScheme.outlineVariant.withValues(alpha: 0.35),
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    endpoint,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                      fontFamily: 'monospace',
                      fontSize: 11,
                    ),
                  ),
                ),
                if (online && latencyMs != null) ...[
                  const SizedBox(width: 8),
                  _buildLatencyBadge(context, latencyMs!, jitterMs),
                ],
              ],
            ),
          ],
        ),
      );
    });
  }

  Widget _pcCard(
    BuildContext context,
    SavedPc? pc,
    SignalRService? connection, {
    required bool isPrimarySlot,
  }) {
    if (pc == null) {
      final theme = Theme.of(context);
      return Card(
        elevation: 0,
        margin: EdgeInsets.zero,
        color: theme.colorScheme.surface.withValues(alpha: 0.6),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
            color: theme.colorScheme.outlineVariant.withValues(alpha: 0.4),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(tr('Segundo PC'), style: theme.textTheme.titleSmall),
              const SizedBox(height: 4),
              Text(
                tr('Desconectado'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      );
    }
    return Watch((context) {
      final status = connection?.connectionStatus.value;
      final revoked = connection?.isRevoked.value == true;
      final stats = connection?.systemStats.value;
      final online = status == 'Connected';
      final theme = Theme.of(context);
      final statusTheme = StatusTheme.of(context);
      final selected = pc.id == targetPcId;

      return Card(
        elevation: 0,
        margin: EdgeInsets.zero,
        color: selected
            ? theme.colorScheme.surface
            : theme.colorScheme.surface.withValues(alpha: 0.55),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
            color: selected
                ? statusTheme.accent.withValues(alpha: 0.65)
                : theme.colorScheme.outlineVariant.withValues(alpha: 0.4),
            width: selected ? 1.5 : 0.8,
          ),
        ),
        child: InkWell(
          key: ValueKey('pc-target-${pc.id}'),
          borderRadius: BorderRadius.circular(12),
          onTap: () => onTargetSelected(pc),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      pc.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight:
                            selected ? FontWeight.w600 : FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        _buildStatusPill(
                          context,
                          online: online,
                          revoked: revoked,
                          showWolHint: !showInlineTelemetry && pc.hasWakeOnLan,
                        ),
                        if (online &&
                            stats != null &&
                            stats.hasBattery &&
                            stats.batteryPercent != null)
                          _buildBatteryPill(context, stats),
                      ],
                    ),
                    if (showInlineTelemetry && online && stats != null) ...[
                      const SizedBox(height: 6),
                      Text(
                        '${stats.cpuUsage.toStringAsFixed(0)}% CPU · ${stats.ramUsage.toStringAsFixed(0)}% RAM',
                        style: theme.textTheme.bodySmall,
                      ),
                      const SizedBox(height: 2),
                      Wrap(
                        spacing: 8,
                        runSpacing: 2,
                        children: [
                          _tempChip('CPU', stats.cpuTempC, statusTheme),
                          _tempChip('GPU', stats.gpuTempC, statusTheme),
                        ],
                      ),
                      if (_critical(stats.cpuTempC) ||
                          _critical(stats.gpuTempC))
                        Text(
                          tr('Temperatura crítica'),
                          style: TextStyle(
                            color: statusTheme.error,
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                    ],
                  ],
                ),
                const SizedBox(height: 10),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Divider(
                      height: 1,
                      color: theme.colorScheme.outlineVariant.withValues(
                        alpha: 0.35,
                      ),
                    ),
                    const SizedBox(height: 6),
                    if (online)
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Text(
                              '${pc.ip}:${pc.port}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                                fontFamily: 'monospace',
                                fontSize: 10.5,
                              ),
                            ),
                          ),
                          if (isPrimarySlot && latencyMs != null) ...[
                            const SizedBox(width: 4),
                            _buildLatencyBadge(context, latencyMs!, jitterMs),
                          ],
                        ],
                      )
                    else
                      Text(
                        pc.hasWakeOnLan
                            ? tr('WoL configurado')
                            : tr('WoL não configurado'),
                        key: ValueKey('pc-wol-status-${pc.id}'),
                        style: TextStyle(
                          color: pc.hasWakeOnLan
                              ? statusTheme.success
                              : theme.colorScheme.onSurfaceVariant,
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    if (showInlineTelemetry && online) ...[
                      const SizedBox(height: 2),
                      Text(
                        pc.hasWakeOnLan
                            ? tr('WoL configurado')
                            : tr('WoL não configurado'),
                        key: ValueKey('pc-wol-status-${pc.id}'),
                        style: TextStyle(
                          color: pc.hasWakeOnLan
                              ? statusTheme.success
                              : theme.colorScheme.onSurfaceVariant,
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                    if (showInlineTelemetry && selected)
                      Text(
                        tr('Alvo'),
                        style: TextStyle(
                          color: statusTheme.accent,
                          fontSize: 11,
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    });
  }
}
