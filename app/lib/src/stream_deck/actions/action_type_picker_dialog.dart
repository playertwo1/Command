import 'package:command/core/core.dart';
import 'package:command/src/stream_deck/actions/action_schema.dart';
import 'package:command/src/stream_deck/actions/installed_app_picker_logic.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Entry displayed inside [ActionTypePickerDialog], representing either the
/// `'none'` option or a registered [ActionSchema].
class ActionTypeOption {
  final String type;
  final String title;
  final IconData? iconData;
  final String category;
  final String? description;

  const ActionTypeOption({
    required this.type,
    required this.title,
    this.iconData,
    this.category = '',
    this.description,
  });

  factory ActionTypeOption.fromSchema(ActionSchema schema) => ActionTypeOption(
        type: schema.type,
        title: schema.title,
        iconData: schema.iconData,
        category: schema.category,
        description: schema.description,
      );
}

/// Pure search and grouping logic for [ActionTypePickerDialog].
class ActionTypePickerLogic {
  static bool matchesSchema(ActionSchema schema, String normalizedQuery) {
    if (normalizedQuery.isEmpty) return true;
    return InstalledAppPickerLogic.normalize(schema.title)
            .contains(normalizedQuery) ||
        InstalledAppPickerLogic.normalize(schema.category)
            .contains(normalizedQuery) ||
        InstalledAppPickerLogic.normalize(schema.type)
            .contains(normalizedQuery) ||
        (schema.description != null &&
            InstalledAppPickerLogic.normalize(schema.description!)
                .contains(normalizedQuery));
  }

  static bool matchesNone(String noneLabel, String normalizedQuery) {
    if (normalizedQuery.isEmpty) return true;
    return InstalledAppPickerLogic.normalize(noneLabel)
            .contains(normalizedQuery) ||
        InstalledAppPickerLogic.normalize('none').contains(normalizedQuery);
  }

  /// Filters [schemas] by [query] (accent-insensitive across title, category,
  /// type, and description), preserves category grouping, and includes `'none'`
  /// when the query is empty or matches [noneLabel]/`'none'`.
  static Map<String, List<ActionTypeOption>> groupedOptions(
    Iterable<ActionSchema> schemas,
    String query, {
    required String noneLabel,
  }) {
    final q = InstalledAppPickerLogic.normalize(query.trim());
    final grouped = <String, List<ActionTypeOption>>{};

    if (matchesNone(noneLabel, q)) {
      grouped[''] = [
        ActionTypeOption(type: 'none', title: noneLabel),
      ];
    }

    for (final schema in schemas) {
      if (!matchesSchema(schema, q)) continue;
      grouped
          .putIfAbsent(schema.category, () => [])
          .add(ActionTypeOption.fromSchema(schema));
    }

    return grouped;
  }

  static int moveCursor(int current, int delta, int count) =>
      InstalledAppPickerLogic.moveCursor(current, delta, count);
}

/// Searchable, category-grouped modal dialog for choosing a deck action type.
class ActionTypePickerDialog extends StatefulWidget {
  final List<ActionSchema> schemas;
  final String currentType;
  final String? title;

  static const searchFieldKey = Key('action_type_picker_search');

  const ActionTypePickerDialog({
    super.key,
    required this.schemas,
    required this.currentType,
    this.title,
  });

  @override
  State<ActionTypePickerDialog> createState() => _ActionTypePickerDialogState();
}

class _ActionTypePickerDialogState extends State<ActionTypePickerDialog> {
  final _query = TextEditingController();
  late final _queryFocus = FocusNode(
    onKeyEvent: (node, event) => _onKey(event, _visibleFlat(), fromInput: true),
  );
  final _dialogFocus = FocusNode();
  final _selectedKey = GlobalKey();
  var _cursor = 0;
  var _popped = false;

  Map<String, List<ActionTypeOption>> _groupedResults() =>
      ActionTypePickerLogic.groupedOptions(
        widget.schemas,
        _query.text,
        noneLabel: tr('Nenhuma'),
      );

  List<ActionTypeOption> _visibleFlat() =>
      _groupedResults().values.expand((v) => v).toList();

  void _choose(String type) {
    if (_popped) return;
    _popped = true;
    Navigator.of(context).pop(type);
  }

