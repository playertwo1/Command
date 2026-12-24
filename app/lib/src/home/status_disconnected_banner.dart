import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';

/// Conditional banner shown on the Home tab when Command Bridge is disconnected.
class StatusDisconnectedBanner extends StatelessWidget {
  final VoidCallback onTroubleshoot;
  final VoidCallback onOpenSettings;
  final VoidCallback onReconnect;

  const StatusDisconnectedBanner({
    super.key,
    required this.onTroubleshoot,
    required this.onOpenSettings,
    required this.onReconnect,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = StatusTheme.of(context);
    final errorFg = StatusTheme.onTintedSurface(
      status.error,
      theme.colorScheme.surface,
      tintAlpha: 0.12,
    );
    final troubleshootFg = StatusTheme.onTintedSurface(
      status.warning,
      theme.colorScheme.surface,
      tintAlpha: 0.12,
    );
    final reconnectFg = StatusTheme.onTintedSurface(
      status.accent,
      theme.colorScheme.surface,
      tintAlpha: 0.12,
    );
    final disconnectedTitle = tr('Command Bridge Desconectado');
    final disconnectedDetail = tr(
      'Tentando reconectar automaticamente. Verifique se o aplicativo está aberto no PC ou abra as configurações.',
    );

    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: AccessibleStatusRegion(
        announcement: '$disconnectedTitle. $disconnectedDetail',
        assertiveness: Assertiveness.assertive,
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: status.error.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: status.error.withValues(alpha: 0.4),
              width: 1.0,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.wifi_off, color: errorFg, size: 24),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          disconnectedTitle,
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 13,
                            color: errorFg,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          disconnectedDetail,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                            fontSize: 12,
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
                    key: const ValueKey('troubleshoot_bridge_button'),
                    style: TextButton.styleFrom(
                      foregroundColor: troubleshootFg,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    onPressed: onTroubleshoot,
                    icon: const Icon(Icons.troubleshoot, size: 16),
                    label: Text(tr('Diagnosticar')),
                  ),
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
                    key: const ValueKey('reconnect_bridge_button'),
                    style: TextButton.styleFrom(
                      foregroundColor: reconnectFg,
                      minimumSize: const Size(48, 48),
                      padding: const EdgeInsets.symmetric(horizontal: 12),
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
      ),
    );
  }
}
