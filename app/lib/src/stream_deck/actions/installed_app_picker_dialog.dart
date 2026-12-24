import 'dart:async';

import 'package:command/core/core.dart';
import 'package:command/src/stream_deck/actions/installed_app_picker_logic.dart';
import 'package:command/src/stream_deck/actions/searchable_grouped_picker_dialog.dart';
import 'package:material_ui/material_ui.dart';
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
  late List<FieldOption> _apps = widget.apps;
  final _favorites = <String>{};
  var _recents = <String>[];
  var _ready = false;
  var _refreshing = false;
  var _resetCursorVersion = 0;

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
      _recents = List<String>.from(
        prefs.getStringList(_recentsKey) ?? const [],
      );
      _ready = true;
    });
  }

  String t(String source) => widget.translate(source);

  Map<String, List<FieldOption>> _groupedResults(String query) {
    final results = _ready
        ? InstalledAppPickerLogic.search(_apps, query)
        : <FieldOption>[];
    if (query.trim().isNotEmpty) {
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

  Future<void> _choose(FieldOption app) async {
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
          _resetCursorVersion++;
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

  @override
  Widget build(BuildContext context) {
    final Widget? bodyOverride = !_ready
        ? Center(
            child: SingleChildScrollView(
              child: SectionStateView(
                kind: SectionStateKind.loading,
                title: t('Carregando aplicativos...'),
              ),
            ),
          )
        : _error != null
        ? Center(
            child: SingleChildScrollView(
              child: SectionStateView(
                kind: SectionStateKind.error,
                title: _error!,
              ),
            ),
          )
        : null;

    return SearchableGroupedPickerDialog<FieldOption>(
      title: t('Abrir app'),
      searchLabel: t('Pesquisar apps'),
      clearSearchTooltip: t('Limpar pesquisa'),
      closeLabel: t('Fechar'),
      emptyMessage: t('Nenhum aplicativo encontrado'),
      resetCursorVersion: _resetCursorVersion,
      searchTrailing: widget.onRefresh != null
          ? IconButton(
              tooltip: t('Atualizar aplicativos'),
              onPressed: _refreshing ? null : _refresh,
              icon: _refreshing
                  ? const ExcludeSemantics(
                      child: SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  : const Icon(Icons.refresh),
            )
          : null,
      bodyOverride: bodyOverride,
      buildGroups: _groupedResults,
      onSelect: _choose,
      extraActions: [
        TextButton(
          onPressed: _recents.isEmpty ? null : _clearRecents,
          child: Text(t('Limpar recentes')),
        ),
      ],
      itemBuilder:
          (
            itemContext,
            app, {
            required isCursorSelected,
            required itemKey,
            required onSelect,
          }) {
            final favorite = _favorites.contains(app.value);
            return ListTile(
              key: itemKey,
              selected: isCursorSelected,
              leading: InstalledAppIcon(iconBase64: app.iconBase64),
              title: Text(app.label),
              trailing: IconButton(
                tooltip: t(
                  favorite
                      ? 'Remover dos favoritos'
                      : 'Adicionar aos favoritos',
                ),
                icon: Icon(favorite ? Icons.star : Icons.star_border),
                onPressed: () => unawaited(_toggleFavorite(app)),
              ),
              onTap: onSelect,
            );
          },
    );
  }
}

class InstalledAppIcon extends StatelessWidget {
  final String? iconBase64;
  final double size;

  const InstalledAppIcon({super.key, this.iconBase64, this.size = 24});

  @override
  Widget build(BuildContext context) {
    final bytes = Base64ImageCache.decode(iconBase64);
    if (bytes == null) {
      return Icon(Icons.apps, size: size);
    }
    return AccessibleImage.memory(
      bytes,
      decorative: true,
      width: size,
      height: size,
      gaplessPlayback: true,
      errorBuilder: (_, __, ___) => Icon(Icons.apps, size: size),
    );
  }
}
