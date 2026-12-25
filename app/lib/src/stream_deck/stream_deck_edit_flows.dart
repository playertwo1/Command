import 'dart:async';

import 'package:command/core/core.dart';
import 'package:command/src/stream_deck/backup/backup_import_flow.dart';
import 'package:command/src/stream_deck/stream_deck_controller.dart';
import 'package:command/src/stream_deck/stream_deck_sync_coordinator.dart';
import 'package:command/src/stream_deck/widgets/button_editor_dialog.dart';
import 'package:command/src/stream_deck/widgets/button_transfer_dialog.dart';
import 'package:command/src/stream_deck/widgets/profile_settings_dialog.dart';
import 'package:command/src/stream_deck/widgets/starter_templates_sheet.dart';
import 'package:collection/collection.dart';
import 'package:material_ui/material_ui.dart';

/// UI flow helpers for mobile Stream Deck button editing, drag persistence,
/// profile settings, profile creation, starter templates, and backup import.
class StreamDeckEditFlows {
  StreamDeckEditFlows({
    required this.controller,
    required this.sync,
    required this.isMounted,
    required this.setSavingDrag,
    required this.setImportingBackup,
    required this.isImportingBackup,
  });

  final StreamDeckController controller;
  final StreamDeckSyncCoordinator sync;
  final bool Function() isMounted;
  final void Function(bool saving) setSavingDrag;
  final void Function(bool importing) setImportingBackup;
  final bool Function() isImportingBackup;

