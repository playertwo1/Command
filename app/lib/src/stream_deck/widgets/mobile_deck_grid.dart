import 'package:command/core/core.dart';
import 'package:command/src/stream_deck/layout/grid_placement.dart';
import 'package:command/src/stream_deck/widgets/dynamic_deck_button.dart';
import 'package:command/src/stream_deck/widgets/slider_types.dart';
import 'package:material_ui/material_ui.dart';

/// Ajusta a grade mobile ao espaço disponível sem alterar as posições persistidas.
class MobileDeckGrid extends StatelessWidget {
  final DeckProfile profile;
  final DeckGridFit grid;
  final bool editMode;
  final bool offline;
  final bool savingDrag;
  final String? failedButtonId;
  final void Function(DeckButton button, {String gesture}) onButtonPress;
  final void Function(DeckButton button)? onButtonHoldStart;
  final void Function(DeckButton button)? onButtonHoldEnd;
  final void Function(DeckButton button, {int? gridRows, int? gridColumns})
  onShowButtonMenu;
  final void Function(DeckButton button, {int? gridRows, int? gridColumns})
  onEditButton;
  final void Function(int row, int column, {int? gridRows, int? gridColumns})?
  onEmptySlotTap;
  final void Function(
    DeckProfile source,
    DeckButton button,
    int row,
    int column,
  )
  onMoveDraggedButton;
  final void Function(DeckButton dragged, DeckButton target)
  onSwapDraggedButtons;

  const MobileDeckGrid({
    super.key,
    required this.profile,
    required this.grid,
    required this.editMode,
    required this.offline,
    required this.savingDrag,
    required this.failedButtonId,
    required this.onButtonPress,
    this.onButtonHoldStart,
    this.onButtonHoldEnd,
    required this.onShowButtonMenu,
    required this.onEditButton,
    this.onEmptySlotTap,
    required this.onMoveDraggedButton,
    required this.onSwapDraggedButtons,
  });

