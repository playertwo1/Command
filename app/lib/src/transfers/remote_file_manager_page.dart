import 'dart:async';
import 'dart:typed_data';

import 'package:command/core/core.dart';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';
import 'remote_file_manager_controller.dart';
import 'remote_file_manager_dialogs.dart';
import 'remote_file_manager_widgets.dart';

class RemoteFileManagerPage extends StatefulWidget {
  final CommandClient client;
  final String initialRootId;
  final String? deviceId;
  final String? targetPcName;
  final Future<String?> Function(String fileName, Uint8List bytes)? saveFile;
  final Future<List<PlatformFile>> Function()? pickFiles;

  const RemoteFileManagerPage({
    super.key,
    required this.client,
    this.initialRootId = 'outbound',
    this.deviceId,
    this.targetPcName,
    this.saveFile,
    this.pickFiles,
  });

  @override
  State<RemoteFileManagerPage> createState() => _RemoteFileManagerPageState();
}

class _RemoteFileManagerPageState extends State<RemoteFileManagerPage> {
  late final RemoteFileManagerController _controller;
  late final TextEditingController _searchController;

  @override
  void initState() {
    super.initState();
    _searchController = TextEditingController();
    _controller = RemoteFileManagerController(
      client: widget.client,
      initialRootId: widget.initialRootId,
      deviceId: widget.deviceId,
      saveFile: widget.saveFile,
      pickFiles: widget.pickFiles,
    );
    _controller.addListener(_syncSearchController);
    unawaited(_controller.initialize());
  }

