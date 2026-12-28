import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../command_http_transport.dart';
import '../models/transfer_models.dart';
import '../transfer_upload_coordinator.dart';

class TransfersClient {
  final CommandHttpTransport _transport;
  final TransferUploadCoordinator uploads;

  TransfersClient(this._transport)
    : uploads = TransferUploadCoordinator(_transport);

  /// Lista os arquivos autorizados na pasta de saída do PC ('outbound').
  Future<List<TransferItem>> listOutboundTransfers({String? deviceId}) async {
    final response = await _transport.dio.get(
      '/api/transfers/outbound',
      options: _transport.deviceOptions(deviceId),
    );
    final list = response.data as List<dynamic>;
    return list
        .map((e) => TransferItem.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// Navega de forma segura pelos subdiretórios de 'outbound' ou 'inbound'.
  Future<DirectoryBrowseResult> browseDirectory(
    String rootId, {
    String? subPath,
    String? deviceId,
  }) async {
    final response = await _transport.dio.get(
      '/api/transfers/$rootId/browse',
      queryParameters: {
        if (subPath != null && subPath.isNotEmpty) 'subPath': subPath,
      },
      options: _transport.deviceOptions(deviceId),
    );
    return DirectoryBrowseResult.fromJson(
      response.data as Map<String, dynamic>,
    );
  }

  /// Baixa um arquivo localizado em subpastas de uma raiz autorizada ('outbound', 'inbound' ou pasta de destino).
  Future<FileDownloadData> downloadNestedFile(
    String relativePath, {
    String rootId = 'outbound',
    String? deviceId,
    int? offset,
    int? length,
    void Function(int receivedBytes, int totalBytes)? onReceiveProgress,
    CancelToken? cancelToken,
  }) async {
    final encodedRoot = Uri.encodeComponent(rootId);
    final response = await _transport.dio.get<List<int>>(
      '/api/transfers/$encodedRoot/download',
      queryParameters: {
        'path': relativePath,
        if (offset != null) 'offset': offset,
        if (length != null) 'length': length,
      },
      options: _transport.deviceOptions(
        deviceId,
        responseType: ResponseType.bytes,
        extraHeaders: {
          if (offset != null)
            'Range':
                'bytes=$offset-${length != null ? (offset + length - 1) : ""}',
        },
      ),
      onReceiveProgress: onReceiveProgress,
      cancelToken: cancelToken,
    );
    final sha256 = response.headers.value('X-Checksum-Sha256') ?? '';
    final name = relativePath.split('/').last;
    return FileDownloadData(
      fileName: name,
      bytes: Uint8List.fromList(response.data!),
      checksumSha256: sha256,
    );
  }

  /// Baixa um arquivo da pasta de saída do PC e retorna os bytes e hash SHA-256.
  Future<FileDownloadData> downloadOutboundFile(
    String fileName, {
    String? deviceId,
    int? offset,
    int? length,
    void Function(int receivedBytes, int totalBytes)? onReceiveProgress,
    CancelToken? cancelToken,
  }) async {
    final response = await _transport.dio.get<List<int>>(
      '/api/transfers/outbound/$fileName',
      queryParameters: {
        if (offset != null) 'offset': offset,
        if (length != null) 'length': length,
      },
      options: _transport.deviceOptions(
        deviceId,
        responseType: ResponseType.bytes,
        extraHeaders: {
          if (offset != null)
            'Range':
                'bytes=$offset-${length != null ? (offset + length - 1) : ""}',
        },
      ),
      onReceiveProgress: onReceiveProgress,
      cancelToken: cancelToken,
    );
    final sha256 = response.headers.value('X-Checksum-Sha256') ?? '';
    return FileDownloadData(
      fileName: fileName,
      bytes: Uint8List.fromList(response.data!),
      checksumSha256: sha256,
    );
  }

  /// Cria uma nova pasta em uma raiz gravável ('inbound' ou pasta de destino).
  Future<DirectoryBrowseItem> createDirectory(
    String rootId, {
    String? subPath,
    required String name,
    String? deviceId,
  }) async {
    final encodedRoot = Uri.encodeComponent(rootId);
    final response = await _transport.dio.post(
      '/api/transfers/$encodedRoot/mkdir',
      data: {
        if (subPath != null && subPath.isNotEmpty) 'subPath': subPath,
        'name': name,
      },
      options: _transport.deviceOptions(deviceId),
    );
    return DirectoryBrowseItem.fromJson(
      Map<String, dynamic>.from(response.data as Map),
    );
  }

  /// Renomeia um arquivo ou pasta em uma raiz gravável.
  Future<DirectoryBrowseItem> renameItem(
    String rootId, {
    required String relativePath,
    required String newName,
    String? deviceId,
  }) async {
    final encodedRoot = Uri.encodeComponent(rootId);
    final response = await _transport.dio.post(
      '/api/transfers/$encodedRoot/rename',
      data: {'relativePath': relativePath, 'newName': newName},
      options: _transport.deviceOptions(deviceId),
    );
    return DirectoryBrowseItem.fromJson(
      Map<String, dynamic>.from(response.data as Map),
    );
  }

  /// Move um arquivo ou pasta de uma raiz gravável para a Lixeira do Windows.
  Future<void> deleteItem(
    String rootId, {
    required String relativePath,
    String? deviceId,
  }) async {
    final encodedRoot = Uri.encodeComponent(rootId);
    await _transport.dio.post(
      '/api/transfers/$encodedRoot/delete',
      data: {'relativePath': relativePath},
      options: _transport.deviceOptions(deviceId),
    );
  }

  /// Baixa um conjunto de pastas e/ou arquivos compactados em ZIP pelo servidor.
  Future<FileDownloadData> downloadArchive(
    String rootId, {
    required List<String> paths,
    String? fallbackFileName,
    String? deviceId,
    void Function(int receivedBytes, int totalBytes)? onReceiveProgress,
    CancelToken? cancelToken,
  }) async {
    final encodedRoot = Uri.encodeComponent(rootId);
    final response = await _transport.dio.post<List<int>>(
      '/api/transfers/$encodedRoot/download-archive',
      data: {'paths': paths},
      options: _transport.deviceOptions(
        deviceId,
        responseType: ResponseType.bytes,
      ),
      onReceiveProgress: onReceiveProgress,
      cancelToken: cancelToken,
    );
    final disposition = response.headers.value('content-disposition') ?? '';
    final match = RegExp(r'filename="?([^";]+)"?').firstMatch(disposition);
    final fileName =
        match?.group(1)?.trim() ??
        fallbackFileName ??
        'command-archive-${DateTime.now().millisecondsSinceEpoch}.zip';
    return FileDownloadData(
      fileName: fileName,
      bytes: Uint8List.fromList(response.data ?? const <int>[]),
      checksumSha256: '',
    );
  }

  /// Exclui múltiplos arquivos ou pastas em lote em uma raiz gravável.
  Future<Map<String, dynamic>> deleteBatch(
    String rootId, {
    required List<String> paths,
    String? deviceId,
  }) async {
    final encodedRoot = Uri.encodeComponent(rootId);
    final response = await _transport.dio.post(
      '/api/transfers/$encodedRoot/delete-batch',
      data: {'paths': paths},
      options: _transport.deviceOptions(deviceId),
    );
    return Map<String, dynamic>.from(response.data as Map);
  }

  /// Abre um arquivo autorizado com o aplicativo padrão no PC.
  Future<Map<String, dynamic>> openFileOnPc(
    String rootId, {
    required String relativePath,
    String? deviceId,
  }) async {
    final encodedRoot = Uri.encodeComponent(rootId);
    final response = await _transport.dio.post(
      '/api/transfers/$encodedRoot/open',
      data: {'relativePath': relativePath},
      options: _transport.deviceOptions(deviceId),
    );
    return Map<String, dynamic>.from(response.data as Map);
  }

  /// Busca a miniatura de imagem gerada pelo PC para um arquivo autorizado.
  Future<Uint8List?> getFileThumbnail(
    String rootId, {
    required String relativePath,
    int maxDimension = 128,
    String? deviceId,
    CancelToken? cancelToken,
  }) async {
    final encodedRoot = Uri.encodeComponent(rootId);
    final response = await _transport.dio.get<List<int>>(
      '/api/transfers/$encodedRoot/thumbnail',
      queryParameters: {'path': relativePath, 'maxDimension': maxDimension},
      options: _transport.deviceOptions(
        deviceId,
        responseType: ResponseType.bytes,
      ),
      cancelToken: cancelToken,
    );
    final data = response.data;
    if (data == null || data.isEmpty) return null;
    return Uint8List.fromList(data);
  }

  /// Copia múltiplos arquivos ou pastas para o destino autorizado.
  Future<Map<String, dynamic>> copyBatch(
    String rootId, {
    String? sourceRootId,
    required List<String> paths,
    String? destinationSubPath,
    String conflictPolicy = 'fail',
    String? deviceId,
  }) async {
    final encodedRoot = Uri.encodeComponent(rootId);
    final response = await _transport.dio.post(
      '/api/transfers/$encodedRoot/copy',
      data: {
        if (sourceRootId != null && sourceRootId.isNotEmpty)
          'sourceRootId': sourceRootId,
        'paths': paths,
        if (destinationSubPath != null && destinationSubPath.isNotEmpty)
          'destinationSubPath': destinationSubPath,
        'conflictPolicy': conflictPolicy,
      },
      options: _transport.deviceOptions(deviceId),
    );
    return Map<String, dynamic>.from(response.data as Map);
  }

  /// Move múltiplos arquivos ou pastas para o destino autorizado.
  Future<Map<String, dynamic>> moveBatch(
    String rootId, {
    String? sourceRootId,
    required List<String> paths,
    String? destinationSubPath,
    String conflictPolicy = 'fail',
    String? deviceId,
  }) async {
    final encodedRoot = Uri.encodeComponent(rootId);
    final response = await _transport.dio.post(
      '/api/transfers/$encodedRoot/move',
      data: {
        if (sourceRootId != null && sourceRootId.isNotEmpty)
          'sourceRootId': sourceRootId,
        'paths': paths,
        if (destinationSubPath != null && destinationSubPath.isNotEmpty)
          'destinationSubPath': destinationSubPath,
        'conflictPolicy': conflictPolicy,
      },
      options: _transport.deviceOptions(deviceId),
    );
    return Map<String, dynamic>.from(response.data as Map);
  }

  /// Envia um arquivo local do PC ou uma URL http/https para o celular via SignalR (somente loopback).
  Future<SharePushPayload> pushShareToPhone({
    required String kind,
    String? filePath,
    String? rootId,
    String? relativePath,
    String? url,
    String? deviceId,
  }) async {
    final response = await _transport.dio.post(
      '/api/transfers/push',
      data: {
        'kind': kind,
        if (filePath != null && filePath.trim().isNotEmpty)
          'filePath': filePath.trim(),
        if (rootId != null && rootId.trim().isNotEmpty) 'rootId': rootId.trim(),
        if (relativePath != null && relativePath.trim().isNotEmpty)
          'relativePath': relativePath.trim(),
        if (url != null && url.trim().isNotEmpty) 'url': url.trim(),
        if (deviceId != null && deviceId.trim().isNotEmpty)
          'deviceId': deviceId.trim(),
      },
    );
    return SharePushPayload.fromJson(
      Map<String, dynamic>.from(response.data as Map),
    );
  }

  /// Baixa um arquivo enviado via PC-to-phone share push usando token assinado.
  Future<FileDownloadData> downloadPushedFile(
    String token, {
    String? fileName,
    String? deviceId,
    CancelToken? cancelToken,
  }) async {
    final encodedToken = Uri.encodeComponent(token);
    final response = await _transport.dio.get<List<int>>(
      '/api/transfers/push/$encodedToken',
      options: _transport.deviceOptions(
        deviceId,
        responseType: ResponseType.bytes,
      ),
      cancelToken: cancelToken,
    );
    final sha256 = response.headers.value('X-Checksum-Sha256') ?? '';
    final resolvedName = (fileName != null && fileName.trim().isNotEmpty)
        ? fileName.trim()
        : 'file';
    return FileDownloadData(
      fileName: resolvedName,
      bytes: Uint8List.fromList(response.data!),
      checksumSha256: sha256,
    );
  }

  /// Confirma o recebimento de um share push para revogar os tokens no PC.
  Future<void> acknowledgeSharePush(
    String pushId, {
    String? deviceId,
    CancelToken? cancelToken,
  }) async {
    final encoded = Uri.encodeComponent(pushId);
    await _transport.dio.post(
      '/api/transfers/push/$encoded/ack',
      options: _transport.deviceOptions(deviceId),
      cancelToken: cancelToken,
    );
  }

  /// Pastas de destino nomeadas que o PC autorizou para receber arquivos.
  Future<List<DestinationFolder>> listDestinations() async {
    final response = await _transport.dio.get('/api/transfers/destinations');
    return (response.data as List<dynamic>)
        .map((e) => DestinationFolder.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<UploadTransferResult> uploadInboundFile({
    required String fileName,
    required Uint8List bytes,
    String? expectedSha256,
    String? requestId,
    String? deviceId,
    String rootId = 'inbound',
    String? conflictPolicy,
    String? subPath,
    void Function(int sentBytes, int totalBytes)? onSendProgress,
    CancelToken? cancelToken,
  }) => uploads.uploadInboundFile(
    fileName: fileName,
    bytes: bytes,
    expectedSha256: expectedSha256,
    requestId: requestId,
    deviceId: deviceId,
    rootId: rootId,
    conflictPolicy: conflictPolicy,
    subPath: subPath,
    onSendProgress: onSendProgress,
    cancelToken: cancelToken,
  );

  Future<ChunkUploadResponse> uploadStream({
    required String sessionId,
    required String deviceId,
    required String fileName,
    required int length,
    required Stream<List<int>> Function(int start, int end) openRead,
    required String rootId,
    required CancelToken cancelToken,
    int confirmedOffset = 0,
    String? conflictPolicy,
    String? subPath,
    void Function(int confirmed)? onProgress,
    void Function(UploadPhase phase)? onPhase,
  }) => uploads.uploadStream(
    sessionId: sessionId,
    deviceId: deviceId,
    fileName: fileName,
    length: length,
    openRead: openRead,
    rootId: rootId,
    cancelToken: cancelToken,
    confirmedOffset: confirmedOffset,
    conflictPolicy: conflictPolicy,
    subPath: subPath,
    onProgress: onProgress,
    onPhase: onPhase,
  );

  Future<void> cancelStreamUpload(String sessionId, String deviceId) =>
      uploads.cancelStreamUpload(sessionId, deviceId);

  Future<ChunkUploadResponse> uploadFileResumable({
    required String fileName,
    required Uint8List bytes,
    String? uploadId,
    int chunkSize = TransferUploadCoordinator.defaultBlockSize,
    void Function(int sentBytes, int totalBytes)? onProgress,
    String? expectedSha256,
    String? rootId,
    String? requestId,
    String? deviceId,
    String? subPath,
    CancelToken? cancelToken,
  }) => uploads.uploadFileResumable(
    fileName: fileName,
    bytes: bytes,
    uploadId: uploadId,
    chunkSize: chunkSize,
    onProgress: onProgress,
    expectedSha256: expectedSha256,
    rootId: rootId,
    requestId: requestId,
    deviceId: deviceId,
    subPath: subPath,
    cancelToken: cancelToken,
  );
}
