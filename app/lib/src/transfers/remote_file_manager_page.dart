import 'dart:io';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart' show MissingPluginException;
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';
import 'package:command/core/core.dart';
import '../home/friendly_pc_error.dart';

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
  static const int _resumableThresholdBytes = 4 * 1024 * 1024;

  late String _rootId;
  String _currentPath = '';
  List<DirectoryBrowseItem> _items = [];
  List<DestinationFolder> _destinations = [];
  bool _isLoading = false;
  bool _isUploading = false;
  String? _errorMessage;
  final Set<String> _downloadingPaths = {};
  final Map<String, String> _savedFilePaths = {};

  @override
  void initState() {
    super.initState();
    _rootId = widget.initialRootId;
    _loadDestinations();
    _fetchDirectory();
  }

  bool get _canUpload => _rootId.toLowerCase() != 'outbound';

  String get _rootLabel {
    for (final d in _destinations) {
      if (d.id == _rootId) return d.name;
    }
    return _rootId;
  }

  String _fileKey(DirectoryBrowseItem item) => '$_rootId::${item.relativePath}';

  static IconData _destinationIconFor(String icon) => switch (icon) {
        'tv' => Icons.tv,
        'movie' => Icons.movie,
        'doc' => Icons.description,
        'music' => Icons.music_note,
        'image' => Icons.image,
        _ => Icons.folder_outlined,
      };

  Future<void> _loadDestinations() async {
    try {
      final list = await widget.client.listDestinations();
      if (!mounted) return;
      setState(() {
        _destinations = list;
      });
    } catch (_) {
      // PCs antigos sem /api/transfers/destinations mantêm apenas outbound/inbound.
    }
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

  String _writeLocalTempFile(String fileName, Uint8List bytes) {
    final safeName = fileName.replaceAll(RegExp(r'[/\\:*?"<>|]'), '_');
    final dir = Directory('${Directory.systemTemp.path}${Platform.pathSeparator}command_downloads');
    if (!dir.existsSync()) {
      dir.createSync(recursive: true);
    }
    final target = File('${dir.path}${Platform.pathSeparator}$safeName');
    target.writeAsBytesSync(bytes, flush: true);
    return target.path;
  }

  Future<String?> _defaultSaveFile(String fileName, Uint8List bytes) async {
    if (!kIsWeb && Platform.environment.containsKey('FLUTTER_TEST')) {
      return _writeLocalTempFile(fileName, bytes);
    }
    try {
      final savedPath = await FilePicker.saveFile(
        dialogTitle: tr('Salvar arquivo'),
        fileName: fileName,
        bytes: bytes,
      );
      if (savedPath == null) return null;

      if (!kIsWeb && !savedPath.startsWith('content://')) {
        final file = File(savedPath);
        if (!await file.exists() || await file.length() == 0) {
          await file.writeAsBytes(bytes, flush: true);
        }
        return savedPath;
      }

      if (!kIsWeb) {
        return _writeLocalTempFile(fileName, bytes);
      }
      return savedPath;
    } on MissingPluginException {
      return _writeLocalTempFile(fileName, bytes);
    } on UnimplementedError {
      return _writeLocalTempFile(fileName, bytes);
    }
  }

  Future<List<PlatformFile>> _defaultPickFiles() async {
    final result = await FilePicker.pickFiles(
      allowMultiple: true,
      withData: true,
    );
    return result?.files ?? const [];
  }

  Future<void> _downloadFile(DirectoryBrowseItem item) async {
    final key = _fileKey(item);
    if (_downloadingPaths.contains(key)) return;

    setState(() {
      _downloadingPaths.add(key);
    });

    try {
      final downloadData = await widget.client.downloadNestedFile(
        item.relativePath,
        rootId: _rootId,
        deviceId: widget.deviceId,
      );

      // Validação de integridade SHA-256 no cliente
      final clientSha = sha256.convert(downloadData.bytes).toString().toLowerCase();
      if (downloadData.checksumSha256.isNotEmpty &&
          clientSha != downloadData.checksumSha256.toLowerCase()) {
        throw Exception(tr('Inconsistência de integridade SHA-256 no arquivo baixado.'));
      }

      final saveFn = widget.saveFile ?? _defaultSaveFile;
      final savedPath = await saveFn(item.name, downloadData.bytes);
      if (savedPath == null) {
        if (mounted) {
          setState(() {
            _downloadingPaths.remove(key);
          });
        }
        return;
      }

      if (mounted) {
        setState(() {
          _savedFilePaths[key] = savedPath;
          _downloadingPaths.remove(key);
        });

        final colors = CommandColors.of(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              tr('{name} baixado com sucesso!', {'name': item.name}),
              style: TextStyle(color: colors.onSuccess),
            ),
            backgroundColor: colors.success,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _downloadingPaths.remove(key);
        });
        final colors = CommandColors.of(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              tr('Erro no download: {error}', {'error': friendlyPcError(e)}),
              style: TextStyle(color: colors.onDanger),
            ),
            backgroundColor: colors.danger,
          ),
        );
      }
    }
  }

  Future<void> _shareFile(DirectoryBrowseItem item) async {
    final savedPath = _savedFilePaths[_fileKey(item)];
    if (savedPath == null) return;

    await SharePlus.instance.share(ShareParams(
      files: [
        XFile(
          savedPath,
          name: item.name,
        ),
      ],
      fileNameOverrides: [item.name],
      subject: tr('Arquivo baixado do PC: {name}', {'name': item.name}),
    ));
  }

  Future<void> _uploadFiles() async {
    if (!_canUpload || _isUploading) return;

    setState(() {
      _isUploading = true;
    });

    try {
      final pickFn = widget.pickFiles ?? _defaultPickFiles;
      final pickedFiles = await pickFn();
      if (pickedFiles.isEmpty) {
        if (mounted) setState(() => _isUploading = false);
        return;
      }

      int uploadedCount = 0;
      String? lastUploadedName;
      for (final picked in pickedFiles) {
        Uint8List? bytes = picked.bytes;
        if (bytes == null && picked.path != null) {
          bytes = await File(picked.path!).readAsBytes();
        }
        if (bytes == null) continue;

        final expectedSha = sha256.convert(bytes).toString().toLowerCase();
        if (bytes.length > _resumableThresholdBytes) {
          await widget.client.uploadFileResumable(
            fileName: picked.name,
            bytes: bytes,
            expectedSha256: expectedSha,
            rootId: _rootId,
            deviceId: widget.deviceId,
          );
        } else {
          await widget.client.uploadInboundFile(
            fileName: picked.name,
            bytes: bytes,
            expectedSha256: expectedSha,
            rootId: _rootId,
            deviceId: widget.deviceId,
          );
        }
        uploadedCount++;
        lastUploadedName = picked.name;
      }

      if (mounted) {
        setState(() => _isUploading = false);
        if (uploadedCount > 0) {
          final colors = CommandColors.of(context);
          final message = uploadedCount == 1
              ? tr('{name} enviado com sucesso!', {'name': lastUploadedName ?? ''})
              : tr('{count} arquivos enviados com sucesso!', {'count': '$uploadedCount'});
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                message,
                style: TextStyle(color: colors.onSuccess),
              ),
              backgroundColor: colors.success,
            ),
          );
          await _fetchDirectory();
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isUploading = false);
        final colors = CommandColors.of(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              tr('Erro no envio: {error}', {'error': friendlyPcError(e)}),
              style: TextStyle(color: colors.onDanger),
            ),
            backgroundColor: colors.danger,
          ),
        );
      }
    }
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

  Color _getFileColor(String ext, CommandColors colors, ColorScheme scheme) {
    return switch (ext.toLowerCase()) {
      '.pdf' => colors.danger,
      '.csv' || '.xlsx' => colors.success,
      '.png' || '.jpg' || '.jpeg' || '.webp' => colors.info,
      '.txt' || '.md' || '.json' => scheme.primary,
      '.mp3' || '.wav' => colors.warning,
      '.mp4' => scheme.tertiary,
      _ => colors.muted,
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = CommandColors.of(context);
    final crumbs = _currentPath.isEmpty ? <String>[] : _currentPath.split('/');
    final rootLabel = _rootLabel;
    final location = '$rootLabel${_currentPath.isNotEmpty ? '/$_currentPath' : ''}';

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
              style: TextStyle(fontSize: 12, color: colors.muted),
            ),
          ],
        ),
        actions: [
          if (_canUpload)
            _isUploading
                ? Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Center(
                      child: SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: scheme.primary,
                        ),
                      ),
                    ),
                  )
                : IconButton(
                    icon: const Icon(Icons.upload_file_outlined),
                    tooltip: tr('Enviar arquivos'),
                    onPressed: _uploadFiles,
                  ),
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
              PopupMenuItem<String>(
                value: 'outbound',
                child: Text(tr('Pastas de Saída (outbound)')),
              ),
              PopupMenuItem<String>(
                value: 'inbound',
                child: Text(tr('Pastas de Entrada (inbound)')),
              ),
              if (_destinations.isNotEmpty) const PopupMenuDivider(),
              for (final destination in _destinations)
                PopupMenuItem<String>(
                  value: destination.id,
                  child: Row(
                    children: [
                      Icon(_destinationIconFor(destination.icon), size: 18),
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
                        semanticLabel: '${tr('Pasta')}: $rootLabel',
                        excludeSemantics: true,
                        onTap: () => _navigateToCrumbIndex(-1),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 4,
                          ),
                          child: Text(
                            rootLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: scheme.primary,
                              fontWeight: FontWeight.bold,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ),
                      for (int i = 0; i < crumbs.length; i++) ...[
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 2),
                          child: Text('/', style: TextStyle(color: colors.muted)),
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
                                    ? colors.foreground
                                    : scheme.primary,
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
                ? Center(child: CircularProgressIndicator(color: scheme.primary))
                : _errorMessage != null
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(Icons.error_outline, size: 48, color: colors.danger),
                              const SizedBox(height: 12),
                              Text(
                                _errorMessage!,
                                textAlign: TextAlign.center,
                                style: TextStyle(color: colors.danger),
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
                                Icon(Icons.folder_open, size: 48, color: colors.muted.withValues(alpha: 0.6)),
                                const SizedBox(height: 12),
                                Text(
                                  tr('Esta pasta está vazia'),
                                  style: TextStyle(color: colors.muted),
                                ),
                              ],
                            ),
                          )
                        : ListView.separated(
                            itemCount: _items.length,
                            separatorBuilder: (_, __) => const Divider(height: 1, indent: 64),
                            itemBuilder: (context, index) {
                              final item = _items[index];
                              final fileKey = _fileKey(item);
                              final isDownloaded = _savedFilePaths.containsKey(fileKey);
                              final isDownloading = _downloadingPaths.contains(fileKey);

                              if (item.isDirectory) {
                                return ListTile(
                                  leading: CircleAvatar(
                                    backgroundColor: scheme.primary.withValues(alpha: 0.14),
                                    child: Icon(Icons.folder, color: scheme.primary),
                                  ),
                                  title: Text(
                                    item.name,
                                    style: const TextStyle(fontWeight: FontWeight.bold),
                                  ),
                                  subtitle: Text(
                                    tr('Pasta de arquivos'),
                                    style: TextStyle(fontSize: 12, color: colors.muted),
                                  ),
                                  trailing: Icon(Icons.chevron_right, color: colors.muted),
                                  onTap: () => _navigateToSubfolder(item.relativePath),
                                );
                              }

                              final iconData = _getFileIcon(item.extension);
                              final iconColor = _getFileColor(item.extension, colors, scheme);

                              return ListTile(
                                leading: CircleAvatar(
                                  backgroundColor: iconColor.withValues(alpha: 0.15),
                                  child: Icon(iconData, color: iconColor),
                                ),
                                title: Text(
                                  item.name,
                                  style: const TextStyle(fontWeight: FontWeight.w500),
                                ),
                                subtitle: Text(
                                  '${item.formattedSize} · ${item.modifiedAtUtc.toLocal().toString().substring(0, 16)}',
                                  style: TextStyle(fontSize: 12, color: colors.muted),
                                ),
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (isDownloading)
                                      SizedBox(
                                        width: 24,
                                        height: 24,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: scheme.primary,
                                        ),
                                      )
                                    else if (isDownloaded) ...[
                                      IconButton(
                                        icon: Icon(Icons.share_outlined, color: scheme.primary),
                                        tooltip: tr('Compartilhar'),
                                        onPressed: () => _shareFile(item),
                                      ),
                                      Icon(Icons.check_circle, color: colors.success, size: 20),
                                    ] else
                                      IconButton(
                                        icon: const Icon(Icons.download_outlined),
                                        tooltip: tr('Baixar'),
                                        onPressed: () => _downloadFile(item),
                                      ),
                                  ],
                                ),
                              );
                            },
                          ),
          ),
        ],
      ),
    );
  }
}
