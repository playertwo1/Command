import 'package:command/core/core.dart';
import 'package:command/src/services/wake_on_lan_service.dart';
import 'package:material_ui/material_ui.dart';

import 'power_card_colors.dart';

class WakeConfigSummaryCard extends StatelessWidget {
  const WakeConfigSummaryCard({
    super.key,
    required this.config,
    required this.effectivePcName,
    required this.isDisabled,
    required this.onConfigure,
  });

  final WakeOnLanConfig? config;
  final String effectivePcName;
  final bool isDisabled;
  final VoidCallback onConfigure;

  @override
  Widget build(BuildContext context) {
    final accent = PowerCardColors.accentOf(context);
    final success = PowerCardColors.successOf(context);
    final error = PowerCardColors.errorOf(context);

    final currentConfig = config;
    final configured = currentConfig != null && currentConfig.isConfigured;
    final ifaceSuffix =
        (currentConfig?.interfaceType != null &&
            currentConfig!.interfaceType!.isNotEmpty &&
            currentConfig.interfaceType != 'unknown')
        ? ' · ${currentConfig.interfaceType!.toUpperCase()}'
        : '';

    return Container(
      key: const ValueKey('wol-config-summary'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: configured
            ? PowerCardColors.buttonBg
            : error.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: configured
              ? success.withValues(alpha: 0.35)
              : error.withValues(alpha: 0.35),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                configured
                    ? Icons.verified_outlined
                    : Icons.warning_amber_rounded,
                size: 16,
                color: configured ? success : error,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  configured
                      ? tr('WoL configurado: {macAddress}{ifaceSuffix}', {
                          'macAddress': currentConfig.macAddress,
                          'ifaceSuffix': ifaceSuffix,
                        })
                      : tr('WoL não configurado para {effectivePcName}', {
                          'effectivePcName': effectivePcName,
                        }),
                  style: TextStyle(
                    color: configured ? Colors.white : error,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              IconButton(
                key: const ValueKey('wol-configure-icon'),
                tooltip: tr('Configurar Wake-on-LAN'),
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                icon: Icon(Icons.tune, size: 16, color: accent),
                onPressed: isDisabled ? null : onConfigure,
              ),
            ],
          ),
          if (!configured) ...[
            const SizedBox(height: 8),
            FilledButton.tonalIcon(
              key: const ValueKey('wol-configure-cta'),
              style: FilledButton.styleFrom(
                backgroundColor: accent.withValues(alpha: 0.18),
                foregroundColor: accent,
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              icon: const Icon(Icons.settings_ethernet, size: 16),
              label: Text(
                tr('Configurar Wake-on-LAN'),
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
              onPressed: isDisabled ? null : onConfigure,
            ),
          ],
        ],
      ),
    );
  }
}

class WakeStatusBanner extends StatelessWidget {
  const WakeStatusBanner({
    super.key,
    required this.status,
    required this.attempt,
    required this.maxAttempts,
    required this.summary,
    required this.steps,
    required this.isProcessing,
    required this.onCancel,
    required this.onRetry,
  });

  final WakeVerificationStatus status;
  final int attempt;
  final int maxAttempts;
  final String? summary;
  final List<String> steps;
  final bool isProcessing;
  final VoidCallback onCancel;
  final VoidCallback onRetry;

  bool get _isWakeActive =>
      status == WakeVerificationStatus.sending ||
      status == WakeVerificationStatus.sentWaiting;

  @override
  Widget build(BuildContext context) {
    if (status == WakeVerificationStatus.idle) {
      return const SizedBox.shrink();
    }

    final accent = PowerCardColors.accentOf(context);
    final success = PowerCardColors.successOf(context);
    final warning = PowerCardColors.warningOf(context);
    final error = PowerCardColors.errorOf(context);

    final (String title, Color color, IconData icon) = switch (status) {
      WakeVerificationStatus.sending => (
        tr('Enviando pedido'),
        accent,
        Icons.wifi_tethering,
      ),
      WakeVerificationStatus.sentWaiting => (
        tr('Pedido enviado'),
        accent,
        Icons.hourglass_top,
      ),
      WakeVerificationStatus.confirmed => (
        tr('PC voltou a responder'),
        success,
        Icons.check_circle_outline,
      ),
      WakeVerificationStatus.unconfirmed => (
        tr('Sem confirmação'),
        warning,
        Icons.warning_amber_rounded,
      ),
      WakeVerificationStatus.error => (
        tr('Falha no Wake-on-LAN'),
        error,
        Icons.error_outline,
      ),
      WakeVerificationStatus.idle => ('', Colors.transparent, Icons.info),
    };

    return Container(
      key: ValueKey('wol-status-${status.name}'),
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 18, color: color),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    color: color,
                    fontWeight: FontWeight.bold,
                    fontSize: 13,
                  ),
                ),
              ),
              if (_isWakeActive)
                TextButton(
                  key: const ValueKey('wol-cancel-button'),
                  onPressed: onCancel,
                  style: TextButton.styleFrom(
                    foregroundColor: Colors.white70,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: const Size(0, 28),
                  ),
                  child: Text(
                    tr('Cancelar'),
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
            ],
          ),
          if (summary != null) ...[
            const SizedBox(height: 6),
            Text(
              summary!,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                height: 1.3,
              ),
            ),
          ],
          if (status == WakeVerificationStatus.sentWaiting &&
              maxAttempts > 0) ...[
            const SizedBox(height: 8),
            LinearProgressIndicator(
              value: attempt > 0
                  ? (attempt / maxAttempts).clamp(0.0, 1.0)
                  : null,
              backgroundColor: Colors.white12,
              valueColor: AlwaysStoppedAnimation<Color>(color),
            ),
          ],
          if (steps.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              tr('Passos de verificação:'),
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w600,
                fontSize: 12,
              ),
            ),
            const SizedBox(height: 4),
            for (final step in steps)
              Padding(
                padding: const EdgeInsets.only(bottom: 3),
                child: Text(
                  '• $step',
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 12,
                    height: 1.3,
                  ),
                ),
              ),
          ],
          if (status == WakeVerificationStatus.unconfirmed ||
              status == WakeVerificationStatus.error) ...[
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                key: const ValueKey('wol-retry-button'),
                onPressed: isProcessing ? null : onRetry,
                icon: const Icon(Icons.refresh, size: 16),
                label: Text(tr('Tentar novamente')),
                style: TextButton.styleFrom(foregroundColor: accent),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
