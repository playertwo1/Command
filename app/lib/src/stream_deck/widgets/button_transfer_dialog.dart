import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/stream_deck/stream_deck_controller.dart';
import 'package:material_ui/material_ui.dart';

class ButtonTransferLoadResult {
  const ButtonTransferLoadResult({
    this.pcName,
    this.rows,
    this.columns,
    this.layoutError,
    this.pcChanged = false,
  });

  final String? pcName;
  final int? rows;
  final int? columns;
  final String? layoutError;
  final bool pcChanged;
}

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
  final messenger = ScaffoldMessenger.of(context);
  final success = await showDialog<bool>(
    context: context,
    builder: (_) => ButtonTransferDialog(
      source: source,
      button: button,
      profiles: profiles,
      duplicate: duplicate,
      isPcChanged: () => PcStore.currentId != pcId,
      load: () async {
        final pcNameFuture = PcStore.load()
            .then((pcs) {
              for (final pc in pcs) {
                if (pc.id == pcId) return pc.name;
              }
              return tr('PC deste configurador');
            })
            .catchError((Object _) => tr('PC conectado'));

        final layoutFuture = client
            .getLayout()
            .then<({int? rows, int? columns, String? error})>(
              (layout) => (
                rows: layout['rows'],
                columns: layout['columns'],
                error: null,
              ),
              onError: (Object _) => (
                rows: null,
                columns: null,
                error: tr('Não foi possível carregar a grade do PC.'),
              ),
            );

        final pcName = await pcNameFuture;
        final layout = await layoutFuture;
        if (PcStore.currentId != pcId) {
          return ButtonTransferLoadResult(pcName: pcName, pcChanged: true);
        }
        return ButtonTransferLoadResult(
          pcName: pcName,
          rows: layout.rows,
          columns: layout.columns,
          layoutError: layout.error,
        );
      },
      submit: (target, row, column) async {
        if (PcStore.currentId != pcId) {
          return tr('O PC ativo mudou. Abra a edição novamente.');
        }
        final latestProfiles = controller.profiles.value;
        final latestSource =
            latestProfiles.where((p) => p.id == source.id).firstOrNull ??
            source;
        final latestTarget =
            latestProfiles.where((p) => p.id == target.id).firstOrNull ??
            target;
        try {
          await controller.transferButton(
            duplicate: duplicate,
            source: latestSource,
            target: latestTarget,
            buttonId: button.id,
            row: row,
            column: column,
          );
          return null;
        } catch (error) {
          return controller.deckEditError(error);
        }
      },
    ),
  );
  if (success == true && messenger.mounted) {
    messenger.showSnackBar(
      SnackBar(
        content: Text(duplicate ? tr('Botão duplicado.') : tr('Botão movido.')),
      ),
    );
  }
}

class ButtonTransferDialog extends StatefulWidget {
  const ButtonTransferDialog({
    super.key,
    required this.source,
    required this.button,
    required this.profiles,
    required this.duplicate,
    this.pcName = '',
    this.rows,
    this.columns,
    this.load,
    this.isPcChanged,
    required this.submit,
  });

  final DeckProfile source;
  final DeckButton button;
  final List<DeckProfile> profiles;
  final bool duplicate;
  final String pcName;
  final int? rows;
  final int? columns;
  final Future<ButtonTransferLoadResult> Function()? load;
  final bool Function()? isPcChanged;
  final Future<String?> Function(DeckProfile target, int row, int column)
  submit;

  @override
  State<ButtonTransferDialog> createState() => _ButtonTransferDialogState();
}

class _ButtonTransferDialogState extends State<ButtonTransferDialog> {
  late DeckProfile target = widget.source;
  late String _pcName = widget.pcName;
  late int? _rows = widget.rows;
  late int? _columns = widget.columns;
  late bool _loadingLayout = widget.load != null;
  String? _layoutError;
  bool _pcChanged = false;
  (int, int)? cell;
  bool saving = false;
  String? error;

  bool get _isLocked => _pcChanged || (widget.isPcChanged?.call() ?? false);

  @override
  void initState() {
    super.initState();
    if (widget.load != null) {
      _loadData();
    }
  }

  Future<void> _loadData() async {
    final loader = widget.load;
    if (loader == null) return;
    setState(() {
      _loadingLayout = true;
      _layoutError = null;
    });
    try {
      final result = await loader();
      if (!mounted) return;
      final changed = result.pcChanged || (widget.isPcChanged?.call() ?? false);
      setState(() {
        _loadingLayout = false;
        if (result.pcName != null) _pcName = result.pcName!;
        _rows = result.rows;
        _columns = result.columns;
        _layoutError = result.layoutError;
        if (changed) {
          _pcChanged = true;
          error = tr('O PC ativo mudou. Abra a edição novamente.');
        }
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loadingLayout = false;
        _layoutError = tr('Não foi possível carregar a grade do PC.');
      });
    }
  }

