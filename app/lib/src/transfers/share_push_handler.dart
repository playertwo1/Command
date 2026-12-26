import 'dart:async';
import 'dart:io';

import 'package:command/core/core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/mobile_notification_service.dart';
import 'async_sha256.dart';

class SharePushActionResult {
  const SharePushActionResult({required this.success, required this.message});

  final bool success;
  final String message;
}

enum BatchFileStatus { pending, downloading, verified, failed, cancelled }

class BatchFileItemState {
  BatchFileItemState({
    required this.index,
    required this.item,
    this.status = BatchFileStatus.pending,
    this.stagedPath,
    this.memoryBytes,
    this.errorMessage,
  });

  final int index;
  final SharePushFileItem item;
  BatchFileStatus status;
  String? stagedPath;
  Uint8List? memoryBytes;
  String? errorMessage;
}

typedef UrlLauncherFn = Future<bool> Function(Uri uri);
typedef FileShareFn =
    Future<void> Function(Uint8List bytes, String fileName, String subject);
typedef FilesShareFn =
    Future<void> Function(
      List<({Uint8List bytes, String fileName})> files,
      String subject,
    );
typedef StagedFilesShareFn =
    Future<void> Function(
      List<({String path, String fileName})> files,
      String subject,
    );
typedef ClipboardCopyFn = Future<void> Function(String text);
typedef StagingRootProvider = Directory Function();

/// Resumable, disk-staged batch transfer session backed by a bounded worker pool.
class BatchTransferSession extends ChangeNotifier {
  BatchTransferSession({
    required this.push,
    required CommandClient Function() clientProvider,
    required FilesShareFn? customShareFilesFn,
    required StagedFilesShareFn stagedShareFilesFn,
    StagingRootProvider? stagingRootProvider,
    this.maxWorkers = 3,
  }) : _clientProvider = clientProvider,
       _customShareFilesFn = customShareFilesFn,
       _stagedShareFilesFn = stagedShareFilesFn,
       _stagingRootProvider =
           stagingRootProvider ?? (() => Directory.systemTemp),
       items = [
         for (int i = 0; i < push.files.length; i++)
           BatchFileItemState(index: i, item: push.files[i]),
       ];

  final SharePushPayload push;
  final CommandClient Function() _clientProvider;
  final FilesShareFn? _customShareFilesFn;
  final StagedFilesShareFn _stagedShareFilesFn;
  final StagingRootProvider _stagingRootProvider;
  final int maxWorkers;
  final List<BatchFileItemState> items;

  bool _isRunning = false;
  bool _isCancelled = false;
  bool _isCompleted = false;
  bool _disposed = false;
  CancelToken? _cancelToken;
  Directory? _stagingDir;

  bool get isRunning => _isRunning;
  bool get isCancelled => _isCancelled;
  bool get isCompleted => _isCompleted;
  Directory? get stagingDir => _stagingDir;

  int get totalCount => items.length;
  int get verifiedCount =>
      items.where((e) => e.status == BatchFileStatus.verified).length;
  int get failedCount =>
      items.where((e) => e.status == BatchFileStatus.failed).length;
  bool get hasVerifiedFiles => verifiedCount > 0;
  bool get hasFailedFiles => failedCount > 0;
  bool get allVerified => totalCount > 0 && verifiedCount == totalCount;
  double get progress => totalCount == 0 ? 0.0 : verifiedCount / totalCount;

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  String _sanitizeSegment(String input) {
    final cleaned = input.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    return cleaned.isEmpty ? 'item' : cleaned;
  }

  Future<Directory?> _ensureStagingDir() async {
    if (kIsWeb) return null;
    if (_stagingDir != null && await _stagingDir!.exists()) {
      return _stagingDir;
    }
    final root = _stagingRootProvider();
    final safePushId = _sanitizeSegment(push.pushId);
    final dir = Directory(
      '${root.path}${Platform.pathSeparator}command_share_push_$safePushId',
    );
    await dir.create(recursive: true);
    _stagingDir = dir;
    return dir;
  }

