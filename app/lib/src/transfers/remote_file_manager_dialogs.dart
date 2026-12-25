import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';

/// Prompts the user for a new folder name and returns the trimmed name, or
/// `null` if cancelled or empty.
Future<String?> showCreateFolderDialog(BuildContext context) async {
  final createdName = await showDialog<String>(
    context: context,
    builder: (ctx) => _TextPromptDialog(
      title: tr('Nova pasta'),
      labelText: tr('Nome da pasta'),
      confirmLabel: tr('Criar'),
      cancelLabel: tr('Cancelar'),
    ),
  );
  if (createdName == null || createdName.isEmpty) return null;
  return createdName;
}

/// Prompts the user to rename [currentName] and returns the trimmed new name,
/// or `null` if cancelled, empty, or unchanged.
Future<String?> showRenameItemDialog(
  BuildContext context,
  String currentName,
) async {
  final newName = await showDialog<String>(
    context: context,
    builder: (ctx) => _TextPromptDialog(
      title: tr('Renomear'),
      labelText: tr('Novo nome'),
      initialValue: currentName,
      confirmLabel: tr('Salvar'),
      cancelLabel: tr('Cancelar'),
    ),
  );
  if (newName == null || newName.isEmpty || newName == currentName) {
    return null;
  }
  return newName;
}

class _TextPromptDialog extends StatefulWidget {
  const _TextPromptDialog({
    required this.title,
    required this.labelText,
    required this.confirmLabel,
    required this.cancelLabel,
    this.initialValue = '',
  });

  final String title;
  final String labelText;
  final String initialValue;
  final String confirmLabel;
  final String cancelLabel;

  @override
  State<_TextPromptDialog> createState() => _TextPromptDialogState();
}

class _TextPromptDialogState extends State<_TextPromptDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialValue);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _controller,
        autofocus: true,
        decoration: InputDecoration(labelText: widget.labelText),
        onSubmitted: (value) => Navigator.of(context).pop(value.trim()),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(widget.cancelLabel),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_controller.text.trim()),
          child: Text(widget.confirmLabel),
        ),
      ],
    );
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
