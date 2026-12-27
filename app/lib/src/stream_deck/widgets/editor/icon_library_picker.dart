import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:command/core/core.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import '../../buttons/button_icons.dart';
import '../../buttons/button_look.dart';
import '../../buttons/icon_pack_store.dart';

/// Seletor unificado de ícones: busca em tempo real nos 70 ícones embutidos (PT/EN)
/// e nos pacotes gerenciados pelo host (.streamDeckIconPack, ZIPs e pacote pessoal).
class IconLibraryPicker extends StatefulWidget {
  final String? selectedBuiltIn;
  final String? selectedBase64;
  final ValueChanged<String?> onSelectBuiltIn;
  final ValueChanged<String> onSelectBase64;
  final double spacing;
  final bool compact;
  final CommandClient? client;
  final SignalRService? signalR;

  const IconLibraryPicker({
    super.key,
    required this.selectedBuiltIn,
    this.selectedBase64,
    required this.onSelectBuiltIn,
    required this.onSelectBase64,
    this.spacing = 8,
    this.compact = false,
    this.client,
    this.signalR,
  });

  @override
  State<IconLibraryPicker> createState() => _IconLibraryPickerState();
}

class _IconLibraryPickerState extends State<IconLibraryPicker> {
  static const String _allTab = '__all__';
  static const String _categoryPrefix = 'cat:';
  static const String _packPrefix = 'pack:';