  /// Runs or retries only pending/failed items using a bounded concurrent worker pool.
  Future<void> startOrRetryFailed() async {
    if (_isRunning || _isCancelled || _isCompleted) return;
    if (items.isEmpty) return;

    // Pre-validate all entries before spawning workers.
    var hasInvalid = false;
    for (final entry in items) {
      if (entry.status == BatchFileStatus.verified) continue;
      if (entry.item.token.trim().isEmpty ||
          entry.item.fileName.trim().isEmpty) {
        entry.status = BatchFileStatus.failed;
        entry.errorMessage = tr(
          'Dados de um arquivo do lote estão incompletos.',
        );
        hasInvalid = true;
      }
    }
    if (hasInvalid) {
      _safeNotify();
    }

    final pendingQueue = <BatchFileItemState>[
      for (final entry in items)
        if (entry.status == BatchFileStatus.pending ||
            entry.status == BatchFileStatus.failed)
          if (entry.item.token.trim().isNotEmpty &&
              entry.item.fileName.trim().isNotEmpty)
            entry,
    ];
    if (pendingQueue.isEmpty) return;

    _isRunning = true;
    _cancelToken = CancelToken();
    final activeCancelToken = _cancelToken!;
    _safeNotify();

    try {
      final client = _clientProvider();
      final stagingDir = await _ensureStagingDir();
      var cursor = 0;
      final workerCount = maxWorkers.clamp(1, pendingQueue.length);

      Future<void> runWorker() async {
        while (true) {
          if (_isCancelled || activeCancelToken.isCancelled) return;
          if (cursor >= pendingQueue.length) return;
          final entry = pendingQueue[cursor++];
          await _downloadAndVerifyEntry(
            client,
            entry,
            stagingDir,
            activeCancelToken,
          );
        }
      }

      await Future.wait([for (int w = 0; w < workerCount; w++) runWorker()]);
    } finally {
      _isRunning = false;
      _cancelToken = null;
      _safeNotify();
    }
  }

  Future<void> _downloadAndVerifyEntry(
    CommandClient client,
    BatchFileItemState entry,
    Directory? stagingDir,
    CancelToken cancelToken,
  ) async {
    final token = entry.item.token.trim();
    final fileName = entry.item.fileName.trim();
    entry.status = BatchFileStatus.downloading;
    entry.errorMessage = null;
    _safeNotify();

    try {
      final data = await client.downloadPushedFile(
        token,
        fileName: fileName,
        cancelToken: cancelToken,
      );

      if (_isCancelled || cancelToken.isCancelled) {
        entry.status = BatchFileStatus.cancelled;
        _safeNotify();
        return;
      }

      final actualSha = await computeSha256Hex(data.bytes);
      final headerSha = data.checksumSha256.trim().toLowerCase();
      final eventSha = entry.item.sha256.trim().toLowerCase();

      if ((headerSha.isNotEmpty && actualSha != headerSha) ||
          (eventSha.isNotEmpty && actualSha != eventSha)) {
        entry.status = BatchFileStatus.failed;
        entry.errorMessage = tr('Falha na verificação SHA-256 de {name}.', {
          'name': fileName,
        });
        _safeNotify();
        return;
      }

      if (stagingDir != null) {
        final safeName = _sanitizeSegment(data.fileName);
        final filePath =
            '${stagingDir.path}${Platform.pathSeparator}${entry.index}_$safeName';
        await File(filePath).writeAsBytes(data.bytes, flush: true);
        entry.stagedPath = filePath;
        entry.memoryBytes = null;
      } else {
        entry.memoryBytes = data.bytes;
      }

      entry.status = BatchFileStatus.verified;
      entry.errorMessage = null;
      _safeNotify();
    } on DioException catch (e) {
      if (CancelToken.isCancel(e) || _isCancelled) {
        entry.status = BatchFileStatus.cancelled;
      } else {
        entry.status = BatchFileStatus.failed;
        entry.errorMessage = tr('Falha ao baixar {name}.', {'name': fileName});
      }
      _safeNotify();
    } catch (_) {
      if (_isCancelled) {
        entry.status = BatchFileStatus.cancelled;
      } else {
        entry.status = BatchFileStatus.failed;
        entry.errorMessage = tr('Falha ao baixar {name}.', {'name': fileName});
      }
      _safeNotify();
    }
  }