  void _syncSearchController() {
    if (_searchController.text != _controller.searchQuery) {
      _searchController.value = TextEditingValue(
        text: _controller.searchQuery,
        selection: TextSelection.collapsed(
          offset: _controller.searchQuery.length,
        ),
      );
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_syncSearchController);
    _searchController.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _showSnackBar(String message, Color background, Color foreground) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message, style: TextStyle(color: foreground)),
        backgroundColor: background,
      ),
    );
  }

  Future<void> _downloadFile(DirectoryBrowseItem item) async {
    final outcome = await _controller.downloadFile(item);
    if (!mounted || outcome == null || outcome.cancelled) return;
    final colors = CommandColors.of(context);
    if (outcome.succeeded) {
      _showSnackBar(
        tr('{name} baixado com sucesso!', {'name': outcome.fileName}),
        colors.success,
        colors.onSuccess,
      );
    } else if (outcome.errorMessage != null) {
      _showSnackBar(
        tr('Erro no download: {error}', {'error': outcome.errorMessage!}),
        colors.danger,
        colors.onDanger,
      );
    }
  }

  Future<void> _shareFile(DirectoryBrowseItem item) async {
    final savedPath = _controller.savedFilePaths[_controller.fileKey(item)];
    if (savedPath == null) return;

    try {
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(savedPath, name: item.name)],
          fileNameOverrides: [item.name],
          subject: tr('Arquivo baixado do PC: {name}', {'name': item.name}),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      final colors = CommandColors.of(context);
      _showSnackBar(
        tr('Não foi possível compartilhar o arquivo.'),
        colors.danger,
        colors.onDanger,
      );
    }
  }

  Future<void> _uploadFiles() async {
    final outcome = await _controller.uploadFiles();
    if (!mounted || outcome == null) return;
    final colors = CommandColors.of(context);

    if (outcome.errorMessage != null && !outcome.cancelled) {
      _showSnackBar(
        tr('Erro no envio: {error}', {'error': outcome.errorMessage!}),
        colors.danger,
        colors.onDanger,
      );
      return;
    }

    if (outcome.unreadableCount > 0) {
      _showSnackBar(
        tr('{count} arquivo(s) não puderam ser lidos.', {
          'count': '${outcome.unreadableCount}',
        }),
        colors.warning,
        colors.onWarning,
      );
    }
    if (outcome.uploadedCount > 0 && !outcome.cancelled) {
      final message = outcome.uploadedCount == 1
          ? tr('{name} enviado com sucesso!', {
              'name': outcome.lastUploadedName ?? '',
            })
          : tr('{count} arquivos enviados com sucesso!', {
              'count': '${outcome.uploadedCount}',
            });
      _showSnackBar(message, colors.success, colors.onSuccess);
    }
  }

  Future<void> _promptCreateFolder() async {
    if (!_controller.canUpload || _controller.isCreatingFolder) return;
    final createdName = await showCreateFolderDialog(context);
    if (createdName == null || !mounted || _controller.isCreatingFolder) return;

    final outcome = await _controller.createFolder(createdName);
    if (!mounted) return;
    final colors = CommandColors.of(context);
    if (outcome.success && outcome.message != null) {
      _showSnackBar(outcome.message!, colors.success, colors.onSuccess);
    } else if (outcome.errorMessage != null) {
      _showSnackBar(outcome.errorMessage!, colors.danger, colors.onDanger);
    }
  }

  Future<void> _promptRenameItem(DirectoryBrowseItem item) async {
    final key = _controller.fileKey(item);
    if (!_controller.canUpload || _controller.isItemBusy(key)) return;
    final newName = await showRenameItemDialog(context, item.name);
    if (newName == null || !mounted || _controller.isItemBusy(key)) return;

    final outcome = await _controller.renameItem(item, newName);
    if (!mounted) return;
    final colors = CommandColors.of(context);
    if (outcome.success && outcome.message != null) {
      _showSnackBar(outcome.message!, colors.success, colors.onSuccess);
    } else if (outcome.errorMessage != null) {
      _showSnackBar(outcome.errorMessage!, colors.danger, colors.onDanger);
    }
  }

  Future<void> _confirmDeleteItem(DirectoryBrowseItem item) async {
    final key = _controller.fileKey(item);
    if (!_controller.canUpload || _controller.isItemBusy(key)) return;
    final confirmed = await showDeleteItemDialog(context, item.name);
    if (!confirmed || !mounted || _controller.isItemBusy(key)) return;

    final outcome = await _controller.deleteItem(item);
    if (!mounted) return;
    final colors = CommandColors.of(context);
    if (outcome.success && outcome.message != null) {
      _showSnackBar(outcome.message!, colors.success, colors.onSuccess);
    } else if (outcome.errorMessage != null) {
      _showSnackBar(outcome.errorMessage!, colors.danger, colors.onDanger);
    }
  }

  Future<void> _downloadArchivePaths(
    List<String> relativePaths, {
    String? fallbackFileName,
  }) async {
    final outcome = await _controller.downloadArchive(
      relativePaths,
      suggestedFileName: fallbackFileName,
    );
    if (!mounted) return;
    final colors = CommandColors.of(context);
    if (outcome.succeeded) {
      _showSnackBar(
        tr('ZIP salvo: {name}', {'name': outcome.fileName}),
        colors.success,
        colors.onSuccess,
      );
    } else if (outcome.errorMessage != null) {
      _showSnackBar(outcome.errorMessage!, colors.danger, colors.onDanger);
    }
  }

  Future<void> _openFileOnPc(DirectoryBrowseItem item) async {
    final outcome = await _controller.openFileOnPc(item);
    if (!mounted) return;
    final colors = CommandColors.of(context);
    if (outcome.success && outcome.message != null) {
      _showSnackBar(outcome.message!, colors.success, colors.onSuccess);
    } else if (outcome.errorMessage != null) {
      _showSnackBar(outcome.errorMessage!, colors.danger, colors.onDanger);
    }
  }

  Future<void> _pasteClipboard({String conflictPolicy = 'fail'}) async {
    final outcome = await _controller.pasteHere(conflictPolicy: conflictPolicy);
    if (!mounted) return;
    if (outcome.hasConflicts && conflictPolicy == 'fail') {
      final choice = await showDialog<String>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(tr('Itens já existem no destino')),
          content: Text(
            tr('Alguns itens já existem nesta pasta. Como deseja prosseguir?'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(tr('Cancelar')),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop('keepBoth'),
              child: Text(tr('Manter ambos')),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop('replace'),
              child: Text(tr('Substituir')),
            ),
          ],
        ),
      );
      if (choice != null && mounted) {
        await _pasteClipboard(conflictPolicy: choice);
      }
      return;
    }

    final colors = CommandColors.of(context);
    if (outcome.success && outcome.message != null) {
      _showSnackBar(outcome.message!, colors.success, colors.onSuccess);
    } else if (outcome.errorMessage != null) {
      _showSnackBar(outcome.errorMessage!, colors.danger, colors.onDanger);
    }
  }

  Future<void> _retryFailedDeletes() async {
    final outcome = await _controller.retryFailedDeletes();
    if (!mounted) return;
    final colors = CommandColors.of(context);
    if (outcome.success && outcome.message != null) {
      _showSnackBar(outcome.message!, colors.success, colors.onSuccess);
    } else if (outcome.errorMessage != null) {
      _showSnackBar(outcome.errorMessage!, colors.danger, colors.onDanger);
    }
  }

  Future<void> _confirmDeleteSelected() async {
    if (!_controller.canUpload || _controller.selectedPaths.isEmpty) return;
    final count = _controller.selectedPaths.length;
    final confirmed = await showDeleteItemDialog(
      context,
      tr('{count} item(ns) selecionado(s)', {'count': '$count'}),
    );
    if (!confirmed || !mounted) return;

    final outcome = await _controller.deleteSelected();
    if (!mounted) return;
    final colors = CommandColors.of(context);
    if (outcome.success && outcome.message != null) {
      _showSnackBar(outcome.message!, colors.success, colors.onSuccess);
    } else if (outcome.errorMessage != null) {
      _showSnackBar(outcome.errorMessage!, colors.danger, colors.onDanger);
    }
  }

  bool _isRootSelected(String rootId) {
    if (_controller.rootId == rootId) return true;
    final lower = rootId.toLowerCase();
    return (lower == 'outbound' || lower == 'inbound') &&
        _controller.rootId.toLowerCase() == lower;
  }

  PopupMenuItem<String> _buildRootMenuItem({
    required String value,
    required String label,
    required IconData inactiveIcon,
    required ColorScheme scheme,
  }) {
    final isSelected = _isRootSelected(value);
    return PopupMenuItem<String>(
      value: value,
      child: Semantics(
        selected: isSelected,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          decoration: isSelected
              ? BoxDecoration(
                  color: scheme.primary.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(8),
                )
              : null,
          child: Row(
            children: [
              Icon(
                isSelected ? Icons.check : inactiveIcon,
                key: isSelected ? ValueKey('active_root_check_$value') : null,
                size: 18,
                color: isSelected ? scheme.primary : scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: isSelected ? FontWeight.w600 : FontWeight.w400,
                    color: isSelected
                        ? scheme.onSurface
                        : scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildRootSwitcherButton(ColorScheme scheme) {
    return PopupMenuButton<String>(
      key: const ValueKey('root_switcher_button'),
      tooltip: tr('Alterar Raiz'),
      icon: const Icon(Icons.folder_shared_outlined),
      onSelected: (newRoot) {
        if (_isRootSelected(newRoot)) return;
        unawaited(_controller.selectRoot(newRoot));
      },
      itemBuilder: (_) => [
        _buildRootMenuItem(
          value: 'outbound',
          label: tr('Pasta de saída'),
          inactiveIcon: Icons.folder_outlined,
          scheme: scheme,
        ),
        _buildRootMenuItem(
          value: 'inbound',
          label: tr('Pasta de entrada'),
          inactiveIcon: Icons.folder_outlined,
          scheme: scheme,
        ),
        if (_controller.destinations.isNotEmpty) const PopupMenuDivider(),
        for (final destination in _controller.destinations)
          _buildRootMenuItem(
            value: destination.id,
            label: destination.name,
            inactiveIcon: destinationIconFor(destination.icon),
            scheme: scheme,
          ),
      ],
    );
  }

  Widget _buildCompactOverflowMenu() {
    return PopupMenuButton<String>(
      key: const ValueKey('file_manager_more_actions'),
      tooltip: tr('Mais ações'),
      icon: const Icon(Icons.more_vert),
      onSelected: (choice) {
        switch (choice) {
          case 'upload':
            if (!_controller.isUploading && !_controller.isPickingFiles) {
              unawaited(_uploadFiles());
            }
            break;
          case 'create_folder':
            if (!_controller.isCreatingFolder) {
              unawaited(_promptCreateFolder());
            }
            break;
          case 'refresh':
            unawaited(_controller.fetchDirectory());
            break;
        }
      },
      itemBuilder: (_) => [
        if (_controller.canUpload) ...[
          PopupMenuItem<String>(
            value: 'upload',
            enabled: !(_controller.isUploading || _controller.isPickingFiles),
            child: ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.upload_file_outlined),
              title: Text(tr('Enviar arquivos')),
            ),
          ),
          PopupMenuItem<String>(
            value: 'create_folder',
            enabled: !_controller.isCreatingFolder,
            child: ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: _controller.isCreatingFolder
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: AccessibleProgressIndicator.decorative(
                        strokeWidth: 2,
                      ),
                    )
                  : const Icon(Icons.create_new_folder_outlined),
              title: Text(tr('Nova pasta')),
            ),
          ),
        ],
        PopupMenuItem<String>(
          value: 'refresh',
          child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.refresh),
            title: Text(tr('Atualizar')),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final colors = CommandColors.of(context);
    final isCompact = MediaQuery.sizeOf(context).width < 600;

    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        final crumbs = _controller.currentPath.isEmpty
            ? <String>[]
            : _controller.currentPath.split('/');
        final rootLabel = _controller.rootLabel;
        final location =
            '$rootLabel${_controller.currentPath.isNotEmpty ? '/${_controller.currentPath}' : ''}';

        return Scaffold(
          appBar: _controller.isSelectionMode
              ? AppBar(
                  key: const ValueKey('file_manager_selection_bar'),
                  leading: IconButton(
                    icon: const Icon(Icons.close),
                    tooltip: tr('Limpar seleção'),
                    onPressed: _controller.isBatchBusy
                        ? null
                        : _controller.clearSelection,
                  ),
                  title: Text(
                    tr('{count} selecionado(s)', {
                      'count': '${_controller.selectionCount}',
                    }),
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  actions: [
                    IconButton(
                      key: const ValueKey('batch_select_all_button'),
                      icon: const Icon(Icons.select_all),
                      tooltip: tr('Selecionar tudo'),
                      onPressed: _controller.isBatchBusy
                          ? null
                          : _controller.selectAll,
                    ),
                    IconButton(
                      key: const ValueKey('batch_copy_button'),
                      icon: const Icon(Icons.content_copy_outlined),
                      tooltip: tr('Copiar selecionados'),
                      onPressed: _controller.isBatchBusy
                          ? null
                          : () => _controller.copyItems(
                              _controller.selectedPaths.toList(),
                            ),
                    ),
                    if (_controller.canUpload)
                      IconButton(
                        key: const ValueKey('batch_cut_button'),
                        icon: const Icon(Icons.content_cut_outlined),
                        tooltip: tr('Recortar selecionados'),
                        onPressed: _controller.isBatchBusy
                            ? null
                            : () => _controller.cutItems(
                                _controller.selectedPaths.toList(),
                              ),
                      ),
                    IconButton(
                      key: const ValueKey('batch_download_zip_button'),
                      icon: const Icon(Icons.folder_zip_outlined),
                      tooltip: tr('Baixar ZIP'),
                      onPressed: _controller.isBatchBusy
                          ? null
                          : () => unawaited(
                              _downloadArchivePaths(
                                _controller.selectedPaths.toList(),
                              ),
                            ),
                    ),
                    if (_controller.canUpload)
                      IconButton(
                        key: const ValueKey('batch_delete_button'),
                        icon: Icon(Icons.delete_outline, color: colors.danger),
                        tooltip: tr('Excluir selecionados'),
                        onPressed: _controller.isBatchBusy
                            ? null
                            : _confirmDeleteSelected,
                      ),
                  ],
                )
              : AppBar(
                  titleSpacing: isCompact ? 8 : null,
                  title: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        tr('Gerenciador de Arquivos'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text(
                        widget.targetPcName == null
                            ? location
                            : '${widget.targetPcName} · $location',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: colors.muted),
                      ),
                    ],
                  ),
                  actions: isCompact
                      ? [
                          _buildRootSwitcherButton(scheme),
                          _buildCompactOverflowMenu(),
                        ]
                      : [
                          if (_controller.canUpload) ...[
                            IconButton(
                              key: const ValueKey('create_folder_button'),
                              icon: _controller.isCreatingFolder
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child:
                                          AccessibleProgressIndicator.decorative(
                                            strokeWidth: 2,
                                          ),
                                    )
                                  : const Icon(
                                      Icons.create_new_folder_outlined,
                                    ),
                              tooltip: tr('Nova pasta'),
                              onPressed: _controller.isCreatingFolder
                                  ? null
                                  : _promptCreateFolder,
                            ),
                            IconButton(
                              key: const ValueKey('upload_files_button'),
                              icon: const Icon(Icons.upload_file_outlined),
                              tooltip: tr('Enviar arquivos'),
                              onPressed:
                                  (_controller.isUploading ||
                                      _controller.isPickingFiles)
                                  ? null
                                  : _uploadFiles,
                            ),
                          ],
                          _buildRootSwitcherButton(scheme),
                          IconButton(
                            icon: const Icon(Icons.refresh),
                            tooltip: tr('Atualizar'),
                            onPressed: _controller.fetchDirectory,
                          ),
                        ],
                ),
          body: Column(
            children: [
              RemoteFileBreadcrumbsBar(
                rootLabel: rootLabel,
                crumbs: crumbs,
                onNavigateUp: () => unawaited(_controller.navigateUp()),
                onNavigateToCrumbIndex: (i) =>
                    unawaited(_controller.navigateToCrumbIndex(i)),
              ),
              RemoteFileSearchSortBar(
                searchController: _searchController,
                searchQuery: _controller.searchQuery,
                onSearchChanged: _controller.setSearchQuery,
                onClearSearch: _controller.clearSearch,
                sortField: _controller.sortField,
                sortAscending: _controller.sortAscending,
                onSelectSortField: _controller.selectSortField,
              ),
              if (_controller.isUploading)
                RemoteFileUploadBanner(
                  uploadingFileName: _controller.uploadingFileName,
                  progress: _controller.uploadProgress,
                  phase: _controller.uploadPhase,
                  onCancel: _controller.cancelUpload,
                ),
              if (_controller.isBatchBusy &&
                  _controller.activeBatchOperation != null)
                RemoteFileBatchBanner(
                  operation: _controller.activeBatchOperation!,
                  itemCount: _controller.selectionCount > 0
                      ? _controller.selectionCount
                      : _controller.clipboardPaths.length,
                ),
              if (_controller.hasClipboardItems)
                RemoteFileClipboardBanner(
                  mode: _controller.clipboardMode!,
                  itemCount: _controller.clipboardPaths.length,
                  canPaste: _controller.canPasteHere,
                  onPaste: () => unawaited(_pasteClipboard()),
                  onClear: _controller.clearClipboard,
                ),
              if (_controller.hasPendingDeleteRetry)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                  child: StatusBanner(
                    key: const ValueKey('remote_file_delete_retry_banner'),
                    tone: StatusBannerTone.warning,
                    icon: Icons.warning_amber_rounded,
                    liveRegion: true,
                    announcement:
                        _controller.lastDeleteFailureSummary ??
                        tr('Alguns itens não puderam ser excluídos.'),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        TextButton(
                          key: const ValueKey(
                            'remote_file_delete_retry_button',
                          ),
                          onPressed: _controller.isBatchBusy
                              ? null
                              : () => unawaited(_retryFailedDeletes()),
                          child: Text(
                            tr('Tentar novamente ({count})', {
                              'count':
                                  '${_controller.lastDeleteFailedPaths.length}',
                            }),
                          ),
                        ),
                        IconButton(
                          key: const ValueKey(
                            'remote_file_delete_retry_dismiss',
                          ),
                          icon: const Icon(Icons.close, size: 18),
                          tooltip: tr('Fechar'),
                          onPressed: _controller.dismissDeleteRetry,
                        ),
                      ],
                    ),
                    child: Text(
                      _controller.lastDeleteFailureSummary ??
                          tr('Alguns itens não puderam ser excluídos.'),
                    ),
                  ),
                ),
              Expanded(child: _buildBodyContent()),
            ],
          ),
        );
      },
    );
  }

  Widget _buildBodyContent() {
    if (_controller.isLoading) {
      return Center(
        child: SingleChildScrollView(
          child: SectionStateView(
            kind: SectionStateKind.loading,
            title: tr('Carregando arquivos...'),
          ),
        ),
      );
    }
    if (_controller.errorMessage != null) {
      return Center(
        child: SingleChildScrollView(
          child: SectionStateView(
            kind: SectionStateKind.error,
            title: _controller.errorMessage!,
            actionLabel: tr('Tentar Novamente'),
            onAction: _controller.fetchDirectory,
          ),
        ),
      );
    }
    if (_controller.items.isEmpty) {
      return Center(
        child: SingleChildScrollView(
          child: SectionStateView(
            kind: SectionStateKind.empty,
            icon: Icons.folder_open,
            title: tr('Esta pasta está vazia'),
          ),
        ),
      );
    }
    if (_controller.visibleItems.isEmpty) {
      return Center(
        child: SingleChildScrollView(
          child: SectionStateView(
            kind: SectionStateKind.empty,
            icon: Icons.search_off,
            title: tr('Nenhum arquivo encontrado'),
            actionLabel: tr('Limpar filtro'),
            actionIcon: Icons.clear,
            onAction: _controller.clearSearch,
          ),
        ),
      );
    }

    return ListView.separated(
      itemCount: _controller.visibleItems.length,
      separatorBuilder: (_, __) => const Divider(height: 1, indent: 64),
      itemBuilder: (context, index) {
        final item = _controller.visibleItems[index];
        final fileKey = _controller.fileKey(item);
        if (RemoteFileManagerController.supportsThumbnail(item)) {
          _controller.requestThumbnail(item);
        }
        return RemoteFileRowTile(
          item: item,
          canUpload: _controller.canUpload,
          isDownloaded: _controller.savedFilePaths.containsKey(fileKey),
          isDownloading: _controller.downloadingPaths.contains(fileKey),
          isBusy:
              _controller.isItemBusy(fileKey) ||
              _controller.isPathInActiveBatch(item.relativePath),
          isSelectionMode: _controller.isSelectionMode,
          isSelected: _controller.isSelected(item),
          isCutPending: _controller.isCutPending(item),
          thumbnailBytes: _controller.thumbnailFor(item),
          onToggleSelect: () => _controller.toggleSelection(item),
          onOpenOnPc: item.isDirectory
              ? null
              : () => unawaited(_openFileOnPc(item)),
          onCopy: () => _controller.copyItems([item.relativePath]),
          onCut: _controller.canUpload
              ? () => _controller.cutItems([item.relativePath])
              : null,
          onDownloadZip: item.isDirectory
              ? () => unawaited(
                  _downloadArchivePaths([
                    item.relativePath,
                  ], fallbackFileName: '${item.name}.zip'),
                )
              : null,
          downloadProgress: _controller.downloadProgress[fileKey],
          onOpenFolder: () =>
              unawaited(_controller.navigateToSubfolder(item.relativePath)),
          onDownload: () => unawaited(_downloadFile(item)),
          onCancelDownload: () => _controller.cancelDownload(fileKey),
          onShare: () => unawaited(_shareFile(item)),
          onRename: () => unawaited(_promptRenameItem(item)),
          onDelete: () => unawaited(_confirmDeleteItem(item)),
        );
      },
    );
  }
}
