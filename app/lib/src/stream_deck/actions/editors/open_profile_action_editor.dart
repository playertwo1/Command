import 'package:command/core/core.dart';
import 'package:command/src/stream_deck/actions/editors/action_editor.dart';
import 'package:material_ui/material_ui.dart';

class OpenProfileActionEditor extends StatefulWidget {
  final ActionEditorArgs args;

  const OpenProfileActionEditor({super.key, required this.args});

  @override
  State<OpenProfileActionEditor> createState() =>
      _OpenProfileActionEditorState();
}

class _OpenProfileActionEditorState extends State<OpenProfileActionEditor> {
  String? _profileId;

  @override
  void initState() {
    super.initState();
    _profileId = widget.args.initial['profileId'];
  }

  @override
  Widget build(BuildContext context) {
    final profiles = widget.args.profiles
        .where((p) => p.id != widget.args.activeProfileId)
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DropdownButtonFormField<String>(
          initialValue: profiles.any((p) => p.id == _profileId)
              ? _profileId
              : null,
          decoration: InputDecoration(
            labelText: tr('Abrir pasta/perfil'),
            border: const OutlineInputBorder(),
          ),
          items: profiles
              .map(
                (p) => DropdownMenuItem(
                  value: p.id,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (p.isFolder) ...[
                        const Icon(Icons.folder_outlined, size: 18),
                        const SizedBox(width: 8),
                      ],
                      Flexible(
                        child: Text(p.name, overflow: TextOverflow.ellipsis),
                      ),
                    ],
                  ),
                ),
              )
              .toList(),
          onChanged: (val) {
            setState(() => _profileId = val);
            widget.args.onChanged({if (val != null) 'profileId': val});
          },
        ),
        EditorHint(
          tr(
            'Ao tocar, abre esse perfil como uma pasta (use um botão Voltar para retornar).',
          ),
        ),
      ],
    );
  }
}
