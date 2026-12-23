import 'dart:async';

import 'package:command/core/core.dart';
import 'package:command/src/stream_deck/actions/picker_list_logic.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Builder for a single item row inside [SearchableGroupedPickerDialog].
typedef SearchablePickerItemBuilder<T> = Widget Function(
  BuildContext context,
  T item, {
  required bool isCursorSelected,
  required Key? itemKey,
  required VoidCallback onSelect,
});

/// Shared searchable, category-grouped modal dialog with keyboard navigation
/// (ArrowUp, ArrowDown, Enter, Escape), double-close protection, accessible
/// group headings, live-region empty state, and responsive mobile keyboard
/// overflow handling.
class SearchableGroupedPickerDialog<T> extends StatefulWidget {
  final String title;
  final String searchLabel;
  final String clearSearchTooltip;
  final String closeLabel;
  final String emptyMessage;
  final Key? searchFieldKey;
  final Widget? searchTrailing;
  final Widget? bodyOverride;
  final Map<String, List<T>> Function(String query) buildGroups;
  final SearchablePickerItemBuilder<T> itemBuilder;
  final Widget Function(BuildContext context, String groupTitle)?
      groupHeaderBuilder;
  final bool uppercaseGroupHeaders;
  final FutureOr<void> Function(T item) onSelect;
  final List<Widget> extraActions;
  final int resetCursorVersion;

  const SearchableGroupedPickerDialog({
    super.key,
    required this.title,
    required this.searchLabel,
    required this.clearSearchTooltip,
    required this.closeLabel,
    required this.emptyMessage,
    this.searchFieldKey,
    this.searchTrailing,
    this.bodyOverride,
    required this.buildGroups,
    required this.itemBuilder,
    this.groupHeaderBuilder,
    this.uppercaseGroupHeaders = false,
    required this.onSelect,
    this.extraActions = const [],
    this.resetCursorVersion = 0,
  });

  @override
  State<SearchableGroupedPickerDialog<T>> createState() =>
      _SearchableGroupedPickerDialogState<T>();
}

