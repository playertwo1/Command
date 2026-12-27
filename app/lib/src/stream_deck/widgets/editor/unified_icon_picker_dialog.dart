import 'dart:convert';
import 'dart:typed_data';

import 'package:command/core/core.dart';
import 'package:command/src/home/friendly_pc_error.dart';
import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import '../../buttons/button_icons.dart';

typedef IconPackFilePicker =
    Future<({String fileName, Uint8List bytes})?> Function();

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
  static const int maxPackBytes = 32 * 1024 * 1024;

  final String? selectedIconName;
  final CommandClient? client;
  final IconPackFilePicker? pickPackFile;

  const UnifiedIconPickerDialog({
    super.key,
    this.selectedIconName,
    this.client,
    this.pickPackFile,
  });

  static Future<IconPickerSelection?> show(
    BuildContext context, {
    String? selectedIconName,
    CommandClient? client,
    IconPackFilePicker? pickPackFile,
  }) {
    return showDialog<IconPickerSelection>(
      context: context,
      builder: (_) => UnifiedIconPickerDialog(
        selectedIconName: selectedIconName,
        client: client,
        pickPackFile: pickPackFile,
      ),
    );
  }

  @override
  State<UnifiedIconPickerDialog> createState() =>
      _UnifiedIconPickerDialogState();
}

class _UnifiedIconPickerDialogState extends State<UnifiedIconPickerDialog> {
  final _searchCtrl = TextEditingController();
  List<IconPackSummary> _packs = const [];
  List<IconPackIcon> _hostIcons = const [];
  bool _loadingHost = false;
  bool _importingPack = false;
  String? _deletingPackId;
  bool _fetchingBase64 = false;
  String? _packError;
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
    _loadHostData();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadHostData([String? query]) async {
    final client = _tryClient();
    if (client == null) return;
    setState(() => _loadingHost = true);
    try {
      final results = await Future.wait([
        client.iconPacks.listPacks(),
        client.iconPacks.searchIcons(query: query ?? _query),
      ]);
      if (!mounted) return;
      setState(() {
        _packs = results[0] as List<IconPackSummary>;
        _hostIcons = (results[1] as IconPackSearchResult).items;
        _loadingHost = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _packs = const [];
        _hostIcons = const [];
        _loadingHost = false;
      });
    }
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

  Future<({String fileName, Uint8List bytes})?> _defaultPickPackFile() async {
    const group = XTypeGroup(
      label: 'Pacote de ícones',
      extensions: ['zip', 'streamDeckIconPack'],
    );
    final file = await openFile(acceptedTypeGroups: [group]);
    if (file == null) return null;
    final bytes = await file.readAsBytes();
    return (fileName: file.name, bytes: bytes);
  }

  Future<void> _importPack() async {
    final client = _tryClient();
    if (client == null || _importingPack || _deletingPackId != null) return;

    setState(() => _packError = null);
    final picked = await (widget.pickPackFile ?? _defaultPickPackFile)();
    if (picked == null || !mounted) return;

    if (picked.bytes.isEmpty) {
      setState(() => _packError = tr('O arquivo de pacote está vazio.'));
      return;
    }
    if (picked.bytes.length > UnifiedIconPickerDialog.maxPackBytes) {
      setState(() => _packError = tr('Pacote excede o limite de 32 MB.'));
      return;
    }

    setState(() => _importingPack = true);
    try {
      await client.iconPacks.importPack(
        picked.bytes,
        fileName: picked.fileName,
      );
      if (!mounted) return;
      setState(() => _importingPack = false);
      await _loadHostData(_query);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _importingPack = false;
        _packError = tr('Falha ao importar pacote: {error}', {
          'error': friendlyPcError(e),
        });
      });
    }
  }

  Future<void> _deletePack(IconPackSummary pack) async {
    final client = _tryClient();
    if (client == null || _importingPack || _deletingPackId != null) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Remover pacote de ícones')),
        content: Text(
          tr('Remover o pacote "{name}" do PC?', {'name': pack.name}),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(tr('Cancelar')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(tr('Remover')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() {
      _packError = null;
      _deletingPackId = pack.id;
    });
    try {
      await client.iconPacks.deletePack(pack.id);
      if (!mounted) return;
      setState(() => _deletingPackId = null);
      await _loadHostData(_query);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _deletingPackId = null;
        _packError = tr('Falha ao remover pacote: {error}', {
          'error': friendlyPcError(e),
        });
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
    final all = buttonIcons.keys.toList();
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
    final hasClient = _tryClient() != null;
    final busyPackOp = _importingPack || _deletingPackId != null;
    return AlertDialog(
      title: Text(tr('Biblioteca de ícones')),
      content: SizedBox(
        width: 520,
        height: 480,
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
            if (_fetchingBase64 || _importingPack)
              LinearProgressIndicator(
                minHeight: 2,
                semanticsLabel: _importingPack
                    ? tr('Importando pacote de ícones...')
                    : tr('Carregando ícone...'),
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
                  Row(
                    children: [
                      Expanded(
                        child: AccessibleSectionHeader(
                          title: tr('Pacotes do PC ({count})', {
                            'count': '${_hostIcons.length}',
                          }),
                        ),
                      ),
                      OutlinedButton.icon(
                        onPressed: hasClient && !busyPackOp
                            ? _importPack
                            : null,
                        icon: const Icon(Icons.upload_file, size: 18),
                        label: Text(tr('Importar pacote')),
                      ),
                    ],
                  ),
                  if (_packError != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      _packError!,
                      style: Theme.of(
                        context,
                      ).textTheme.bodySmall?.copyWith(color: scheme.error),
                    ),
                  ],
                  if (_packs.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final pack in _packs)
                          Chip(
                            avatar: const Icon(
                              Icons.folder_zip_outlined,
                              size: 16,
                            ),
                            label: Text('${pack.name} (${pack.iconCount})'),
                            deleteIcon: const Icon(
                              Icons.delete_outline,
                              size: 18,
                            ),
                            deleteButtonTooltipMessage: tr(
                              'Remover pacote {name}',
                              {'name': pack.name},
                            ),
                            onDeleted: hasClient && !busyPackOp
                                ? () => _deletePack(pack)
                                : null,
                          ),
                      ],
                    ),
                  ],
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
