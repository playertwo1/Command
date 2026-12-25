import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';

/// Card offering diagnostics report export in Markdown or JSON format.
class StatusDiagnosticsExportCard extends StatelessWidget {
  final VoidCallback onExport;

  const StatusDiagnosticsExportCard({super.key, required this.onExport});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      elevation: 0,
      color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: theme.colorScheme.primary.withValues(alpha: 0.25),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primary.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    Icons.health_and_safety_outlined,
                    color: CommandColors.onTintedPrimary(
                      theme.colorScheme,
                      surfaceColor: theme.colorScheme.surfaceContainerHighest,
                      tintAlpha: 0.15,
                    ),
                    size: 20,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        tr('Diagnóstico do Sistema'),
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text(
                        tr(
                          'Exportação e compartilhamento de relatório completo e sanitizado',
                        ),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: FilledButton.tonalIcon(
                    key: const ValueKey('export_diagnostics_card_button'),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      backgroundColor: theme.colorScheme.primary.withValues(
                        alpha: 0.15,
                      ),
                      foregroundColor: CommandColors.onTintedPrimary(
                        theme.colorScheme,
                        surfaceColor: theme.colorScheme.surfaceContainerHighest,
                        tintAlpha: 0.15,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    icon: const Icon(Icons.file_download_outlined, size: 18),
                    label: Text(
                      tr('Exportar Relatório (Markdown / JSON)'),
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                      ),
                    ),
                    onPressed: onExport,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