class _SearchableGroupedPickerDialogState<T>
    extends State<SearchableGroupedPickerDialog<T>> {
  final _query = TextEditingController();
  late final _queryFocus = FocusNode(
    onKeyEvent: (node, event) => _onKey(event, _visibleFlat(), fromInput: true),
  );
  final _dialogFocus = FocusNode();
  final _selectedKey = GlobalKey();
  var _cursor = 0;
  var _closing = false;

  @override
  void didUpdateWidget(covariant SearchableGroupedPickerDialog<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.resetCursorVersion != widget.resetCursorVersion) {
      _cursor = 0;
    }
  }

  Map<String, List<T>> _groupedResults() => widget.buildGroups(_query.text);

  List<T> _visibleFlat() =>
      _groupedResults().values.expand((items) => items).toList();

  Future<void> _handleSelect(T item) async {
    if (_closing) return;
    _closing = true;
    try {
      await widget.onSelect(item);
    } catch (_) {
      _closing = false;
      rethrow;
    }
  }

  void _handleDismiss() {
    if (_closing) return;
    _closing = true;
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
    List<T> flat, {
    required bool fromInput,
  }) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      _handleDismiss();
      return KeyEventResult.handled;
    }
    if (flat.isEmpty) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
      setState(
        () => _cursor = PickerListLogic.moveCursor(_cursor, 1, flat.length),
      );
      _ensureSelectedVisible();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
      setState(
        () => _cursor = PickerListLogic.moveCursor(_cursor, -1, flat.length),
      );
      _ensureSelectedVisible();
      return KeyEventResult.handled;
    }
    if (fromInput &&
        event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.enter) {
      final index = _cursor.clamp(0, flat.length - 1);
      unawaited(_handleSelect(flat[index]));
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

  Widget _buildDefaultGroupHeader(BuildContext context, String groupTitle) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return AccessibleSectionHeader.section(
      title: groupTitle,
      headingLevel: 3,
      uppercase: widget.uppercaseGroupHeaders,
      padding: const EdgeInsets.only(top: 10, bottom: 4, left: 12, right: 12),
      titleStyle: widget.uppercaseGroupHeaders
          ? TextStyle(
              fontSize: 12,
              letterSpacing: 1.1,
              fontWeight: FontWeight.w600,
              color: muted,
            )
          : Theme.of(context).textTheme.labelLarge,
    );
  }

  @override
  Widget build(BuildContext context) {
    final grouped = _groupedResults();
    final flat = grouped.values.expand((items) => items).toList();
    if (_cursor >= flat.length) {
      _cursor = flat.isEmpty ? 0 : flat.length - 1;
    }

    final platform = Theme.of(context).platform;
    final isTouchMobile =
        !kIsWeb &&
        (platform == TargetPlatform.android || platform == TargetPlatform.iOS);
    final autoFocusSearch = !isTouchMobile;

    final size = MediaQuery.sizeOf(context);
    final viewInsets = MediaQuery.viewInsetsOf(context);
    final usableHeight = (size.height - viewInsets.bottom - viewInsets.top)
        .clamp(120.0, size.height);
    final scaledBody = MediaQuery.textScalerOf(context).scale(14);
    final isCompactHeight =
        usableHeight < 280 || (usableHeight < 360 && scaledBody > 18);

    final double maxContentHeight =
        (usableHeight - 176.0).clamp(140.0, 440.0);

    var flatIndex = 0;

    final Widget searchField = LabeledTextField(
      key: widget.searchFieldKey,
      controller: _query,
      focusNode: _queryFocus,
      autofocus: autoFocusSearch,
      labelText: widget.searchLabel,
      decoration: InputDecoration(
        prefixIcon: const Icon(Icons.search),
        suffixIcon: _query.text.isNotEmpty
            ? AccessibleIconButton(
                tooltip: widget.clearSearchTooltip,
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
          unawaited(_handleSelect(flat[index]));
        }
      },
    );

    final Widget searchBar = widget.searchTrailing == null
        ? searchField
        : Row(
            children: [
              Expanded(child: searchField),
              const SizedBox(width: 4),
              widget.searchTrailing!,
            ],
          );

    final Widget listArea = widget.bodyOverride ??
        (flat.isEmpty
            ? Center(
                child: SingleChildScrollView(
                  child: SectionStateView(
                    kind: SectionStateKind.empty,
                    title: widget.emptyMessage,
                  ),
                ),
              )
            : ListView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                children: [
                  for (final group in grouped.entries) ...[
                    if (group.key.isNotEmpty)
                      widget.groupHeaderBuilder?.call(context, group.key) ??
                          _buildDefaultGroupHeader(context, group.key),
                    for (final item in group.value)
                      Builder(
                        builder: (itemContext) {
                          final idx = flatIndex++;
                          final isCursorSelected = idx == _cursor;
                          return widget.itemBuilder(
                            itemContext,
                            item,
                            isCursorSelected: isCursorSelected,
                            itemKey: isCursorSelected ? _selectedKey : null,
                            onSelect: () => unawaited(_handleSelect(item)),
                          );
                        },
                      ),
                  ],
                ],
              ));

    final Widget dialogBody = Focus(
      focusNode: _dialogFocus,
      autofocus: !autoFocusSearch,
      skipTraversal: true,
      onKeyEvent: (_, event) => _onKey(event, flat, fromInput: false),
      child: isCompactHeight
          ? SizedBox(
              width: 440,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  searchBar,
                  const SizedBox(height: 8),
                  SizedBox(width: 440, height: 160, child: listArea),
                ],
              ),
            )
          : ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: 440,
                maxHeight: maxContentHeight,
              ),
              child: SizedBox(
                width: 440,
                height: maxContentHeight,
                child: Column(
                  children: [
                    searchBar,
                    const SizedBox(height: 8),
                    Expanded(child: listArea),
                  ],
                ),
              ),
            ),
    );

    return AlertDialog(
      scrollable: isCompactHeight,
      insetPadding: EdgeInsets.symmetric(
        horizontal: 16,
        vertical: isCompactHeight ? 8 : 12,
      ),
      titlePadding: isCompactHeight
          ? const EdgeInsets.fromLTRB(20, 12, 20, 8)
          : null,
      contentPadding: isCompactHeight
          ? const EdgeInsets.fromLTRB(20, 0, 20, 8)
          : null,
      actionsPadding: isCompactHeight
          ? const EdgeInsets.fromLTRB(12, 0, 12, 8)
          : null,
      title: Text(widget.title),
      content: dialogBody,
      actions: [
        ...widget.extraActions,
        TextButton(
          onPressed: _handleDismiss,
          child: Text(widget.closeLabel),
        ),
      ],
    );
  }
}