  Future<void> showButtonMenu(
    BuildContext context,
    DeckButton button, {
    required Future<void> Function(
      DeckButton button,
      List<DeckProfile> profiles, {
      String gesture,
    })
    onExecutePress,
    List<DeckProfile>? profiles,
    int? gridRows,
    int? gridColumns,
  }) async {
    final source = controller.currentProfile.value;
    if (source == null) return;
    final hasDoubleTap = button.doubleTapAction != null;
    final result = await showModalBottomSheet<String>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (hasDoubleTap)
              ListTile(
                key: const ValueKey('button_menu_double_tap_action'),
                leading: const Icon(Icons.touch_app_outlined),
                title: Text(tr('Executar ação de toque duplo')),
                onTap: () => Navigator.pop(sheetContext, 'doubleTap'),
              ),
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: Text(tr('Editar botão')),
              onTap: () => Navigator.pop(sheetContext, 'edit'),
            ),
            ListTile(
              key: const ValueKey('button_menu_copy_action'),
              leading: const Icon(Icons.content_copy_outlined),
              title: Text(tr('Copiar')),
              onTap: () => Navigator.pop(sheetContext, 'copy'),
            ),
            ListTile(
              key: const ValueKey('button_menu_cut_action'),
              enabled: source.revision != null && !controller.offline.value,
              leading: const Icon(Icons.content_cut_outlined),
              title: Text(tr('Recortar')),
              onTap: () => Navigator.pop(sheetContext, 'cut'),
            ),
            ListTile(
              enabled: source.revision != null && !controller.offline.value,
              leading: const Icon(Icons.copy_outlined),
              title: Text(tr('Duplicar')),
              onTap: () => Navigator.pop(sheetContext, 'duplicate'),
            ),
            ListTile(
              enabled: source.revision != null && !controller.offline.value,
              leading: const Icon(Icons.open_with),
              title: Text(tr('Mover')),
              onTap: () => Navigator.pop(sheetContext, 'move'),
            ),
          ],
        ),
      ),
    );
    if (!isMounted() || !context.mounted || result == null) return;
    if (result == 'doubleTap') {
      await onExecutePress(
        button,
        profiles ?? controller.profiles.value,
        gesture: 'doubleTap',
      );
    } else if (result == 'edit') {
      editButton(context, button, gridRows: gridRows, gridColumns: gridColumns);
    } else if (result == 'copy') {
      controller.copyButton(button);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(tr('Botão copiado.'))));
    } else if (result == 'cut') {
      await _cutButton(context, button);
    } else {
      await showButtonTransfer(
        context,
        controller: controller,
        source: source,
        button: button,
        duplicate: result == 'duplicate',
      );
    }
  }

  Future<void> _cutButton(BuildContext context, DeckButton button) async {
    final messenger = ScaffoldMessenger.of(context);
    controller.copyButton(button);
    final err = await controller.updateButton(
      DeckButton(
        id: '',
        row: button.row,
        column: button.column,
        label: '',
        backgroundColor: '',
      ),
    );
    if (!isMounted()) return;
    if (err != null) {
      messenger.showSnackBar(
        SnackBar(content: Text(err), duration: const Duration(seconds: 6)),
      );
      return;
    }
    _showUndoSnackBar(messenger, tr('Botão recortado.'));
  }

  void _showUndoSnackBar(ScaffoldMessengerState messenger, String message) {
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(message),
        duration: const Duration(seconds: 6),
        action: SnackBarAction(
          label: tr('Desfazer'),
          onPressed: () {
            unawaited(undoWithFeedback(messenger));
          },
        ),
      ),
    );
  }

  Future<void> undoWithFeedback(ScaffoldMessengerState messenger) async {
    final ok = await controller.undo();
    if (!ok && isMounted()) {
      final err = controller.actionFailure.value;
      if (err != null) {
        messenger.showSnackBar(SnackBar(content: Text(err)));
      }
    }
  }

  Future<void> redoWithFeedback(ScaffoldMessengerState messenger) async {
    final ok = await controller.redo();
    if (!ok && isMounted()) {
      final err = controller.actionFailure.value;
      if (err != null) {
        messenger.showSnackBar(SnackBar(content: Text(err)));
      }
    }
  }

  Future<void> handleEmptySlotTap(
    BuildContext context,
    int row,
    int column, {
    int? gridRows,
    int? gridColumns,
  }) async {
    final novo = DeckButton(
      id: '',
      label: tr('Novo botão'),
      row: row,
      column: column,
      action: DeckAction(type: 'none'),
    );
    final clipboard = controller.clipboardButton.value;
    if (clipboard == null) {
      editButton(context, novo, gridRows: gridRows, gridColumns: gridColumns);
      return;
    }

    final source = controller.currentProfile.value;
    final canPaste = source?.revision != null && !controller.offline.value;
    final clipLabel = (clipboard.label ?? '').trim().isNotEmpty
        ? clipboard.label!.trim()
        : tr('Botão');
    final messenger = ScaffoldMessenger.of(context);
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              key: const ValueKey('empty_slot_paste_action'),
              enabled: canPaste,
              leading: const Icon(Icons.content_paste_outlined),
              title: Text(tr('Colar "{label}"', {'label': clipLabel})),
              onTap: () => Navigator.pop(sheetContext, 'paste'),
            ),
            ListTile(
              key: const ValueKey('empty_slot_new_action'),
              leading: const Icon(Icons.add_box_outlined),
              title: Text(tr('Novo botão')),
              onTap: () => Navigator.pop(sheetContext, 'new'),
            ),
          ],
        ),
      ),
    );
    if (!isMounted() || !context.mounted || choice == null) return;
    if (choice == 'new') {
      editButton(context, novo, gridRows: gridRows, gridColumns: gridColumns);
    } else if (choice == 'paste') {
      final err = await controller.pasteButtonAt(row, column);
      if (!isMounted()) return;
      if (err != null) {
        messenger.showSnackBar(
          SnackBar(content: Text(err), duration: const Duration(seconds: 6)),
        );
      } else {
        messenger.showSnackBar(SnackBar(content: Text(tr('Botão colado.'))));
      }
    }
  }

  void editButton(
    BuildContext context,
    DeckButton button, {
    int? gridRows,
    int? gridColumns,
  }) {
    final messenger = ScaffoldMessenger.of(context);
    var current = button;
    showDialog(
      context: context,
      builder: (dialogContext) => ButtonEditorDialog(
        button: button,
        profiles: controller.profiles.value,
        activeProfileId: controller.currentProfile.value?.id,
        gridRows: gridRows,
        gridColumns: gridColumns,
        onMove: button.id.isEmpty
            ? null
            : (newRow, newCol) async {
                final profile = controller.currentProfile.value;
                final latest =
                    profile?.buttons
                        .where((b) => b.id == current.id)
                        .firstOrNull ??
                    current;
                await controller.moveButton(latest, newRow, newCol);
                final updated = controller.currentProfile.value?.buttons
                    .where((b) => b.id == current.id)
                    .firstOrNull;
                current =
                    updated ?? latest.copyWith(row: newRow, column: newCol);
              },
        onSave: (b) async {
          final isDeletion =
              button.id.isNotEmpty &&
              b.id.isEmpty &&
              (b.label ?? '').isEmpty &&
              (b.backgroundColor ?? '').isEmpty;
          final refused = await controller.updateButton(b);
          if (refused != null) {
            messenger.showSnackBar(
              SnackBar(
                content: Text(refused),
                duration: const Duration(seconds: 6),
              ),
            );
          } else if (isDeletion && isMounted()) {
            _showUndoSnackBar(messenger, tr('Botão removido.'));
          }
        },
      ),
    );
  }

  Future<void> moveDraggedButton(
    BuildContext context,
    DeckProfile profile,
    DeckButton button,
    int row,
    int column,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    setSavingDrag(true);
    try {
      await controller.transferButton(
        duplicate: false,
        source: profile,
        target: profile,
        buttonId: button.id,
        row: row,
        column: column,
      );
      if (isMounted()) {
        _showUndoSnackBar(messenger, tr('Botão movido.'));
      }
    } catch (error) {
      if (isMounted()) {
        messenger.showSnackBar(
          SnackBar(content: Text(controller.deckEditError(error))),
        );
      }
    } finally {
      if (isMounted()) setSavingDrag(false);
    }
  }

  Future<void> swapDraggedButtons(
    BuildContext context,
    DeckButton dragged,
    DeckButton target,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    setSavingDrag(true);
    try {
      controller.actionFailure.value = null;
      await controller.moveButton(dragged, target.row, target.column);
      if (!isMounted()) return;
      final failure = controller.actionFailure.value;
      if (failure != null) {
        messenger.showSnackBar(SnackBar(content: Text(failure)));
      } else {
        _showUndoSnackBar(messenger, tr('Botões trocados.'));
      }
    } finally {
      if (isMounted()) setSavingDrag(false);
    }
  }

  void openProfileSettings(
    BuildContext context,
    DeckProfile? activeProfile,
    List<DeckProfile> profiles,
  ) {
    if (activeProfile == null) return;
    final target = activeProfile;
    final canToggleFolder =
        target.isFolder || profiles.where((p) => !p.isFolder).length > 1;
    ProfileSettingsDialog.show(context, target, (updated) async {
      await controller.updateProfileFull(updated);
      if (!isMounted()) return;
      if (!target.isFolder && updated.isFolder && !sync.hasOpenFolder) {
        final nextTop = sync.topLevelProfiles(controller.profiles.value);
        if (nextTop.isNotEmpty) {
          controller.currentProfile.value = nextTop.first;
        }
      }
    }, canToggleFolder: canToggleFolder);
  }

  Future<void> createProfile(BuildContext context) async {
    final result = await showNewProfileDialog(context);
    if (result == null || !isMounted() || !context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final created = await controller.createProfile(
      name: result.name,
      isFolder: result.isFolder,
    );
    if (!isMounted()) return;
    if (created == null) {
      final err = controller.actionFailure.value;
      if (err != null) {
        messenger.showSnackBar(SnackBar(content: Text(err)));
      }
      return;
    }
    controller.currentProfile.value = created;
    unawaited(controller.rememberProfile(created.id));
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          created.isFolder ? tr('Pasta criada.') : tr('Perfil criado.'),
        ),
      ),
    );
  }

  Future<void> openStarterTemplates(BuildContext context) async {
    await StarterTemplatesDialog.show(
      context,
      onApplied: (created) async {
        await controller.loadProfiles();
        controller.switchProfile(created.id);
        await controller.rememberProfile(created.id);
      },
    );
  }

  Future<void> importProfile(BuildContext context) async {
    if (isImportingBackup()) return;
    setImportingBackup(true);
    try {
      await runBackupImportFlow(context, onImported: controller.loadProfiles);
    } finally {
      if (isMounted()) setImportingBackup(false);
    }
  }
}
