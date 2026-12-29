import 'package:command/core/core.dart';
import 'package:command/src/stream_deck/layout/grid_placement.dart';
import 'package:command/src/stream_deck/widgets/dynamic_deck_button.dart';
import 'package:material_ui/material_ui.dart';

class DesktopDeckGrid extends StatelessWidget {
  final DeckProfile profile;
  final int rows;
  final int cols;
  final DeckButton? selectedButton;
  final void Function(DeckButton button) onSelectButton;
  final void Function(DeckButton dragged, int targetRow, int targetCol)
  onDropButton;

  const DesktopDeckGrid({
    super.key,
    required this.profile,
    required this.rows,
    required this.cols,
    required this.selectedButton,
    required this.onSelectButton,
    required this.onDropButton,
  });

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(32),
      child: Column(
        children: [
          Text(
            tr(
              'Grade do celular: {cols} × {rows} (definida pelo aparelho)  ·  arraste para mover/trocar',
              {'cols': cols, 'rows': rows},
            ),
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
              fontSize: 12,
            ),
          ),
          const SizedBox(height: 16),
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 800),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  const spacing = 16.0;
                  final safeRows = rows.clamp(1, 10);
                  final safeCols = cols.clamp(1, 10);
                  final cell =
                      (constraints.maxWidth - spacing * (safeCols - 1)) /
                      safeCols;
                  final step = cell + spacing;
                  double extent(int span) => span * cell + (span - 1) * spacing;
                  final layout = GridLayout.of(
                    profile.buttons,
                    safeRows,
                    safeCols,
                  );
                  return SizedBox(
                    width: constraints.maxWidth,
                    height: extent(safeRows),
                    child: Stack(
                      children: [
                        for (var row = 0; row < safeRows; row++)
                          for (var col = 0; col < safeCols; col++)
                            if (layout.isFree(row, col))
                              Positioned(
                                left: col * step,
                                top: row * step,
                                width: cell,
                                height: cell,
                                child: _buildSlot(context, row, col, null),
                              ),
                        for (final placement in layout.placements)
                          Positioned(
                            left: placement.column * step,
                            top: placement.row * step,
                            width: extent(placement.columnSpan),
                            height: extent(placement.rowSpan),
                            child: _buildSlot(
                              context,
                              placement.row,
                              placement.column,
                              placement.button,
                            ),
                          ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSlot(
    BuildContext context,
    int row,
    int col,
    DeckButton? existing,
  ) {
    final isSelectedPos =
        selectedButton?.row == row && selectedButton?.column == col;

    return DragTarget<DeckButton>(
      onWillAcceptWithDetails: (d) => d.data.row != row || d.data.column != col,
      onAcceptWithDetails: (d) => onDropButton(d.data, row, col),
      builder: (context, candidate, rejected) {
        final highlight = candidate.isNotEmpty;
        final decoration = BoxDecoration(
          border: Border.all(
            color: highlight
                ? CommandColors.of(context).success
                : (isSelectedPos
                      ? Theme.of(context).colorScheme.primary
                      : Colors.transparent),
            width: 3,
          ),
          borderRadius: BorderRadius.circular(12),
        );

        if (existing == null) {
          final emptySlotLabel = tr('Espaço vazio linha {row}, coluna {col}', {
            'row': row + 1,
            'col': col + 1,
          });
          return AccessibleSurface(
            onTap: () => onSelectButton(
              DeckButton(
                id: '',
                row: row,
                column: col,
                label: '',
                action: null,
              ),
            ),
            semanticLabel: emptySlotLabel,
            tooltip: emptySlotLabel,
            selected: isSelectedPos,
            excludeSemantics: true,
            borderRadius: BorderRadius.circular(12),
            child: Container(
              decoration: decoration,
              child: const DeckEmptyTile(),
            ),
          );
        }

        final buttonWidget = Container(
          decoration: decoration,
          child: DynamicDeckButton(
            button: existing,
            onTap: () => onSelectButton(existing),
            onLongPress: () => onSelectButton(existing),
          ),
        );

        return Draggable<DeckButton>(
          data: existing,
          feedback: SizedBox(
            width: 90,
            height: 90,
            child: Opacity(
              opacity: 0.85,
              child: DynamicDeckButton(
                button: existing,
                onTap: () {},
                onLongPress: () {},
              ),
            ),
          ),
          childWhenDragging: Opacity(opacity: 0.3, child: buttonWidget),
          child: buttonWidget,
        );
      },
    );
  }
}
