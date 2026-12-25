import 'package:command/core/core.dart';
import 'package:command/src/stream_deck/actions/action_schema.dart';
import 'package:command/src/stream_deck/actions/picker_list_logic.dart';
import 'package:command/src/stream_deck/actions/searchable_grouped_picker_dialog.dart';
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
    return PickerListLogic.normalize(schema.title).contains(normalizedQuery) ||
        PickerListLogic.normalize(schema.category).contains(normalizedQuery) ||
        PickerListLogic.normalize(schema.type).contains(normalizedQuery) ||
        (schema.description != null &&
            PickerListLogic.normalize(
              schema.description!,
            ).contains(normalizedQuery));
  }

  static bool matchesNone(String noneLabel, String normalizedQuery) {
    if (normalizedQuery.isEmpty) return true;
    return PickerListLogic.normalize(noneLabel).contains(normalizedQuery) ||
        PickerListLogic.normalize('none').contains(normalizedQuery);
  }

  /// Filters [schemas] by [query] (accent-insensitive across title, category,
  /// type, and description), preserves category grouping, and includes `'none'`
  /// when the query is empty or matches [noneLabel]/`'none'`.
  static Map<String, List<ActionTypeOption>> groupedOptions(
    Iterable<ActionSchema> schemas,
    String query, {
    required String noneLabel,
  }) {
    final q = PickerListLogic.normalize(query.trim());
    final grouped = <String, List<ActionTypeOption>>{};

    if (matchesNone(noneLabel, q)) {
      grouped[''] = [ActionTypeOption(type: 'none', title: noneLabel)];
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
      PickerListLogic.moveCursor(current, delta, count);
}

/// Compact semantic badge indicating that host script execution is disabled on the PC.
class ScriptDisabledBadge extends StatelessWidget {
  const ScriptDisabledBadge({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = StatusBanner.resolveColors(
      context,
      tone: StatusBannerTone.warning,
    );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: colors.background,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colors.border),
      ),
      child: Text(
        tr('Desativado no PC'),
        style: TextStyle(
          color: colors.text,
          fontSize: 12,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }
}

/// Searchable, category-grouped modal dialog for choosing a deck action type.
class ActionTypePickerDialog extends StatelessWidget {
  final List<ActionSchema> schemas;
  final String currentType;
  final String? title;
  final bool? scriptsEnabled;

  static const searchFieldKey = Key('action_type_picker_search');
  static const scriptDisabledBadgeKey = Key('script_disabled_picker_badge');

  const ActionTypePickerDialog({
    super.key,
    required this.schemas,
    required this.currentType,
    this.title,
    this.scriptsEnabled,
  });

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;

    return SearchableGroupedPickerDialog<ActionTypeOption>(
      title: title ?? tr('Escolher ação'),
      searchLabel: tr('Pesquisar ações'),
      clearSearchTooltip: tr('Limpar pesquisa'),
      closeLabel: tr('Fechar'),
      emptyMessage: tr('Nenhuma ação encontrada'),
      searchFieldKey: ActionTypePickerDialog.searchFieldKey,
      uppercaseGroupHeaders: true,
      buildGroups: (query) => ActionTypePickerLogic.groupedOptions(
        schemas,
        query,
        noneLabel: tr('Nenhuma'),
      ),
      onSelect: (option) {
        Navigator.of(context).pop(option.type);
      },
      itemBuilder:
          (
            itemContext,
            option, {
            required isCursorSelected,
            required itemKey,
            required onSelect,
          }) {
            final isCurrent = option.type == currentType;
            final showDisabledBadge =
                option.type.toLowerCase() == 'script' &&
                scriptsEnabled == false;
            Widget? trailing;
            if (showDisabledBadge && isCurrent) {
              trailing = const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ScriptDisabledBadge(
                    key: ActionTypePickerDialog.scriptDisabledBadgeKey,
                  ),
                  SizedBox(width: 8),
                  ExcludeSemantics(child: Icon(Icons.check, size: 18)),
                ],
              );
            } else if (showDisabledBadge) {
              trailing = const ScriptDisabledBadge(
                key: ActionTypePickerDialog.scriptDisabledBadgeKey,
              );
            } else if (isCurrent) {
              trailing = const ExcludeSemantics(
                child: Icon(Icons.check, size: 18),
              );
            }
            return Semantics(
              checked: isCurrent,
              child: ListTile(
                key: itemKey,
                dense: true,
                selected: isCursorSelected,
                leading: Icon(
                  option.iconData ?? Icons.block,
                  size: 20,
                  color: option.iconData == null ? muted : null,
                ),
                title: Text(option.title, overflow: TextOverflow.ellipsis),
                trailing: trailing,
                onTap: onSelect,
              ),
            );
          },
    );
  }
}
