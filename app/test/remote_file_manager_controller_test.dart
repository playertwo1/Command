import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:command/core/core.dart';
import 'package:command/src/transfers/async_sha256.dart';
import 'package:command/src/transfers/remote_file_manager_controller.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeFileManagerClient extends CommandClient {
  _FakeFileManagerClient() : super(baseUrl: 'http://127.0.0.1:4787');

  final List<String> browseCalls = [];
  final List<String> uploadStreamFiles = [];
  final List<String> uploadStreamSessions = [];
  final List<String> uploadStreamDeviceIds = [];
  final List<String> uploadResumableFiles = [];
  final List<String> uploadInboundFiles = [];
  final List<String> cancelledStreamSessions = [];
  final List<String> cancelledStreamDeviceIds = [];
  final List<String> createdFolders = [];
  final List<String> renamedItems = [];
  final List<String> deletedItems = [];
  final List<String> openedOnPc = [];
  final List<String> thumbnailRequests = [];
  final List<String> copyBatchCalls = [];
  final List<String> moveBatchCalls = [];
  Future<Map<String, dynamic>> Function(String rootId, List<String> paths)?
  onDeleteBatch;
  Future<Map<String, dynamic>> Function(
    String rootId,
    String? sourceRootId,
    List<String> paths,
    String conflictPolicy,
  )?
  onCopyBatch;
  Future<Uint8List?> Function(String rootId, String relativePath)?
  onGetThumbnail;

  List<DirectoryBrowseItem> nextItems = const [];
  FileDownloadData Function(
    String relativePath,
    CancelToken? cancelToken,
    void Function(int, int)? onProgress,
  )?
  onDownload;
  Future<void> Function(
    String sessionId,
    CancelToken? cancelToken,
    void Function(int)? onProgress,
  )?
  onUploadStream;
  Future<void> Function(
    String sessionId,
    String deviceId,
    CancelToken? cancelToken,
    void Function(int)? onProgress,
    void Function(UploadPhase)? onPhase,
  )?
  onUploadStreamDetailed;
  Future<void> Function()? onCreateFolderDelay;
  Future<void> Function()? onRenameDelay;
  Future<void> Function()? onDeleteDelay;

  @override
  Future<List<DestinationFolder>> listDestinations() async => const [
    DestinationFolder(id: 'movies', name: 'Filmes', icon: 'movie'),
  ];

  @override
  Future<DirectoryBrowseResult> browseDirectory(
    String rootId, {
    String? subPath,
    String? deviceId,
  }) async {
    browseCalls.add('$rootId::${subPath ?? ''}');
    return DirectoryBrowseResult(
      rootId: rootId,
      currentPath: subPath ?? '',
      items: nextItems,
    );
  }

  @override
  Future<FileDownloadData> downloadNestedFile(
    String relativePath, {
    String rootId = 'outbound',
    String? deviceId,
    int? offset,
    int? length,
    CancelToken? cancelToken,
    void Function(int, int)? onReceiveProgress,
  }) async {
    if (onDownload != null) {
      return onDownload!(relativePath, cancelToken, onReceiveProgress);
    }
    final bytes = Uint8List.fromList([1, 2, 3, 4]);
    final sha = await computeSha256Hex(bytes);
    onReceiveProgress?.call(bytes.length, bytes.length);
    return FileDownloadData(
      fileName: relativePath.split('/').last,
      bytes: bytes,
      checksumSha256: sha,
    );
  }

  @override
  Future<ChunkUploadResponse> uploadStream({
    required String sessionId,
    required String deviceId,
    required String fileName,
    required int length,
    required Stream<List<int>> Function(int start, int end) openRead,
    required String rootId,
    String? subPath,
    String? conflictPolicy,
    int confirmedOffset = 0,
    required CancelToken cancelToken,
    void Function(int confirmedBytes)? onProgress,
    void Function(UploadPhase phase)? onPhase,
  }) async {
    uploadStreamFiles.add(fileName);
    uploadStreamSessions.add(sessionId);
    uploadStreamDeviceIds.add(deviceId);
    if (onUploadStreamDetailed != null) {
      await onUploadStreamDetailed!(
        sessionId,
        deviceId,
        cancelToken,
        onProgress,
        onPhase,
      );
    } else if (onUploadStream != null) {
      await onUploadStream!(sessionId, cancelToken, onProgress);
    } else {
      onProgress?.call(length);
    }
    return ChunkUploadResponse(
      success: true,
      uploadId: sessionId,
      fileName: fileName,
      bytesReceived: length,
      isComplete: true,
    );
  }

  @override
  Future<void> cancelStreamUpload(String sessionId, String deviceId) async {
    cancelledStreamSessions.add(sessionId);
    cancelledStreamDeviceIds.add(deviceId);
  }

  @override
  Future<Map<String, dynamic>> openFileOnPc(
    String rootId, {
    required String relativePath,
    String? deviceId,
  }) async {
    openedOnPc.add('$rootId::$relativePath');
    return {'openedPath': relativePath};
  }

  @override
  Future<Uint8List?> getFileThumbnail(
    String rootId, {
    required String relativePath,
    int maxDimension = 128,
    String? deviceId,
    CancelToken? cancelToken,
  }) async {
    thumbnailRequests.add('$rootId::$relativePath');
    if (onGetThumbnail != null) {
      return onGetThumbnail!(rootId, relativePath);
    }
    return Uint8List.fromList([0x89, 0x50, 0x4E, 0x47]);
  }

  @override
  Future<Map<String, dynamic>> copyBatch(
    String rootId, {
    String? sourceRootId,
    required List<String> paths,
    String? destinationSubPath,
    String conflictPolicy = 'fail',
    String? deviceId,
  }) async {
    copyBatchCalls.add(
      '$sourceRootId->$rootId:$conflictPolicy:${paths.join(",")}',
    );
    if (onCopyBatch != null) {
      return onCopyBatch!(rootId, sourceRootId, paths, conflictPolicy);
    }
    return {
      'total': paths.length,
      'succeeded': paths.length,
      'failed': 0,
      'results': [
        for (final p in paths)
          {'sourcePath': p, 'destinationPath': p, 'success': true},
      ],
    };
  }

  @override
  Future<Map<String, dynamic>> moveBatch(
    String rootId, {
    String? sourceRootId,
    required List<String> paths,
    String? destinationSubPath,
    String conflictPolicy = 'fail',
    String? deviceId,
  }) async {
    moveBatchCalls.add(
      '$sourceRootId->$rootId:$conflictPolicy:${paths.join(",")}',
    );
    return {
      'total': paths.length,
      'succeeded': paths.length,
      'failed': 0,
      'results': [
        for (final p in paths)
          {'sourcePath': p, 'destinationPath': p, 'success': true},
      ],
    };
  }

  @override
  Future<Map<String, dynamic>> deleteBatch(
    String rootId, {
    required List<String> paths,
    String? deviceId,
  }) async {
    if (onDeleteBatch != null) {
      return onDeleteBatch!(rootId, paths);
    }
    return {
      'total': paths.length,
      'deleted': paths.length,
      'failed': 0,
      'results': [
        for (final p in paths) {'relativePath': p, 'success': true},
      ],
    };
  }

  @override
  Future<ChunkUploadResponse> uploadFileResumable({
    required String fileName,
    required Uint8List bytes,
    String? expectedSha256,
    String? rootId,
    String? deviceId,
    String? subPath,
    String? requestId,
    String? uploadId,
    CancelToken? cancelToken,
    void Function(int sent, int total)? onProgress,
    int chunkSize = 2 * 1024 * 1024,
  }) async {
    uploadResumableFiles.add(fileName);
    onProgress?.call(bytes.length, bytes.length);
    return ChunkUploadResponse(
      success: true,
      uploadId: uploadId ?? 'resumable-1',
      fileName: fileName,
      bytesReceived: bytes.length,
      isComplete: true,
    );
  }

  @override
  Future<UploadTransferResult> uploadInboundFile({
    required String fileName,
    required Uint8List bytes,
    String? expectedSha256,
    String rootId = 'inbound',
    String? deviceId,
    String? subPath,
    String? conflictPolicy,
    String? requestId,
    CancelToken? cancelToken,
    void Function(int sent, int total)? onSendProgress,
  }) async {
    uploadInboundFiles.add(fileName);
    onSendProgress?.call(bytes.length, bytes.length);
    return const UploadTransferResult(success: true);
  }

  @override
  Future<DirectoryBrowseItem> createDirectory(
    String rootId, {
    String? subPath,
    required String name,
    String? deviceId,
  }) async {
    if (onCreateFolderDelay != null) {
      await onCreateFolderDelay!();
    }
    createdFolders.add('$rootId/${subPath ?? ''}/$name');
    return DirectoryBrowseItem(
      name: name,
      relativePath: subPath == null ? name : '$subPath/$name',
      isDirectory: true,
      sizeBytes: 0,
      extension: '',
      modifiedAtUtc: DateTime.utc(2026, 1, 1),
    );
  }

  @override
  Future<DirectoryBrowseItem> renameItem(
    String rootId, {
    required String relativePath,
    required String newName,
    String? deviceId,
  }) async {
    if (onRenameDelay != null) {
      await onRenameDelay!();
    }
    renamedItems.add('$relativePath->$newName');
    return DirectoryBrowseItem(
      name: newName,
      relativePath: newName,
      isDirectory: false,
      sizeBytes: 12,
      extension: '.txt',
      modifiedAtUtc: DateTime.utc(2026, 1, 1),
    );
  }

  @override
  Future<void> deleteItem(
    String rootId, {
    required String relativePath,
    String? deviceId,
  }) async {
    deletedItems.add(relativePath);
  }
}

