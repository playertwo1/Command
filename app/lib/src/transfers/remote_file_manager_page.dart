import 'dart:async';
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

class _TransferProgressState {
  int transferredBytes;
  int totalBytes;
  double? bytesPerSecond;
  DateTime _lastSampleAt;
  int _lastSampleBytes;

  _TransferProgressState({required this.totalBytes})
      : transferredBytes = 0,
        _lastSampleAt = DateTime.now(),
        _lastSampleBytes = 0;

  double? get fraction =>
      totalBytes > 0 ? (transferredBytes / totalBytes).clamp(0.0, 1.0) : null;

  int? get percent => fraction == null ? null : (fraction! * 100).round();

  void update(int sent, int total) {
    transferredBytes = sent;
    if (total > 0) totalBytes = total;
    final now = DateTime.now();
    final elapsedMs = now.difference(_lastSampleAt).inMilliseconds;
    if (elapsedMs >= 250) {
      final deltaBytes = sent - _lastSampleBytes;
      if (deltaBytes >= 0) {
        final instant = deltaBytes * 1000.0 / elapsedMs;
        bytesPerSecond = bytesPerSecond == null
            ? instant
            : (bytesPerSecond! * 0.6 + instant * 0.4);
      }
      _lastSampleAt = now;
      _lastSampleBytes = sent;
    }
  }

