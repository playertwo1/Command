import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';

/// Entry card on the Home tab that navigates to the detailed PC metrics view.
class StatusPcDetailsCard extends StatelessWidget {
  final VoidCallback onTap;

  const StatusPcDetailsCard({super.key, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cmd = CommandTheme.of(context);

    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: cmd.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: cmd.border),
      ),
      child: AccessibleSurface(
        key: const ValueKey('pc_details_entry_card'),
        enableInkSplash: true,
        alignment: Alignment.centerLeft,
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tr('Detalhes do PC'),
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      tr(
                        'Gráficos 60s, volumes de disco, processos e diagnóstico',
                      ),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                Icons.chevron_right,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