  void _dismiss() {
    if (_popped) return;
    _popped = true;
    Navigator.of(context).pop();
  }

  void _ensureSelectedVisible() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _selectedKey.currentContext;
      if (ctx != null) {
        Scrollable.ensureVisible(
          ctx,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        );
        Scrollable.ensureVisible(
          ctx,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
        );
      }
    });
  }

  KeyEventResult _onKey(
    KeyEvent event,
    List<ActionTypeOption> flat, {
    required bool fromInput,
  }) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      _dismiss();
      return KeyEventResult.handled;
    }
    if (flat.isEmpty) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
      setState(
        () => _cursor = ActionTypePickerLogic.moveCursor(
          _cursor,
          1,
          flat.length,
        ),
      );
      _ensureSelectedVisible();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
      setState(
        () => _cursor = ActionTypePickerLogic.moveCursor(
          _cursor,
          -1,
          flat.length,
        ),
      );
      _ensureSelectedVisible();
      return KeyEventResult.handled;
    }
    if (fromInput &&
        event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.enter) {
      final index = _cursor.clamp(0, flat.length - 1);
      _choose(flat[index].type);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  void dispose() {
    _query.dispose();
    _queryFocus.dispose();
    _dialogFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final grouped = _groupedResults();
    final flat = grouped.values.expand((v) => v).toList();
    if (_cursor >= flat.length) {
      _cursor = flat.isEmpty ? 0 : flat.length - 1;
    }
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    var flatIndex = 0;

    return AlertDialog(
      title: Text(widget.title ?? tr('Escolher ação')),
      content: SizedBox(
        width: 440,
        height: 440,
        child: Focus(
          focusNode: _dialogFocus,
          skipTraversal: true,
          onKeyEvent: (_, event) => _onKey(event, flat, fromInput: false),
          child: Column(
            children: [
              LabeledTextField(
                key: ActionTypePickerDialog.searchFieldKey,
                controller: _query,
                focusNode: _queryFocus,
                autofocus: true,
                labelText: tr('Pesquisar ações'),
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: _query.text.isNotEmpty
                      ? AccessibleIconButton(
                          tooltip: tr('Limpar pesquisa'),
                          icon: const Icon(Icons.clear),
                          onPressed: () => setState(() {
                            _query.clear();
                            _cursor = 0;
                          }),
                        )
                      : null,
                ),
                onChanged: (_) => setState(() => _cursor = 0),
                onSubmitted: (_) {
                  if (flat.isNotEmpty) {
                    final index = _cursor.clamp(0, flat.length - 1);
                    _choose(flat[index].type);
                  }
                },
              ),
              const SizedBox(height: 8),
              Expanded(
                child: flat.isEmpty
                    ? Center(child: Text(tr('Nenhuma ação encontrada')))
                    : ListView(
                        children: [
                          for (final group in grouped.entries) ...[
                            if (group.key.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(
                                  top: 10,
                                  bottom: 4,
                                  left: 12,
                                  right: 12,
                                ),
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  child: Text(
                                    group.key.toUpperCase(),
                                    style: TextStyle(
                                      fontSize: 12,
                                      letterSpacing: 1.1,
                                      fontWeight: FontWeight.w600,
                                      color: muted,
                                    ),
                                  ),
                                ),
                              ),
                            for (final option in group.value)
                              Builder(
                                builder: (context) {
                                  final idx = flatIndex++;
                                  final selected = idx == _cursor;
                                  final isCurrent =
                                      option.type == widget.currentType;
                                  return ListTile(
                                    key: selected ? _selectedKey : null,
                                    dense: true,
                                    selected: selected,
                                    leading: Icon(
                                      option.iconData ?? Icons.block,
                                      size: 20,
                                      color: option.iconData == null
                                          ? muted
                                          : null,
                                    ),
                                    title: Text(
                                      option.title,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    trailing: isCurrent
                                        ? const Icon(Icons.check, size: 18)
                                        : null,
                                    onTap: () => _choose(option.type),
                                  );
                                },
                              ),
                          ],
                        ],
                      ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _dismiss,
          child: Text(tr('Fechar')),
        ),
      ],
    );
  }
}
