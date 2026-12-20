import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';
import 'package:command/core/core.dart';
import '../home/friendly_pc_error.dart';

class RemoteFileManagerPage extends StatefulWidget {
  final CommandClient client;
  final String initialRootId;
  final String? deviceId;
  final String? targetPcName;

  const RemoteFileManagerPage({
    super.key,
    required this.client,
    this.initialRootId = 'outbound',
    this.deviceId,
    this.targetPcName,
  });

  @override
  State<RemoteFileManagerPage> createState() => _RemoteFileManagerPageState();
}

class _RemoteFileManagerPageState extends State<RemoteFileManagerPage> {
  late String _rootId;
  String _currentPath = '';
  List<DirectoryBrowseItem> _items = [];
  bool _isLoading = false;
  String? _errorMessage;
  final Set<String> _downloadingPaths = {};
  final Map<String, Uint8List> _downloadedFiles = {};

  @override
  void initState() {
    super.initState();
    _rootId = widget.initialRootId;
    _fetchDirectory();
  }

  Future<void> _fetchDirectory() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final result = await widget.client.browseDirectory(
        _rootId,
        subPath: _currentPath.isEmpty ? null : _currentPath,
        deviceId: widget.deviceId,
      );

      if (mounted) {
        setState(() {
          _items = result.items;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = tr('Falha ao listar pasta: {e}', {'e': friendlyPcError(e)});
          _isLoading = false;
        });
      }
    }
  }

  void _navigateToSubfolder(String relativePath) {
    setState(() {
      _currentPath = relativePath;
    });
    _fetchDirectory();
  }

  void _navigateUp() {
    if (_currentPath.isEmpty) return;
    final parts = _currentPath.split('/');
    if (parts.length <= 1) {
      setState(() => _currentPath = '');
    } else {
      parts.removeLast();
      setState(() => _currentPath = parts.join('/'));
    }
    _fetchDirectory();
  }

  void _navigateToCrumbIndex(int index) {
    if (index < 0) {
      setState(() => _currentPath = '');
    } else {
      final parts = _currentPath.split('/');
      setState(() => _currentPath = parts.take(index + 1).join('/'));
    }
    _fetchDirectory();
  }

  Future<void> _downloadFile(DirectoryBrowseItem item) async {
    if (_downloadingPaths.contains(item.relativePath)) return;

    setState(() {
      _downloadingPaths.add(item.relativePath);
    });

    try {
      final downloadData = await widget.client.downloadNestedFile(
        item.relativePath,
        deviceId: widget.deviceId,
      );

      // Validação de integridade SHA-256 no cliente
      final clientSha = sha256.convert(downloadData.bytes).toString().toLowerCase();
      if (downloadData.checksumSha256.isNotEmpty &&
          clientSha != downloadData.checksumSha256.toLowerCase()) {
        throw Exception(tr('Inconsistência de integridade SHA-256 no arquivo baixado.'));
      }

      if (mounted) {
        setState(() {
          _downloadedFiles[item.relativePath] = downloadData.bytes;
          _downloadingPaths.remove(item.relativePath);
        });

        final status = StatusTheme.of(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              tr('{name} baixado com sucesso!', {'name': item.name}),
              style: TextStyle(color: bestForegroundColor(status.success)),
            ),
            backgroundColor: status.success,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _downloadingPaths.remove(item.relativePath);
        });
        final status = StatusTheme.of(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              tr('Erro no download: {error}', {'error': friendlyPcError(e)}),
              style: TextStyle(color: bestForegroundColor(status.error)),
            ),
            backgroundColor: status.error,
          ),
        );
      }
    }
  }

  Future<void> _shareFile(DirectoryBrowseItem item) async {
    final bytes = _downloadedFiles[item.relativePath];
    if (bytes == null) return;

    await SharePlus.instance.share(ShareParams(
      files: [
        XFile.fromData(
          bytes,
          name: item.name,
        ),
      ],
      fileNameOverrides: [item.name],
      subject: tr('Arquivo baixado do PC: {name}', {'name': item.name}),
    ));
  }

  IconData _getFileIcon(String ext) {
    return switch (ext.toLowerCase()) {
      '.pdf' => Icons.picture_as_pdf,
      '.csv' || '.xlsx' => Icons.table_chart_outlined,
      '.png' || '.jpg' || '.jpeg' || '.webp' => Icons.image_outlined,
      '.txt' || '.md' || '.json' => Icons.description_outlined,
      '.mp3' || '.wav' => Icons.audio_file_outlined,
      '.mp4' => Icons.video_file_outlined,
      _ => Icons.insert_drive_file_outlined,
    };
  }

  Color _getFileColor(String ext, StatusTheme status, ColorScheme scheme) {
    return switch (ext.toLowerCase()) {
      '.pdf' => status.error,
      '.csv' || '.xlsx' => status.success,
      '.png' || '.jpg' || '.jpeg' || '.webp' => status.info,
      '.txt' || '.md' || '.json' => status.accent,
      '.mp3' || '.wav' => status.warning,
      '.mp4' => status.accent,
      _ => scheme.onSurfaceVariant,
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final status = StatusTheme.of(context);
    final crumbs = _currentPath.isEmpty ? <String>[] : _currentPath.split('/');
    final location = '$_rootId${_currentPath.isNotEmpty ? '/$_currentPath' : ''}';

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              tr('Gerenciador de Arquivos'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            Text(
              widget.targetPcName == null
                  ? location
                  : '${widget.targetPcName} · $location',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: status.mutedText),
            ),
          ],
        ),
        actions: [
          PopupMenuButton<String>(
            tooltip: tr('Alterar Raiz'),
            icon: const Icon(Icons.folder_shared_outlined),
            onSelected: (newRoot) {
              if (_rootId == newRoot) return;
              setState(() {
                _rootId = newRoot;
                _currentPath = '';
              });
              _fetchDirectory();
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'outbound',
                child: Text(tr('Pastas de Saída (outbound)')),
              ),
              PopupMenuItem(
                value: 'inbound',
                child: Text(tr('Pastas de Entrada (inbound)')),
              ),
            ],
          ),
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: tr('Atualizar'),
            onPressed: _fetchDirectory,
          ),
        ],
      ),
      body: Column(
        children: [
          // Barra de Breadcrumbs
          Container(
            width: double.infinity,
            alignment: Alignment.centerLeft,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.2),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                if (_currentPath.isNotEmpty)
                  IconButton(
                    icon: const Icon(Icons.arrow_upward, size: 20),
                    tooltip: tr('Subir Nível'),
                    onPressed: _navigateUp,
                  ),
                Expanded(
                  child: Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    runSpacing: 4,
                    children: [
                      AccessibleSurface(
                        key: const ValueKey('breadcrumb_root'),
                        minWidth: 24,
                        minHeight: 32,
                        borderRadius: BorderRadius.circular(6),
                        semanticLabel: '${tr('Pasta')}: $_rootId',
                        excludeSemantics: true,
                        onTap: () => _navigateToCrumbIndex(-1),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 4,
                          ),
                          child: Text(
                            _rootId,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: status.accent,
                              fontWeight: FontWeight.bold,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ),
                      for (int i = 0; i < crumbs.length; i++) ...[
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 2),
                          child: Text('/', style: TextStyle(color: status.mutedText)),
                        ),
                        AccessibleSurface(
                          key: ValueKey('breadcrumb_crumb_$i'),
                          minWidth: 24,
                          minHeight: 32,
                          borderRadius: BorderRadius.circular(6),
                          semanticLabel: '${tr('Pasta')}: ${crumbs[i]}',
                          excludeSemantics: true,
                          onTap: () => _navigateToCrumbIndex(i),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 4,
                            ),
                            child: Text(
                              crumbs[i],
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: i == crumbs.length - 1
                                    ? scheme.onSurface
                                    : status.accent,
                                fontWeight: i == crumbs.length - 1
                                    ? FontWeight.bold
                                    : FontWeight.normal,
                                fontSize: 13,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),

          // Área de Conteúdo
          Expanded(
            child: _isLoading
                ? Center(child: CircularProgressIndicator(color: status.accent))
                : _errorMessage != null
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(Icons.error_outline, size: 48, color: status.error),
                              const SizedBox(height: 12),
                              Text(
                                _errorMessage!,
                                textAlign: TextAlign.center,
                                style: TextStyle(color: status.error),
                              ),
                              const SizedBox(height: 16),
                              ElevatedButton(
                                onPressed: _fetchDirectory,
                                child: Text(tr('Tentar Novamente')),
                              ),
                            ],
                          ),
                        ),
                      )
                    : _items.isEmpty
                        ? Center(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(Icons.folder_open, size: 48, color: status.mutedText),
                                const SizedBox(height: 12),
                                Text(
                                  tr('Esta pasta está vazia'),
                                  style: TextStyle(color: status.mutedText),
                                ),
                              ],
                            ),
                          )
                        : ListView.separated(
                            itemCount: _items.length,
                            separatorBuilder: (_, __) => const Divider(height: 1, indent: 64),
                            itemBuilder: (context, index) {
                              final item = _items[index];
                              final isDownloaded = _downloadedFiles.containsKey(item.relativePath);
                              final isDownloading = _downloadingPaths.contains(item.relativePath);

                              if (item.isDirectory) {
                                final folderFg = StatusTheme.onTintedSurface(
                                  status.accent,
                                  scheme.surface,
                                  tintAlpha: 0.15,
                                  minRatio: kWcagMinNonTextContrast,
                                );
                                return ListTile(
                                  leading: CircleAvatar(
                                    backgroundColor: status.accent.withValues(alpha: 0.15),
                                    child: Icon(Icons.folder, color: folderFg),
                                  ),
                                  title: Text(
                                    item.name,
                                    style: const TextStyle(fontWeight: FontWeight.bold),
                                  ),
                                  subtitle: Text(
                                    tr('Pasta de arquivos'),
                                    style: TextStyle(fontSize: 12, color: status.mutedText),
                                  ),
                                  trailing: Icon(Icons.chevron_right, color: status.mutedText),
                                  onTap: () => _navigateToSubfolder(item.relativePath),
                                );
                              }

                              final iconData = _getFileIcon(item.extension);
                              final iconColor = _getFileColor(item.extension, status, scheme);
                              final iconFg = StatusTheme.onTintedSurface(
                                iconColor,
                                scheme.surface,
                                tintAlpha: 0.15,
                                minRatio: kWcagMinNonTextContrast,
                              );

                              return ListTile(
                                leading: CircleAvatar(
                                  backgroundColor: iconColor.withValues(alpha: 0.15),
                                  child: Icon(iconData, color: iconFg),
                                ),
                                title: Text(
                                  item.name,
                                  style: const TextStyle(fontWeight: FontWeight.w500),
                                ),
                                subtitle: Text(
                                  '${item.formattedSize} · ${item.modifiedAtUtc.toLocal().toString().substring(0, 16)}',
                                  style: TextStyle(fontSize: 12, color: status.mutedText),
                                ),
                                trailing: _rootId == 'outbound'
                                    ? Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          if (isDownloading)
                                            SizedBox(
                                              width: 24,
                                              height: 24,
                                              child: CircularProgressIndicator(
                                                strokeWidth: 2,
                                                color: status.accent,
                                              ),
                                            )
                                          else if (isDownloaded) ...[
                                            IconButton(
                                              icon: Icon(Icons.share_outlined, color: status.accent),
                                              tooltip: tr('Compartilhar'),
                                              onPressed: () => _shareFile(item),
                                            ),
                                            Icon(Icons.check_circle, color: status.success, size: 20),
                                          ] else
                                            IconButton(
                                              icon: const Icon(Icons.download_outlined),
                                              tooltip: tr('Baixar'),
                                              onPressed: () => _downloadFile(item),
                                            ),
                                        ],
                                      )
                                    : null,
                              );
                            },
                          ),
          ),
        ],
      ),
    );
  }
}
