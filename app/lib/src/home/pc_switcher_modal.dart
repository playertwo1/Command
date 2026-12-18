import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';

import '../connection/pc_store.dart';

/// Displays the modal bottom sheet for switching between paired PCs.
Future<void> showPcSwitcherModal({
  required BuildContext context,
  required List<SavedPc> savedPcs,
  required SavedPc? currentPc,
  required Future<void> Function(SavedPc pc) onSelectPc,
  required VoidCallback onManagePcs,
}) {
  final theme = Theme.of(context);
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: theme.colorScheme.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) => PcSwitcherModal(
      savedPcs: savedPcs,
      currentPc: currentPc,
      onClose: () => Navigator.of(ctx).pop(),
      onSelectPc: (pc) async {
        Navigator.of(ctx).pop();
        if (pc.id != currentPc?.id) {
          await onSelectPc(pc);
        }
      },
      onManagePcs: () {
        Navigator.of(ctx).pop();
        onManagePcs();
      },
    ),
  );
}

/// Modal bottom sheet content listing paired PCs and allowing active PC switching.
class PcSwitcherModal extends StatelessWidget {
  final List<SavedPc> savedPcs;
  final SavedPc? currentPc;
  final VoidCallback onClose;
  final Future<void> Function(SavedPc pc) onSelectPc;
  final VoidCallback onManagePcs;

  const PcSwitcherModal({
    super.key,
    required this.savedPcs,
    required this.currentPc,
    required this.onClose,
    required this.onSelectPc,
    required this.onManagePcs,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = StatusTheme.of(context);
    final activeBadgeFg = StatusTheme.onTintedSurface(
      status.accent,
      theme.colorScheme.surface,
      tintAlpha: 0.2,
      minRatio: kWcagMinNormalTextContrast,
    );
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.computer,
                      color: status.accent,
                      size: 22,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      tr('Computadores Pareados'),
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
                AccessibleIconButton(
                  icon: const Icon(Icons.close, size: 20),
                  tooltip: tr('Fechar'),
                  onPressed: onClose,
                ),
              ],
            ),
            const SizedBox(height: 12),
            for (final pc in savedPcs) ...[
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  pc.id == currentPc?.id
                      ? Icons.radio_button_checked
                      : Icons.radio_button_unchecked,
                  color: pc.id == currentPc?.id
                      ? status.accent
                      : theme.colorScheme.onSurfaceVariant,
                ),
                title: Text(
                  pc.name,
                  style: TextStyle(
                    fontWeight: pc.id == currentPc?.id
                        ? FontWeight.bold
                        : FontWeight.normal,
                  ),
                ),
                subtitle: Text(
                  '${pc.ip}:${pc.port}${pc.lastConnectedAt != null ? tr(' · Visto às {v}:{v2}', {'v': pc.lastConnectedAt!.hour.toString().padLeft(2, '0'), 'v2': pc.lastConnectedAt!.minute.toString().padLeft(2, '0')}) : ''}',
                  style: TextStyle(
                    fontSize: 12,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                trailing: pc.id == currentPc?.id
                    ? Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: status.accent.withValues(alpha: 0.2),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          tr('Ativo'),
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            color: activeBadgeFg,
                          ),
                        ),
                      )
                    : null,
                onTap: () => onSelectPc(pc),
              ),
              const Divider(height: 1),
            ],
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: onManagePcs,
                icon: const Icon(Icons.settings_outlined, size: 18),
                label: Text(tr('Gerenciar PCs e Novo Pareamento')),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
