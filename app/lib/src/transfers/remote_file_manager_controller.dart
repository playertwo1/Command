import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:command/core/core.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show ChangeNotifier, kIsWeb;
import 'package:flutter/services.dart' show MissingPluginException;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../home/friendly_pc_error.dart';
import 'async_sha256.dart';
import 'transfer_device_identity.dart';

/// Tracks transfer byte progress, 250 ms EWMA transfer speed, and 100 ms UI
/// notification throttling.
class TransferProgressState {
  static const int uiNotifyIntervalMs = 100;
  static const int speedSampleIntervalMs = 250;

  final DateTime Function() _clock;
  int transferredBytes;
  int totalBytes;
  double? bytesPerSecond;
  DateTime _lastSampleAt;
  int _lastSampleBytes;
  DateTime _lastNotifyAt;

  TransferProgressState({required this.totalBytes, DateTime Function()? clock})
    : _clock = clock ?? DateTime.now,
      transferredBytes = 0,
      _lastSampleAt = (clock ?? DateTime.now)(),
      _lastSampleBytes = 0,
      _lastNotifyAt = (clock ?? DateTime.now)();

  double? get fraction =>
      totalBytes > 0 ? (transferredBytes / totalBytes).clamp(0.0, 1.0) : null;

  int? get percent => fraction == null ? null : (fraction! * 100).round();

