import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';

/// Exibe o resumo de alterações (dry-run diff) antes de confirmar uma restauração.
Future<bool?> showBackupRestorePreviewDialog(
  BuildContext context, {
  required BackupRestorePreviewModel preview,
  String? title,
  String? confirmLabel,
  Key? confirmButtonKey,
}) {
  final scheme = Theme.of(context).colorScheme;
  final cmd = CommandTheme.of(context);

  return showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      key: const Key('backup_restore_preview_dialog'),
      title: Text(title ?? tr('Confirmar restauração?')),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                tr(
                  'Um ponto de segurança automático será salvo no PC antes de aplicar estas alterações.',
                ),
                style: TextStyle(color: cmd.muted, fontSize: 13),
              ),
              const SizedBox(height: 12),
              _PreviewCountRow(
                icon: Icons.dashboard_customize_outlined,
                color: scheme.primary,
                text: tr(
                  'Perfis: {added} novo(s), {replaced} substituído(s)',
                  {
                    'added': preview.profilesAdded,
                    'replaced': preview.profilesReplaced,
                  },
                ),
              ),
              if (preview.routinesAdded > 0 || preview.routinesReplaced > 0) ...[
                const SizedBox(height: 6),
                _PreviewCountRow(
                  icon: Icons.auto_fix_high_outlined,
                  color: scheme.primary,
                  text: tr(
                    'Rotinas: {added} nova(s), {replaced} substituída(s)',
                    {
                      'added': preview.routinesAdded,
                      'replaced': preview.routinesReplaced,
                    },
                  ),
                ),
              ],
              if (preview.permissionsAdded > 0 ||
                  preview.permissionsReplaced > 0) ...[
                const SizedBox(height: 6),
                _PreviewCountRow(
                  icon: Icons.admin_panel_settings_outlined,
                  color: scheme.primary,
                  text: tr(
                    'Permissões: {added} nova(s), {replaced} atualizada(s)',
                    {
                      'added': preview.permissionsAdded,
                      'replaced': preview.permissionsReplaced,
                    },
                  ),
                ),
              ],
              if (preview.replacedProfileNames.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(
                  tr('Perfis que serão substituídos:'),
                  style: TextStyle(
                    color: scheme.onSurface,
                    fontWeight: FontWeight.w600,
                    fontSize: 12.5,
                  ),
                ),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final name in preview.replacedProfileNames.take(6))
                      Chip(
                        label: Text(name, style: const TextStyle(fontSize: 12)),
                        visualDensity: VisualDensity.compact,
                      ),
                  ],
                ),
              ],
              if (preview.privilegedCount > 0) ...[
                const SizedBox(height: 10),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.warning_amber_rounded,
                      color: cmd.warning,
                      size: 18,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        tr(
                          '{n} botão(ões) privilegiado(s) exigirão confirmação segura ou uso no PC.',
                          {'n': preview.privilegedCount},
                        ),
                        style: TextStyle(color: cmd.warning, fontSize: 12),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: Text(tr('Cancelar')),
        ),
        FilledButton(
          key: confirmButtonKey ?? const Key('btn_confirm_preview_restore'),
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(confirmLabel ?? tr('Restaurar')),
        ),
      ],
    ),
  );
}

class _PreviewCountRow extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String text;

  const _PreviewCountRow({
    required this.icon,
    required this.color,
    required this.text,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        Icon(icon, size: 17, color: color),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              color: scheme.onSurface,
              fontSize: 13,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ],
    );
  }
}