  static String formatSpeed(double? bps) {
    if (bps == null || bps <= 0) return '';
    if (bps >= 1024 * 1024) {
      return '${(bps / (1024 * 1024)).toStringAsFixed(1)} MB/s';
    }
    if (bps >= 1024) {
      return '${(bps / 1024).toStringAsFixed(0)} KB/s';
    }
    return '${bps.round()} B/s';
  }
}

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
  bool _isPickingFiles = false;
  bool _isUploading = false;
  bool _isCreatingFolder = false;
  String? _uploadingFileName;
  _TransferProgressState? _uploadProgress;
  CancelToken? _uploadCancelToken;
  String? _activeStreamSessionId;
  bool _uploadCancelled = false;
  String? _errorMessage;
  final Set<String> _busyPaths = {};
  final Set<String> _downloadingPaths = {};
  final Map<String, _TransferProgressState> _downloadProgress = {};
  final Map<String, CancelToken> _downloadCancelTokens = {};
  final Map<String, String> _savedFilePaths = {};

  @override
  void initState() {
    super.initState();
    _rootId = widget.initialRootId;
    _loadDestinations();
    _fetchDirectory();
  }

  @override
  void dispose() {
    for (final token in _downloadCancelTokens.values) {
      if (!token.isCancelled) token.cancel('disposed');
    }
    _downloadCancelTokens.clear();
    if (_uploadCancelToken != null && !_uploadCancelToken!.isCancelled) {
      _uploadCancelToken!.cancel('disposed');
    }
    final sessionId = _activeStreamSessionId;
    if (sessionId != null) {
      unawaited(
        widget.client
            .cancelStreamUpload(sessionId, widget.deviceId ?? 'mobile')
            .catchError((_) {}),
      );
    }
    super.dispose();
  }

  bool get _canUpload => _rootId.toLowerCase() != 'outbound';

  String get _rootLabel {
    for (final d in _destinations) {
      if (d.id == _rootId) return d.name;
    }
    switch (_rootId.toLowerCase()) {
      case 'outbound':
        return tr('Pasta de saída');
      case 'inbound':
        return tr('Pasta de entrada');
      default:
        return _rootId;
    }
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

  void _cancelDownload(String key) {
    final token = _downloadCancelTokens[key];
    if (token != null && !token.isCancelled) {
      token.cancel('user_cancelled');
    }
  }

  void _cancelUpload() {
    _uploadCancelled = true;
    final token = _uploadCancelToken;
    if (token != null && !token.isCancelled) {
      token.cancel('user_cancelled');
    }
    final sessionId = _activeStreamSessionId;
    if (sessionId != null) {
      unawaited(
        widget.client
            .cancelStreamUpload(sessionId, widget.deviceId ?? 'mobile')
            .catchError((_) {}),
      );
    }
  }

  Future<void> _downloadFile(DirectoryBrowseItem item) async {
    final key = _fileKey(item);
    if (_downloadingPaths.contains(key)) return;

    final cancelToken = CancelToken();
    final progress = _TransferProgressState(totalBytes: item.sizeBytes);
    setState(() {
      _downloadingPaths.add(key);
      _downloadProgress[key] = progress;
      _downloadCancelTokens[key] = cancelToken;
    });

    try {
      final downloadData = await widget.client.downloadNestedFile(
        item.relativePath,
        rootId: _rootId,
        deviceId: widget.deviceId,
        cancelToken: cancelToken,
        onReceiveProgress: (received, total) {
          if (!mounted) return;
          progress.update(received, total > 0 ? total : item.sizeBytes);
          setState(() {});
        },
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
        return;
      }

      if (mounted) {
        setState(() {
          _savedFilePaths[key] = savedPath;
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
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel || cancelToken.isCancelled) {
        return;
      }
      if (mounted) {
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
    } catch (e) {
      if (mounted) {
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
    } finally {
      if (mounted) {
        setState(() {
          _downloadingPaths.remove(key);
          _downloadProgress.remove(key);
          _downloadCancelTokens.remove(key);
        });
      }
    }
  }

  Future<void> _shareFile(DirectoryBrowseItem item) async {
    final savedPath = _savedFilePaths[_fileKey(item)];
    if (savedPath == null) return;

    try {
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
    } catch (e) {
      if (mounted) {
        final colors = CommandColors.of(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              tr('Não foi possível compartilhar o arquivo.'),
              style: TextStyle(color: colors.onDanger),
            ),
            backgroundColor: colors.danger,
          ),
        );
      }
    }
  }

  Future<void> _uploadFiles() async {
    if (!_canUpload || _isUploading || _isPickingFiles) return;

    setState(() {
      _isPickingFiles = true;
    });

    CancelToken? cancelToken;
    final subPath = _currentPath.isEmpty ? null : _currentPath;
    int uploadedCount = 0;
    int unreadableCount = 0;
    String? lastUploadedName;

    try {
      final pickFn = widget.pickFiles ?? _defaultPickFiles;
      final pickedFiles = await pickFn();
      if (!mounted || pickedFiles.isEmpty) {
        return;
      }

      cancelToken = CancelToken();
      _uploadCancelled = false;
      setState(() {
        _isPickingFiles = false;
        _isUploading = true;
        _uploadCancelToken = cancelToken;
        _uploadingFileName = null;
        _uploadProgress = null;
        _activeStreamSessionId = null;
      });

      for (final picked in pickedFiles) {
        if (_uploadCancelled || cancelToken.isCancelled) break;

        Uint8List? bytes = picked.bytes;
        final filePath = picked.path;
        final canStreamFromDisk = !kIsWeb &&
            bytes == null &&
            filePath != null &&
            await File(filePath).exists();

        if (canStreamFromDisk) {
          final file = File(filePath);
          final stat = await file.stat();
          final progress = _TransferProgressState(totalBytes: stat.size);
          final sessionId =
              'rfm_${DateTime.now().microsecondsSinceEpoch}_${picked.name.hashCode}';
          if (mounted) {
            setState(() {
              _uploadingFileName = picked.name;
              _uploadProgress = progress;
              _activeStreamSessionId = sessionId;
            });
          }
          await widget.client.uploadStream(
            sessionId: sessionId,
            deviceId: widget.deviceId ?? 'mobile',
            fileName: picked.name,
            length: stat.size,
            openRead: (start, end) => file.openRead(start, end),
            rootId: _rootId,
            subPath: subPath,
            cancelToken: cancelToken,
            onProgress: (confirmed) {
              if (!mounted) return;
              progress.update(confirmed, stat.size);
              setState(() {});
            },
          );
          _activeStreamSessionId = null;
          uploadedCount++;
          lastUploadedName = picked.name;
          continue;
        }

        if (bytes == null && filePath != null && !kIsWeb) {
          try {
            bytes = await File(filePath).readAsBytes();
          } catch (_) {
            bytes = null;
          }
        }
        if (bytes == null) {
          unreadableCount++;
          continue;
        }

        final progress = _TransferProgressState(totalBytes: bytes.length);
        if (mounted) {
          setState(() {
            _uploadingFileName = picked.name;
            _uploadProgress = progress;
          });
        }

        final expectedSha = sha256.convert(bytes).toString().toLowerCase();
        if (bytes.length > _resumableThresholdBytes) {
          await widget.client.uploadFileResumable(
            fileName: picked.name,
            bytes: bytes,
            expectedSha256: expectedSha,
            rootId: _rootId,
            deviceId: widget.deviceId,
            subPath: subPath,
            cancelToken: cancelToken,
            onProgress: (sent, total) {
              if (!mounted) return;
              progress.update(sent, total);
              setState(() {});
            },
          );
        } else {
          await widget.client.uploadInboundFile(
            fileName: picked.name,
            bytes: bytes,
            expectedSha256: expectedSha,
            rootId: _rootId,
            deviceId: widget.deviceId,
            subPath: subPath,
            cancelToken: cancelToken,
            onSendProgress: (sent, total) {
              if (!mounted) return;
              progress.update(sent, total > 0 ? total : bytes!.length);
              setState(() {});
            },
          );
        }
        uploadedCount++;
        lastUploadedName = picked.name;
      }

      if (mounted) {
        final colors = CommandColors.of(context);
        if (unreadableCount > 0) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                tr('{count} arquivo(s) não puderam ser lidos.', {
                  'count': '$unreadableCount',
                }),
                style: TextStyle(color: colors.onWarning),
              ),
              backgroundColor: colors.warning,
            ),
          );
        }
        if (uploadedCount > 0) {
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
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel ||
          _uploadCancelled ||
          (cancelToken?.isCancelled ?? false)) {
        if (mounted && uploadedCount > 0) {
          await _fetchDirectory();
        }
        return;
      }
      if (mounted) {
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
    } catch (e) {
      if (_uploadCancelled || (cancelToken?.isCancelled ?? false)) {
        return;
      }
      if (mounted) {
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
    } finally {
      if (mounted) {
        setState(() {
          _isPickingFiles = false;
          _isUploading = false;
          _uploadingFileName = null;
          _uploadProgress = null;
          _uploadCancelToken = null;
          _activeStreamSessionId = null;
        });
      }
    }
  }

  Future<void> _promptCreateFolder() async {
    if (!_canUpload || _isCreatingFolder) return;
    final createdName = await showDialog<String>(
      context: context,
      builder: (ctx) => _TextPromptDialog(
        title: tr('Nova pasta'),
        labelText: tr('Nome da pasta'),
        confirmLabel: tr('Criar'),
        cancelLabel: tr('Cancelar'),
      ),
    );
    if (createdName == null ||
        createdName.isEmpty ||
        !mounted ||
        _isCreatingFolder) {
      return;
    }

    setState(() {
      _isCreatingFolder = true;
    });

    try {
      await widget.client.createDirectory(
        _rootId,
        subPath: _currentPath.isEmpty ? null : _currentPath,
        name: createdName,
        deviceId: widget.deviceId,
      );
      if (!mounted) return;
      final colors = CommandColors.of(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr('Pasta "{name}" criada.', {'name': createdName}),
            style: TextStyle(color: colors.onSuccess),
          ),
          backgroundColor: colors.success,
        ),
      );
      await _fetchDirectory();
    } catch (e) {
      if (!mounted) return;
      final colors = CommandColors.of(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr('Erro ao criar pasta: {error}', {'error': friendlyPcError(e)}),
            style: TextStyle(color: colors.onDanger),
          ),
          backgroundColor: colors.danger,
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _isCreatingFolder = false;
        });
      }
    }
  }

  Future<void> _promptRenameItem(DirectoryBrowseItem item) async {
    final key = _fileKey(item);
    if (!_canUpload || _busyPaths.contains(key)) return;
    final newName = await showDialog<String>(
      context: context,
      builder: (ctx) => _TextPromptDialog(
        title: tr('Renomear'),
        labelText: tr('Novo nome'),
        initialValue: item.name,
        confirmLabel: tr('Salvar'),
        cancelLabel: tr('Cancelar'),
      ),
    );
    if (newName == null ||
        newName.isEmpty ||
        newName == item.name ||
        !mounted ||
        _busyPaths.contains(key)) {
      return;
    }

    setState(() {
      _busyPaths.add(key);
    });

    try {
      await widget.client.renameItem(
        _rootId,
        relativePath: item.relativePath,
        newName: newName,
        deviceId: widget.deviceId,
      );
      if (!mounted) return;
      final colors = CommandColors.of(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr('Renomeado para "{name}".', {'name': newName}),
            style: TextStyle(color: colors.onSuccess),
          ),
          backgroundColor: colors.success,
        ),
      );
      await _fetchDirectory();
    } catch (e) {
      if (!mounted) return;
      final colors = CommandColors.of(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr('Erro ao renomear: {error}', {'error': friendlyPcError(e)}),
            style: TextStyle(color: colors.onDanger),
          ),
          backgroundColor: colors.danger,
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _busyPaths.remove(key);
        });
      }
    }
  }

  Future<void> _confirmDeleteItem(DirectoryBrowseItem item) async {
    final key = _fileKey(item);
    if (!_canUpload || _busyPaths.contains(key)) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final colors = CommandColors.of(ctx);
        return AlertDialog(
          title: Text(tr('Mover para a Lixeira')),
          content: Text(
            tr('Mover "{name}" para a Lixeira do PC?', {'name': item.name}),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(tr('Cancelar')),
            ),
            FilledButton(
              key: const ValueKey('confirm_delete_item_button'),
              style: FilledButton.styleFrom(
                backgroundColor: colors.danger,
                foregroundColor: colors.onDanger,
              ),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(tr('Excluir')),
            ),
          ],
        );
      },
    );
    if (confirmed != true || !mounted || _busyPaths.contains(key)) return;

    setState(() {
      _busyPaths.add(key);
    });

    try {
      await widget.client.deleteItem(
        _rootId,
        relativePath: item.relativePath,
        deviceId: widget.deviceId,
      );
      if (!mounted) return;
      final colors = CommandColors.of(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr('"{name}" movido para a Lixeira.', {'name': item.name}),
            style: TextStyle(color: colors.onSuccess),
          ),
          backgroundColor: colors.success,
        ),
      );
      await _fetchDirectory();
    } catch (e) {
      if (!mounted) return;
      final colors = CommandColors.of(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr('Erro ao excluir: {error}', {'error': friendlyPcError(e)}),
            style: TextStyle(color: colors.onDanger),
          ),
          backgroundColor: colors.danger,
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _busyPaths.remove(key);
        });
      }
    }
  }

  Widget _buildItemActionsMenu(
    DirectoryBrowseItem item,
    CommandColors colors,
    ColorScheme scheme, {
    bool includeShare = false,
  }) {
    return PopupMenuButton<String>(
      tooltip: tr('Mais ações'),
      icon: const Icon(Icons.more_vert, size: 20),
      onSelected: (action) {
        if (action == 'share') {
          _shareFile(item);
        } else if (action == 'rename') {
          _promptRenameItem(item);
        } else if (action == 'delete') {
          _confirmDeleteItem(item);
        }
      },
      itemBuilder: (_) => [
        if (includeShare)
          PopupMenuItem<String>(
            value: 'share',
            child: Row(
              children: [
                Icon(Icons.share_outlined, size: 18, color: scheme.primary),
                const SizedBox(width: 8),
                Text(tr('Compartilhar')),
              ],
            ),
          ),
        PopupMenuItem<String>(
          value: 'rename',
          child: Row(
            children: [
              const Icon(Icons.drive_file_rename_outline, size: 18),
              const SizedBox(width: 8),
              Text(tr('Renomear')),
            ],
          ),
        ),
        PopupMenuItem<String>(
          value: 'delete',
          child: Row(
            children: [
              Icon(Icons.delete_outline, size: 18, color: colors.danger),
              const SizedBox(width: 8),
              Text(
                tr('Excluir'),
                style: TextStyle(color: colors.danger),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildUploadBanner(ThemeData theme, CommandColors colors) {
    final progress = _uploadProgress;
    final pct = progress?.percent;
    final speed = _TransferProgressState.formatSpeed(progress?.bytesPerSecond);
    final statusParts = <String>[
      if (pct != null) '$pct%',
      if (speed.isNotEmpty) speed,
    ];
    final statusText = statusParts.isEmpty
        ? tr('Enviando...')
        : statusParts.join(' · ');

    return Container(
      key: const ValueKey('active_upload_banner'),
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
        border: Border(
          bottom: BorderSide(
            color: theme.colorScheme.outlineVariant.withValues(alpha: 0.35),
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.upload_file_outlined, size: 18, color: theme.colorScheme.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _uploadingFileName ?? tr('Enviando arquivos...'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                    ),
                    Text(
                      statusText,
                      style: TextStyle(fontSize: 12, color: colors.muted),
                    ),
                  ],
                ),
              ),
              IconButton(
                key: const ValueKey('cancel_upload_button'),
                icon: const Icon(Icons.close, size: 20),
                tooltip: tr('Cancelar envio'),
                onPressed: _cancelUpload,
              ),
            ],
          ),
          const SizedBox(height: 6),
          LinearProgressIndicator(
            value: progress?.fraction,
            minHeight: 4,
            borderRadius: BorderRadius.circular(4),
          ),
        ],
      ),
    );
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

  bool _isRootSelected(String rootId) {
    if (_rootId == rootId) return true;
    final lower = rootId.toLowerCase();
    return (lower == 'outbound' || lower == 'inbound') &&
        _rootId.toLowerCase() == lower;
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
        setState(() {
          _rootId = newRoot;
          _currentPath = '';
        });
        _fetchDirectory();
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
        if (_destinations.isNotEmpty) const PopupMenuDivider(),
        for (final destination in _destinations)
          _buildRootMenuItem(
            value: destination.id,
            label: destination.name,
            inactiveIcon: _destinationIconFor(destination.icon),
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
            if (!_isUploading && !_isPickingFiles) _uploadFiles();
            break;
          case 'create_folder':
            if (!_isCreatingFolder) _promptCreateFolder();
            break;
          case 'refresh':
            _fetchDirectory();
            break;
        }
      },
      itemBuilder: (_) => [
        if (_canUpload) ...[
          PopupMenuItem<String>(
            value: 'upload',
            enabled: !(_isUploading || _isPickingFiles),
            child: ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.upload_file_outlined),
              title: Text(tr('Enviar arquivos')),
            ),
          ),
          PopupMenuItem<String>(
            value: 'create_folder',
            enabled: !_isCreatingFolder,
            child: ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: _isCreatingFolder
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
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
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = CommandColors.of(context);
    final isCompact = MediaQuery.sizeOf(context).width < 600;
    final crumbs = _currentPath.isEmpty ? <String>[] : _currentPath.split('/');
    final rootLabel = _rootLabel;
    final location = '$rootLabel${_currentPath.isNotEmpty ? '/$_currentPath' : ''}';

    return Scaffold(
      appBar: AppBar(
        titleSpacing: isCompact ? 8 : null,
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
        actions: isCompact
            ? [
                _buildRootSwitcherButton(scheme),
                _buildCompactOverflowMenu(),
              ]
            : [
                if (_canUpload) ...[
                  IconButton(
                    key: const ValueKey('create_folder_button'),
                    icon: _isCreatingFolder
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.create_new_folder_outlined),
                    tooltip: tr('Nova pasta'),
                    onPressed: _isCreatingFolder ? null : _promptCreateFolder,
                  ),
                  IconButton(
                    key: const ValueKey('upload_files_button'),
                    icon: const Icon(Icons.upload_file_outlined),
                    tooltip: tr('Enviar arquivos'),
                    onPressed: (_isUploading || _isPickingFiles) ? null : _uploadFiles,
                  ),
                ],
                _buildRootSwitcherButton(scheme),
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
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 160),
            child: SingleChildScrollView(
              child: Container(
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
            ),
          ),

          if (_isUploading) _buildUploadBanner(theme, colors),

          // Área de Conteúdo
          Expanded(
            child: _isLoading
                ? Center(
                    child: SingleChildScrollView(
                      child: SectionStateView(
                        kind: SectionStateKind.loading,
                        title: tr('Carregando arquivos...'),
                      ),
                    ),
                  )
                : _errorMessage != null
                    ? Center(
                        child: SingleChildScrollView(
                          child: SectionStateView(
                            kind: SectionStateKind.error,
                            title: _errorMessage!,
                            actionLabel: tr('Tentar Novamente'),
                            onAction: _fetchDirectory,
                          ),
                        ),
                      )
                    : _items.isEmpty
                        ? Center(
                            child: SingleChildScrollView(
                              child: SectionStateView(
                                kind: SectionStateKind.empty,
                                icon: Icons.folder_open,
                                title: tr('Esta pasta está vazia'),
                              ),
                            ),
                          )
                        : ListView.separated(
                            itemCount: _items.length,
                            separatorBuilder: (_, __) => const Divider(height: 1, indent: 64),
                            itemBuilder: (context, index) {
                              final item = _items[index];
                              final fileKey = _fileKey(item);
                              final isBusy = _busyPaths.contains(fileKey);
                              final isDownloaded = _savedFilePaths.containsKey(fileKey);
                              final isDownloading = _downloadingPaths.contains(fileKey);
                              final dlProgress = _downloadProgress[fileKey];

                              if (item.isDirectory) {
                                return ListTile(
                                  enabled: !isBusy,
                                  leading: CircleAvatar(
                                    backgroundColor: scheme.primary.withValues(alpha: 0.14),
                                    child: Icon(Icons.folder, color: scheme.primary),
                                  ),
                                  title: Text(
                                    item.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontWeight: FontWeight.bold),
                                  ),
                                  subtitle: Text(
                                    isBusy
                                        ? tr('Executando...')
                                        : tr('Pasta de arquivos'),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: isBusy ? scheme.primary : colors.muted,
                                    ),
                                  ),
                                  trailing: isBusy
                                      ? const SizedBox(
                                          width: 48,
                                          height: 48,
                                          child: Center(
                                            child: SizedBox(
                                              width: 20,
                                              height: 20,
                                              child: CircularProgressIndicator(
                                                strokeWidth: 2,
                                              ),
                                            ),
                                          ),
                                        )
                                      : Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            if (_canUpload)
                                              _buildItemActionsMenu(
                                                item,
                                                colors,
                                                scheme,
                                              ),
                                            Icon(Icons.chevron_right, color: colors.muted),
                                          ],
                                        ),
                                  onTap: isBusy
                                      ? null
                                      : () => _navigateToSubfolder(item.relativePath),
                                );
                              }

                              final iconData = _getFileIcon(item.extension);
                              final iconColor = _getFileColor(item.extension, colors, scheme);
                              final dlPct = dlProgress?.percent;
                              final dlSpeed = _TransferProgressState.formatSpeed(
                                dlProgress?.bytesPerSecond,
                              );
                              final metadataText =
                                  '${item.formattedSize} · ${item.modifiedAtUtc.toLocal().toString().substring(0, 16)}';

                              return ListTile(
                                enabled: !isBusy,
                                leading: CircleAvatar(
                                  backgroundColor: iconColor.withValues(alpha: 0.15),
                                  child: Icon(iconData, color: iconColor),
                                ),
                                title: Text(
                                  item.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontWeight: FontWeight.w500),
                                ),
                                subtitle: isBusy
                                    ? Text(
                                        tr('Executando...'),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: scheme.primary,
                                        ),
                                      )
                                    : isDownloading
                                        ? Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              const SizedBox(height: 4),
                                              LinearProgressIndicator(
                                                value: dlProgress?.fraction,
                                                minHeight: 4,
                                                borderRadius: BorderRadius.circular(4),
                                              ),
                                              const SizedBox(height: 4),
                                              Text(
                                                [
                                                  if (dlPct != null) '$dlPct%',
                                                  if (dlSpeed.isNotEmpty) dlSpeed,
                                                  if (dlPct == null && dlSpeed.isEmpty)
                                                    tr('Baixando...'),
                                                ].join(' · '),
                                                style: TextStyle(fontSize: 12, color: colors.muted),
                                              ),
                                            ],
                                          )
                                        : isDownloaded
                                            ? Row(
                                                children: [
                                                  Flexible(
                                                    child: Text(
                                                      metadataText,
                                                      maxLines: 1,
                                                      overflow: TextOverflow.ellipsis,
                                                      style: TextStyle(
                                                        fontSize: 12,
                                                        color: colors.muted,
                                                      ),
                                                    ),
                                                  ),
                                                  Text(
                                                    ' · ',
                                                    style: TextStyle(
                                                      fontSize: 12,
                                                      color: colors.muted,
                                                    ),
                                                  ),
                                                  Icon(
                                                    Icons.check_circle,
                                                    color: colors.success,
                                                    size: 14,
                                                  ),
                                                  const SizedBox(width: 4),
                                                  Text(
                                                    tr('Baixado'),
                                                    style: TextStyle(
                                                      fontSize: 12,
                                                      fontWeight: FontWeight.w500,
                                                      color: colors.success,
                                                    ),
                                                  ),
                                                ],
                                              )
                                            : Text(
                                                metadataText,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(fontSize: 12, color: colors.muted),
                                              ),
                                trailing: isBusy
                                    ? const SizedBox(
                                        width: 48,
                                        height: 48,
                                        child: Center(
                                          child: SizedBox(
                                            width: 20,
                                            height: 20,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                            ),
                                          ),
                                        ),
                                      )
                                    : isDownloading
                                        ? IconButton(
                                            icon: const Icon(Icons.close, size: 20),
                                            tooltip: tr('Cancelar download'),
                                            onPressed: () => _cancelDownload(fileKey),
                                          )
                                        : isDownloaded
                                            ? (_canUpload
                                                ? _buildItemActionsMenu(
                                                    item,
                                                    colors,
                                                    scheme,
                                                    includeShare: true,
                                                  )
                                                : IconButton(
                                                    icon: Icon(
                                                      Icons.share_outlined,
                                                      color: scheme.primary,
                                                    ),
                                                    tooltip: tr('Compartilhar'),
                                                    onPressed: () => _shareFile(item),
                                                  ))
                                            : Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  IconButton(
                                                    icon: const Icon(Icons.download_outlined),
                                                    tooltip: tr('Baixar'),
                                                    onPressed: () => _downloadFile(item),
                                                  ),
                                                  if (_canUpload)
                                                    _buildItemActionsMenu(
                                                      item,
                                                      colors,
                                                      scheme,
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

class _TextPromptDialog extends StatefulWidget {
  final String title;
  final String labelText;
  final String initialValue;
  final String confirmLabel;
  final String cancelLabel;

  const _TextPromptDialog({
    required this.title,
    required this.labelText,
    required this.confirmLabel,
    required this.cancelLabel,
    this.initialValue = '',
  });

  @override
  State<_TextPromptDialog> createState() => _TextPromptDialogState();
}

class _TextPromptDialogState extends State<_TextPromptDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialValue);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _controller,
        autofocus: true,
        decoration: InputDecoration(
          labelText: widget.labelText,
        ),
        onSubmitted: (value) => Navigator.of(context).pop(value.trim()),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(widget.cancelLabel),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_controller.text.trim()),
          child: Text(widget.confirmLabel),
        ),
      ],
    );
  }
}