  final _store = IconPackStore.instance;
  final _searchController = TextEditingController();
  String _query = '';
  String _selectedTab = _allTab;
  bool _busy = false;
  String? _statusMessage;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(
        _store.ensureLoaded(client: widget.client, signalR: widget.signalR),
      );
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  bool get _hasHostClient {
    if (widget.client != null) return true;
    try {
      Injector.get<CommandClient>();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _importPack() async {
    const group = XTypeGroup(
      label: 'Pacote de ícones',
      extensions: ['streamDeckIconPack', 'sdIconPack', 'zip'],
    );
    final file = await openFile(acceptedTypeGroups: [group]);
    if (file == null || !mounted) return;

    setState(() {
      _busy = true;
      _statusMessage = null;
    });

    try {
      final bytes = await file.readAsBytes();
      final imported = await _store.importPack(
        bytes,
        fileName: file.name,
        client: widget.client,
      );
      if (!mounted) return;
      setState(() {
        _selectedTab = '$_packPrefix${imported.id}';
        _statusMessage = tr('Pacote "{name}" importado ({n} ícones).', {
          'name': imported.name,
          'n': imported.iconCount,
        });
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _statusMessage = IconPackStore.friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _uploadPersonalImage() async {
    const group = XTypeGroup(
      label: 'Imagem',
      extensions: ['png', 'jpg', 'jpeg', 'gif', 'webp', 'svg'],
    );
    final file = await openFile(acceptedTypeGroups: [group]);
    if (file == null || !mounted) return;

    final bytes = await file.readAsBytes();
    if (bytes.isEmpty || bytes.length > 512 * 1024) {
      setState(() {
        _statusMessage = tr('A imagem excede o limite de 512 KiB.');
      });
      return;
    }
    if (buttonImageKind(bytes) == ButtonImageKind.raster &&
        bytes.length > 256 * 1024) {
      setState(() {
        _statusMessage = tr(
          'Imagens PNG, JPG ou WebP devem ter no máximo 256 KiB.',
        );
      });
      return;
    }

    if (!_hasHostClient) {
      widget.onSelectBase64(base64Encode(bytes));
      return;
    }

    setState(() {
      _busy = true;
      _statusMessage = null;
    });

    try {
      final added = await _store.uploadPersonalIcon(
        bytes,
        fileName: file.name,
        client: widget.client,
      );
      if (!mounted) return;
      widget.onSelectBase64(base64Encode(bytes));
      setState(() {
        _selectedTab = '$_packPrefix${added.packId}';
        _statusMessage = tr('Imagem salva em "{pack}".', {
          'pack': added.packName,
        });
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _statusMessage = IconPackStore.friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirmDeletePack(IconPackSummary pack) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Excluir pacote de ícones?')),
        content: Text(
          tr(
            'Excluir "{name}" ({n} ícones) do PC? Botões que já usam esses ícones continuam funcionando.',
            {'name': pack.name, 'n': pack.iconCount},
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(tr('Cancelar')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(tr('Excluir')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() {
      _busy = true;
      _statusMessage = null;
    });
    try {
      await _store.deletePack(pack.id, client: widget.client);
      if (!mounted) return;
      setState(() {
        if (_selectedTab == '$_packPrefix${pack.id}') {
          _selectedTab = _allTab;
        }
        _statusMessage = tr('Pacote "{name}" excluído.', {'name': pack.name});
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _statusMessage = IconPackStore.friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _selectPackIcon(IconPackIcon icon) async {
    final b64 = await _store.loadIconBase64(icon, client: widget.client);
    if (!mounted) return;
    if (b64 != null) {
      widget.onSelectBase64(b64);
    } else {
      setState(() {
        _statusMessage = tr('Não foi possível carregar o ícone selecionado.');
      });
    }
  }

  List<IconPackIcon> _filterPackIcons(
    List<IconPackIcon> allPackIcons, {
    String? packId,
  }) {
    final scoped = packId == null
        ? allPackIcons
        : allPackIcons.where((i) => i.packId == packId);
    final normalized = normalizeIconSearchText(_query);
    if (normalized.isEmpty) return scoped.toList();
    final tokens = normalized.split(RegExp(r'\s+')).where((t) => t.isNotEmpty);
    return scoped.where((icon) {
      final hay = normalizeIconSearchText(
        '${icon.name} ${icon.iconId.replaceAll('_', ' ')} ${icon.packName} ${icon.tags.join(' ')}',
      );
      for (final token in tokens) {
        if (!hay.contains(token)) return false;
      }
      return true;
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Watch((context) {
      final packs = _store.packs.value;
      final packIcons = _store.icons.value;
      final loading = _store.loading.value;
      final storeError = _store.error.value;

      // Ensure selected pack tab still exists after remote deletion.
      var activeTab = _selectedTab;
      IconPackSummary? activePack;
      if (activeTab.startsWith(_packPrefix)) {
        final packId = activeTab.substring(_packPrefix.length);
        for (final p in packs) {
          if (p.id == packId) {
            activePack = p;
            break;
          }
        }
        if (activePack == null) {
          activeTab = _allTab;
        }
      }

      final activeCategory = activeTab.startsWith(_categoryPrefix)
          ? activeTab.substring(_categoryPrefix.length)
          : null;

      final searching = _query.trim().isNotEmpty;
      final matchingBuiltIn = activePack != null
          ? const <String>[]
          : searchBuiltInIcons(_query, category: activeCategory);
      final matchingPackIcons = activeCategory != null
          ? const <IconPackIcon>[]
          : _filterPackIcons(packIcons, packId: activePack?.id);

      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Unified search bar
          TextField(
            key: const ValueKey('icon-library-search'),
            controller: _searchController,
            decoration: InputDecoration(
              labelText: tr('Buscar ícones'),
              hintText: tr('Buscar ícones e pacotes...'),
              prefixIcon: const Icon(Icons.search, size: 20),
              suffixIcon: _query.isNotEmpty
                  ? IconButton(
                      tooltip: tr('Limpar busca'),
                      icon: const Icon(Icons.close, size: 18),
                      onPressed: () {
                        _searchController.clear();
                        setState(() => _query = '');
                      },
                    )
                  : null,
              isDense: true,
              border: const OutlineInputBorder(),
            ),
            onChanged: (value) => setState(() => _query = value),
          ),
          const SizedBox(height: 8),

          // Pack management actions
          if (_hasHostClient) ...[
            Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                OutlinedButton.icon(
                  onPressed: _busy ? null : _importPack,
                  icon: const Icon(Icons.folder_zip_outlined, size: 18),
                  label: Text(tr('Importar pacote')),
                ),
                OutlinedButton.icon(
                  onPressed: _busy ? null : _uploadPersonalImage,
                  icon: const Icon(
                    Icons.add_photo_alternate_outlined,
                    size: 18,
                  ),
                  label: Text(tr('Salvar na biblioteca')),
                ),
                if (activePack != null)
                  TextButton.icon(
                    onPressed: _busy
                        ? null
                        : () => _confirmDeletePack(activePack!),
                    icon: Icon(
                      Icons.delete_outline,
                      size: 18,
                      color: scheme.error,
                    ),
                    label: Text(
                      tr('Excluir pacote'),
                      style: TextStyle(color: scheme.error),
                    ),
                  ),
                if (loading || _busy)
                  SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      semanticsLabel: tr('Carregando...'),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
          ],

          if (_statusMessage != null) ...[
            Text(
              _statusMessage!,
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 6),
          ] else if (storeError != null && packs.isEmpty) ...[
            Text(
              storeError,
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 6),
          ],

          // Category & Pack filter tabs
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text(tr('Todos')),
                    selected: activeTab == _allTab,
                    onSelected: (_) => setState(() => _selectedTab = _allTab),
                  ),
                ),
                for (final category in iconCategories.keys)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: Text(tr(category)),
                      selected: activeTab == '$_categoryPrefix$category',
                      onSelected: (_) => setState(
                        () => _selectedTab = '$_categoryPrefix$category',
                      ),
                    ),
                  ),
                for (final pack in packs)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      avatar: Icon(
                        pack.isPersonal
                            ? Icons.star_outline
                            : Icons.folder_zip_outlined,
                        size: 16,
                      ),
                      label: Text('${pack.name} (${pack.iconCount})'),
                      selected: activeTab == '$_packPrefix${pack.id}',
                      onSelected: (_) => setState(
                        () => _selectedTab = '$_packPrefix${pack.id}',
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),

          // Results body
          if (searching)
            _buildSearchResults(context, matchingBuiltIn, matchingPackIcons)
          else if (activePack != null)
            _buildPackSection(context, activePack, matchingPackIcons)
          else if (activeCategory != null)
            _buildBuiltInWrap(context, matchingBuiltIn, includeClear: false)
          else
            _buildAllView(context, packs, packIcons),
        ],
      );
    });
  }

  Widget _buildSearchResults(
    BuildContext context,
    List<String> builtInMatches,
    List<IconPackIcon> packMatches,
  ) {
    final scheme = Theme.of(context).colorScheme;
    if (builtInMatches.isEmpty && packMatches.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Text(
          tr('Nenhum ícone encontrado para "{query}".', {
            'query': _query.trim(),
          }),
          style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (builtInMatches.isNotEmpty) ...[
          Text(
            tr('Ícones embutidos ({n})', {'n': builtInMatches.length}),
            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: 4),
          _buildBuiltInWrap(context, builtInMatches, includeClear: false),
        ],
        if (packMatches.isNotEmpty) ...[
          if (builtInMatches.isNotEmpty) const SizedBox(height: 10),
          Text(
            tr('Pacotes instalados ({n})', {'n': packMatches.length}),
            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: widget.spacing,
            runSpacing: widget.spacing,
            children: packMatches
                .map(
                  (icon) => _PackIconTile(
                    icon: icon,
                    store: _store,
                    client: widget.client,
                    compact: widget.compact,
                    onTap: () => _selectPackIcon(icon),
                  ),
                )
                .toList(),
          ),
        ],
      ],
    );
  }

  Widget _buildPackSection(
    BuildContext context,
    IconPackSummary pack,
    List<IconPackIcon> icons,
  ) {
    final scheme = Theme.of(context).colorScheme;
    if (icons.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Text(
          tr('Este pacote ainda não possui ícones.'),
          style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
        ),
      );
    }
    return Wrap(
      spacing: widget.spacing,
      runSpacing: widget.spacing,
      children: icons
          .map(
            (icon) => _PackIconTile(
              icon: icon,
              store: _store,
              client: widget.client,
              compact: widget.compact,
              onTap: () => _selectPackIcon(icon),
            ),
          )
          .toList(),
    );
  }

  Widget _buildAllView(
    BuildContext context,
    List<IconPackSummary> packs,
    List<IconPackIcon> packIcons,
  ) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: widget.spacing,
          runSpacing: widget.spacing,
          children: [_builtInOption(context, null)],
        ),
        for (final pack in packs) ...[
          if (packIcons.any((i) => i.packId == pack.id)) ...[
            const SizedBox(height: 8),
            Text(
              pack.name,
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 4),
            Wrap(
              spacing: widget.spacing,
              runSpacing: widget.spacing,
              children: packIcons
                  .where((i) => i.packId == pack.id)
                  .map(
                    (icon) => _PackIconTile(
                      icon: icon,
                      store: _store,
                      client: widget.client,
                      compact: widget.compact,
                      onTap: () => _selectPackIcon(icon),
                    ),
                  )
                  .toList(),
            ),
          ],
        ],
        for (final entry in iconCategories.entries) ...[
          const SizedBox(height: 8),
          Text(
            tr(entry.key),
            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: 4),
          _buildBuiltInWrap(context, entry.value, includeClear: false),
        ],
      ],
    );
  }

  Widget _buildBuiltInWrap(
    BuildContext context,
    List<String> keys, {
    required bool includeClear,
  }) {
    return Wrap(
      spacing: widget.spacing,
      runSpacing: widget.spacing,
      children: [
        if (includeClear) _builtInOption(context, null),
        ...keys.map((k) => _builtInOption(context, k)),
      ],
    );
  }

  Widget _builtInOption(BuildContext context, String? name) {
    final scheme = Theme.of(context).colorScheme;
    final isSelected =
        widget.selectedBuiltIn == name &&
        (name != null || widget.selectedBase64 == null);
    final label = name == null
        ? tr('Sem ícone')
        : tr('Ícone {name}', {'name': buttonIconLabel(name)});
    final tileSize = widget.compact ? 38.0 : 40.0;
    return AccessibleSurface(
      onTap: () => widget.onSelectBuiltIn(name),
      semanticLabel: label,
      tooltip: label,
      selected: isSelected,
      excludeSemantics: true,
      borderRadius: BorderRadius.circular(4),
      child: Container(
        width: tileSize,
        height: tileSize,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: isSelected
              ? scheme.primary.withValues(alpha: 0.3)
              : scheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(4),
          border: Border.all(
            color: isSelected ? scheme.primary : scheme.outlineVariant,
          ),
        ),
        child: name == null
            ? Icon(Icons.block, color: scheme.onSurfaceVariant)
            : Icon(buttonIconData(name), color: scheme.onSurface),
      ),
    );
  }
}

class _PackIconTile extends StatefulWidget {
  final IconPackIcon icon;
  final IconPackStore store;
  final CommandClient? client;
  final bool compact;
  final VoidCallback onTap;

  const _PackIconTile({
    required this.icon,
    required this.store,
    required this.client,
    required this.compact,
    required this.onTap,
  });

  @override
  State<_PackIconTile> createState() => _PackIconTileState();
}

class _PackIconTileState extends State<_PackIconTile> {
  Uint8List? _bytes;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant _PackIconTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.icon.cacheKey != widget.icon.cacheKey) {
      _load();
    }
  }

  void _load() {
    final cached = widget.store.cachedBytes(widget.icon);
    if (cached != null) {
      _bytes = cached;
      return;
    }
    _bytes = null;
    unawaited(
      widget.store.loadIconBytes(widget.icon, client: widget.client).then((
        data,
      ) {
        if (mounted && data != null) {
          setState(() => _bytes = data);
        }
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tileSize = widget.compact ? 38.0 : 40.0;
    final label = tr('Ícone {name}', {'name': widget.icon.name});

    Widget content;
    final bytes = _bytes;
    if (bytes == null) {
      content = Icon(
        Icons.image_outlined,
        size: 18,
        color: scheme.onSurfaceVariant,
      );
    } else if (buttonImageKind(bytes) == ButtonImageKind.svg) {
      content = SvgPicture.memory(
        bytes,
        width: tileSize - 10,
        height: tileSize - 10,
        fit: BoxFit.contain,
      );
    } else {
      content = AccessibleImage.memory(
        bytes,
        decorative: true,
        width: tileSize - 10,
        height: tileSize - 10,
        fit: BoxFit.contain,
        gaplessPlayback: true,
        errorBuilder: (_, __, ___) => Icon(
          Icons.broken_image_outlined,
          size: 18,
          color: scheme.onSurfaceVariant,
        ),
      );
    }

    return AccessibleSurface(
      onTap: widget.onTap,
      semanticLabel: label,
      tooltip: '${widget.icon.name} · ${widget.icon.packName}',
      excludeSemantics: true,
      borderRadius: BorderRadius.circular(4),
      child: Container(
        width: tileSize,
        height: tileSize,
        alignment: Alignment.center,
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: scheme.outlineVariant),
        ),
        child: content,
      ),
    );
  }
}
