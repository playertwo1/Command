import 'dart:async';

import 'package:command/src/stream_deck/actions/action_schema.dart';
import 'package:command/src/stream_deck/actions/installed_app_picker_logic.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

class InstalledAppPickerDialog extends StatefulWidget {
  final List<FieldOption> apps;
  final String Function(String) translate;
  const InstalledAppPickerDialog({
    super.key,
    required this.apps,
    required this.translate,
  });

  @override
  State<InstalledAppPickerDialog> createState() =>
      _InstalledAppPickerDialogState();
}

class _InstalledAppPickerDialogState extends State<InstalledAppPickerDialog> {
  static const _favoritesKey = 'deck.installedApps.favorites';
  static const _recentsKey = 'deck.installedApps.recent';
  final _query = TextEditingController();
  final _focus = FocusNode();
  final _favorites = <String>{};
  var _recents = <String>[];
  var _cursor = 0;
  var _ready = false;

  @override
  void initState() {
    super.initState();
    _loadLocalState();
  }

  Future<void> _loadLocalState() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _favorites.addAll(prefs.getStringList(_favoritesKey) ?? const []);
      _recents = prefs.getStringList(_recentsKey) ?? <String>[];
      _ready = true;
    });
  }

  String t(String source) => widget.translate(source);

  Future<void> _choose(FieldOption app) async {
    final next = [
      app.value,
      ..._recents.where((id) => id != app.value),
    ].take(20).toList();
    await (await SharedPreferences.getInstance()).setStringList(
      _recentsKey,
      next,
    );
    if (!mounted) return;
    Navigator.of(context).pop(app);
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent event, List<FieldOption> flat) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      Navigator.of(context).pop();
      return KeyEventResult.handled;
    }
    if (flat.isEmpty) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
      setState(
        () => _cursor = InstalledAppPickerLogic.moveCursor(
          _cursor,
          1,
          flat.length,
        ),
      );
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
      setState(
        () => _cursor = InstalledAppPickerLogic.moveCursor(
          _cursor,
          -1,
          flat.length,
        ),
      );
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.enter) {
      unawaited(_choose(flat[_cursor]));
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  void dispose() {
    _query.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final results = _ready
        ? InstalledAppPickerLogic.search(widget.apps, _query.text)
        : <FieldOption>[];
    if (_cursor >= results.length) {
      _cursor = results.isEmpty ? 0 : results.length - 1;
    }
    final grouped = InstalledAppPickerLogic.groups(
      results,
      _favorites,
      _recents,
      favoritesTitle: t('Favoritos'),
      recentTitle: t('Recentes'),
      allTitle: t('Todos'),
    );
    final flat = grouped.values.expand((v) => v).toList();
    return AlertDialog(
      title: Text(t('Abrir app')),
      content: SizedBox(
        width: 440,
        height: 440,
        child: Focus(
          focusNode: _focus,
          onKeyEvent: (node, event) => _onKey(node, event, flat),
          child: Column(
            children: [
              TextField(
                controller: _query,
                autofocus: true,
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search),
                  hintText: t('Pesquisar apps'),
                ),
                onChanged: (_) => setState(() => _cursor = 0),
                onSubmitted: (_) {
                  if (flat.isNotEmpty) _choose(flat[_cursor]);
                },
              ),
              const SizedBox(height: 8),
              Expanded(
                child: !_ready
                    ? const Center(child: CircularProgressIndicator())
                    : flat.isEmpty
                    ? Center(child: Text(t('Nenhum aplicativo encontrado')))
                    : ListView(
                        children: [
                          for (final group in grouped.entries) ...[
                            Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: Text(
                                  group.key,
                                  style: Theme.of(context).textTheme.labelLarge,
                                ),
                              ),
                            ),
                            for (final app in group.value)
                              ListTile(
                                selected: flat.indexOf(app) == _cursor,
                                leading: const Icon(Icons.apps),
                                title: Text(app.label),
                                trailing: IconButton(
                                  tooltip: t(
                                    _favorites.contains(app.value)
                                        ? 'Remover dos favoritos'
                                        : 'Adicionar aos favoritos',
                                  ),
                                  icon: Icon(
                                    _favorites.contains(app.value)
                                        ? Icons.star
                                        : Icons.star_border,
                                  ),
                                  onPressed: () async {
                                    final prefs =
                                        await SharedPreferences.getInstance();
                                    setState(() {
                                      if (!_favorites.add(app.value)) {
                                        _favorites.remove(app.value);
                                      }
                                    });
                                    await prefs.setStringList(
                                      _favoritesKey,
                                      _favorites.toList(),
                                    );
                                  },
                                ),
                                onTap: () => _choose(app),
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
          onPressed: () async {
            final prefs = await SharedPreferences.getInstance();
            await prefs.setStringList(_recentsKey, <String>[]);
            if (mounted) setState(() => _recents = <String>[]);
          },
          child: Text(t('Limpar recentes')),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(t('Fechar')),
        ),
      ],
    );
  }
}
