import 'package:command/src/stream_deck/widgets/button_property_panel.dart';
import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';

class ButtonEditorDialog extends StatelessWidget {
  final DeckButton button;
  final Function(DeckButton) onSave;
  final List<DeckProfile> profiles;
  final String? activeProfileId;
  final int? gridRows;
  final int? gridColumns;
  final Future<void> Function(int row, int column)? onMove;

  const ButtonEditorDialog({
    super.key,
    required this.button,
    required this.onSave,
    this.profiles = const [],
    this.activeProfileId,
    this.gridRows,
    this.gridColumns,
    this.onMove,
  });

  @override
  Widget build(BuildContext context) {
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 500, maxHeight: 700),
        child: ButtonPropertyPanel(
          button: button,
          profiles: profiles,
          activeProfileId: activeProfileId,
          gridRows: gridRows,
          gridColumns: gridColumns,
          onMove: onMove,
          onSave: (btn) {
            onSave(btn);
            Navigator.of(context).pop();
          },
          onCancel: () => Navigator.of(context).pop(),
        ),
      ),
    );
  }
}