  /// Cancels any in-flight downloads and removes all staged temporary files.
  Future<void> cancel() async {
    _isCancelled = true;
    _cancelToken?.cancel('Batch transfer cancelled by user');
    for (final entry in items) {
      if (entry.status != BatchFileStatus.verified) {
        entry.status = BatchFileStatus.cancelled;
      }
      entry.memoryBytes = null;
    }
    await cleanupStagingDir();
    _safeNotify();
  }

  /// Shares all verified files in original input order, acknowledges the batch
  /// on the PC (best-effort), and removes staged temporary files.
  Future<SharePushActionResult> shareVerified() async {
    final verifiedEntries = [
      for (final entry in items)
        if (entry.status == BatchFileStatus.verified) entry,
    ];
    if (verifiedEntries.isEmpty) {
      return SharePushActionResult(
        success: false,
        message: tr('Nenhum arquivo verificado disponível para compartilhar.'),
      );
    }

    final subject = tr('{count} arquivos recebidos do PC', {
      'count': '${verifiedEntries.length}',
    });

    try {
      if (_customShareFilesFn != null) {
        final payload = <({Uint8List bytes, String fileName})>[];
        for (final entry in verifiedEntries) {
          final bytes = entry.stagedPath != null
              ? await File(entry.stagedPath!).readAsBytes()
              : (entry.memoryBytes ?? Uint8List(0));
          payload.add((bytes: bytes, fileName: entry.item.fileName.trim()));
        }
        await _customShareFilesFn(payload, subject);
      } else if (!kIsWeb &&
          verifiedEntries.every((e) => e.stagedPath != null)) {
        await _stagedShareFilesFn([
          for (final entry in verifiedEntries)
            (path: entry.stagedPath!, fileName: entry.item.fileName.trim()),
        ], subject);
      } else {
        await SharePushHandler._defaultShareFiles([
          for (final entry in verifiedEntries)
            (
              bytes: entry.memoryBytes ?? Uint8List(0),
              fileName: entry.item.fileName.trim(),
            ),
        ], subject);
      }

      // Acknowledge on PC so tokens are revoked (best-effort for older bridges).
      try {
        await _clientProvider().acknowledgeSharePush(push.pushId);
      } catch (_) {}

      _isCompleted = true;
      await cleanupStagingDir();
      _safeNotify();

      return SharePushActionResult(
        success: true,
        message: tr('{count} arquivos baixados e verificados com sucesso.', {
          'count': '${verifiedEntries.length}',
        }),
      );
    } catch (_) {
      return SharePushActionResult(
        success: false,
        message: tr('Não foi possível compartilhar os arquivos verificados.'),
      );
    }
  }

  Future<void> cleanupStagingDir() async {
    final dir = _stagingDir;
    _stagingDir = null;
    for (final entry in items) {
      entry.stagedPath = null;
      entry.memoryBytes = null;
    }
    if (dir != null) {
      try {
        if (await dir.exists()) {
          await dir.delete(recursive: true);
        }
      } catch (_) {}
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _cancelToken?.cancel('BatchTransferSession disposed');
    unawaited(cleanupStagingDir());
    super.dispose();
  }
}

/// Trata toques e ações de notificações de share push (PC -> celular):
/// - URLs: valida http/https e abre com `url_launcher` ou copia para a área de transferência.
/// - Arquivos: baixa via token assinado, valida SHA-256, faz staging em disco para lotes e
///   oferece folha de compartilhamento com `share_plus` (nunca executa arquivos automaticamente).
class SharePushHandler {
  static const String autoOpenUrlsPrefKey = 'share_push_auto_open_urls';