  bool _free(int row, int column) {
    final button = widget.button;
    if (!widget.duplicate &&
        target.id == widget.source.id &&
        row == button.row &&
        column == button.column) {
      return false;
    }
    return !target.buttons.any(
      (other) =>
          (widget.duplicate ||
              target.id != widget.source.id ||
              other.id != button.id) &&
          other.row < row + button.rowSpan &&
          other.row + other.rowSpan > row &&
          other.column < column + button.columnSpan &&
          other.column + other.columnSpan > column,
    );
  }

  Future<void> _confirm() async {
    if (_isLocked) {
      setState(() {
        _pcChanged = true;
        error = tr('O PC ativo mudou. Abra a edição novamente.');
      });
      return;
    }
    final (row, column) = cell!;
    setState(() {
      saving = true;
      error = null;
    });
    final failure = await widget.submit(target, row, column);
    if (!mounted) return;
    if (failure == null) {
      Navigator.of(context).pop(true);
    } else {
      final changed = widget.isPcChanged?.call() ?? false;
      setState(() {
        saving = false;
        error = failure;
        if (changed) _pcChanged = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final locked = _isLocked;
    final controlsDisabled = saving || locked;
    final needsPcGrid = !target.useCustomGrid;
    final hasLayoutError =
        needsPcGrid &&
        (_layoutError != null || _rows == null || _columns == null);
    final rows = target.useCustomGrid ? target.rows.clamp(2, 6) : (_rows ?? 0);
    final columns = target.useCustomGrid
        ? target.columns.clamp(2, 8)
        : (_columns ?? 0);
    final button = widget.button;
    final cells = hasLayoutError
        ? const <DropdownMenuItem<(int, int)>>[]
        : <DropdownMenuItem<(int, int)>>[
            for (var row = 0; row <= rows - button.rowSpan; row++)
              for (
                var column = 0;
                column <= columns - button.columnSpan;
                column++
              )
                if (_free(row, column))
                  DropdownMenuItem(
                    value: (row, column),
                    child: Text(
                      '${tr('Linha')} ${row + 1}, ${tr('coluna')} ${column + 1}',
                    ),
                  ),
          ];
    return PopScope(
      canPop: !saving,
      child: AlertDialog(
        title: Text(
          widget.duplicate ? tr('Duplicar botão') : tr('Mover botão'),
        ),
        content: SizedBox(
          width: 360,
          child: SingleChildScrollView(
            child: _loadingLayout
                ? SectionStateView(
                    kind: SectionStateKind.loading,
                    title: tr('Carregando grade do PC…'),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_pcName.isNotEmpty) Text(_pcName),
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.dashboard_outlined),
                        title: Text(
                          button.label?.isNotEmpty == true
                              ? button.label!
                              : tr('Botão sem nome'),
                        ),
                        subtitle: Text(
                          '${button.columnSpan} × ${button.rowSpan}',
                        ),
                      ),
                      LabeledDropdownFormField<DeckProfile>(
                        initialValue: target,
                        isExpanded: true,
                        labelText: tr('Perfil de destino'),
                        items: [
                          for (final profile in widget.profiles)
                            DropdownMenuItem(
                              value: profile,
                              child: Text(profile.name),
                            ),
                        ],
                        onChanged: controlsDisabled
                            ? null
                            : (profile) {
                                if (profile != null) {
                                  setState(() {
                                    target = profile;
                                    cell = null;
                                    error = null;
                                  });
                                }
                              },
                      ),
                      const SizedBox(height: 12),
                      if (hasLayoutError)
                        SectionStateView(
                          kind: SectionStateKind.error,
                          title:
                              _layoutError ??
                              tr('Não foi possível carregar a grade do PC.'),
                          actionLabel: widget.load != null
                              ? tr('Tentar novamente')
                              : null,
                          onAction: widget.load == null || controlsDisabled
                              ? null
                              : _loadData,
                        )
                      else if (cells.isEmpty)
                        Text(tr('Nenhuma posição disponível neste perfil.'))
                      else
                        LabeledDropdownFormField<(int, int)>(
                          fieldKey: ValueKey(target.id),
                          initialValue: cell,
                          isExpanded: true,
                          labelText: tr('Posição de destino'),
                          items: cells,
                          onChanged: controlsDisabled
                              ? null
                              : (position) => setState(() {
                                  cell = position;
                                  error = null;
                                }),
                        ),
                      if (error case final message?) ...[
                        const SizedBox(height: 12),
                        AccessibleStatusRegion(
                          announcement: message,
                          assertiveness: Assertiveness.assertive,
                          child: StatusBanner(
                            tone: StatusBannerTone.error,
                            icon: Icons.error_outline,
                            surfaceColor:
                                theme.dialogTheme.backgroundColor ??
                                theme.colorScheme.surfaceContainerHigh,
                            child: Text(message),
                          ),
                        ),
                      ],
                    ],
                  ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: saving ? null : () => Navigator.of(context).pop(),
            child: Text(locked ? tr('Fechar') : tr('Cancelar')),
          ),
          FilledButton(
            onPressed:
                _loadingLayout ||
                    hasLayoutError ||
                    cell == null ||
                    controlsDisabled
                ? null
                : _confirm,
            child: Text(saving ? tr('Salvando…') : tr('Confirmar')),
          ),
        ],
      ),
    );
  }
}