  /// Updates transfer progress and EWMA speed.
  ///
  /// Returns `true` only when at least [uiNotifyIntervalMs] elapsed since the
  /// last UI notification or when `totalBytes > 0 && sent >= totalBytes`.
  bool update(int sent, int total) {
    transferredBytes = sent;
    if (total > 0) totalBytes = total;
    final now = _clock();
    final elapsedMs = now.difference(_lastSampleAt).inMilliseconds;
    if (elapsedMs >= speedSampleIntervalMs) {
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

    final isComplete = totalBytes > 0 && sent >= totalBytes;
    final notifyElapsedMs = now.difference(_lastNotifyAt).inMilliseconds;
    if (isComplete || notifyElapsedMs >= uiNotifyIntervalMs) {
      _lastNotifyAt = now;
      return true;
    }
    return false;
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

/// Outcome returned by [RemoteFileManagerController.downloadFile].
class DownloadOutcome {
  const DownloadOutcome({
    required this.fileName,
    this.savedPath,
    this.cancelled = false,
    this.errorMessage,
  });

  final String fileName;
  final String? savedPath;
  final bool cancelled;
  final String? errorMessage;

  bool get succeeded => savedPath != null && errorMessage == null && !cancelled;
}

/// Outcome returned by [RemoteFileManagerController.uploadFiles].
class UploadOutcome {
  const UploadOutcome({
    this.uploadedCount = 0,
    this.unreadableCount = 0,
    this.lastUploadedName,
    this.cancelled = false,
    this.errorMessage,
  });

  final int uploadedCount;
  final int unreadableCount;
  final String? lastUploadedName;
  final bool cancelled;
  final String? errorMessage;
}

/// Outcome returned by create/rename/delete folder/file operations.
class CrudOutcome {
  const CrudOutcome({this.success = false, this.message, this.errorMessage});

  final bool success;
  final String? message;
  final String? errorMessage;
}

/// Active batch operation shown in the progress banner.
enum RemoteBatchOperation { downloadingZip, deleting, pasting }

/// Clipboard mode for remote copy/cut/paste.
enum RemoteFileClipboardMode { copy, cut }

/// Structured outcome returned by [RemoteFileManagerController.deleteSelected].
class BatchDeleteOutcome extends CrudOutcome {
  const BatchDeleteOutcome({
    super.success = false,
    super.message,
    super.errorMessage,
    this.deletedCount = 0,
    this.failedPaths = const [],
  });

  final int deletedCount;
  final List<String> failedPaths;

  bool get hasPartialFailure => failedPaths.isNotEmpty;
}

/// Structured outcome returned by [RemoteFileManagerController.pasteHere].
class BatchPasteOutcome extends CrudOutcome {
  const BatchPasteOutcome({
    super.success = false,
    super.message,
    super.errorMessage,
    this.succeededCount = 0,
    this.failedCount = 0,
    this.hasConflicts = false,
  });

  final int succeededCount;
  final int failedCount;
  final bool hasConflicts;
}

/// Supported client-side sort modes for [RemoteFileManagerController].
enum RemoteFileSortField { name, type, modified, size }

/// SharedPreferences key for the active [RemoteFileSortField] name.
const String remoteFileSortFieldPrefsKey = 'remote_file_manager_sort_field';

/// SharedPreferences key for the active sort direction (`true` = ascending).
const String remoteFileSortAscendingPrefsKey =
    'remote_file_manager_sort_ascending';

/// Coordinates remote directory browsing, bidirectional file transfers,
/// cancellation, and CRUD operations independently of [BuildContext].
class RemoteFileManagerController extends ChangeNotifier {
  static const int resumableThresholdBytes = 4 * 1024 * 1024;

  static bool defaultAscendingFor(RemoteFileSortField field) => switch (field) {
    RemoteFileSortField.name || RemoteFileSortField.type => true,
    RemoteFileSortField.modified || RemoteFileSortField.size => false,
  };

  final CommandClient client;
  final String? deviceId;
  final Future<String?> Function(String fileName, Uint8List bytes)? saveFile;
  final Future<List<PlatformFile>> Function()? pickFiles;
  final DateTime Function() _clock;

  String _rootId;
  String _currentPath = '';
  List<DirectoryBrowseItem> _items = [];
  List<DirectoryBrowseItem> _visibleItems = const [];
  String _searchQuery = '';
  RemoteFileSortField _sortField = RemoteFileSortField.name;
  bool _sortAscending = true;
  bool _userChangedSort = false;
  List<DestinationFolder> _destinations = [];
  bool _isLoading = false;
  bool _isPickingFiles = false;
  bool _isUploading = false;
  bool _isCreatingFolder = false;
  String? _uploadingFileName;
  TransferProgressState? _uploadProgress;
  UploadPhase? _uploadPhase;
  CancelToken? _uploadCancelToken;
  String? _activeStreamSessionId;
  String? _activeStreamDeviceId;
  String? _resolvedDeviceId;
  bool _uploadCancelled = false;
  String? _errorMessage;
  final Set<String> _downloadingPaths = {};
  final Set<String> _busyItemKeys = {};
  final Set<String> _selectedPaths = {};
  final Set<String> _batchBusyPaths = {};
  bool _isBatchBusy = false;
  RemoteBatchOperation? _activeBatchOperation;
  List<String> _lastDeleteFailedPaths = const [];
  String? _lastDeleteFailureSummary;
  RemoteFileClipboardMode? _clipboardMode;
  String? _clipboardSourceRootId;
  List<String> _clipboardPaths = const [];
  final Map<String, Uint8List?> _thumbnailCache = {};
  final Set<String> _thumbnailInFlight = {};
  final List<DirectoryBrowseItem> _thumbnailQueue = [];
  int _thumbnailGeneration = 0;
  static const int _maxConcurrentThumbnails = 3;
  static const Set<String> _thumbnailExtensions = {
    '.png',
    '.jpg',
    '.jpeg',
    '.gif',
    '.webp',
  };
  final Map<String, TransferProgressState> _downloadProgress = {};
  final Map<String, CancelToken> _downloadCancelTokens = {};
  final Map<String, String> _savedFilePaths = {};
  bool _disposed = false;

  RemoteFileManagerController({
    required this.client,
    String initialRootId = 'outbound',
    this.deviceId,
    this.saveFile,
    this.pickFiles,
    DateTime Function()? clock,
  }) : _rootId = initialRootId,
       _clock = clock ?? DateTime.now;

  String get rootId => _rootId;
  String get currentPath => _currentPath;
  List<DirectoryBrowseItem> get items => _items;
  List<DirectoryBrowseItem> get visibleItems => _visibleItems;
  String get searchQuery => _searchQuery;
  RemoteFileSortField get sortField => _sortField;
  bool get sortAscending => _sortAscending;
  bool get hasActiveSearch => _searchQuery.trim().isNotEmpty;
  List<DestinationFolder> get destinations => _destinations;
  bool get isLoading => _isLoading;
  bool get isPickingFiles => _isPickingFiles;
  bool get isUploading => _isUploading;
  bool get isCreatingFolder => _isCreatingFolder;
  String? get uploadingFileName => _uploadingFileName;
  TransferProgressState? get uploadProgress => _uploadProgress;
  UploadPhase? get uploadPhase => _uploadPhase;
  String? get errorMessage => _errorMessage;
  Set<String> get downloadingPaths => _downloadingPaths;
  Set<String> get busyItemKeys => Set.unmodifiable(_busyItemKeys);
  Set<String> get selectedPaths => Set.unmodifiable(_selectedPaths);
  int get selectionCount => _selectedPaths.length;
  bool get isSelectionMode => _selectedPaths.isNotEmpty;
  bool get isBatchBusy => _isBatchBusy;
  RemoteBatchOperation? get activeBatchOperation => _activeBatchOperation;
  List<String> get lastDeleteFailedPaths =>
      List.unmodifiable(_lastDeleteFailedPaths);
  String? get lastDeleteFailureSummary => _lastDeleteFailureSummary;
  bool get hasPendingDeleteRetry => _lastDeleteFailedPaths.isNotEmpty;
  RemoteFileClipboardMode? get clipboardMode => _clipboardMode;
  String? get clipboardSourceRootId => _clipboardSourceRootId;
  List<String> get clipboardPaths => List.unmodifiable(_clipboardPaths);
  bool get hasClipboardItems =>
      _clipboardMode != null && _clipboardPaths.isNotEmpty;
  bool get canPasteHere => hasClipboardItems && canUpload && !_isBatchBusy;
  Map<String, TransferProgressState> get downloadProgress => _downloadProgress;
  Map<String, String> get savedFilePaths => _savedFilePaths;

  static bool supportsThumbnail(DirectoryBrowseItem item) =>
      !item.isDirectory &&
      _thumbnailExtensions.contains(item.extension.toLowerCase());

  Uint8List? thumbnailFor(DirectoryBrowseItem item) =>
      _thumbnailCache[fileKey(item)];

  bool isItemBusy(String key) => _busyItemKeys.contains(key);
  bool isPathInActiveBatch(String relativePath) =>
      _batchBusyPaths.contains(relativePath);
  bool isCutPending(DirectoryBrowseItem item) =>
      _clipboardMode == RemoteFileClipboardMode.cut &&
      _clipboardSourceRootId == _rootId &&
      _clipboardPaths.contains(item.relativePath);
  bool isSelected(DirectoryBrowseItem item) =>
      _selectedPaths.contains(item.relativePath);

  void toggleSelection(DirectoryBrowseItem item) {
    if (_isBatchBusy) return;
    if (_selectedPaths.contains(item.relativePath)) {
      _selectedPaths.remove(item.relativePath);
    } else {
      _selectedPaths.add(item.relativePath);
    }
    _notify();
  }

  void selectAll() {
    if (_isBatchBusy) return;
    for (final item in _visibleItems) {
      _selectedPaths.add(item.relativePath);
    }
    _notify();
  }

  void clearSelection() {
    if (_isBatchBusy || _selectedPaths.isEmpty) return;
    _selectedPaths.clear();
    _notify();
  }

  void dismissDeleteRetry() {
    if (_lastDeleteFailedPaths.isEmpty && _lastDeleteFailureSummary == null) {
      return;
    }
    _lastDeleteFailedPaths = const [];
    _lastDeleteFailureSummary = null;
    _notify();
  }

  void copyItems(List<String> relativePaths) {
    final clean = relativePaths
        .map((p) => p.trim())
        .where((p) => p.isNotEmpty)
        .toSet()
        .toList();
    if (clean.isEmpty) return;
    _clipboardMode = RemoteFileClipboardMode.copy;
    _clipboardSourceRootId = _rootId;
    _clipboardPaths = List.unmodifiable(clean);
    _selectedPaths.clear();
    _notify();
  }

  void cutItems(List<String> relativePaths) {
    if (!canUpload) return;
    final clean = relativePaths
        .map((p) => p.trim())
        .where((p) => p.isNotEmpty)
        .toSet()
        .toList();
    if (clean.isEmpty) return;
    _clipboardMode = RemoteFileClipboardMode.cut;
    _clipboardSourceRootId = _rootId;
    _clipboardPaths = List.unmodifiable(clean);
    _selectedPaths.clear();
    _notify();
  }

  void clearClipboard() {
    if (_clipboardMode == null && _clipboardPaths.isEmpty) return;
    _clipboardMode = null;
    _clipboardSourceRootId = null;
    _clipboardPaths = const [];
    _notify();
  }

  void requestThumbnail(DirectoryBrowseItem item) {
    if (_disposed || !supportsThumbnail(item)) return;
    final key = fileKey(item);
    if (_thumbnailCache.containsKey(key) || _thumbnailInFlight.contains(key)) {
      return;
    }
    if (_thumbnailQueue.any((queued) => fileKey(queued) == key)) {
      return;
    }
    _thumbnailQueue.add(item);
    _pumpThumbnailQueue();
  }

  void _pumpThumbnailQueue() {
    while (!_disposed &&
        _thumbnailInFlight.length < _maxConcurrentThumbnails &&
        _thumbnailQueue.isNotEmpty) {
      final item = _thumbnailQueue.removeAt(0);
      final key = fileKey(item);
      if (_thumbnailCache.containsKey(key) ||
          _thumbnailInFlight.contains(key)) {
        continue;
      }
      final generation = _thumbnailGeneration;
      final rootIdSnapshot = _rootId;
      _thumbnailInFlight.add(key);
      unawaited(
        Future<Uint8List?>.microtask(
              () => client.getFileThumbnail(
                rootIdSnapshot,
                relativePath: item.relativePath,
                maxDimension: 128,
                deviceId: deviceId,
              ),
            )
            .then((bytes) {
              _thumbnailInFlight.remove(key);
              if (_disposed || generation != _thumbnailGeneration) return;
              _thumbnailCache[key] = bytes;
              _notify();
              _pumpThumbnailQueue();
            })
            .catchError((_) {
              _thumbnailInFlight.remove(key);
              if (_disposed || generation != _thumbnailGeneration) return;
              _thumbnailCache[key] = null;
              _pumpThumbnailQueue();
            }),
      );
    }
  }

  void _resetThumbnailQueue() {
    _thumbnailGeneration++;
    _thumbnailQueue.clear();
    _thumbnailInFlight.clear();
  }

  Future<String> _resolveTransferDeviceId() async {
    final explicit = deviceId?.trim();
    if (isValidNonZeroHyphenatedGuid(explicit)) {
      _resolvedDeviceId = explicit;
      return explicit!;
    }
    if (isValidNonZeroHyphenatedGuid(_resolvedDeviceId)) {
      return _resolvedDeviceId!;
    }
    final resolved = await getOrCreateTransferDeviceId(
      inMemoryFallback: _resolvedDeviceId,
    );
    _resolvedDeviceId = resolved;
    return resolved;
  }

  String _resolveCancelDeviceId() {
    if (isValidNonZeroHyphenatedGuid(_activeStreamDeviceId)) {
      return _activeStreamDeviceId!.trim();
    }
    if (isValidNonZeroHyphenatedGuid(_resolvedDeviceId)) {
      return _resolvedDeviceId!.trim();
    }
    if (isValidNonZeroHyphenatedGuid(deviceId)) {
      return deviceId!.trim();
    }
    _resolvedDeviceId = const Uuid().v4();
    return _resolvedDeviceId!;
  }

  bool get canUpload => _rootId.toLowerCase() != 'outbound';

  String get rootLabel {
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

  String fileKey(DirectoryBrowseItem item) => '$_rootId::${item.relativePath}';

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  Future<void> initialize() async {
    await _restoreSortPreference();
    unawaited(loadDestinations());
    await fetchDirectory();
  }

  Future<void> _restoreSortPreference() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_disposed || _userChangedSort) return;
      final savedFieldName = prefs.getString(remoteFileSortFieldPrefsKey);
      RemoteFileSortField? parsedField;
      if (savedFieldName != null) {
        for (final field in RemoteFileSortField.values) {
          if (field.name == savedFieldName) {
            parsedField = field;
            break;
          }
        }
      }
      if (parsedField != null) {
        _sortField = parsedField;
        _sortAscending =
            prefs.getBool(remoteFileSortAscendingPrefsKey) ??
            defaultAscendingFor(parsedField);
      } else {
        _sortField = RemoteFileSortField.name;
        _sortAscending = true;
      }
      _rebuildVisibleItems();
      _notify();
    } catch (_) {
      // Missing plugin or storage errors fall back to default ascending name sort.
    }
  }

  Future<void> _persistSortPreference() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(remoteFileSortFieldPrefsKey, _sortField.name);
      await prefs.setBool(remoteFileSortAscendingPrefsKey, _sortAscending);
    } catch (_) {
      // Best-effort persistence; never block sorting on storage errors.
    }
  }

  void setSearchQuery(String query) {
    if (_searchQuery == query) return;
    _searchQuery = query;
    _rebuildVisibleItems();
    _notify();
  }

  void clearSearch() {
    if (_searchQuery.isEmpty) return;
    _searchQuery = '';
    _rebuildVisibleItems();
    _notify();
  }

  void selectSortField(RemoteFileSortField field) {
    _userChangedSort = true;
    if (_sortField == field) {
      _sortAscending = !_sortAscending;
    } else {
      _sortField = field;
      _sortAscending = defaultAscendingFor(field);
    }
    _rebuildVisibleItems();
    _notify();
    unawaited(_persistSortPreference());
  }

  void _rebuildVisibleItems() {
    final normalizedQuery = _searchQuery.trim().toLowerCase();
    final filtered = normalizedQuery.isEmpty
        ? List<DirectoryBrowseItem>.of(_items)
        : _items
              .where(
                (item) => item.name.toLowerCase().contains(normalizedQuery),
              )
              .toList();

    filtered.sort(_compareItems);
    _visibleItems = List.unmodifiable(filtered);
    if (_selectedPaths.isNotEmpty) {
      final visiblePaths = _visibleItems.map((e) => e.relativePath).toSet();
      _selectedPaths.retainAll(visiblePaths);
    }
  }

  int _compareItems(DirectoryBrowseItem a, DirectoryBrowseItem b) {
    if (a.isDirectory != b.isDirectory) {
      return a.isDirectory ? -1 : 1;
    }

    final int primaryCompare = switch (_sortField) {
      RemoteFileSortField.name => a.name.toLowerCase().compareTo(
        b.name.toLowerCase(),
      ),
      RemoteFileSortField.type => a.extension.toLowerCase().compareTo(
        b.extension.toLowerCase(),
      ),
      RemoteFileSortField.modified => a.modifiedAtUtc.compareTo(
        b.modifiedAtUtc,
      ),
      RemoteFileSortField.size => a.sizeBytes.compareTo(b.sizeBytes),
    };

    if (primaryCompare != 0) {
      return _sortAscending ? primaryCompare : -primaryCompare;
    }

    final tieBreaker = a.name.toLowerCase().compareTo(b.name.toLowerCase());
    if (tieBreaker != 0) return tieBreaker;
    return a.name.compareTo(b.name);
  }

  Future<void> loadDestinations() async {
    try {
      final list = await client.listDestinations();
      if (_disposed) return;
      _destinations = list;
      _notify();
    } catch (_) {
      // PCs antigos sem /api/transfers/destinations mantêm apenas outbound/inbound.
    }
  }

  Future<void> fetchDirectory() async {
    _isLoading = true;
    _errorMessage = null;
    _notify();

    try {
      final result = await client.browseDirectory(
        _rootId,
        subPath: _currentPath.isEmpty ? null : _currentPath,
        deviceId: deviceId,
      );

      if (_disposed) return;
      _items = result.items;
      _rebuildVisibleItems();
      _isLoading = false;
      _notify();
    } catch (e) {
      if (_disposed) return;
      _errorMessage = tr('Falha ao listar pasta: {e}', {
        'e': friendlyPcError(e),
      });
      _isLoading = false;
      _notify();
    }
  }

  Future<void> selectRoot(String newRoot) async {
    if (_rootId == newRoot) return;
    _rootId = newRoot;
    _currentPath = '';
    _selectedPaths.clear();
    _lastDeleteFailedPaths = const [];
    _lastDeleteFailureSummary = null;
    _searchQuery = '';
    _resetThumbnailQueue();
    _rebuildVisibleItems();
    _notify();
    await fetchDirectory();
  }

  Future<void> navigateToSubfolder(String relativePath) async {
    _currentPath = relativePath;
    _selectedPaths.clear();
    _lastDeleteFailedPaths = const [];
    _lastDeleteFailureSummary = null;
    _searchQuery = '';
    _resetThumbnailQueue();
    _rebuildVisibleItems();
    _notify();
    await fetchDirectory();
  }

  Future<void> navigateUp() async {
    if (_currentPath.isEmpty) return;
    final parts = _currentPath.split('/');
    if (parts.length <= 1) {
      _currentPath = '';
    } else {
      parts.removeLast();
      _currentPath = parts.join('/');
    }
    _selectedPaths.clear();
    _lastDeleteFailedPaths = const [];
    _lastDeleteFailureSummary = null;
    _searchQuery = '';
    _resetThumbnailQueue();
    _rebuildVisibleItems();
    _notify();
    await fetchDirectory();
  }

  Future<void> navigateToCrumbIndex(int index) async {
    if (index < 0) {
      _currentPath = '';
    } else {
      final parts = _currentPath.split('/');
      _currentPath = parts.take(index + 1).join('/');
    }
    _selectedPaths.clear();
    _lastDeleteFailedPaths = const [];
    _lastDeleteFailureSummary = null;
    _searchQuery = '';
    _resetThumbnailQueue();
    _rebuildVisibleItems();
    _notify();
    await fetchDirectory();
  }

  String _writeLocalTempFileSync(String fileName, Uint8List bytes) {
    final safeName = fileName.replaceAll(RegExp(r'[/\\:*?"<>|]'), '_');
    final dir = Directory(
      '${Directory.systemTemp.path}${Platform.pathSeparator}command_downloads',
    );
    if (!dir.existsSync()) {
      dir.createSync(recursive: true);
    }
    final target = File('${dir.path}${Platform.pathSeparator}$safeName');
    target.writeAsBytesSync(bytes, flush: true);
    return target.path;
  }

  Future<String> _writeLocalTempFile(String fileName, Uint8List bytes) async {
    final safeName = fileName.replaceAll(RegExp(r'[/\\:*?"<>|]'), '_');
    final dir = Directory(
      '${Directory.systemTemp.path}${Platform.pathSeparator}command_downloads',
    );
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    final target = File('${dir.path}${Platform.pathSeparator}$safeName');
    await target.writeAsBytes(bytes, flush: true);
    return target.path;
  }

  Future<String?> _defaultSaveFile(String fileName, Uint8List bytes) async {
    if (!kIsWeb && Platform.environment.containsKey('FLUTTER_TEST')) {
      return _writeLocalTempFileSync(fileName, bytes);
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
        return await _writeLocalTempFile(fileName, bytes);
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
      withData: kIsWeb,
    );
    return result?.files ?? const [];
  }

  void cancelDownload(String key) {
    final token = _downloadCancelTokens[key];
    if (token != null && !token.isCancelled) {
      token.cancel('user_cancelled');
    }
  }

  void cancelUpload() {
    _uploadCancelled = true;
    final token = _uploadCancelToken;
    if (token != null && !token.isCancelled) {
      token.cancel('user_cancelled');
    }
    final sessionId = _activeStreamSessionId;
    final cancelDeviceId = _resolveCancelDeviceId();
    _activeStreamSessionId = null;
    _activeStreamDeviceId = null;
    if (sessionId != null) {
      unawaited(
        client.cancelStreamUpload(sessionId, cancelDeviceId).catchError((_) {}),
      );
    }
  }

  Future<DownloadOutcome?> downloadFile(DirectoryBrowseItem item) async {
    final key = fileKey(item);
    if (_downloadingPaths.contains(key)) return null;

    final cancelToken = CancelToken();
    final progress = TransferProgressState(
      totalBytes: item.sizeBytes,
      clock: _clock,
    );
    _downloadingPaths.add(key);
    _downloadProgress[key] = progress;
    _downloadCancelTokens[key] = cancelToken;
    _notify();

    try {
      final downloadData = await client.downloadNestedFile(
        item.relativePath,
        rootId: _rootId,
        deviceId: deviceId,
        cancelToken: cancelToken,
        onReceiveProgress: (received, total) {
          if (_disposed) return;
          if (progress.update(received, total > 0 ? total : item.sizeBytes)) {
            _notify();
          }
        },
      );

      // Validação de integridade SHA-256 no cliente (off-UI isolate em native)
      final clientSha = await computeSha256Hex(downloadData.bytes);
      if (_disposed) return null;
      if (downloadData.checksumSha256.isNotEmpty &&
          clientSha != downloadData.checksumSha256.toLowerCase()) {
        return DownloadOutcome(
          fileName: item.name,
          errorMessage: tr(
            'Inconsistência de integridade SHA-256 no arquivo baixado.',
          ),
        );
      }

      final saveFn = saveFile ?? _defaultSaveFile;
      final savedPath = await saveFn(item.name, downloadData.bytes);
      if (_disposed) return null;
      if (savedPath == null) {
        return DownloadOutcome(fileName: item.name, cancelled: true);
      }

      _savedFilePaths[key] = savedPath;
      _notify();
      return DownloadOutcome(fileName: item.name, savedPath: savedPath);
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel || cancelToken.isCancelled) {
        return DownloadOutcome(fileName: item.name, cancelled: true);
      }
      return DownloadOutcome(
        fileName: item.name,
        errorMessage: friendlyPcError(e),
      );
    } catch (e) {
      return DownloadOutcome(
        fileName: item.name,
        errorMessage: friendlyPcError(e),
      );
    } finally {
      _downloadingPaths.remove(key);
      _downloadProgress.remove(key);
      _downloadCancelTokens.remove(key);
      _notify();
    }
  }

  Future<UploadOutcome?> uploadFiles() async {
    if (!canUpload || _isUploading || _isPickingFiles) return null;

    _isPickingFiles = true;
    _notify();
    List<PlatformFile> pickedFiles;
    try {
      final pickFn = pickFiles ?? _defaultPickFiles;
      pickedFiles = await pickFn();
    } catch (e) {
      return UploadOutcome(errorMessage: friendlyPcError(e));
    } finally {
      _isPickingFiles = false;
      _notify();
    }

    if (_disposed || pickedFiles.isEmpty) {
      return const UploadOutcome();
    }

    final cancelToken = CancelToken();
    _uploadCancelled = false;
    _isUploading = true;
    _uploadCancelToken = cancelToken;
    _uploadingFileName = pickedFiles.first.name;
    _uploadProgress = null;
    _uploadPhase = null;
    _activeStreamSessionId = null;
    _activeStreamDeviceId = null;
    _notify();

    final subPath = _currentPath.isEmpty ? null : _currentPath;
    int uploadedCount = 0;
    int unreadableCount = 0;
    String? lastUploadedName;

    try {
      for (final picked in pickedFiles) {
        if (_uploadCancelled || cancelToken.isCancelled || _disposed) break;

        Uint8List? bytes = picked.bytes;
        final filePath = picked.path;
        final canStreamFromDisk =
            !kIsWeb &&
            filePath != null &&
            filePath.isNotEmpty &&
            await File(filePath).exists();

        if (canStreamFromDisk) {
          final file = File(filePath);
          final stat = await file.stat();
          final progress = TransferProgressState(
            totalBytes: stat.size,
            clock: _clock,
          );
          final sessionId = const Uuid().v4();
          final streamDeviceId = await _resolveTransferDeviceId();
          if (_uploadCancelled || cancelToken.isCancelled || _disposed) break;
          _uploadingFileName = picked.name;
          _uploadProgress = progress;
          _uploadPhase = UploadPhase.connecting;
          _activeStreamSessionId = sessionId;
          _activeStreamDeviceId = streamDeviceId;
          _notify();

          await client.uploadStream(
            sessionId: sessionId,
            deviceId: streamDeviceId,
            fileName: picked.name,
            length: stat.size,
            openRead: (start, end) => file.openRead(start, end),
            rootId: _rootId,
            subPath: subPath,
            cancelToken: cancelToken,
            onPhase: (phase) {
              if (_disposed) return;
              _uploadPhase = phase;
              _notify();
            },
            onProgress: (confirmed) {
              if (_disposed) return;
              if (progress.update(confirmed, stat.size)) {
                _notify();
              }
            },
          );
          _activeStreamSessionId = null;
          _activeStreamDeviceId = null;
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

        final progress = TransferProgressState(
          totalBytes: bytes.length,
          clock: _clock,
        );
        _uploadingFileName = picked.name;
        _uploadProgress = progress;
        _uploadPhase = UploadPhase.sending;
        _notify();

        final expectedSha = await computeSha256Hex(bytes);
        if (_disposed || _uploadCancelled || cancelToken.isCancelled) break;

        if (bytes.length > resumableThresholdBytes) {
          await client.uploadFileResumable(
            fileName: picked.name,
            bytes: bytes,
            expectedSha256: expectedSha,
            rootId: _rootId,
            deviceId: deviceId,
            subPath: subPath,
            cancelToken: cancelToken,
            onProgress: (sent, total) {
              if (_disposed) return;
              if (progress.update(sent, total)) {
                _notify();
              }
            },
          );
        } else {
          final totalFallback = bytes.length;
          await client.uploadInboundFile(
            fileName: picked.name,
            bytes: bytes,
            expectedSha256: expectedSha,
            rootId: _rootId,
            deviceId: deviceId,
            subPath: subPath,
            cancelToken: cancelToken,
            onSendProgress: (sent, total) {
              if (_disposed) return;
              if (progress.update(sent, total > 0 ? total : totalFallback)) {
                _notify();
              }
            },
          );
        }
        uploadedCount++;
        lastUploadedName = picked.name;
      }

      if (uploadedCount > 0 && !_disposed) {
        await fetchDirectory();
      }

      return UploadOutcome(
        uploadedCount: uploadedCount,
        unreadableCount: unreadableCount,
        lastUploadedName: lastUploadedName,
        cancelled: _uploadCancelled || cancelToken.isCancelled,
      );
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel ||
          _uploadCancelled ||
          cancelToken.isCancelled) {
        if (!_disposed && uploadedCount > 0) {
          await fetchDirectory();
        }
        return UploadOutcome(
          uploadedCount: uploadedCount,
          unreadableCount: unreadableCount,
          lastUploadedName: lastUploadedName,
          cancelled: true,
        );
      }
      return UploadOutcome(
        uploadedCount: uploadedCount,
        unreadableCount: unreadableCount,
        lastUploadedName: lastUploadedName,
        errorMessage: friendlyPcError(e),
      );
    } catch (e) {
      if (_uploadCancelled || cancelToken.isCancelled) {
        return UploadOutcome(
          uploadedCount: uploadedCount,
          unreadableCount: unreadableCount,
          lastUploadedName: lastUploadedName,
          cancelled: true,
        );
      }
      return UploadOutcome(
        uploadedCount: uploadedCount,
        unreadableCount: unreadableCount,
        lastUploadedName: lastUploadedName,
        errorMessage: friendlyPcError(e),
      );
    } finally {
      _isUploading = false;
      _uploadingFileName = null;
      _uploadProgress = null;
      _uploadPhase = null;
      _uploadCancelToken = null;
      _activeStreamSessionId = null;
      _activeStreamDeviceId = null;
      _notify();
    }
  }

  Future<CrudOutcome> createFolder(String name) async {
    if (!canUpload || _isCreatingFolder) return const CrudOutcome();
    _isCreatingFolder = true;
    _notify();
    try {
      await client.createDirectory(
        _rootId,
        subPath: _currentPath.isEmpty ? null : _currentPath,
        name: name,
        deviceId: deviceId,
      );
      if (!_disposed) {
        await fetchDirectory();
      }
      return CrudOutcome(
        success: true,
        message: tr('Pasta "{name}" criada.', {'name': name}),
      );
    } catch (e) {
      return CrudOutcome(
        errorMessage: tr('Erro ao criar pasta: {error}', {
          'error': friendlyPcError(e),
        }),
      );
    } finally {
      _isCreatingFolder = false;
      _notify();
    }
  }

  Future<CrudOutcome> renameItem(
    DirectoryBrowseItem item,
    String newName,
  ) async {
    final key = fileKey(item);
    if (!canUpload || _busyItemKeys.contains(key)) return const CrudOutcome();
    _busyItemKeys.add(key);
    _notify();
    try {
      await client.renameItem(
        _rootId,
        relativePath: item.relativePath,
        newName: newName,
        deviceId: deviceId,
      );
      if (!_disposed) {
        await fetchDirectory();
      }
      return CrudOutcome(
        success: true,
        message: tr('Renomeado para "{name}".', {'name': newName}),
      );
    } catch (e) {
      return CrudOutcome(
        errorMessage: tr('Erro ao renomear: {error}', {
          'error': friendlyPcError(e),
        }),
      );
    } finally {
      _busyItemKeys.remove(key);
      _notify();
    }
  }

  Future<CrudOutcome> deleteItem(DirectoryBrowseItem item) async {
    final key = fileKey(item);
    if (!canUpload || _busyItemKeys.contains(key)) return const CrudOutcome();
    _busyItemKeys.add(key);
    _notify();
    try {
      await client.deleteItem(
        _rootId,
        relativePath: item.relativePath,
        deviceId: deviceId,
      );
      if (!_disposed) {
        await fetchDirectory();
      }
      return CrudOutcome(
        success: true,
        message: tr('"{name}" movido para a Lixeira.', {'name': item.name}),
      );
    } catch (e) {
      return CrudOutcome(
        errorMessage: tr('Erro ao excluir: {error}', {
          'error': friendlyPcError(e),
        }),
      );
    } finally {
      _busyItemKeys.remove(key);
      _notify();
    }
  }

  Future<CrudOutcome> openFileOnPc(DirectoryBrowseItem item) async {
    if (item.isDirectory) return const CrudOutcome();
    final key = fileKey(item);
    if (_busyItemKeys.contains(key)) return const CrudOutcome();
    _busyItemKeys.add(key);
    _notify();
    try {
      await client.openFileOnPc(
        _rootId,
        relativePath: item.relativePath,
        deviceId: deviceId,
      );
      return CrudOutcome(
        success: true,
        message: tr('Abrindo "{name}" no PC...', {'name': item.name}),
      );
    } catch (e) {
      return CrudOutcome(
        errorMessage: tr('Não foi possível abrir no PC: {error}', {
          'error': friendlyPcError(e),
        }),
      );
    } finally {
      _busyItemKeys.remove(key);
      _notify();
    }
  }

  Future<BatchPasteOutcome> pasteHere({String conflictPolicy = 'fail'}) async {
    if (!canPasteHere) return const BatchPasteOutcome();
    final mode = _clipboardMode!;
    final sourceRoot = _clipboardSourceRootId ?? _rootId;
    final paths = List<String>.of(_clipboardPaths);

    _isBatchBusy = true;
    _activeBatchOperation = RemoteBatchOperation.pasting;
    _batchBusyPaths
      ..clear()
      ..addAll(paths);
    _notify();

    try {
      final destSubPath = _currentPath.isEmpty ? null : _currentPath;
      final response = mode == RemoteFileClipboardMode.cut
          ? await client.moveBatch(
              _rootId,
              sourceRootId: sourceRoot,
              paths: paths,
              destinationSubPath: destSubPath,
              conflictPolicy: conflictPolicy,
              deviceId: deviceId,
            )
          : await client.copyBatch(
              _rootId,
              sourceRootId: sourceRoot,
              paths: paths,
              destinationSubPath: destSubPath,
              conflictPolicy: conflictPolicy,
              deviceId: deviceId,
            );

      final rawResults = (response['results'] as List?) ?? const [];
      int succeeded = (response['succeeded'] as num?)?.toInt() ?? 0;
      int failed = (response['failed'] as num?)?.toInt() ?? 0;
      bool hasConflicts = false;

      if (rawResults.isNotEmpty) {
        int countedOk = 0;
        int countedFail = 0;
        for (final entry in rawResults) {
          if (entry is Map) {
            final ok = entry['success'] == true;
            if (ok) {
              countedOk++;
            } else {
              countedFail++;
              if (entry['errorCode'] == 'ALREADY_EXISTS') {
                hasConflicts = true;
              }
            }
          }
        }
        succeeded = countedOk;
        failed = countedFail;
      }

      if (hasConflicts && conflictPolicy == 'fail') {
        return BatchPasteOutcome(
          success: false,
          succeededCount: succeeded,
          failedCount: failed,
          hasConflicts: true,
        );
      }

      if (failed == 0 && mode == RemoteFileClipboardMode.cut) {
        _clipboardMode = null;
        _clipboardSourceRootId = null;
        _clipboardPaths = const [];
      }

      if (!_disposed && succeeded > 0) {
        await fetchDirectory();
      }

      if (failed == 0) {
        return BatchPasteOutcome(
          success: true,
          succeededCount: succeeded,
          message: mode == RemoteFileClipboardMode.cut
              ? tr('{count} item(ns) movido(s).', {'count': '$succeeded'})
              : tr('{count} item(ns) copiado(s).', {'count': '$succeeded'}),
        );
      }

      return BatchPasteOutcome(
        success: succeeded > 0,
        succeededCount: succeeded,
        failedCount: failed,
        message: succeeded > 0
            ? tr('{succeeded} concluído(s), {failed} falha(s).', {
                'succeeded': '$succeeded',
                'failed': '$failed',
              })
            : null,
        errorMessage: succeeded == 0
            ? tr('Não foi possível colar os itens selecionados.')
            : null,
      );
    } catch (e) {
      return BatchPasteOutcome(
        errorMessage: tr('Erro ao colar: {error}', {
          'error': friendlyPcError(e),
        }),
      );
    } finally {
      _isBatchBusy = false;
      _activeBatchOperation = null;
      _batchBusyPaths.clear();
      _notify();
    }
  }

  Future<DownloadOutcome> downloadArchive(
    List<String> relativePaths, {
    String? suggestedFileName,
  }) async {
    final normalized = relativePaths
        .map((p) => p.trim())
        .where((p) => p.isNotEmpty)
        .toList();
    if (normalized.isEmpty || _isBatchBusy) {
      return const DownloadOutcome(fileName: 'archive.zip');
    }

    final fileName =
        suggestedFileName ??
        (normalized.length == 1
            ? '${normalized.first.split('/').last.split('\\').last}.zip'
            : 'arquivos_${normalized.length}.zip');

    _isBatchBusy = true;
    _activeBatchOperation = RemoteBatchOperation.downloadingZip;
    _batchBusyPaths
      ..clear()
      ..addAll(normalized);
    _notify();
    try {
      final result = await client.downloadArchive(
        _rootId,
        paths: normalized,
        deviceId: deviceId,
      );
      final saveFn = saveFile ?? _defaultSaveFile;
      final savedPath = await saveFn(fileName, result.bytes);
      if (savedPath == null) {
        return DownloadOutcome(fileName: fileName, cancelled: true);
      }
      if (!_disposed) {
        _selectedPaths.clear();
      }
      return DownloadOutcome(fileName: fileName, savedPath: savedPath);
    } catch (e) {
      return DownloadOutcome(
        fileName: fileName,
        errorMessage: tr('Erro ao baixar ZIP: {error}', {
          'error': friendlyPcError(e),
        }),
      );
    } finally {
      _isBatchBusy = false;
      _activeBatchOperation = null;
      _batchBusyPaths.clear();
      _notify();
    }
  }

  Future<BatchDeleteOutcome> retryFailedDeletes() {
    if (_lastDeleteFailedPaths.isEmpty) {
      return Future.value(const BatchDeleteOutcome());
    }
    return deleteSelected(
      overridePaths: List<String>.of(_lastDeleteFailedPaths),
    );
  }

  Future<BatchDeleteOutcome> deleteSelected({
    List<String>? overridePaths,
  }) async {
    final paths = overridePaths ?? _selectedPaths.toList();
    if (!canUpload || paths.isEmpty || _isBatchBusy) {
      return const BatchDeleteOutcome();
    }
    _isBatchBusy = true;
    _activeBatchOperation = RemoteBatchOperation.deleting;
    _batchBusyPaths
      ..clear()
      ..addAll(paths);
    _notify();
    try {
      final result = await client.deleteBatch(
        _rootId,
        paths: paths,
        deviceId: deviceId,
      );

      int deletedCount = 0;
      final failedPaths = <String>[];
      final rawResults = result['results'];

      if (rawResults is List) {
        for (final entry in rawResults) {
          if (entry is Map) {
            final ok = entry['success'] == true;
            final rel = (entry['relativePath'] ?? '').toString();
            if (ok) {
              deletedCount++;
            } else if (rel.isNotEmpty) {
              failedPaths.add(rel);
            }
          }
        }
      } else {
        final deleted = result['deleted'];
        final failed = result['failed'];
        if (deleted is List) {
          deletedCount = deleted.length;
        } else if (deleted is num) {
          deletedCount = deleted.toInt();
        }
        if (failed is List) {
          for (final item in failed) {
            if (item is String && item.isNotEmpty) {
              failedPaths.add(item);
            } else if (item is Map) {
              final rel = (item['relativePath'] ?? item['path'] ?? '')
                  .toString();
              if (rel.isNotEmpty) failedPaths.add(rel);
            }
          }
        } else if (failed is num && failed.toInt() > 0) {
          failedPaths.addAll(paths.take(failed.toInt()));
        }
      }

      if (failedPaths.isEmpty) {
        _selectedPaths.clear();
        _lastDeleteFailedPaths = const [];
        _lastDeleteFailureSummary = null;
      } else {
        _selectedPaths
          ..clear()
          ..addAll(failedPaths);
        _lastDeleteFailedPaths = List.unmodifiable(failedPaths);
        _lastDeleteFailureSummary = deletedCount > 0
            ? tr('{deleted} movido(s), {failed} falha(s).', {
                'deleted': '$deletedCount',
                'failed': '${failedPaths.length}',
              })
            : tr('Não foi possível excluir {failed} item(ns).', {
                'failed': '${failedPaths.length}',
              });
      }

      if (!_disposed) {
        await fetchDirectory();
      }

      if (failedPaths.isEmpty) {
        return BatchDeleteOutcome(
          success: true,
          deletedCount: deletedCount,
          message: tr('{count} item(ns) movido(s) para a Lixeira.', {
            'count': '$deletedCount',
          }),
        );
      }

      return BatchDeleteOutcome(
        success: deletedCount > 0,
        deletedCount: deletedCount,
        failedPaths: List.unmodifiable(failedPaths),
        message: deletedCount > 0 ? _lastDeleteFailureSummary : null,
        errorMessage: deletedCount == 0
            ? tr('Erro ao excluir itens selecionados.')
            : null,
      );
    } catch (e) {
      return BatchDeleteOutcome(
        errorMessage: tr('Erro ao excluir: {error}', {
          'error': friendlyPcError(e),
        }),
      );
    } finally {
      _isBatchBusy = false;
      _activeBatchOperation = null;
      _batchBusyPaths.clear();
      _notify();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _resetThumbnailQueue();
    for (final token in _downloadCancelTokens.values) {
      if (!token.isCancelled) token.cancel('disposed');
    }
    _downloadCancelTokens.clear();
    if (_uploadCancelToken != null && !_uploadCancelToken!.isCancelled) {
      _uploadCancelToken!.cancel('disposed');
    }
    final sessionId = _activeStreamSessionId;
    final cancelDeviceId = _resolveCancelDeviceId();
    _activeStreamSessionId = null;
    _activeStreamDeviceId = null;
    if (sessionId != null) {
      unawaited(
        client.cancelStreamUpload(sessionId, cancelDeviceId).catchError((_) {}),
      );
    }
    super.dispose();
  }
}
