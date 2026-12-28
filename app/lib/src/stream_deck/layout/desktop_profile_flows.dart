import 'package:command/core/core.dart';
import 'package:command/src/stream_deck/stream_deck_controller.dart';
import 'package:command/src/stream_deck/widgets/profile_settings_dialog.dart';
import 'package:command/src/stream_deck/widgets/starter_templates_sheet.dart';
import 'package:material_ui/material_ui.dart';

DeckButton? reconcileDeckSelection(
  DeckProfile? profile, {
  DeckButton? current,
  String? preferredId,
  int? preferredRow,
  int? preferredCol,
}) {
  if (profile == null) return null;
  DeckButton? next;
  final lookupId = preferredId ?? current?.id;
  if (lookupId != null && lookupId.isNotEmpty) {
    next = profile.buttons.where((b) => b.id == lookupId).firstOrNull;
  }
  final targetRow = preferredRow ?? current?.row;
  final targetCol = preferredCol ?? current?.column;
  if (next == null && targetRow != null && targetCol != null) {
    next = profile.buttons
        .where((b) => b.row == targetRow && b.column == targetCol)
        .firstOrNull;
  }
  return next;
}

/// Prompts to discard unsaved button edits when [isDirty] is true before
/// invoking [proceed].
Future<void> guardDirtyDeckDraft(
  BuildContext context, {
  required bool isDirty,
  required VoidCallback proceed,
}) async {
  if (!isDirty) {
    proceed();
    return;
  }
  final discard = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(tr('Descartar as alterações?')),
      content: Text(tr('O botão tem mudanças que ainda não foram salvas.')),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: Text(tr('Continuar editando')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(tr('Descartar')),
        ),
      ],
    ),
  );
  if (discard == true && context.mounted) proceed();
}

Future<void> createNewDeckProfileFlow(
  BuildContext context, {
  required StreamDeckController controller,
  required VoidCallback onCreated,
  required VoidCallback onNotCreated,
}) async {
  final result = await showNewProfileDialog(context);
  if (result == null || !context.mounted) return;
  final created = await controller.createProfile(
    name: result.name,
    isFolder: result.isFolder,
  );
  if (!context.mounted) return;
  if (created != null) {
    controller.switchProfile(created.id);
    onCreated();
  } else {
    onNotCreated();
  }
}

void deleteDeckProfileFlow(
  BuildContext context, {
  required StreamDeckController controller,
  required DeckProfile profile,
  required VoidCallback onDeleted,
  required VoidCallback onUndo,
}) {
  showDialog(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(tr('Excluir perfil?')),
      content: Text(
        tr('Excluir "{name}"? Você poderá desfazer esta ação.', {
          'name': profile.name,
        }),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: Text(tr('Cancelar')),
        ),
        TextButton(
          onPressed: () async {
            Navigator.pop(ctx);
            final err = await controller.deleteProfile(profile.id);
            if (!context.mounted) return;
            if (err != null) {
              ScaffoldMessenger.of(
                context,
              ).showSnackBar(SnackBar(content: Text(err)));
              return;
            }
            onDeleted();
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  tr('Perfil "{name}" excluído.', {'name': profile.name}),
                ),
                duration: const Duration(seconds: 6),
                action: SnackBarAction(
                  label: tr('Desfazer'),
                  onPressed: onUndo,
                ),
              ),
            );
          },
          style: TextButton.styleFrom(
            foregroundColor: CommandColors.of(ctx).danger,
          ),
          child: Text(tr('Excluir')),
        ),
      ],
    ),
  );
}

void renameDeckProfileFlow(
  BuildContext context, {
  required StreamDeckController controller,
  required DeckProfile? profile,
  required VoidCallback onUpdated,
}) {
  if (profile == null) return;
  final canToggleFolder =
      profile.isFolder ||
      controller.profiles.value.where((p) => !p.isFolder).length > 1;
  ProfileSettingsDialog.show(context, profile, (updated) async {
    await controller.updateProfileFull(updated);
    if (context.mounted) {
      onUpdated();
    }
  }, canToggleFolder: canToggleFolder);
}

void openStarterTemplatesFlow(
  BuildContext context, {
  required StreamDeckController controller,
  required Future<void> Function(VoidCallback proceed) guardDirty,
  required VoidCallback onApplied,
}) {
  guardDirty(() {
    StarterTemplatesDialog.show(
      context,
      onApplied: (created) async {
        await controller.loadProfiles();
        controller.switchProfile(created.id);
        if (context.mounted) {
          onApplied();
        }
      },
    );
  });
}

Future<void> clearDeckButtonWithUndo(
  BuildContext context, {
  required StreamDeckController controller,
  required DeckButton previous,
  required VoidCallback onUndo,
}) async {
  final err = await controller.updateButton(
    DeckButton(
      id: '',
      row: previous.row,
      column: previous.column,
      label: '',
      backgroundColor: '',
    ),
  );
  if (!context.mounted) return;
  if (err != null) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
    return;
  }
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(tr('Botão removido.')),
      duration: const Duration(seconds: 6),
      action: SnackBarAction(label: tr('Desfazer'), onPressed: onUndo),
    ),
  );
}

Future<void> cutDeckButtonWithUndo(
  BuildContext context, {
  required StreamDeckController controller,
  required DeckButton selected,
  required VoidCallback onCut,
  required VoidCallback onUndo,
}) async {
  controller.copyButton(selected);
  final err = await controller.updateButton(
    DeckButton(
      id: '',
      row: selected.row,
      column: selected.column,
      label: '',
      backgroundColor: '',
    ),
  );
  if (!context.mounted) return;
  if (err != null) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
    return;
  }
  onCut();
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(tr('Botão recortado.')),
      duration: const Duration(seconds: 6),
      action: SnackBarAction(label: tr('Desfazer'), onPressed: onUndo),
    ),
  );
}

Future<void> pasteDeckButtonFlow(
  BuildContext context, {
  required StreamDeckController controller,
  required DeckButton selected,
  required void Function(String? pastedId) onPasted,
}) async {
  final err = await controller.pasteButtonAt(selected.row, selected.column);
  if (!context.mounted) return;
  if (err != null) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
    return;
  }
  final pasted = controller.currentProfile.value?.buttons
      .where((b) => b.row == selected.row && b.column == selected.column)
      .firstOrNull;
  onPasted(pasted?.id);
  ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text(tr('Botão colado.'))));
}
