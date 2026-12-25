import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';

import '../connection/pc_reachability_controller.dart';
import '../connection/pc_reachability_widgets.dart';
import '../connection/pc_store.dart';
import '../services/signalr_service.dart';
import 'status_latency_badge.dart';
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
    this.reachabilityController,
    this.onWakePc,
    this.onConfigureWol,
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
  final PcReachabilityController? reachabilityController;
  final Future<void> Function(SavedPc pc)? onWakePc;
  final Future<void> Function(SavedPc pc)? onConfigureWol;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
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
                            color: theme.colorScheme.primary,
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
              LayoutBuilder(
                builder: (context, constraints) {
                  final textScale = MediaQuery.textScalerOf(context).scale(1.0);
                  final stackVertically =
                      constraints.maxWidth < 300 || textScale >= 1.3;
                  final firstCard = _pcCard(
                    context,
                    primaryPc,
                    primaryConnection,
                    isPrimarySlot: true,
                  );
                  final secondCard = _pcCard(
                    context,
                    secondaryPc,
                    secondaryConnection,
                    isPrimarySlot: false,
                  );
                  if (stackVertically) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        firstCard,
                        const SizedBox(height: 8),
                        secondCard,
                      ],
                    );
                  }
                  return IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(child: firstCard),
                        const SizedBox(width: 8),
                        Expanded(child: secondCard),
                      ],
                    ),
                  );
                },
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
                    foregroundColor: theme.colorScheme.primary,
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

  Widget _tempChip(String label, double? celsius, CommandColors colors) {
    final color = thermalColor(celsius, colors);
    final text = celsius == null ? 'N/D' : '${celsius.toStringAsFixed(0)}°';
    return Text(
      '$label $text',
      style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w600),
    );
  }

  Widget _buildStatusPill({
    required PcReachabilityStatus status,
    required CommandColors colors,
    required ColorScheme scheme,
  }) {
    final (Color color, Widget indicator) = switch (status) {
      PcReachabilityStatus.online => (
        colors.success,
        Icon(Icons.check_circle, size: 13, color: colors.success),
      ),
      PcReachabilityStatus.revoked => (
        colors.danger,
        Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(
            color: colors.danger,
            shape: BoxShape.circle,
          ),
        ),
      ),
      PcReachabilityStatus.offline => (
        colors.danger,
        Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(
            color: colors.danger,
            shape: BoxShape.circle,
          ),
        ),
      ),
      PcReachabilityStatus.checking => (
        scheme.onSurfaceVariant,
        ExcludeSemantics(
          child: SizedBox(
            width: 11,
            height: 11,
            child: CircularProgressIndicator(
              strokeWidth: 1.8,
              color: scheme.onSurfaceVariant,
            ),
          ),
        ),
      ),
      PcReachabilityStatus.waking => (
        scheme.primary,
        ExcludeSemantics(
          child: SizedBox(
            width: 11,
            height: 11,
            child: CircularProgressIndicator(
              strokeWidth: 1.8,
              color: scheme.primary,
            ),
          ),
        ),
      ),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          indicator,
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              pcReachabilityLabel(status),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: color,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBatteryPill(
    SystemStats stats,
    CommandColors colors,
    ColorScheme scheme,
  ) {
    final isCharging = stats.isCharging == true;
    final pct = stats.batteryPercent!;
    final color = isCharging
        ? colors.success
        : (pct <= 20 ? colors.danger : scheme.primary);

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
            color: color,
          ),
          const SizedBox(width: 2),
          Text(
            '$pct%',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.bold,
              color: color,
            ),
          ),
        ],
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
      final colors = CommandColors.of(context);
      final endpoint = currentUrl.isNotEmpty && currentUrl != 'Not Initialized'
          ? currentUrl
          : '127.0.0.1:4787';

      return Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: theme.colorScheme.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: online
                ? theme.colorScheme.primary.withValues(alpha: 0.55)
                : colors.danger.withValues(alpha: 0.55),
            width: 1.2,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  tr('PC Conectado'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                _buildStatusPill(
                  status: online
                      ? PcReachabilityStatus.online
                      : revoked
                      ? PcReachabilityStatus.revoked
                      : PcReachabilityStatus.offline,
                  colors: colors,
                  scheme: theme.colorScheme,
                ),
                if (stats != null &&
                    stats.hasBattery &&
                    stats.batteryPercent != null)
                  _buildBatteryPill(stats, colors, theme.colorScheme),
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
                      fontSize: 12,
                    ),
                  ),
                ),
                if (online && latencyMs != null) ...[
                  const SizedBox(width: 8),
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
    final reachability =
        reachabilityController ?? tryResolvePcReachabilityController();

    return Watch((context) {
      final connStatus = connection?.connectionStatus.value;
      final connRevoked = connection?.isRevoked.value == true;
      final stats = connection?.systemStats.value;
      final reachabilityStatus = reachability?.statusFor(pc);

      final PcReachabilityStatus effectiveStatus;
      if (reachabilityStatus == PcReachabilityStatus.waking) {
        effectiveStatus = PcReachabilityStatus.waking;
      } else if (connection != null) {
        effectiveStatus = connRevoked
            ? PcReachabilityStatus.revoked
            : connStatus == 'Connected'
            ? PcReachabilityStatus.online
            : PcReachabilityStatus.offline;
      } else if (reachabilityStatus != null) {
        effectiveStatus = reachabilityStatus;
      } else {
        effectiveStatus = PcReachabilityStatus.offline;
      }

      final online = effectiveStatus == PcReachabilityStatus.online;
      final revoked = effectiveStatus == PcReachabilityStatus.revoked;
      final waking = effectiveStatus == PcReachabilityStatus.waking;
      final theme = Theme.of(context);
      final colors = CommandColors.of(context);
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
                ? theme.colorScheme.primary.withValues(alpha: 0.65)
                : theme.colorScheme.outlineVariant.withValues(alpha: 0.4),
            width: selected ? 1.5 : 0.8,
          ),
        ),
        child: AccessibleSurface(
          key: ValueKey('pc-target-${pc.id}'),
          selected: selected,
          borderRadius: BorderRadius.circular(12),
          enableInkSplash: true,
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
                        fontWeight: selected
                            ? FontWeight.w600
                            : FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        _buildStatusPill(
                          status: effectiveStatus,
                          colors: colors,
                          scheme: theme.colorScheme,
                        ),
                        if (online &&
                            stats != null &&
                            stats.hasBattery &&
                            stats.batteryPercent != null)
                          _buildBatteryPill(stats, colors, theme.colorScheme),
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
                          _tempChip('CPU', stats.cpuTempC, colors),
                          _tempChip('GPU', stats.gpuTempC, colors),
                        ],
                      ),
                      if (_critical(stats.cpuTempC) ||
                          _critical(stats.gpuTempC))
                        Text(
                          tr('Temperatura crítica'),
                          style: TextStyle(
                            color: colors.danger,
                            fontSize: 12,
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
                          if (pc.isUsbLoopback) ...[
                            AccessibleBadge(
                              key: ValueKey('pc-usb-badge-${pc.id}'),
                              leadingIcon: Icons.usb,
                              label: tr('USB'),
                              tintColor: theme.colorScheme.primary,
                              usePrimaryToken: true,
                            ),
                            const SizedBox(width: 6),
                          ],
                          Expanded(
                            child: Text(
                              pc.isUsbLoopback
                                  ? '${pc.ip}:${pc.effectiveControlPort}'
                                  : '${pc.ip}:${pc.port}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                                fontFamily: 'monospace',
                                fontSize: 12,
                              ),
                            ),
                          ),
                          if (isPrimarySlot && latencyMs != null) ...[
                            const SizedBox(width: 4),
                            StatusLatencyBadge(
                              latencyMs: latencyMs!,
                              jitterMs: jitterMs,
                              onTap: onMeasureLatency,
                            ),
                          ],
                        ],
                      )
                    else if (revoked)
                      Text(
                        tr('Requer re-pareamento (QR)'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: colors.danger,
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                        ),
                      )
                    else if (waking)
                      Row(
                        key: ValueKey('pc-wol-action-${pc.id}'),
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          ExcludeSemantics(
                            child: SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: theme.colorScheme.primary,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              tr('Acordando...'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: theme.colorScheme.primary,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      )
                    else
                      TextButton.icon(
                        key: ValueKey('pc-wol-action-${pc.id}'),
                        onPressed: () {
                          if (pc.hasWakeOnLan) {
                            if (onWakePc != null) {
                              onWakePc!(pc);
                            } else {
                              wakePcWithFeedback(
                                context: context,
                                pc: pc,
                                reachabilityController: reachability,
                              );
                            }
                          } else {
                            if (onConfigureWol != null) {
                              onConfigureWol!(pc);
                            } else {
                              configureAndOptionallyWakePc(
                                context: context,
                                pc: pc,
                                reachabilityController: reachability,
                              );
                            }
                          }
                        },
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          minimumSize: const Size(0, 32),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          visualDensity: VisualDensity.compact,
                          foregroundColor: pc.hasWakeOnLan
                              ? colors.success
                              : theme.colorScheme.primary,
                        ),
                        icon: Icon(
                          pc.hasWakeOnLan
                              ? Icons.power_settings_new
                              : Icons.settings_power,
                          size: 15,
                        ),
                        label: Text(
                          pc.hasWakeOnLan
                              ? tr('Acordar')
                              : tr('Configurar WoL'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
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
                              ? colors.success
                              : theme.colorScheme.onSurfaceVariant,
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                    if (showInlineTelemetry && selected)
                      Text(
                        tr('Alvo'),
                        style: TextStyle(
                          color: theme.colorScheme.primary,
                          fontSize: 12,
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
