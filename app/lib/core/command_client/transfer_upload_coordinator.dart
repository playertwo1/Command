import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';

import 'command_http_transport.dart';
import 'models/transfer_models.dart';

/// Etapas do envio por blocos, para a interface mostrar o que realmente está acontecendo.
enum UploadPhase {
  /// Abrindo a sessão no PC (só metadados).
  connecting,

  /// Retomada: recalculando o hash do trecho que o PC já confirmou.
  resuming,

  /// Enviando blocos; o progresso vem de bytes confirmados pelo PC.
  sending,

  /// Todos os bytes enviados; o PC está conferindo o digest antes de publicar.
  validating,

  /// PC com versão anterior: o app lê o arquivo inteiro antes de começar (mais lento).
  legacyPreparing,

  /// Concluído e confirmado pelo PC.
  done,
}

/// Coordena os fluxos de upload para o PC (simples, streaming com digest tardio,
/// fallback legado e resumível por blocos), unificando cabeçalhos de sessão,
/// validação de progresso e cálculo SHA-256.
class TransferUploadCoordinator {
  static const int defaultBlockSize = 4 * 1024 * 1024;
  static const String _sessionRoute = '/api/transfers/upload/session';
  static const String _emptyGuid = '00000000-0000-0000-0000-000000000000';
  static final RegExp _hyphenatedGuidPattern = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  );

  /// Valida se [value] é um GUID hifenizado não-nulo (formato "D" do .NET / RFC 4122).
  static bool isValidStreamGuid(String value) {
    final trimmed = value.trim();
    return _hyphenatedGuidPattern.hasMatch(trimmed) && trimmed != _emptyGuid;
  }

  static void _requireStreamGuid(String value, String name) {
    if (!isValidStreamGuid(value)) {
      throw ArgumentError.value(
        value,
        name,
        'Deve ser um GUID hifenizado válido (formato RFC 4122 / .NET "D").',
      );
    }
  }

  final CommandHttpTransport _transport;

  TransferUploadCoordinator(this._transport);

  Map<String, dynamic> _sessionHeaders(String deviceId, String sessionId) =>
      _transport.deviceHeaders(
        deviceId,
        extra: {'X-Upload-Session': sessionId},
      );

  int _blockEnd(int start, int length, [int blockSize = defaultBlockSize]) =>
      start + blockSize < length ? start + blockSize : length;

  void _validatePreparedProgress(
    ChunkUploadResponse result,
    int length, {
    bool requireLateDigest = false,
  }) {
    if (!result.success ||
        (requireLateDigest && !result.lateDigest) ||
        result.bytesReceived < 0 ||
        result.bytesReceived > length ||
        (result.isComplete && result.bytesReceived != length)) {
      throw const FormatException('O PC retornou um progresso inválido.');
    }
  }

  /// Faz upload de um arquivo para o PC (pasta 'inbound' ou uma pasta de destino) com SHA-256 esperado e RequestId.
  /// [conflictPolicy]: 'replace' ou 'keepBoth' quando o nome já existe; sem ele o PC responde 409.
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
  }) async {
    final formData = FormData.fromMap({
      'file': MultipartFile.fromBytes(bytes, filename: fileName),
      'rootId': rootId,
      if (conflictPolicy != null) 'conflictPolicy': conflictPolicy,
      if (expectedSha256 != null) 'expectedSha256': expectedSha256,
      if (requestId != null) 'requestId': requestId,
      if (subPath != null && subPath.isNotEmpty) 'subPath': subPath,
    });

    final response = await _transport.dio.post(
      '/api/transfers/upload',
      data: formData,
      options: _transport.deviceOptions(deviceId),
      onSendProgress: onSendProgress,
      cancelToken: cancelToken,
    );
    final item = TransferItem.fromJson(response.data as Map<String, dynamic>);
    return UploadTransferResult(success: true, item: item);
  }

  /// Consulta o status de um upload resumível em andamento no PC (T0.1 / T0.2).
  Future<ResumableUploadStatus> getResumableUploadStatus({
    required String uploadId,
    required String fileName,
    String? rootId,
    String? deviceId,
    String? subPath,
  }) async {
    final response = await _transport.dio.get(
      '/api/transfers/upload/status',
      queryParameters: {
        'uploadId': uploadId,
        'fileName': fileName,
        if (rootId != null) 'rootId': rootId,
        if (subPath != null && subPath.isNotEmpty) 'subPath': subPath,
      },
      options: _transport.deviceOptions(deviceId),
    );
    return ResumableUploadStatus.fromJson(
      response.data as Map<String, dynamic>,
    );
  }

  /// Envia um bloco individual de arquivo para o PC (T0.1 / T0.2).
  Future<ChunkUploadResponse> uploadChunk({
    required String uploadId,
    required String fileName,
    required int offset,
    required int totalSize,
    required bool isLastChunk,
    required Uint8List chunkBytes,
    String? expectedSha256,
    String? rootId,
    String? requestId,
    String? deviceId,
    String? subPath,
    void Function(int sentBytes, int totalBytes)? onSendProgress,
    CancelToken? cancelToken,
  }) async {
    final formData = FormData.fromMap({
      'uploadId': uploadId,
      'fileName': fileName,
      'offset': offset,
      'totalSize': totalSize,
      'isLastChunk': isLastChunk,
      'chunk': MultipartFile.fromBytes(chunkBytes, filename: '$fileName.part'),
      if (rootId != null) 'rootId': rootId,
      if (expectedSha256 != null) 'expectedSha256': expectedSha256,
      if (requestId != null) 'requestId': requestId,
      if (subPath != null && subPath.isNotEmpty) 'subPath': subPath,
    });

    final response = await _transport.dio.post(
      '/api/transfers/upload/chunk',
      data: formData,
      options: _transport.deviceOptions(deviceId),
      onSendProgress: onSendProgress,
      cancelToken: cancelToken,
    );
    return ChunkUploadResponse.fromJson(response.data as Map<String, dynamic>);
  }

  /// Envia o arquivo por blocos com início imediato: a sessão é aberta só com metadados e o SHA-256 é
  /// calculado conforme os bytes são lidos para enviar, entregue na finalização. Nada é lido antes
  /// da preparação. Contra um PC anterior (rejeita a preparação sem hash com `INVALID_METADATA`) usa o
  /// caminho compatível, que pré-calcula o hash — sinalizado por [UploadPhase.legacyPreparing].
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
  }) async {
    _requireStreamGuid(sessionId, 'sessionId');
    _requireStreamGuid(deviceId, 'deviceId');
    final headers = _sessionHeaders(deviceId.trim(), sessionId.trim());
    onPhase?.call(UploadPhase.connecting);
    Response<Map<String, dynamic>> prepared;
    try {
      prepared = await _transport.dio.post<Map<String, dynamic>>(
        _sessionRoute,
        data: {
          'fileName': fileName,
          'totalSize': length,
          'confirmedOffset': confirmedOffset,
          'lateDigest': true,
          'rootId': rootId,
          if (conflictPolicy != null) 'conflictPolicy': conflictPolicy,
          if (subPath != null && subPath.isNotEmpty) 'subPath': subPath,
        },
        options: Options(headers: headers),
        cancelToken: cancelToken,
      );
    } on DioException catch (error) {
      final data = error.response?.data;
      // Só a rejeição explícita de metadados indica PC anterior; 401/403, timeout, disco e integridade não.
      if (error.response?.statusCode == 400 &&
          data is Map &&
          data['code'] == 'INVALID_METADATA') {
        return _uploadStreamLegacy(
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
      }
      rethrow;
    }

    var result = ChunkUploadResponse.fromJson(prepared.data!);
    _validatePreparedProgress(result, length, requireLateDigest: true);
    onProgress?.call(result.bytesReceived);
    if (result.isComplete) {
      onPhase?.call(UploadPhase.done);
      return result;
    }

    final digestOut = _DigestSink();
    final hasher = sha256.startChunkedConversion(digestOut);
    if (result.bytesReceived > 0) {
      // Retomada: reconstrói só o hash do prefixo já confirmado, sem retransmiti-lo.
      onPhase?.call(UploadPhase.resuming);
      await for (final bytes in openRead(0, result.bytesReceived)) {
        if (cancelToken.isCancelled) throw cancelToken.cancelError!;
        hasher.add(bytes);
      }
    }

    onPhase?.call(UploadPhase.sending);
    while (result.bytesReceived < length) {
      final start = result.bytesReceived;
      final end = _blockEnd(start, length);
      // O bloco fica em memória (4 MiB) só até o PC confirmar; o hash o consome depois do ACK.
      final block = <Uint8List>[];
      await for (final bytes in openRead(start, end)) {
        if (cancelToken.isCancelled) throw cancelToken.cancelError!;
        block.add(bytes is Uint8List ? bytes : Uint8List.fromList(bytes));
      }
      if (block.fold<int>(0, (sum, b) => sum + b.length) != end - start) {
        throw const FormatException('O arquivo compartilhado foi alterado.');
      }
      final response = await _transport.dio.put<Map<String, dynamic>>(
        _sessionRoute,
        queryParameters: {'offset': start},
        data: Stream<List<int>>.fromIterable(block),
        options: Options(
          contentType: 'application/octet-stream',
          headers: {...headers, Headers.contentLengthHeader: end - start},
        ),
        cancelToken: cancelToken,
      );
      result = ChunkUploadResponse.fromJson(response.data!);
      if (!result.success ||
          result.bytesReceived != end ||
          result.isComplete ||
          result.awaitingDigest != (end == length)) {
        throw const FormatException('O PC não confirmou a gravação do bloco.');
      }
      for (final bytes in block) {
        hasher.add(bytes);
      }
      onProgress?.call(result.bytesReceived);
    }

    onPhase?.call(UploadPhase.validating);
    hasher.close();
    final finalized = await _transport.dio.post<Map<String, dynamic>>(
      '$_sessionRoute/finalize',
      data: {'sha256': digestOut.value!.toString()},
      options: Options(headers: headers),
      cancelToken: cancelToken,
    );
    result = ChunkUploadResponse.fromJson(finalized.data!);
    if (!result.success ||
        !result.isComplete ||
        result.bytesReceived != length) {
      throw const FormatException('O PC não confirmou a validação do arquivo.');
    }
    onPhase?.call(UploadPhase.done);
    return result;
  }

  Future<ChunkUploadResponse> _uploadStreamLegacy({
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
  }) async {
    onPhase?.call(UploadPhase.legacyPreparing);
    final headers = _sessionHeaders(deviceId, sessionId);
    final digest = await sha256.bind(() async* {
      await for (final bytes in openRead(0, length)) {
        if (cancelToken.isCancelled) throw cancelToken.cancelError!;
        yield bytes;
      }
    }()).single;
    final prepared = await _transport.dio.post<Map<String, dynamic>>(
      _sessionRoute,
      data: {
        'fileName': fileName,
        'totalSize': length,
        'confirmedOffset': confirmedOffset,
        'sha256': digest.toString(),
        'rootId': rootId,
        if (conflictPolicy != null) 'conflictPolicy': conflictPolicy,
        if (subPath != null && subPath.isNotEmpty) 'subPath': subPath,
      },
      options: Options(headers: headers),
      cancelToken: cancelToken,
    );

    var result = ChunkUploadResponse.fromJson(prepared.data!);
    _validatePreparedProgress(result, length);
    onProgress?.call(result.bytesReceived);
    onPhase?.call(UploadPhase.sending);

    while (!result.isComplete) {
      final start = result.bytesReceived;
      final end = _blockEnd(start, length);
      final response = await _transport.dio.put<Map<String, dynamic>>(
        _sessionRoute,
        queryParameters: {'offset': start},
        data: end == start ? null : openRead(start, end),
        options: Options(
          contentType: 'application/octet-stream',
          headers: {...headers, Headers.contentLengthHeader: end - start},
        ),
        cancelToken: cancelToken,
      );
      result = ChunkUploadResponse.fromJson(response.data!);
      if (!result.success ||
          result.bytesReceived != end ||
          result.isComplete != (end == length)) {
        throw const FormatException('O PC não confirmou a gravação do bloco.');
      }
      onProgress?.call(result.bytesReceived);
    }
    return result;
  }

  Future<void> cancelStreamUpload(String sessionId, String deviceId) async {
    _requireStreamGuid(sessionId, 'sessionId');
    _requireStreamGuid(deviceId, 'deviceId');
    await _transport.dio.delete<void>(
      _sessionRoute,
      options: Options(
        headers: _sessionHeaders(deviceId.trim(), sessionId.trim()),
      ),
    );
  }

  /// Faz upload de um arquivo de forma resumível, dividindo em blocos (padrão 4 MiB)
  /// e verificando o progresso pré-existente antes de iniciar (T0.1/T0.2).
  Future<ChunkUploadResponse> uploadFileResumable({
    required String fileName,
    required Uint8List bytes,
    String? uploadId,
    int chunkSize = defaultBlockSize,
    void Function(int sentBytes, int totalBytes)? onProgress,
    String? expectedSha256,
    String? rootId,
    String? requestId,
    String? deviceId,
    String? subPath,
    CancelToken? cancelToken,
  }) async {
    final actualUploadId =
        uploadId ??
        'upl_${DateTime.now().millisecondsSinceEpoch}_${bytes.length}';
    final actualSha =
        expectedSha256 ?? sha256.convert(bytes).toString().toLowerCase();
    final totalSize = bytes.length;

    int currentOffset = 0;
    try {
      final status = await getResumableUploadStatus(
        uploadId: actualUploadId,
        fileName: fileName,
        rootId: rootId,
        deviceId: deviceId,
        subPath: subPath,
      );
      if (status.exists) {
        if (status.isComplete) {
          return ChunkUploadResponse(
            success: true,
            isComplete: true,
            uploadId: actualUploadId,
            fileName: fileName,
            bytesReceived: totalSize,
          );
        }
        if (status.bytesReceived > 0 && status.bytesReceived <= totalSize) {
          currentOffset = status.bytesReceived;
          onProgress?.call(currentOffset, totalSize);
        }
      }
    } catch (e) {
      // Se a consulta de status falhar, começa do início
      _transport.logWarning('uploadFileResumable.getResumableUploadStatus', e);
      currentOffset = 0;
    }

    ChunkUploadResponse lastResponse = const ChunkUploadResponse(
      success: false,
    );

    while (currentOffset < totalSize) {
      if (cancelToken?.isCancelled ?? false) {
        throw cancelToken!.cancelError!;
      }
      final end = _blockEnd(currentOffset, totalSize, chunkSize);
      final isLast = end == totalSize;
      final chunkBytes = bytes.sublist(currentOffset, end);

      lastResponse = await uploadChunk(
        uploadId: actualUploadId,
        fileName: fileName,
        offset: currentOffset,
        totalSize: totalSize,
        isLastChunk: isLast,
        chunkBytes: chunkBytes,
        expectedSha256: isLast ? actualSha : null,
        rootId: rootId,
        requestId: requestId,
        deviceId: deviceId,
        subPath: subPath,
        cancelToken: cancelToken,
      );

      if (!lastResponse.success) {
        return lastResponse;
      }

      currentOffset = end;
      onProgress?.call(currentOffset, totalSize);
    }

    return lastResponse;
  }
}

class _DigestSink implements Sink<Digest> {
  Digest? value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}
