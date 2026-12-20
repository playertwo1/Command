import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';

class PowerCardHeader extends StatelessWidget {
  const PowerCardHeader({super.key});

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final colors = CommandColors.of(context);
    return Row(
      children: [
        Icon(Icons.power_settings_new, color: accent, size: 24),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                tr('Controle de Energia & Sessão'),
                style: TextStyle(
                  color: colors.foreground,
                  fontWeight: FontWeight.bold,
                  fontSize: 15,
                ),
              ),
              Text(
                tr('Bloquear, suspender, desligar e reiniciar com confirmação'),
                style: TextStyle(color: colors.muted, fontSize: 11),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class PowerActionGrid extends StatelessWidget {
  const PowerActionGrid({
    super.key,
    required this.isProcessing,
    required this.isLidUpdating,
    required this.isWakeActive,
    required this.onPowerAction,
    required this.onDisplayOff,
    required this.onWakeOnLan,
    this.onOpenDockMode,
  });

  final bool isProcessing;
  final bool isLidUpdating;
  final bool isWakeActive;
  final void Function(String action, String actionName) onPowerAction;
  final VoidCallback onDisplayOff;
  final VoidCallback onWakeOnLan;
  final VoidCallback? onOpenDockMode;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final colors = CommandColors.of(context);
    final neutralBorder = BorderSide(color: colors.border);
    final accentBorder = BorderSide(color: accent.withValues(alpha: 0.45));

    ButtonStyle actionButtonStyle(BorderSide side) => ElevatedButton.styleFrom(
      backgroundColor: colors.elevated,
      foregroundColor: colors.foreground,
      elevation: 0,
      padding: const EdgeInsets.symmetric(vertical: 12),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: side,
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: ElevatedButton.icon(
                icon: const Icon(Icons.lock_outline, size: 18),
                label: Text(tr('Bloquear PC')),
                style: actionButtonStyle(neutralBorder),
                onPressed: isProcessing
                    ? null
                    : () => onPowerAction('lock', tr('Bloquear PC')),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: ElevatedButton.icon(
                icon: const Icon(Icons.bedtime_outlined, size: 18),
                label: Text(tr('Suspender PC')),
                style: actionButtonStyle(neutralBorder),
                onPressed: isProcessing
                    ? null
                    : () => onPowerAction('sleep', tr('Suspender PC')),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: ElevatedButton.icon(
                icon: Icon(Icons.power_settings_new, size: 18, color: accent),
                label: Text(tr('Desligar PC')),
                style: actionButtonStyle(accentBorder),
                onPressed: isProcessing
                    ? null
                    : () => onPowerAction('shutdown', tr('Desligar PC')),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: ElevatedButton.icon(
                icon: Icon(Icons.restart_alt, size: 18, color: accent),
                label: Text(tr('Reiniciar PC')),
                style: actionButtonStyle(accentBorder),
                onPressed: isProcessing
                    ? null
                    : () => onPowerAction('restart', tr('Reiniciar PC')),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          child: ElevatedButton.icon(
            key: const ValueKey('power-display-off-button'),
            icon: Icon(
              Icons.desktop_access_disabled_outlined,
              size: 18,
              color: accent,
            ),
            label: Text(tr('Desligar tela')),
            style: actionButtonStyle(neutralBorder),
            onPressed: (isProcessing || isLidUpdating) ? null : onDisplayOff,
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                icon: Icon(Icons.wifi_tethering, size: 18, color: accent),
                label: Text(
                  tr('Wake-on-LAN (Ligar PC)'),
                  style: TextStyle(color: accent, fontSize: 12),
                ),
                style: OutlinedButton.styleFrom(
                  side: BorderSide(color: accent),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                onPressed: (isProcessing || isWakeActive) ? null : onWakeOnLan,
              ),
            ),
            if (onOpenDockMode != null) ...[
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  icon: Icon(Icons.dock_outlined, size: 18, color: accent),
                  label: Text(
                    tr('Modo Dock (Mesa)'),
                    style: TextStyle(color: accent, fontSize: 12),
                  ),
                  style: OutlinedButton.styleFrom(
                    side: BorderSide(color: accent.withValues(alpha: 0.5)),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  onPressed: onOpenDockMode,
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }
}
