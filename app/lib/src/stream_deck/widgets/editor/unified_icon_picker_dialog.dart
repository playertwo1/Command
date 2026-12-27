import 'dart:convert';

import 'package:command/core/core.dart';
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
  final _searchCtrl = TextEditingController();
  List<IconPackIcon> _hostIcons = const [];
  bool _loadingHost = false;
  bool _fetchingBase64 = false;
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
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadHostIcons([String? query]) async {
    final client = _tryClient();
    if (client == null) return;
    setState(() => _loadingHost = true);
    try {
      final result = await client.iconPacks.searchIcons(query: query);
      if (!mounted) return;
      setState(() {
        _hostIcons = result.items;
        _loadingHost = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _hostIcons = const [];
        _loadingHost = false;
      });
    }
  }

  Future<void> _selectHostIcon(IconPackIcon entry) async {
    final client = _tryClient();
    if (client == null || _fetchingBase64) return;
    setState(() => _fetchingBase64 = true);
    try {
      final bytes = await client.iconPacks.getIconBytes(
        entry.packId,
        entry.iconId,
      );
      if (!mounted) return;
      if (bytes.isNotEmpty) {
        Navigator.of(
          context,
        ).pop(IconPickerSelection(iconBase64: base64Encode(bytes)));
      } else {
        setState(() => _fetchingBase64 = false);
      }
    } catch (_) {
      if (!mounted) return;
      setState(() => _fetchingBase64 = false);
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
    final scheme = Theme.of(context).colorScheme;
    final builtIn = _filteredBuiltInIcons();
    return AlertDialog(
      title: Text(tr('Biblioteca de ícones')),
      content: SizedBox(
        width: 520,
        height: 460,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _searchCtrl,
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search),
                labelText: tr('Buscar'),
                hintText: tr('Buscar ícones embutidos e pacotes do PC...'),
                border: const OutlineInputBorder(),
                isDense: true,
              ),
              onChanged: (value) {
                setState(() => _query = value);
                _loadHostIcons(value);
              },
            ),
            const SizedBox(height: 12),
            if (_fetchingBase64)
              LinearProgressIndicator(
                minHeight: 2,
                semanticsLabel: tr('Carregando ícone...'),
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
                        onTap: () => Navigator.of(
                          context,
                        ).pop(const IconPickerSelection()),
                        semanticLabel: tr('Sem ícone'),
                        tooltip: tr('Sem ícone'),
                        borderRadius: BorderRadius.circular(6),
                        child: Container(
                          width: 44,
                          height: 44,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: scheme.surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(6),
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
                          onTap: () => Navigator.of(
                            context,
                          ).pop(IconPickerSelection(iconName: name)),
                          semanticLabel: tr('Ícone {name}', {
                            'name': buttonIconLabel(name),
                          }),
                          tooltip: buttonIconLabel(name),
                          selected: widget.selectedIconName == name,
                          excludeSemantics: true,
                          borderRadius: BorderRadius.circular(6),
                          child: Container(
                            width: 44,
                            height: 44,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: widget.selectedIconName == name
                                  ? scheme.primary.withValues(alpha: 0.25)
                                  : scheme.surfaceContainerHighest,
                              borderRadius: BorderRadius.circular(6),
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
                  else if (_hostIcons.isEmpty)
                    Text(
                      tr('Nenhum ícone de pacote encontrado.'),
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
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
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(tr('Fechar')),
        ),
      ],
    );
  }
}
