import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';

/// Prompts the user for a new folder name and returns the trimmed name, or
/// `null` if cancelled or empty.
Future<String?> showCreateFolderDialog(BuildContext context) async {
  final controller = TextEditingController();
  try {
    final createdName = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Nova pasta')),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: InputDecoration(labelText: tr('Nome da pasta')),
          onSubmitted: (value) => Navigator.of(ctx).pop(value.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(tr('Cancelar')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
            child: Text(tr('Criar')),
          ),
        ],
      ),
    );
    if (createdName == null || createdName.isEmpty) return null;
    return createdName;
  } finally {
    controller.dispose();
  }
}

/// Prompts the user to rename [currentName] and returns the trimmed new name,
/// or `null` if cancelled, empty, or unchanged.
Future<String?> showRenameItemDialog(
  BuildContext context,
  String currentName,
) async {
  final controller = TextEditingController(text: currentName);
  try {
    final newName = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Renomear')),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: InputDecoration(labelText: tr('Novo nome')),
          onSubmitted: (value) => Navigator.of(ctx).pop(value.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(tr('Cancelar')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
            child: Text(tr('Salvar')),
          ),
        ],
      ),
    );
    if (newName == null || newName.isEmpty || newName == currentName) {
      return null;
    }
    return newName;
  } finally {
    controller.dispose();
  }
}

/// Prompts the user to confirm moving [itemName] to the PC recycle bin.
Future<bool> showDeleteItemDialog(BuildContext context, String itemName) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) {
      final colors = CommandColors.of(ctx);
      return AlertDialog(
        title: Text(tr('Mover para a Lixeira')),
        content: Text(
          tr('Mover "{name}" para a Lixeira do PC?', {'name': itemName}),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(tr('Cancelar')),
          ),
          FilledButton(
            key: const ValueKey('confirm_delete_item_button'),
            style: FilledButton.styleFrom(
              backgroundColor: colors.danger,
              foregroundColor: colors.onDanger,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(tr('Excluir')),
          ),
        ],
      );
    },
  );
  return confirmed == true;
}