  SharePushHandler({
    required CommandClient Function() clientProvider,
    MobileNotificationService? notificationService,
    UrlLauncherFn? launchUrlFn,
    FileShareFn? shareFileFn,
    FilesShareFn? shareFilesFn,
    StagedFilesShareFn? shareStagedFilesFn,
    ClipboardCopyFn? copyTextFn,
    StagingRootProvider? stagingRootProvider,
    int maxBatchWorkers = 3,
  }) : _clientProvider = clientProvider,
       _notificationService =
           notificationService ?? MobileNotificationService.instance,
       _launchUrlFn =
           launchUrlFn ??
           ((uri) => launchUrl(uri, mode: LaunchMode.externalApplication)),
       _shareFileFn = shareFileFn ?? _defaultShareFile,
       _customShareFilesFn = shareFilesFn,
       _shareStagedFilesFn = shareStagedFilesFn ?? _defaultShareStagedFiles,
       _copyTextFn = copyTextFn ?? _defaultCopyText,
       _stagingRootProvider = stagingRootProvider,
       _maxBatchWorkers = maxBatchWorkers;

  final CommandClient Function() _clientProvider;
  final MobileNotificationService _notificationService;
  final UrlLauncherFn _launchUrlFn;
  final FileShareFn _shareFileFn;
  final FilesShareFn? _customShareFilesFn;
  final StagedFilesShareFn _shareStagedFilesFn;
  final ClipboardCopyFn _copyTextFn;
  final StagingRootProvider? _stagingRootProvider;
  final int _maxBatchWorkers;

  static Future<bool> isAutoOpenUrlsEnabled() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(autoOpenUrlsPrefKey) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> setAutoOpenUrlsEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(autoOpenUrlsPrefKey, enabled);
  }

