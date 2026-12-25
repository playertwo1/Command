import 'dart:async';
import 'dart:math' as math;

import 'package:command/core/core.dart';
import 'package:command/src/home/friendly_pc_error.dart';
import 'package:material_ui/material_ui.dart';

import '../../buttons/button_icons.dart';

/// Selection returned by [UnifiedIconPickerDialog].
/// Either [iconName] (built-in) or [iconBase64] (from host icon pack) is set,
/// or both are null when clearing the icon.
class IconPickerSelection {
  final String? iconName;
  final String? iconBase64;

  const IconPickerSelection({this.iconName, this.iconBase64});
}

/// Unified searchable icon picker exposing all 70 built-in icons plus synced
/// host icon packs. Host pack selections populate `DeckButton.iconBase64` so
/// offline caches and `.command` backups remain fully compatible.
class UnifiedIconPickerDialog extends StatefulWidget {
  final String? selectedIconName;
  final CommandClient? client;

  const UnifiedIconPickerDialog({
    super.key,
    this.selectedIconName,
    this.client,
  });

  static Future<IconPickerSelection?> show(
    BuildContext context, {
    String? selectedIconName,
    CommandClient? client,
  }) {
    return showDialog<IconPickerSelection>(
      context: context,
      builder: (_) => UnifiedIconPickerDialog(
        selectedIconName: selectedIconName,
        client: client,
      ),
    );
  }

  @override
  State<UnifiedIconPickerDialog> createState() =>
      _UnifiedIconPickerDialogState();
}

class _UnifiedIconPickerDialogState extends State<UnifiedIconPickerDialog> {
  static const _searchDebounceDuration = Duration(milliseconds: 300);

  final _searchCtrl = TextEditingController();
  Timer? _searchDebounce;
  int _searchRequestId = 0;

  List<HostIconEntry> _hostIcons = const [];
  bool _loadingHost = false;
  String? _hostLoadError;
  bool _fetchingBase64 = false;
  String? _selectionError;
  HostIconEntry? _failedEntry;
  String _query = '';

  CommandClient? _tryClient() {
    if (widget.client != null) return widget.client;
    try {
      return Injector.get<CommandClient>();
    } catch (_) {
      return null;
    }
  }

  @override
  void initState() {
    super.initState();
    _loadHostIcons();
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _onSearchChanged(String value) {
    setState(() => _query = value);
    _searchDebounce?.cancel();
    _searchDebounce = Timer(_searchDebounceDuration, () {
      if (!mounted) return;
      unawaited(_loadHostIcons(value));
    });
  }

  Future<void> _loadHostIcons([String? query]) async {
    final client = _tryClient();
    if (client == null) return;
    final requestId = ++_searchRequestId;
    setState(() {
      _loadingHost = true;
      _hostLoadError = null;
    });
    try {
      final normalized = query?.trim();
      final icons = await client.iconPacks.searchIcons(
        query: normalized == null || normalized.isEmpty ? null : normalized,
      );
      if (!mounted || requestId != _searchRequestId) return;
      setState(() {
        _hostIcons = icons;
        _loadingHost = false;
        _hostLoadError = null;
      });
    } catch (error) {
      if (!mounted || requestId != _searchRequestId) return;
      setState(() {
        _hostIcons = const [];
        _loadingHost = false;
        _hostLoadError = friendlyPcError(error);
      });
    }
  }

  Future<void> _selectHostIcon(HostIconEntry entry) async {
    final client = _tryClient();
    if (client == null || _fetchingBase64) return;
    setState(() {
      _fetchingBase64 = true;
      _selectionError = null;
      _failedEntry = null;
    });
    try {
      final base64 = await client.iconPacks.getIconBase64(
        entry.packId,
        entry.iconId,
      );
      if (!mounted) return;
      if (base64 != null && base64.isNotEmpty) {
        Navigator.of(context).pop(IconPickerSelection(iconBase64: base64));
      } else {
        setState(() {
          _fetchingBase64 = false;
          _failedEntry = entry;
          _selectionError = tr(
            'Não foi possível carregar o ícone selecionado.',
          );
        });
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _fetchingBase64 = false;
        _failedEntry = entry;
        _selectionError = friendlyPcError(error);
      });
    }
  }

