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

  @override
  void initState() {
    super.initState();
    _controller = RemoteFileManagerController(
      client: widget.client,
      initialRootId: widget.initialRootId,
      deviceId: widget.deviceId,
      saveFile: widget.saveFile,
      pickFiles: widget.pickFiles,
    );
    unawaited(_controller.initialize());
  }

  @override
  void dispose() {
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
    if (!_controller.canUpload) return;
    final createdName = await showCreateFolderDialog(context);
    if (createdName == null || !mounted) return;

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
    if (!_controller.canUpload) return;
    final newName = await showRenameItemDialog(context, item.name);
    if (newName == null || !mounted) return;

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
    if (!_controller.canUpload) return;
    final confirmed = await showDeleteItemDialog(context, item.name);
    if (!confirmed || !mounted) return;

    final outcome = await _controller.deleteItem(item);
    if (!mounted) return;
    final colors = CommandColors.of(context);
    if (outcome.success && outcome.message != null) {
      _showSnackBar(outcome.message!, colors.success, colors.onSuccess);
    } else if (outcome.errorMessage != null) {
      _showSnackBar(outcome.errorMessage!, colors.danger, colors.onDanger);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = CommandColors.of(context);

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
          appBar: AppBar(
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
            actions: [
              if (_controller.canUpload) ...[
                IconButton(
                  key: const ValueKey('create_folder_button'),
                  icon: const Icon(Icons.create_new_folder_outlined),
                  tooltip: tr('Nova pasta'),
                  onPressed: _promptCreateFolder,
                ),
                IconButton(
                  icon: const Icon(Icons.upload_file_outlined),
                  tooltip: tr('Enviar arquivos'),
                  onPressed: _controller.isUploading ? null : _uploadFiles,
                ),
              ],
              PopupMenuButton<String>(
                tooltip: tr('Alterar Raiz'),
                icon: const Icon(Icons.folder_shared_outlined),
                onSelected: (newRoot) =>
                    unawaited(_controller.selectRoot(newRoot)),
                itemBuilder: (_) => [
                  PopupMenuItem<String>(
                    value: 'outbound',
                    child: Text(tr('Pasta de saída')),
                  ),
                  PopupMenuItem<String>(
                    value: 'inbound',
                    child: Text(tr('Pasta de entrada')),
                  ),
                  if (_controller.destinations.isNotEmpty)
                    const PopupMenuDivider(),
                  for (final destination in _controller.destinations)
                    PopupMenuItem<String>(
                      value: destination.id,
                      child: Row(
                        children: [
                          Icon(destinationIconFor(destination.icon), size: 18),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              destination.name,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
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
              if (_controller.isUploading)
                RemoteFileUploadBanner(
                  uploadingFileName: _controller.uploadingFileName,
                  progress: _controller.uploadProgress,
                  onCancel: _controller.cancelUpload,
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

    return ListView.separated(
      itemCount: _controller.items.length,
      separatorBuilder: (_, __) => const Divider(height: 1, indent: 64),
      itemBuilder: (context, index) {
        final item = _controller.items[index];
        final fileKey = _controller.fileKey(item);
        return RemoteFileRowTile(
          item: item,
          canUpload: _controller.canUpload,
          isDownloaded: _controller.savedFilePaths.containsKey(fileKey),
          isDownloading: _controller.downloadingPaths.contains(fileKey),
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
