import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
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
  static const _searchDebounceDuration = Duration(milliseconds: 300);

  final _searchCtrl = TextEditingController();
  Timer? _searchDebounce;
  int _searchRequestId = 0;

  List<IconPackSummary> _packs = const [];
  List<IconPackIcon> _hostIcons = const [];
  bool _loadingHost = false;
  String? _hostLoadError;
  bool _importingPack = false;
  String? _deletingPackId;
  bool _fetchingBase64 = false;
  String? _packError;
  String? _selectionError;
  IconPackIcon? _failedEntry;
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

  Future<void> _loadHostData([String? query]) async {
    final client = _tryClient();
    if (client == null) return;
    final requestId = ++_searchRequestId;
    setState(() {
      _loadingHost = true;
      _hostLoadError = null;
    });

    List<IconPackSummary> packs = _packs;
    try {
      packs = await client.iconPacks.listPacks();
    } catch (_) {
      packs = const [];
    }

    try {
      final normalized = (query ?? _query).trim();
      final result = await client.iconPacks.searchIcons(
        query: normalized.isEmpty ? null : normalized,
      );
      if (!mounted || requestId != _searchRequestId) return;
      setState(() {
        _packs = packs;
        _hostIcons = result.items;
        _loadingHost = false;
        _hostLoadError = null;
      });
    } catch (error) {
      if (!mounted || requestId != _searchRequestId) return;
      setState(() {
        _packs = packs;
        _hostIcons = const [];
        _loadingHost = false;
        _hostLoadError = friendlyPcError(error);
      });
    }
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
      final result = await client.iconPacks.searchIcons(
        query: normalized == null || normalized.isEmpty ? null : normalized,
      );
      if (!mounted || requestId != _searchRequestId) return;
      setState(() {
        _hostIcons = result.items;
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
    setState(() {
      _fetchingBase64 = true;
      _selectionError = null;
      _failedEntry = null;
    });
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
    final hasClient = _tryClient() != null;
    final busyPackOp = _importingPack || _deletingPackId != null;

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
              if (_fetchingBase64 || _importingPack)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: LinearProgressIndicator(
                    minHeight: 2,
                    semanticsLabel: _importingPack
                        ? tr('Importando pacote de ícones...')
                        : tr('Carregando ícone...'),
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
                      StatusBanner(
                        tone: StatusBannerTone.error,
                        icon: Icons.error_outline,
                        liveRegion: true,
                        announcement: _packError!,
                        child: Text(_packError!),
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
