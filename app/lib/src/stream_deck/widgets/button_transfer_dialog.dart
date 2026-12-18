import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/stream_deck/stream_deck_controller.dart';
import 'package:material_ui/material_ui.dart';

Future<void> showButtonTransfer(
  BuildContext context, {
  required StreamDeckController controller,
  required DeckProfile source,
  required DeckButton button,
  required bool duplicate,
}) async {
  final pcId = PcStore.currentId;
  final profiles = controller.profiles.value.toList();
  final client = Injector.get<CommandClient>();
  final layoutRequest = client.getLayout();
  final pcName = await PcStore.load().then((pcs) {
    for (final pc in pcs) {
      if (pc.id == pcId) return pc.name;
    }
    return tr('PC deste configurador');
  }).catchError((Object _) => tr('PC conectado'));
  final layout = await layoutRequest;
  if (!context.mounted || pcId != PcStore.currentId) return;
  final messenger = ScaffoldMessenger.of(context);
  final success = await showDialog<bool>(
    context: context,
    builder: (_) => ButtonTransferDialog(
      source: source,
      button: button,
      profiles: profiles,
      duplicate: duplicate,
      pcName: pcName,
      rows: layout?['rows'],
      columns: layout?['columns'],
      submit: (target, row, column) async {
        if (PcStore.currentId != pcId) {
          return tr('O PC ativo mudou. Abra a edição novamente.');
        }
        try {
          await controller.transferButton(
            duplicate: duplicate, source: source, target: target,
            buttonId: button.id, row: row, column: column,
          );
          return null;
        } catch (error) {
          return controller.deckEditError(error);
        }
      },
    ),
  );
  if (success == true && messenger.mounted) {
    messenger.showSnackBar(SnackBar(content: Text(
      duplicate ? tr('Botão duplicado.') : tr('Botão movido.'),
    )));
  }
}

class ButtonTransferDialog extends StatefulWidget {
  const ButtonTransferDialog({
    super.key,
    required this.source,
    required this.button,
    required this.profiles,
    required this.duplicate,
    required this.pcName,
    required this.rows,
    required this.columns,
    required this.submit,
  });

  final DeckProfile source;
  final DeckButton button;
  final List<DeckProfile> profiles;
  final bool duplicate;
  final String pcName;
  final int? rows;
  final int? columns;
  final Future<String?> Function(DeckProfile target, int row, int column) submit;

  @override
  State<ButtonTransferDialog> createState() => _ButtonTransferDialogState();
}

class _ButtonTransferDialogState extends State<ButtonTransferDialog> {
  late DeckProfile target = widget.source;
  (int, int)? cell;
  bool saving = false;
  String? error;

  bool _free(int row, int column) {
    final button = widget.button;
    if (!widget.duplicate && target.id == widget.source.id &&
        row == button.row && column == button.column) {
      return false;
    }
    return !target.buttons.any((other) =>
        (widget.duplicate || target.id != widget.source.id || other.id != button.id) &&
        other.row < row + button.rowSpan && other.row + other.rowSpan > row &&
        other.column < column + button.columnSpan && other.column + other.columnSpan > column);
  }

  Future<void> _confirm() async {
    final (row, column) = cell!;
    setState(() => saving = true);
    final failure = await widget.submit(target, row, column);
    if (!mounted) return;
    if (failure == null) {
      Navigator.of(context).pop(true);
    } else {
      setState(() {
        saving = false;
        error = failure;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = target.useCustomGrid ? target.rows.clamp(2, 6) : widget.rows ?? 0;
    final columns = target.useCustomGrid ? target.columns.clamp(2, 8) : widget.columns ?? 0;
    final button = widget.button;
    final cells = <DropdownMenuItem<(int, int)>>[
      for (var row = 0; row <= rows - button.rowSpan; row++)
        for (var column = 0; column <= columns - button.columnSpan; column++)
          if (_free(row, column))
            DropdownMenuItem(
              value: (row, column),
              child: Text('${tr('Linha')} ${row + 1}, ${tr('coluna')} ${column + 1}'),
            ),
    ];
    return PopScope(
      canPop: !saving,
      child: AlertDialog(
        title: Text(widget.duplicate ? tr('Duplicar botão') : tr('Mover botão')),
        content: SizedBox(
          width: 360,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(widget.pcName),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.dashboard_outlined),
                  title: Text(button.label?.isNotEmpty == true ? button.label! : tr('Botão sem nome')),
                  subtitle: Text('${button.columnSpan} × ${button.rowSpan}'),
                ),
                DropdownButtonFormField<DeckProfile>(
                  initialValue: target,
                  isExpanded: true,
                  decoration: InputDecoration(labelText: tr('Perfil de destino')),
                  items: [
                    for (final profile in widget.profiles)
                      DropdownMenuItem(value: profile, child: Text(profile.name)),
                  ],
                  onChanged: saving || error != null ? null : (profile) {
                    if (profile != null) setState(() { target = profile; cell = null; });
                  },
                ),
                const SizedBox(height: 12),
                if (cells.isEmpty) Text(tr('Nenhuma posição disponível neste perfil.')) else DropdownButtonFormField<(int, int)>(
                  key: ValueKey(target.id),
                  initialValue: cell,
                  decoration: InputDecoration(labelText: tr('Posição de destino')),
                  items: cells,
                  onChanged: saving || error != null ? null : (position) => setState(() => cell = position),
                ),
                if (error case final message?) ...[
                  const SizedBox(height: 12),
                  Text(message, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: saving ? null : () => Navigator.of(context).pop(),
            child: Text(error == null ? tr('Cancelar') : tr('Fechar')),
          ),
          FilledButton(
            onPressed: cell == null || saving || error != null ? null : _confirm,
            child: Text(saving ? tr('Salvando…') : tr('Confirmar')),
          ),
        ],
      ),
    );
  }
}