  Widget _buildCell(
    int row,
    int col,
    DeckButton? existing,
    int gridRows,
    int gridColumns,
  ) {
    if (existing == null) {
      final novo = DeckButton(
        id: '',
        label: tr('Novo botão'),
        row: row,
        column: col,
        action: DeckAction(type: 'none'),
      );
      return DeckEmptyTile(
        onTap: onEmptySlotTap != null
            ? () => onEmptySlotTap!(
                row,
                col,
                gridRows: gridRows,
                gridColumns: gridColumns,
              )
            : () => onEditButton(
                novo,
                gridRows: gridRows,
                gridColumns: gridColumns,
              ),
        onLongPress: () =>
            onEditButton(novo, gridRows: gridRows, gridColumns: gridColumns),
      );
    }
    // Toque longo com ação própria executa a ação; com toque duplo configurado
    // (sem ação própria de toque longo), abre o menu de ações para permitir
    // acionar o toque duplo com um toque; caso contrário (ou no modo de edição),
    // abre o editor como sempre.
    final hasLongPress = existing.longPressAction != null;
    final hasDoubleTap = existing.doubleTapAction != null;
    final isVolumeSlider = isSliderDynamicType(existing.dynamicType);
    final isHoldToPress =
        !editMode && existing.holdToPress && existing.action?.type == 'hotkey';
    final failed = failedButtonId == existing.id;
    // Só botões com toque duplo registram onDoubleTap (preserva os ~300 ms
    // de latência do gesto simples nos demais botões).
    return DynamicDeckButton(
      button: existing,
      failed: failed,
      onHoldStart: isHoldToPress && onButtonHoldStart != null
          ? () => onButtonHoldStart!(existing)
          : null,
      onHoldEnd: isHoldToPress && onButtonHoldEnd != null
          ? () => onButtonHoldEnd!(existing)
          : null,
      onTap: editMode
          ? () => onShowButtonMenu(
              existing,
              gridRows: gridRows,
              gridColumns: gridColumns,
            )
          : isVolumeSlider
          ? () {}
          : () => onButtonPress(existing),
      onLongPress: !editMode && hasLongPress
          ? () => onButtonPress(existing, gesture: 'longPress')
          : !editMode && hasDoubleTap
          ? () => onShowButtonMenu(
              existing,
              gridRows: gridRows,
              gridColumns: gridColumns,
            )
          : () => onEditButton(
              existing,
              gridRows: gridRows,
              gridColumns: gridColumns,
            ),
      onLongPressHint: !editMode && hasLongPress
          ? tr('Executar ação de toque longo')
          : !editMode && hasDoubleTap
          ? tr('Opções do botão')
          : null,
      onDoubleTap: !editMode && hasDoubleTap
          ? () => onButtonPress(existing, gesture: 'doubleTap')
          : null,
      onDoubleTapHint: !editMode && hasDoubleTap
          ? tr('Executar ação de toque duplo')
          : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final g = grid;
    final reflow = profile.buttons.any(
      (button) =>
          button.row < 0 ||
          button.column < 0 ||
          button.row >= g.rows ||
          button.column >= g.columns,
    );
    final displayButtons = reflow
        ? reflowButtons(profile.buttons, g.columns)
        : profile.buttons;
    final originalById = {
      for (final button in profile.buttons) button.id: button,
    };
    var rows = g.rows;
    var columns = g.columns;
    if (profile.buttons.isNotEmpty && !editMode) {
      rows = 0;
      columns = 0;
      for (final button in displayButtons) {
        final bottom = button.row + button.rowSpan.clamp(1, 4).toInt();
        final right = button.column + button.columnSpan.clamp(1, 4).toInt();
        if (bottom > rows) rows = bottom;
        if (right > columns) columns = right;
      }
    } else if (displayButtons.isNotEmpty) {
      for (final button in displayButtons) {
        final bottom = button.row + button.rowSpan.clamp(1, 4).toInt();
        if (bottom > rows) rows = bottom;
      }
    }
    rows = rows.clamp(1, 200).toInt();
    columns = columns.clamp(1, g.columns).toInt();
    final layout = GridLayout.of(displayButtons, rows, columns);
    final cellStep = g.cell + g.spacing;
    double spanExtent(int span) => span * g.cell + (span - 1) * g.spacing;
    final showEmptySlots = editMode || profile.buttons.isEmpty;
    final canDrag =
        editMode &&
        !reflow &&
        !offline &&
        profile.revision != null &&
        !savingDrag;

    Widget emptyCell(int row, int column) {
      final child = _buildCell(row, column, null, rows, columns);
      if (!canDrag) return child;
      return DragTarget<({DeckProfile source, DeckButton button})>(
        onWillAcceptWithDetails: (details) {
          final (:source, :button) = details.data;
          return source.id == profile.id &&
              source.revision == profile.revision &&
              row + button.rowSpan <= g.rows &&
              column + button.columnSpan <= columns &&
              !profile.buttons.any(
                (other) =>
                    other.id != button.id &&
                    other.row < row + button.rowSpan &&
                    other.row + other.rowSpan > row &&
                    other.column < column + button.columnSpan &&
                    other.column + other.columnSpan > column,
              );
        },
        onAcceptWithDetails: (details) => onMoveDraggedButton(
          details.data.source,
          details.data.button,
          row,
          column,
        ),
        builder: (context, candidates, _) => DecoratedBox(
          decoration: BoxDecoration(
            color: candidates.isEmpty
                ? null
                : Theme.of(context).colorScheme.primaryContainer,
          ),
          child: child,
        ),
      );
    }

    Widget placedCell(GridPlacement placement) {
      final button = originalById[placement.button.id] ?? placement.button;
      final child = _buildCell(
        placement.row,
        placement.column,
        button,
        rows,
        columns,
      );
      if (!canDrag) return child;
      final draggableStack = Stack(
        fit: StackFit.expand,
        children: [
          child,
          Align(
            alignment: AlignmentDirectional.bottomEnd,
            child:
                LongPressDraggable<({DeckProfile source, DeckButton button})>(
                  data: (source: profile, button: button),
                  maxSimultaneousDrags: 1,
                  hitTestBehavior: HitTestBehavior.opaque,
                  dragAnchorStrategy: pointerDragAnchorStrategy,
                  feedback: Material(
                    color: Theme.of(context).colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(8),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text(button.label ?? tr('Mover botão')),
                    ),
                  ),
                  child: Tooltip(
                    message: tr('Arrastar botão'),
                    triggerMode: TooltipTriggerMode.manual,
                    child: const SizedBox(
                      width: 48,
                      height: 48,
                      child: Align(
                        alignment: AlignmentDirectional.bottomEnd,
                        child: Padding(
                          padding: EdgeInsets.all(4),
                          child: Icon(Icons.drag_indicator, size: 18),
                        ),
                      ),
                    ),
                  ),
                ),
          ),
        ],
      );
      return DragTarget<({DeckProfile source, DeckButton button})>(
        onWillAcceptWithDetails: (details) {
          final (:source, button: dragged) = details.data;
          if (source.id != profile.id || source.revision != profile.revision) {
            return false;
          }
          return canSwapButtons(
            buttons: profile.buttons,
            dragged: dragged,
            target: button,
            maxRows: g.rows,
            maxColumns: columns,
          );
        },
        onAcceptWithDetails: (details) =>
            onSwapDraggedButtons(details.data.button, button),
        builder: (context, candidates, rejected) {
          final isAccepted = candidates.isNotEmpty;
          final isRejected = rejected.any(
            (data) => data != null && data.button.id != button.id,
          );
          final scheme = Theme.of(context).colorScheme;
          if (!isAccepted && !isRejected) return draggableStack;
          return Stack(
            fit: StackFit.expand,
            children: [
              draggableStack,
              IgnorePointer(
                child: DecoratedBox(
                  key: ValueKey(
                    isAccepted
                        ? 'swap_accept_${button.id}'
                        : 'swap_reject_${button.id}',
                  ),
                  decoration: BoxDecoration(
                    color:
                        (isAccepted
                                ? scheme.primaryContainer
                                : scheme.errorContainer)
                            .withValues(alpha: 0.35),
                    border: Border.all(
                      color: isAccepted ? scheme.primary : scheme.error,
                      width: 3,
                    ),
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ],
          );
        },
      );
    }

    final gridWidget = SizedBox(
      width: spanExtent(columns),
      height: spanExtent(rows),
      child: Stack(
        children: [
          for (var row = 0; row < rows; row++)
            for (var col = 0; col < columns; col++)
              if (layout.isFree(row, col) && showEmptySlots && !reflow)
                Positioned(
                  left: col * cellStep,
                  top: row * cellStep,
                  width: g.cell,
                  height: g.cell,
                  child: emptyCell(row, col),
                ),
          for (final placement in layout.placements)
            Positioned(
              left: placement.column * cellStep,
              top: placement.row * cellStep,
              width: spanExtent(placement.columnSpan),
              height: spanExtent(placement.rowSpan),
              child: placedCell(placement),
            ),
        ],
      ),
    );

    final centered = Center(child: gridWidget);
    if (rows <= g.rows) return centered;
    return SingleChildScrollView(
      padding: EdgeInsets.symmetric(vertical: g.spacing),
      child: centered,
    );
  }
}