void main() {
  group('TransferProgressState', () {
    test(
      'throttles UI notifications to 100 ms, emits completion immediately, and computes 250 ms EWMA speed',
      () {
        var now = DateTime.utc(2026, 12, 20, 12, 0, 0);
        final state = TransferProgressState(totalBytes: 1000, clock: () => now);

        // 20 ms elapsed -> throttled (false)
        now = now.add(const Duration(milliseconds: 20));
        expect(state.update(100, 1000), isFalse);
        expect(state.transferredBytes, 100);
        expect(state.bytesPerSecond, isNull);

        // 100 ms total elapsed -> emits (true)
        now = now.add(const Duration(milliseconds: 80));
        expect(state.update(200, 1000), isTrue);

        // 150 ms after last notify -> throttled at +50 ms
        now = now.add(const Duration(milliseconds: 50));
        expect(state.update(300, 1000), isFalse);

        // 250 ms total elapsed -> speed sampled + UI notified
        now = now.add(const Duration(milliseconds: 100));
        expect(state.update(500, 1000), isTrue);
        expect(state.bytesPerSecond, closeTo(2000.0, 0.1));

        // Completion within 10 ms still bypasses 100 ms throttle
        now = now.add(const Duration(milliseconds: 10));
        expect(state.update(1000, 1000), isTrue);
        expect(state.percent, 100);
      },
    );

    test('handles unknown total length (total <= 0) every 100 ms', () {
      var now = DateTime.utc(2026, 12, 20, 12, 0, 0);
      final state = TransferProgressState(totalBytes: 0, clock: () => now);

      now = now.add(const Duration(milliseconds: 40));
      expect(state.update(512, 0), isFalse);
      expect(state.fraction, isNull);

      now = now.add(const Duration(milliseconds: 60));
      expect(state.update(1024, 0), isTrue);
      expect(state.fraction, isNull);
    });
  });

  group('RemoteFileManagerController', () {
    test('navigates roots, subfolders, crumbs, and up cleanly', () async {
      final client = _FakeFileManagerClient();
      final controller = RemoteFileManagerController(client: client);
      addTearDown(controller.dispose);

      await controller.initialize();
      expect(controller.rootId, 'outbound');
      expect(controller.canUpload, isFalse);

      await controller.selectRoot('inbound');
      expect(controller.canUpload, isTrue);

      await controller.navigateToSubfolder('a/b/c');
      expect(controller.currentPath, 'a/b/c');

      await controller.navigateUp();
      expect(controller.currentPath, 'a/b');

      await controller.navigateToCrumbIndex(0);
      expect(controller.currentPath, 'a');

      await controller.navigateToCrumbIndex(-1);
      expect(controller.currentPath, '');
    });

    test(
      'verifies async SHA-256 on download, rejects mismatch, and throttles high-frequency progress',
      () async {
        var now = DateTime.utc(2026, 12, 20, 12, 0, 0);
        final client = _FakeFileManagerClient();
        final payload = Uint8List.fromList(
          List<int>.generate(1024, (i) => i % 256),
        );
        final validSha = await computeSha256Hex(payload);

        client.onDownload = (path, token, onProgress) {
          // Fire 200 callbacks across 400 ms (2 ms apart)
          for (var i = 1; i <= 200; i++) {
            now = now.add(const Duration(milliseconds: 2));
            onProgress?.call((payload.length * i) ~/ 200, payload.length);
          }
          return FileDownloadData(
            fileName: 'sample.bin',
            bytes: payload,
            checksumSha256: validSha,
          );
        };

        final controller = RemoteFileManagerController(
          client: client,
          clock: () => now,
          saveFile: (name, bytes) async => '/tmp/$name',
        );
        addTearDown(controller.dispose);

        var notifications = 0;
        controller.addListener(() => notifications++);

        final item = DirectoryBrowseItem(
          name: 'sample.bin',
          relativePath: 'sample.bin',
          isDirectory: false,
          sizeBytes: payload.length,
          extension: '.bin',
          modifiedAtUtc: DateTime.utc(2026, 1, 1),
        );

        final outcome = await controller.downloadFile(item);
        expect(outcome?.succeeded, isTrue);
        expect(outcome?.savedPath, '/tmp/sample.bin');
        // 200 progress callbacks over 400 ms must notify far fewer than 200 times
        expect(notifications, lessThan(15));

        // Mismatch SHA-256 fails download
        client.onDownload = (path, token, onProgress) => FileDownloadData(
          fileName: 'bad.bin',
          bytes: payload,
          checksumSha256: '0' * 64,
        );
        final badOutcome = await controller.downloadFile(item);
        expect(badOutcome?.succeeded, isFalse);
        expect(badOutcome?.errorMessage, contains('SHA-256'));
      },
    );

    test(
      'routes disk-path uploads to uploadStream, >4 MiB buffers to uploadFileResumable, and small buffers to uploadInboundFile',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('rfm_stream_');
        addTearDown(() => tempDir.delete(recursive: true));
        final diskFile = File('${tempDir.path}/video.mp4');
        await diskFile.writeAsBytes(Uint8List.fromList([10, 20, 30, 40]));

        final largeBytes = Uint8List(
          RemoteFileManagerController.resumableThresholdBytes + 1,
        );
        final smallBytes = Uint8List.fromList([1, 2, 3]);

        final client = _FakeFileManagerClient();
        final controller = RemoteFileManagerController(
          client: client,
          initialRootId: 'inbound',
          pickFiles: () async => [
            PlatformFile(
              name: 'video.mp4',
              size: 4,
              path: diskFile.path,
              bytes: null,
            ),
            PlatformFile(
              name: 'archive.zip',
              size: largeBytes.length,
              bytes: largeBytes,
            ),
            PlatformFile(
              name: 'notes.txt',
              size: smallBytes.length,
              bytes: smallBytes,
            ),
            PlatformFile(name: 'missing.bin', size: 10),
          ],
        );
        addTearDown(controller.dispose);

        final outcome = await controller.uploadFiles();
        expect(outcome?.uploadedCount, 3);
        expect(outcome?.unreadableCount, 1);
        expect(client.uploadStreamFiles, ['video.mp4']);
        expect(client.uploadResumableFiles, ['archive.zip']);
        expect(client.uploadInboundFiles, ['notes.txt']);
      },
    );

    test(
      'cancels active stream upload and guards notifications after dispose',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('rfm_cancel_');
        addTearDown(() => tempDir.delete(recursive: true));
        final diskFile = File('${tempDir.path}/movie.mkv');
        await diskFile.writeAsBytes(Uint8List.fromList([1, 2, 3, 4]));

        final started = Completer<void>();
        final finish = Completer<void>();
        void Function(int)? capturedProgress;

        final client = _FakeFileManagerClient()
          ..onUploadStream = (sessionId, cancelToken, onProgress) async {
            capturedProgress = onProgress;
            started.complete();
            await finish.future;
          };

        final controller = RemoteFileManagerController(
          client: client,
          initialRootId: 'inbound',
          deviceId: 'dev-1',
          pickFiles: () async => [
            PlatformFile(name: 'movie.mkv', size: 4, path: diskFile.path),
          ],
        );

        final uploadFuture = controller.uploadFiles();
        await started.future;

        controller.cancelUpload();
        expect(client.cancelledStreamSessions, hasLength(1));

        // Disposing while in-flight must not throw if a late progress fires
        controller.dispose();
        expect(() => capturedProgress?.call(4), returnsNormally);
        finish.complete();
        await uploadFuture;
      },
    );

    test(
      'executes createFolder, renameItem, and deleteItem CRUD RPCs',
      () async {
        final client = _FakeFileManagerClient();
        final controller = RemoteFileManagerController(
          client: client,
          initialRootId: 'inbound',
        );
        addTearDown(controller.dispose);

        final item = DirectoryBrowseItem(
          name: 'old.txt',
          relativePath: 'old.txt',
          isDirectory: false,
          sizeBytes: 12,
          extension: '.txt',
          modifiedAtUtc: DateTime.utc(2026, 1, 1),
        );

        final createRes = await controller.createFolder('Docs');
        expect(createRes.success, isTrue);
        expect(client.createdFolders, ['inbound//Docs']);

        final renameRes = await controller.renameItem(item, 'new.txt');
        expect(renameRes.success, isTrue);
        expect(client.renamedItems, ['old.txt->new.txt']);

        final deleteRes = await controller.deleteItem(item);
        expect(deleteRes.success, isTrue);
        expect(client.deletedItems, ['old.txt']);
      },
    );

    test(
      'defers isUploading until after file picker resolves with non-empty files',
      () async {
        final pickerCompleter = Completer<List<PlatformFile>>();
        final client = _FakeFileManagerClient();
        final controller = RemoteFileManagerController(
          client: client,
          initialRootId: 'inbound',
          pickFiles: () => pickerCompleter.future,
        );
        addTearDown(controller.dispose);

        final uploadFuture = controller.uploadFiles();
        // While OS file picker is open, upload banner MUST NOT activate
        expect(controller.isUploading, isFalse);

        // Concurrent uploadFiles call while picker is open is ignored
        final duplicate = await controller.uploadFiles();
        expect(duplicate, isNull);

        // Cancelling picker (empty list) never activates isUploading
        pickerCompleter.complete(const []);
        final outcome = await uploadFuture;
        expect(outcome?.uploadedCount, 0);
        expect(controller.isUploading, isFalse);
      },
    );

    test(
      'blocks duplicate createFolder, renameItem, and deleteItem while busy',
      () async {
        final createGate = Completer<void>();
        final renameGate = Completer<void>();
        final client = _FakeFileManagerClient();
        client.onCreateFolderDelay = () => createGate.future;
        client.onRenameDelay = () => renameGate.future;
        final controller = RemoteFileManagerController(
          client: client,
          initialRootId: 'inbound',
        );
        addTearDown(controller.dispose);

        final item = DirectoryBrowseItem(
          name: 'doc.txt',
          relativePath: 'doc.txt',
          isDirectory: false,
          sizeBytes: 10,
          extension: '.txt',
          modifiedAtUtc: DateTime.utc(2026, 1, 1),
        );

        final firstCreate = controller.createFolder('NewDir');
        expect(controller.isCreatingFolder, isTrue);
        final secondCreate = await controller.createFolder('NewDir2');
        expect(secondCreate.success, isFalse);
        createGate.complete();
        expect((await firstCreate).success, isTrue);
        expect(controller.isCreatingFolder, isFalse);
        expect(client.createdFolders, ['inbound//NewDir']);

        final firstRename = controller.renameItem(item, 'doc2.txt');
        expect(controller.isItemBusy(controller.fileKey(item)), isTrue);
        final duplicateDelete = await controller.deleteItem(item);
        expect(duplicateDelete.success, isFalse);
        renameGate.complete();
        expect((await firstRename).success, isTrue);
        expect(controller.isItemBusy(controller.fileKey(item)), isFalse);
        expect(client.renamedItems, ['doc.txt->doc2.txt']);
        expect(client.deletedItems, isEmpty);
      },
    );

    test(
      'sends hyphenated UUID v4 X-Upload-Session, persisted X-Device-Id, and tracks UploadPhase',
      () async {
        SharedPreferences.setMockInitialValues({});
        final tempDir = await Directory.systemTemp.createTemp('rfm_uuid_');
        addTearDown(() => tempDir.delete(recursive: true));
        final diskFile = File('${tempDir.path}/clip.mp4');
        await diskFile.writeAsBytes(
          Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8]),
        );

        final observedPhases = <UploadPhase?>[];
        final client = _FakeFileManagerClient()
          ..onUploadStreamDetailed =
              (sessionId, deviceId, cancelToken, onProgress, onPhase) async {
                onPhase?.call(UploadPhase.connecting);
                onPhase?.call(UploadPhase.sending);
                onProgress?.call(4);
                onPhase?.call(UploadPhase.validating);
                onProgress?.call(8);
                onPhase?.call(UploadPhase.done);
              };

        final controller = RemoteFileManagerController(
          client: client,
          initialRootId: 'inbound',
          pickFiles: () async => [
            PlatformFile(
              name: 'clip.mp4',
              size: 8,
              path: diskFile.path,
              bytes: null,
            ),
          ],
        );
        addTearDown(controller.dispose);
        controller.addListener(() {
          observedPhases.add(controller.uploadPhase);
        });

        await controller.uploadFiles();
        await controller.uploadFiles();

        final uuidV4Pattern = RegExp(
          r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
          caseSensitive: false,
        );
        expect(client.uploadStreamSessions, hasLength(2));
        expect(
          uuidV4Pattern.hasMatch(client.uploadStreamSessions[0]),
          isTrue,
          reason: 'X-Upload-Session must be a valid hyphenated UUID v4',
        );
        expect(
          client.uploadStreamSessions[0],
          isNot(client.uploadStreamSessions[1]),
        );

        // X-Device-Id is a persisted UUID v4 reused across uploads
        expect(client.uploadStreamDeviceIds, hasLength(2));
        expect(uuidV4Pattern.hasMatch(client.uploadStreamDeviceIds[0]), isTrue);
        expect(
          client.uploadStreamDeviceIds[0],
          client.uploadStreamDeviceIds[1],
        );

        // UploadPhase transitions were observed
        expect(observedPhases, contains(UploadPhase.connecting));
        expect(observedPhases, contains(UploadPhase.sending));
        expect(observedPhases, contains(UploadPhase.validating));
        expect(observedPhases, contains(UploadPhase.done));
      },
    );

    test(
      'filters visibleItems case-insensitively while preserving raw items and resets search on navigation',
      () async {
        SharedPreferences.setMockInitialValues({});
        final client = _FakeFileManagerClient()
          ..nextItems = [
            DirectoryBrowseItem(
              name: 'Reports',
              relativePath: 'Reports',
              isDirectory: true,
              sizeBytes: 0,
              extension: '',
              modifiedAtUtc: DateTime.utc(2026, 3, 1),
            ),
            DirectoryBrowseItem(
              name: 'Quarterly_Report.PDF',
              relativePath: 'Quarterly_Report.PDF',
              isDirectory: false,
              sizeBytes: 2048,
              extension: '.pdf',
              modifiedAtUtc: DateTime.utc(2026, 3, 2),
            ),
            DirectoryBrowseItem(
              name: 'notes.txt',
              relativePath: 'notes.txt',
              isDirectory: false,
              sizeBytes: 128,
              extension: '.txt',
              modifiedAtUtc: DateTime.utc(2026, 3, 3),
            ),
          ];

        final controller = RemoteFileManagerController(client: client);
        addTearDown(controller.dispose);
        await controller.initialize();

        expect(controller.hasActiveSearch, isFalse);
        expect(controller.items, hasLength(3));
        expect(controller.visibleItems, hasLength(3));

        controller.setSearchQuery('  rEpOrT ');
        expect(controller.hasActiveSearch, isTrue);
        expect(controller.items, hasLength(3));
        expect(controller.visibleItems.map((e) => e.name).toList(), [
          'Reports',
          'Quarterly_Report.PDF',
        ]);

        controller.setSearchQuery('nonexistent');
        expect(controller.visibleItems, isEmpty);
        expect(controller.items, hasLength(3));

        controller.clearSearch();
        expect(controller.searchQuery, isEmpty);
        expect(controller.hasActiveSearch, isFalse);
        expect(controller.visibleItems, hasLength(3));

        // Navigation clears active search across all navigation entry points.
        controller.setSearchQuery('notes');
        await controller.navigateToSubfolder('Reports/2026');
        expect(controller.searchQuery, isEmpty);

        controller.setSearchQuery('notes');
        await controller.navigateUp();
        expect(controller.searchQuery, isEmpty);

        controller.setSearchQuery('notes');
        await controller.navigateToCrumbIndex(-1);
        expect(controller.searchQuery, isEmpty);

        controller.setSearchQuery('notes');
        await controller.selectRoot('inbound');
        expect(controller.searchQuery, isEmpty);
      },
    );

    test(
      'sorts by name, type, modified, and size with direction toggling and directory-first tie-breaking',
      () async {
        SharedPreferences.setMockInitialValues({});
        final client = _FakeFileManagerClient()
          ..nextItems = [
            DirectoryBrowseItem(
              name: 'zeta_dir',
              relativePath: 'zeta_dir',
              isDirectory: true,
              sizeBytes: 0,
              extension: '',
              modifiedAtUtc: DateTime.utc(2026, 1, 10),
            ),
            DirectoryBrowseItem(
              name: 'Alpha_dir',
              relativePath: 'Alpha_dir',
              isDirectory: true,
              sizeBytes: 0,
              extension: '',
              modifiedAtUtc: DateTime.utc(2026, 5, 10),
            ),
            DirectoryBrowseItem(
              name: 'beta.txt',
              relativePath: 'beta.txt',
              isDirectory: false,
              sizeBytes: 500,
              extension: '.txt',
              modifiedAtUtc: DateTime.utc(2026, 2, 1),
            ),
            DirectoryBrowseItem(
              name: 'alpha.pdf',
              relativePath: 'alpha.pdf',
              isDirectory: false,
              sizeBytes: 5000,
              extension: '.pdf',
              modifiedAtUtc: DateTime.utc(2026, 4, 1),
            ),
            DirectoryBrowseItem(
              name: 'gamma.csv',
              relativePath: 'gamma.csv',
              isDirectory: false,
              sizeBytes: 100,
              extension: '.csv',
              modifiedAtUtc: DateTime.utc(2026, 6, 1),
            ),
          ];

        final controller = RemoteFileManagerController(client: client);
        addTearDown(controller.dispose);
        await controller.initialize();

        // Default: name ascending, directories first.
        expect(controller.sortField, RemoteFileSortField.name);
        expect(controller.sortAscending, isTrue);
        expect(controller.visibleItems.map((e) => e.name).toList(), [
          'Alpha_dir',
          'zeta_dir',
          'alpha.pdf',
          'beta.txt',
          'gamma.csv',
        ]);

        // Re-selecting name flips to descending (directories still first).
        controller.selectSortField(RemoteFileSortField.name);
        expect(controller.sortField, RemoteFileSortField.name);
        expect(controller.sortAscending, isFalse);
        expect(controller.visibleItems.map((e) => e.name).toList(), [
          'zeta_dir',
          'Alpha_dir',
          'gamma.csv',
          'beta.txt',
          'alpha.pdf',
        ]);

        // Switching to size defaults to descending; folders stay A->Z by tie-breaker.
        controller.selectSortField(RemoteFileSortField.size);
        expect(controller.sortField, RemoteFileSortField.size);
        expect(controller.sortAscending, isFalse);
        expect(controller.visibleItems.map((e) => e.name).toList(), [
          'Alpha_dir',
          'zeta_dir',
          'alpha.pdf',
          'beta.txt',
          'gamma.csv',
        ]);

        // Re-selecting size flips to ascending.
        controller.selectSortField(RemoteFileSortField.size);
        expect(controller.sortAscending, isTrue);
        expect(controller.visibleItems.map((e) => e.name).toList(), [
          'Alpha_dir',
          'zeta_dir',
          'gamma.csv',
          'beta.txt',
          'alpha.pdf',
        ]);

        // Switching to modified defaults to descending (newest first).
        controller.selectSortField(RemoteFileSortField.modified);
        expect(controller.sortField, RemoteFileSortField.modified);
        expect(controller.sortAscending, isFalse);
        expect(controller.visibleItems.map((e) => e.name).toList(), [
          'Alpha_dir',
          'zeta_dir',
          'gamma.csv',
          'alpha.pdf',
          'beta.txt',
        ]);

        // Re-selecting modified flips to ascending (oldest first).
        controller.selectSortField(RemoteFileSortField.modified);
        expect(controller.sortAscending, isTrue);
        expect(controller.visibleItems.map((e) => e.name).toList(), [
          'zeta_dir',
          'Alpha_dir',
          'beta.txt',
          'alpha.pdf',
          'gamma.csv',
        ]);

        // Switching to type defaults to ascending (.csv, .pdf, .txt); folders stay A->Z.
        controller.selectSortField(RemoteFileSortField.type);
        expect(controller.sortField, RemoteFileSortField.type);
        expect(controller.sortAscending, isTrue);
        expect(controller.visibleItems.map((e) => e.name).toList(), [
          'Alpha_dir',
          'zeta_dir',
          'gamma.csv',
          'alpha.pdf',
          'beta.txt',
        ]);

        // Re-selecting type flips to descending (.txt, .pdf, .csv); folders stay A->Z.
        controller.selectSortField(RemoteFileSortField.type);
        expect(controller.sortAscending, isFalse);
        expect(controller.visibleItems.map((e) => e.name).toList(), [
          'Alpha_dir',
          'zeta_dir',
          'beta.txt',
          'alpha.pdf',
          'gamma.csv',
        ]);
      },
    );

    test(
      'persists and restores sort preference in SharedPreferences and falls back on unknown values',
      () async {
        SharedPreferences.setMockInitialValues({});
        final client = _FakeFileManagerClient();

        final first = RemoteFileManagerController(client: client);
        addTearDown(first.dispose);
        await first.initialize();

        first.selectSortField(RemoteFileSortField.size); // size desc
        first.selectSortField(RemoteFileSortField.size); // size asc
        // Allow unawaited SharedPreferences write to flush.
        await Future<void>.delayed(Duration.zero);

        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getString(remoteFileSortFieldPrefsKey), 'size');
        expect(prefs.getBool(remoteFileSortAscendingPrefsKey), isTrue);

        // New controller restores persisted sort state on initialize().
        final restored = RemoteFileManagerController(client: client);
        addTearDown(restored.dispose);
        await restored.initialize();
        expect(restored.sortField, RemoteFileSortField.size);
        expect(restored.sortAscending, isTrue);

        // Unknown persisted value falls back cleanly to ascending name sort.
        SharedPreferences.setMockInitialValues({
          remoteFileSortFieldPrefsKey: 'unknown_mode',
          remoteFileSortAscendingPrefsKey: false,
        });
        final fallback = RemoteFileManagerController(client: client);
        addTearDown(fallback.dispose);
        await fallback.initialize();
        expect(fallback.sortField, RemoteFileSortField.name);
        expect(fallback.sortAscending, isTrue);
      },
    );

    test(
      'openFileOnPc works on outbound, and clipboard copy/paste detects ALREADY_EXISTS conflicts',
      () async {
        final client = _FakeFileManagerClient();
        final file = DirectoryBrowseItem(
          name: 'guide.pdf',
          relativePath: 'guide.pdf',
          isDirectory: false,
          sizeBytes: 1024,
          extension: '.pdf',
          modifiedAtUtc: DateTime.utc(2026, 1, 1),
        );
        client.nextItems = [file];

        final controller = RemoteFileManagerController(
          client: client,
          initialRootId: 'outbound',
        );
        addTearDown(controller.dispose);
        await controller.fetchDirectory();

        final openRes = await controller.openFileOnPc(file);
        expect(openRes.success, isTrue);
        expect(client.openedOnPc, ['outbound::guide.pdf']);

        controller.copyItems(['guide.pdf']);
        expect(controller.hasClipboardItems, isTrue);
        expect(controller.canPasteHere, isFalse); // outbound is read-only

        await controller.selectRoot('inbound');
        expect(controller.canPasteHere, isTrue);

        client.onCopyBatch = (rootId, sourceRootId, paths, policy) async {
          if (policy == 'fail') {
            return {
              'total': 1,
              'succeeded': 0,
              'failed': 1,
              'results': [
                {
                  'sourcePath': 'guide.pdf',
                  'success': false,
                  'errorCode': 'ALREADY_EXISTS',
                },
              ],
            };
          }
          return {
            'total': 1,
            'succeeded': 1,
            'failed': 0,
            'results': [
              {
                'sourcePath': 'guide.pdf',
                'destinationPath': 'guide (1).pdf',
                'success': true,
              },
            ],
          };
        };

        final conflict = await controller.pasteHere(conflictPolicy: 'fail');
        expect(conflict.hasConflicts, isTrue);
        expect(controller.hasClipboardItems, isTrue);

        final resolved = await controller.pasteHere(conflictPolicy: 'keepBoth');
        expect(resolved.success, isTrue);
        expect(resolved.succeededCount, 1);
      },
    );

    test(
      'selectAll scopes to visibleItems, search prunes hidden selection, and partial delete retains failed items for retry',
      () async {
        final client = _FakeFileManagerClient();
        final alpha = DirectoryBrowseItem(
          name: 'alpha.txt',
          relativePath: 'alpha.txt',
          isDirectory: false,
          sizeBytes: 10,
          extension: '.txt',
          modifiedAtUtc: DateTime.utc(2026, 1, 1),
        );
        final beta = DirectoryBrowseItem(
          name: 'beta.txt',
          relativePath: 'beta.txt',
          isDirectory: false,
          sizeBytes: 20,
          extension: '.txt',
          modifiedAtUtc: DateTime.utc(2026, 1, 1),
        );
        client.nextItems = [alpha, beta];

        final controller = RemoteFileManagerController(
          client: client,
          initialRootId: 'inbound',
        );
        addTearDown(controller.dispose);
        await controller.fetchDirectory();

        controller.setSearchQuery('alpha');
        controller.selectAll();
        expect(controller.selectedPaths, {'alpha.txt'});

        controller.clearSearch();
        controller.selectAll();
        expect(controller.selectedPaths, {'alpha.txt', 'beta.txt'});

        // Narrowing search prunes hidden beta.txt from selection
        controller.setSearchQuery('alpha');
        expect(controller.selectedPaths, {'alpha.txt'});

        controller.clearSearch();
        controller.selectAll();
        int deleteCalls = 0;
        client.onDeleteBatch = (rootId, paths) async {
          deleteCalls++;
          if (deleteCalls == 1) {
            return {
              'total': 2,
              'deleted': 1,
              'failed': 1,
              'results': [
                {'relativePath': 'alpha.txt', 'success': true},
                {
                  'relativePath': 'beta.txt',
                  'success': false,
                  'errorCode': 'ITEM_LOCKED',
                },
              ],
            };
          }
          return {
            'total': 1,
            'deleted': 1,
            'failed': 0,
            'results': [
              {'relativePath': 'beta.txt', 'success': true},
            ],
          };
        };

        final partial = await controller.deleteSelected();
        expect(partial.hasPartialFailure, isTrue);
        expect(partial.failedPaths, ['beta.txt']);
        expect(controller.hasPendingDeleteRetry, isTrue);
        expect(controller.selectedPaths, {'beta.txt'});

        final retried = await controller.retryFailedDeletes();
        expect(retried.success, isTrue);
        expect(retried.hasPartialFailure, isFalse);
        expect(controller.hasPendingDeleteRetry, isFalse);
        expect(controller.selectedPaths, isEmpty);
      },
    );

    test(
      'lazy thumbnail loader enforces max 3 concurrent requests and caches results',
      () async {
        final client = _FakeFileManagerClient();
        int inFlight = 0;
        int peakInFlight = 0;
        final completers = <Completer<Uint8List?>>[];
        client.onGetThumbnail = (rootId, path) {
          inFlight++;
          if (inFlight > peakInFlight) peakInFlight = inFlight;
          final c = Completer<Uint8List?>();
          completers.add(c);
          return c.future.whenComplete(() => inFlight--);
        };

        final controller = RemoteFileManagerController(client: client);
        addTearDown(controller.dispose);

        final images = [
          for (int i = 0; i < 5; i++)
            DirectoryBrowseItem(
              name: 'img_$i.png',
              relativePath: 'img_$i.png',
              isDirectory: false,
              sizeBytes: 100,
              extension: '.png',
              modifiedAtUtc: DateTime.utc(2026, 1, 1),
            ),
        ];

        for (final img in images) {
          controller.requestThumbnail(img);
        }
        await Future<void>.delayed(Duration.zero);
        expect(peakInFlight, 3);
        expect(completers.length, 3);

        for (final c in completers.toList()) {
          c.complete(Uint8List.fromList([1, 2, 3]));
        }
        await Future<void>.delayed(Duration.zero);
        await Future<void>.delayed(Duration.zero);
        for (final c in completers.skip(3)) {
          c.complete(Uint8List.fromList([4, 5, 6]));
        }
        await Future<void>.delayed(Duration.zero);

        expect(peakInFlight, 3);
        expect(controller.thumbnailFor(images.first), isNotNull);
      },
    );
  });
}