  static Future<void> _defaultShareFile(
    Uint8List bytes,
    String fileName,
    String subject,
  ) async {
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile.fromData(bytes, name: fileName)],
        fileNameOverrides: [fileName],
        subject: subject,
      ),
    );
  }

  static Future<void> _defaultShareFiles(
    List<({Uint8List bytes, String fileName})> files,
    String subject,
  ) async {
    await SharePlus.instance.share(
      ShareParams(
        files: [
          for (final item in files)
            XFile.fromData(item.bytes, name: item.fileName),
        ],
        fileNameOverrides: [for (final item in files) item.fileName],
        subject: subject,
      ),
    );
  }

  static Future<void> _defaultShareStagedFiles(
    List<({String path, String fileName})> files,
    String subject,
  ) async {
    await SharePlus.instance.share(
      ShareParams(
        files: [
          for (final item in files) XFile(item.path, name: item.fileName),
        ],
        fileNameOverrides: [for (final item in files) item.fileName],
        subject: subject,
      ),
    );
  }

  static Future<void> _defaultCopyText(String text) =>
      Clipboard.setData(ClipboardData(text: text));

  /// Valida estritamente se a URL usa esquema `http` ou `https` com host não vazio.
  static Uri? parseValidatedHttpUri(String? rawUrl) {
    final trimmed = rawUrl?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    final uri = Uri.tryParse(trimmed);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) return null;
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') return null;
    return uri;
  }

  /// Creates an interactive, resumable [BatchTransferSession] for UI sheets.
  BatchTransferSession createBatchSession(
    SharePushPayload push, {
    int? maxWorkers,
  }) {
    return BatchTransferSession(
      push: push,
      clientProvider: _clientProvider,
      customShareFilesFn: _customShareFilesFn,
      stagedShareFilesFn: _shareStagedFilesFn,
      stagingRootProvider: _stagingRootProvider,
      maxWorkers: maxWorkers ?? _maxBatchWorkers,
    );
  }

  Future<SharePushActionResult> handlePayloadUri({
    required String payloadUri,
    String? actionId,
  }) async {
    final pushId = MobileNotificationService.parseSharePushIdFromPayload(
      payloadUri,
    );
    if (pushId == null) {
      return SharePushActionResult(
        success: false,
        message: tr('Notificação de compartilhamento inválida.'),
      );
    }

    final push = _notificationService.getSharePush(pushId);
    if (push == null) {
      return SharePushActionResult(
        success: false,
        message: tr('Este envio expirou ou não está mais disponível.'),
      );
    }

    return handleSharePush(push, actionId: actionId);
  }

  Future<SharePushActionResult> handleSharePush(
    SharePushPayload push, {
    String? actionId,
  }) async {
    if (push.isUrl) {
      return _handleUrlPush(push, actionId: actionId);
    }
    if (push.isFile) {
      return _handleFilePush(push);
    }
    if (push.isFileBatch) {
      return _handleFileBatchPush(push);
    }
    return SharePushActionResult(
      success: false,
      message: tr('Tipo de compartilhamento não suportado.'),
    );
  }

  Future<SharePushActionResult> _handleUrlPush(
    SharePushPayload push, {
    String? actionId,
  }) async {
    final uri = parseValidatedHttpUri(push.url);
    if (uri == null) {
      return SharePushActionResult(
        success: false,
        message: tr('Link bloqueado: apenas URLs http e https são permitidas.'),
      );
    }

    if (actionId == MobileNotificationService.sharePushActionCopyUrl) {
      await _copyTextFn(uri.toString());
      return SharePushActionResult(
        success: true,
        message: tr('Link copiado para a área de transferência.'),
      );
    }

    final launched = await _launchUrlFn(uri);
    if (!launched) {
      return SharePushActionResult(
        success: false,
        message: tr('Não foi possível abrir o link no navegador.'),
      );
    }

    return SharePushActionResult(
      success: true,
      message: tr('Link aberto no navegador.'),
    );
  }

  Future<SharePushActionResult> _handleFilePush(SharePushPayload push) async {
    final token = (push.token ?? '').trim();
    final fileName = (push.fileName ?? '').trim();
    if (token.isEmpty || fileName.isEmpty) {
      return SharePushActionResult(
        success: false,
        message: tr('Dados do arquivo recebido estão incompletos.'),
      );
    }

    try {
      final client = _clientProvider();
      final data = await client.downloadPushedFile(token, fileName: fileName);

      final actualSha = await computeSha256Hex(data.bytes);
      final headerSha = data.checksumSha256.trim().toLowerCase();
      final eventSha = (push.sha256 ?? '').trim().toLowerCase();

      if (headerSha.isNotEmpty && actualSha != headerSha) {
        return SharePushActionResult(
          success: false,
          message: tr('Falha na verificação SHA-256 do arquivo baixado.'),
        );
      }
      if (eventSha.isNotEmpty && actualSha != eventSha) {
        return SharePushActionResult(
          success: false,
          message: tr('Falha na verificação SHA-256 do arquivo baixado.'),
        );
      }

      await _shareFileFn(
        data.bytes,
        data.fileName,
        tr('Arquivo recebido do PC: {name}', {'name': data.fileName}),
      );

      // Acknowledge single-file push on PC (best-effort).
      try {
        await client.acknowledgeSharePush(push.pushId);
      } catch (_) {}

      return SharePushActionResult(
        success: true,
        message: tr('{name} baixado e verificado com sucesso.', {
          'name': data.fileName,
        }),
      );
    } catch (_) {
      return SharePushActionResult(
        success: false,
        message: tr(
          'Não foi possível baixar o arquivo do PC. O link pode ter expirado.',
        ),
      );
    }
  }

  Future<SharePushActionResult> _handleFileBatchPush(
    SharePushPayload push,
  ) async {
    if (push.files.isEmpty) {
      return SharePushActionResult(
        success: false,
        message: tr('Dados do lote de arquivos recebidos estão incompletos.'),
      );
    }

    // Pre-validate all items before starting workers.
    for (final item in push.files) {
      if (item.token.trim().isEmpty || item.fileName.trim().isEmpty) {
        return SharePushActionResult(
          success: false,
          message: tr('Dados de um arquivo do lote estão incompletos.'),
        );
      }
    }

    final session = createBatchSession(push);
    try {
      await session.startOrRetryFailed();
      if (!session.allVerified) {
        final firstError = session.items
            .where((e) => e.status == BatchFileStatus.failed)
            .map((e) => e.errorMessage)
            .firstWhere((m) => m != null && m.isNotEmpty, orElse: () => null);
        await session.cleanupStagingDir();
        return SharePushActionResult(
          success: false,
          message:
              firstError ??
              tr(
                'Não foi possível baixar todos os arquivos do PC. Um dos links pode ter expirado.',
              ),
        );
      }

      return await session.shareVerified();
    } finally {
      session.dispose();
    }
  }
}