  List<String> _filteredBuiltInIcons() {
    final all = iconCategories.values.expand((e) => e).toList();
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return all;
    return all.where((name) {
      final label = buttonIconLabel(name).toLowerCase();
      return name.toLowerCase().contains(q) || label.contains(q);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final media = MediaQuery.of(context);
    final availableHeight = math.max(
      180.0,
      media.size.height - media.viewInsets.bottom - 48.0,
    );
    final maxWidth = math.min(560.0, math.max(240.0, media.size.width - 32.0));
    final maxHeight = math.min(620.0, availableHeight);
    final builtIn = _filteredBuiltInIcons();

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth, maxHeight: maxHeight),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      tr('Biblioteca de ícones'),
                      style: theme.textTheme.titleLarge,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _searchCtrl,
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search),
                  labelText: tr('Buscar'),
                  hintText: tr('Buscar ícones embutidos e pacotes do PC...'),
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
                onChanged: _onSearchChanged,
              ),
              const SizedBox(height: 10),
              if (_fetchingBase64)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: LinearProgressIndicator(
                    minHeight: 2,
                    semanticsLabel: tr('Carregando ícone...'),
                  ),
                ),
              if (_selectionError != null)
                Padding(
                  key: const ValueKey('icon_picker_selection_error'),
                  padding: const EdgeInsets.only(bottom: 8),
                  child: StatusBanner(
                    tone: StatusBannerTone.error,
                    icon: Icons.error_outline,
                    liveRegion: true,
                    announcement: _selectionError!,
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (_failedEntry != null)
                          TextButton(
                            key: const ValueKey('icon_picker_selection_retry'),
                            onPressed: _fetchingBase64
                                ? null
                                : () => _selectHostIcon(_failedEntry!),
                            child: Text(tr('Tentar novamente')),
                          ),
                        IconButton(
                          key: const ValueKey('icon_picker_selection_dismiss'),
                          tooltip: tr('Fechar'),
                          icon: const Icon(Icons.close, size: 18),
                          onPressed: () => setState(() {
                            _selectionError = null;
                            _failedEntry = null;
                          }),
                        ),
                      ],
                    ),
                    child: Text(_selectionError!),
                  ),
                ),
              Expanded(
                child: ListView(
                  children: [
                    AccessibleSectionHeader(
                      title: tr('Ícones embutidos ({count})', {
                        'count': '${builtIn.length}',
                      }),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        AccessibleSurface(
                          key: const ValueKey('icon_picker_clear_tile'),
                          minWidth: 48,
                          minHeight: 48,
                          onTap: () => Navigator.of(
                            context,
                          ).pop(const IconPickerSelection()),
                          semanticLabel: tr('Sem ícone'),
                          tooltip: tr('Sem ícone'),
                          borderRadius: BorderRadius.circular(8),
                          child: Container(
                            width: 48,
                            height: 48,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: scheme.surfaceContainerHighest,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: scheme.outlineVariant),
                            ),
                            child: Icon(
                              Icons.block,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                        for (final name in builtIn)
                          AccessibleSurface(
                            key: ValueKey('icon_picker_builtin_$name'),
                            minWidth: 48,
                            minHeight: 48,
                            onTap: () => Navigator.of(
                              context,
                            ).pop(IconPickerSelection(iconName: name)),
                            semanticLabel: tr('Ícone {name}', {
                              'name': buttonIconLabel(name),
                            }),
                            tooltip: buttonIconLabel(name),
                            selected: widget.selectedIconName == name,
                            excludeSemantics: true,
                            borderRadius: BorderRadius.circular(8),
                            child: Container(
                              width: 48,
                              height: 48,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: widget.selectedIconName == name
                                    ? scheme.primary.withValues(alpha: 0.25)
                                    : scheme.surfaceContainerHighest,
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: widget.selectedIconName == name
                                      ? scheme.primary
                                      : scheme.outlineVariant,
                                ),
                              ),
                              child: Icon(
                                buttonIconData(name),
                                color: scheme.onSurface,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    AccessibleSectionHeader(
                      title: tr('Pacotes do PC ({count})', {
                        'count': '${_hostIcons.length}',
                      }),
                    ),
                    const SizedBox(height: 8),
                    if (_loadingHost)
                      LinearProgressIndicator(
                        minHeight: 2,
                        semanticsLabel: tr('Buscando pacotes...'),
                      )
                    else if (_hostLoadError != null)
                      StatusBanner(
                        key: const ValueKey('icon_picker_host_error'),
                        tone: StatusBannerTone.error,
                        icon: Icons.error_outline,
                        liveRegion: true,
                        announcement: _hostLoadError!,
                        trailing: TextButton(
                          key: const ValueKey('icon_picker_host_retry'),
                          onPressed: () => _loadHostIcons(_query),
                          child: Text(tr('Tentar novamente')),
                        ),
                        child: Text(_hostLoadError!),
                      )
                    else if (_hostIcons.isEmpty)
                      Text(
                        tr('Nenhum ícone de pacote encontrado.'),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      )
                    else
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final entry in _hostIcons)
                            ActionChip(
                              avatar: const Icon(
                                Icons.collections_outlined,
                                size: 16,
                              ),
                              label: Text('${entry.name} (${entry.packName})'),
                              onPressed: () => _selectHostIcon(entry),
                            ),
                        ],
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(tr('Fechar')),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
