import 'package:command/core/core.dart';
import 'package:command/src/stream_deck/stream_deck_controller.dart';
import 'package:command/src/stream_deck/widgets/button_property_panel.dart';
import 'package:command/src/stream_deck/widgets/button_transfer_dialog.dart';
import 'package:material_ui/material_ui.dart';

class DesktopPropertySidebar extends StatelessWidget {
  final double width;
  final StreamDeckController controller;
  final DeckProfile? currentProfile;
  final List<DeckProfile> profiles;
  final DeckButton? selectedButton;
  final GlobalKey<ButtonPropertyPanelState> panelKey;
  final int gridRows;
  final int gridCols;
  final Future<void> Function(VoidCallback proceed) guardDirty;
  final void Function(DeckButton? next) onSelectionChanged;
  final Future<void> Function(DeckButton previous) onClearWithUndo;

  const DesktopPropertySidebar({
    super.key,
    required this.width,
    required this.controller,
    required this.currentProfile,
    required this.profiles,
    required this.selectedButton,
    required this.panelKey,
    required this.gridRows,
    required this.gridCols,
    required this.guardDirty,
    required this.onSelectionChanged,
    required this.onClearWithUndo,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final selected = selectedButton;
    return SizedBox(
      width: width,
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          border: Border(left: BorderSide(color: scheme.outlineVariant)),
        ),
        child: Material(
          color: scheme.surfaceContainer,
          child: selected == null
              ? const _DesktopEditorGuide()
              : Column(
                  children: [
                    if (currentProfile != null &&
                        currentProfile!.revision != null &&
                        currentProfile!.buttons.any((b) => b.id == selected.id))
                      OverflowBar(
                        children: [
                          for (final duplicate in [true, false])
                            TextButton.icon(
                              icon: Icon(
                                duplicate
                                    ? Icons.copy_outlined
                                    : Icons.open_with,
                              ),
                              label: Text(
                                duplicate ? tr('Duplicar') : tr('Mover'),
                              ),
                              onPressed: () => guardDirty(() async {
                                final source = controller.currentProfile.value;
                                final selectedId = selected.id;
                                if (source == null || selectedId.isEmpty) {
                                  return;
                                }
                                final matches = source.buttons.where(
                                  (b) => b.id == selectedId,
                                );
                                if (matches.isEmpty) return;
                                await showButtonTransfer(
                                  context,
                                  controller: controller,
                                  source: source,
                                  button: matches.first,
                                  duplicate: duplicate,
                                );
                                if (!context.mounted ||
                                    selectedButton?.id != selectedId) {
                                  return;
                                }
                                final updated = controller.currentProfile.value;
                                if (updated?.id != source.id) return;
                                final selection = updated!.buttons.where(
                                  (b) => b.id == selectedId,
                                );
                                onSelectionChanged(selection.firstOrNull);
                              }),
                            ),
                        ],
                      ),
                    Expanded(
                      child: ButtonPropertyPanel(
                        key: panelKey,
                        button: selected,
                        profiles: profiles,
                        activeProfileId: currentProfile?.id,
                        gridRows: gridRows,
                        gridColumns: gridCols,
                        onMove: (newRow, newCol) async {
                          if (selected.id.isEmpty) return;
                          await controller.moveButton(selected, newRow, newCol);
                          if (!context.mounted) return;
                          final updated = controller.currentProfile.value;
                          final moved = updated?.buttons
                              .where((b) => b.id == selected.id)
                              .firstOrNull;
                          onSelectionChanged(
                            moved ??
                                selected.copyWith(row: newRow, column: newCol),
                          );
                        },
                        onSave: (btn) {
                          if (btn.id.isEmpty) {
                            onClearWithUndo(selected);
                            onSelectionChanged(null);
                          } else {
                            controller.updateButton(btn);
                            onSelectionChanged(btn);
                          }
                        },
                        onCancel: () =>
                            guardDirty(() => onSelectionChanged(null)),
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}

class _DesktopEditorGuide extends StatelessWidget {
  const _DesktopEditorGuide();

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    Widget step(IconData icon, String text) => Padding(
      padding: const EdgeInsets.only(top: 18),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: Theme.of(context).colorScheme.primary),
          const SizedBox(width: 12),
          Expanded(
            child: Text(text, style: TextStyle(color: muted, height: 1.35)),
          ),
        ],
      ),
    );

    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            tr('Como configurar o deck'),
            style: Theme.of(
              context,
            ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
          ),
          step(
            Icons.add_box_outlined,
            tr('Selecione uma célula vazia para criar um botão.'),
          ),
          step(
            Icons.touch_app_outlined,
            tr('Selecione um botão para editar rótulo, ação e aparência.'),
          ),
          step(
            Icons.open_with,
            tr('Arraste um botão para mover ou trocar de posição.'),
          ),
          step(
            Icons.phone_android,
            tr('As alterações salvas aparecem no celular.'),
          ),
        ],
      ),
    );
  }
}
