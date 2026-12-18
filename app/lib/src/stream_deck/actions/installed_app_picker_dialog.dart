import 'dart:async';
import 'dart:convert';

import 'package:command/core/core.dart';
import 'package:command/src/stream_deck/actions/action_schema.dart';
import 'package:command/src/stream_deck/actions/installed_app_picker_logic.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

class InstalledAppPickerDialog extends StatefulWidget {
  final List<FieldOption> apps;
  final String Function(String) translate;
  final Future<List<FieldOption>> Function()? onRefresh;

  /// Separa favoritos e recentes por PC.
  final String hostKey;

  const InstalledAppPickerDialog({
    super.key,
    required this.apps,
    required this.translate,
    this.onRefresh,
    this.hostKey = '',
  });

  @override
  State<InstalledAppPickerDialog> createState() =>
      _InstalledAppPickerDialogState();
}

class _InstalledAppPickerDialogState extends State<InstalledAppPickerDialog> {
  late final _suffix = widget.hostKey.isEmpty ? '' : '@${widget.hostKey}';
  late final _favoritesKey = 'deck.installedApps.favorites$_suffix';
  late final _recentsKey = 'deck.installedApps.recent$_suffix';
  String? _error;
  final _query = TextEditingController();
  late final _queryFocus = FocusNode(
    onKeyEvent: (node, event) => _onKey(event, _visibleFlat(), fromInput: true),
  );
  final _dialogFocus = FocusNode();
  final _selectedKey = GlobalKey();
  late List<FieldOption> _apps = widget.apps;
  final _favorites = <String>{};
  var _recents = <String>[];
  var _cursor = 0;
  var _ready = false;
  var _refreshing = false;
  var _choosing = false;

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
      _recents = List<String>.from(prefs.getStringList(_recentsKey) ?? const []);
      _ready = true;
    });
  }

  String t(String source) => widget.translate(source);

  bool get _hasQuery => _query.text.trim().isNotEmpty;

  Map<String, List<FieldOption>> _groupedResults() {
    final results = _ready
        ? InstalledAppPickerLogic.search(_apps, _query.text)
        : <FieldOption>[];
    if (_hasQuery) {
      return {if (results.isNotEmpty) '': results};
    }
    return InstalledAppPickerLogic.groups(
      results,
      _favorites,
      _recents,
      favoritesTitle: t('Favoritos'),
      recentTitle: t('Recentes'),
      allTitle: t('Todos os apps'),
    );
  }

  List<FieldOption> _visibleFlat() =>
      _groupedResults().values.expand((v) => v).toList();

  Future<void> _choose(FieldOption app) async {
    if (_choosing) return;
    _choosing = true;
    final next = [
      app.value,
      ..._recents.where((id) => id != app.value),
    ].take(20).toList();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_recentsKey, next);
    if (!mounted) return;
    Navigator.of(context).pop(app);
  }

  Future<void> _toggleFavorite(FieldOption app) async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      if (!_favorites.add(app.value)) {
        _favorites.remove(app.value);
      }
    });
    await prefs.setStringList(_favoritesKey, _favorites.toList());
  }

  Future<void> _clearRecents() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_recentsKey, <String>[]);
    if (mounted) setState(() => _recents = <String>[]);
  }

  Future<void> _refresh() async {
    if (_refreshing || widget.onRefresh == null) return;
    setState(() => _refreshing = true);
    try {
      final fresh = await widget.onRefresh!();
      if (mounted) {
        setState(() {
          _apps = fresh;
          _error = null;
          _cursor = 0;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _apps = const [];
          _error = '$e';
        });
      }
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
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
    List<FieldOption> flat, {
    required bool fromInput,
  }) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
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
      _ensureSelectedVisible();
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
      _ensureSelectedVisible();
      return KeyEventResult.handled;
    }
    if (fromInput &&
        event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.enter) {
      final index = _cursor.clamp(0, flat.length - 1);
      unawaited(_choose(flat[index]));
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
    var flatIndex = 0;

    return AlertDialog(
      title: Text(t('Abrir app')),
      content: SizedBox(
        width: 440,
        height: 440,
        child: Focus(
          focusNode: _dialogFocus,
          skipTraversal: true,
          onKeyEvent: (_, event) => _onKey(event, flat, fromInput: false),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _query,
                      focusNode: _queryFocus,
                      autofocus: true,
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.search),
                        hintText: t('Pesquisar apps'),
                        suffixIcon: _query.text.isNotEmpty
                            ? IconButton(
                                tooltip: t('Fechar'),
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
                          unawaited(_choose(flat[index]));
                        }
                      },
                    ),
                  ),
                  if (widget.onRefresh != null) ...[
                    const SizedBox(width: 4),
                    IconButton(
                      tooltip: t('Atualizar aplicativos'),
                      onPressed: _refreshing ? null : _refresh,
                      icon: _refreshing
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.refresh),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 8),
              Expanded(
                child: !_ready
                    ? const Center(child: CircularProgressIndicator())
                    : _error != null
                    ? Center(child: Text(_error!))
                    : flat.isEmpty
                    ? Center(child: Text(t('Nenhum aplicativo encontrado')))
                    : ListView(
                        children: [
                          for (final group in grouped.entries) ...[
                            if (group.key.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(top: 8),
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  child: Text(
                                    group.key,
                                    style: Theme.of(
                                      context,
                                    ).textTheme.labelLarge,
                                  ),
                                ),
                              ),
                            for (final app in group.value)
                              Builder(
                                builder: (context) {
                                  final idx = flatIndex++;
                                  final selected = idx == _cursor;
                                  final favorite = _favorites.contains(
                                    app.value,
                                  );
                                  return ListTile(
                                    key: selected ? _selectedKey : null,
                                    selected: selected,
                                    leading: InstalledAppIcon(
                                      iconBase64: app.iconBase64,
                                    ),
                                    title: Text(app.label),
                                    trailing: IconButton(
                                      tooltip: t(
                                        favorite
                                            ? 'Remover dos favoritos'
                                            : 'Adicionar aos favoritos',
                                      ),
                                      icon: Icon(
                                        favorite
                                            ? Icons.star
                                            : Icons.star_border,
                                      ),
                                      onPressed: () =>
                                          unawaited(_toggleFavorite(app)),
                                    ),
                                    onTap: () => unawaited(_choose(app)),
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
          onPressed: _recents.isEmpty ? null : _clearRecents,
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

class InstalledAppIcon extends StatelessWidget {
  final String? iconBase64;
  final double size;

  const InstalledAppIcon({super.key, this.iconBase64, this.size = 24});

  @override
  Widget build(BuildContext context) {
    final raw = iconBase64;
    if (raw == null || raw.isEmpty) {
      return Icon(Icons.apps, size: size);
    }
    try {
      final clean = raw.startsWith('data:')
          ? raw.substring(raw.indexOf(',') + 1)
          : raw;
      final bytes = base64Decode(clean);
      return AccessibleImage.memory(
        bytes,
        decorative: true,
        width: size,
        height: size,
        gaplessPlayback: true,
        errorBuilder: (_, __, ___) => Icon(Icons.apps, size: size),
      );
    } catch (_) {
      return Icon(Icons.apps, size: size);
    }
  }
}
