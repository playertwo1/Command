import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../command_http_transport.dart';
import '../models/clipboard_models.dart';

class ClipboardClient {
  final CommandHttpTransport _transport;

  ClipboardClient(this._transport);

  Never _handleClipboardDioException(
    DioException e, {
    int defaultMaxBytes = kMaxClipboardUtf8Bytes,
  }) {
    final statusCode = e.response?.statusCode;
    final rawData = e.response?.data;
    Map<dynamic, dynamic>? dataMap;
    if (rawData is Map) {
      dataMap = rawData;
    } else if (rawData is List<int> && rawData.isNotEmpty) {
      try {
        final decoded = jsonDecode(utf8.decode(rawData));
        if (decoded is Map) dataMap = decoded;
      } catch (_) {}
    }

    final reason = (dataMap?['error'] ?? dataMap?['message'])?.toString();
    final maxBytes = (dataMap?['maxBytes'] as num?)?.toInt() ?? defaultMaxBytes;

    if (statusCode == 413) {
      throw ClipboardTooLargeException(
        reason ??
            (maxBytes >= kMaxClipboardImageBytes
                ? 'A imagem excede o limite máximo de 10 MiB.'
                : 'O texto excede o limite máximo de 64 KiB.'),
        maxBytes: maxBytes,
      );
    } else if (statusCode == 415) {
      throw ClipboardUnsupportedMediaTypeException(
        reason ?? 'Formato de imagem não suportado.',
      );
    } else if (statusCode == 400) {
      throw ClipboardInvalidUrlException(
        reason ?? 'URL inválida ou esquema não suportado.',
      );
    } else if (statusCode == 401 || statusCode == 403) {
      throw ClipboardUnauthorizedException(
        reason ??
            'Dispositivo não autorizado para acessar a área de transferência.',
      );
    }
    throw e;
  }

  /// Lê o texto atual da área de transferência do PC (até 64 KiB UTF-8).
  Future<ClipboardPayload> getClipboardText() async {
    try {
      final response = await _transport.dio.get('/api/v1/clipboard');
      return ClipboardPayload.fromJson(
        Map<String, dynamic>.from(response.data as Map),
      );
    } on DioException catch (e) {
      _handleClipboardDioException(e);
    }
  }

  /// Grava texto UTF-8 (até 64 KiB) na área de transferência do PC e, opcionalmente,
  /// abre uma URL http/https validada no navegador padrão do Windows.
  Future<ClipboardWriteResult> setClipboardText(
    String text, {
    bool openUrl = false,
  }) async {
    try {
      final response = await _transport.dio.post(
        '/api/v1/clipboard',
        data: {'text': text, 'openUrl': openUrl},
      );
      return ClipboardWriteResult.fromJson(
        Map<String, dynamic>.from(response.data as Map),
      );
    } on DioException catch (e) {
      _handleClipboardDioException(e);
    }
  }

  /// Lê a imagem atual da área de transferência do PC (PNG até 10 MiB).
  /// Retorna null quando não há imagem na área de transferência do PC.
  Future<ClipboardImagePayload?> getClipboardImage() async {
    try {
      final response = await _transport.dio.get<List<int>>(
        '/api/v1/clipboard/image',
        options: Options(responseType: ResponseType.bytes),
      );
      final data = response.data;
      if (data == null || data.isEmpty) return null;
      final bytes = Uint8List.fromList(data);
      final contentType =
          normalizeAllowedClipboardImageMimeType(
            response.headers.value(Headers.contentTypeHeader),
          ) ??
          'image/png';
      final width = int.tryParse(
        response.headers.value('X-Clipboard-Width') ?? '',
      );
      final height = int.tryParse(
        response.headers.value('X-Clipboard-Height') ?? '',
      );
      final hash = response.headers.value('X-Clipboard-Hash');
      return ClipboardImagePayload(
        bytes: bytes,
        mimeType: contentType,
        width: width,
        height: height,
        contentHash: hash,
      );
    } on DioException catch (e) {
      if (e.response?.statusCode == 404 || e.response?.statusCode == 204) {
        return null;
      }
      _handleClipboardDioException(e, defaultMaxBytes: kMaxClipboardImageBytes);
    }
  }

  /// Envia uma imagem (PNG, JPEG ou WebP até 10 MiB) para a área de transferência do PC.
  Future<ClipboardImageWriteResult> setClipboardImage(
    Uint8List bytes, {
    String mimeType = 'image/png',
  }) async {
    final normalizedMime = normalizeAllowedClipboardImageMimeType(mimeType);
    if (normalizedMime == null) {
      throw const ClipboardUnsupportedMediaTypeException(
        'Formato de imagem não suportado.',
      );
    }
    if (bytes.length > kMaxClipboardImageBytes) {
      throw const ClipboardTooLargeException(
        'A imagem excede o limite máximo de 10 MiB.',
        maxBytes: kMaxClipboardImageBytes,
      );
    }

    try {
      final response = await _transport.dio.post(
        '/api/v1/clipboard/image',
        data: Stream.fromIterable([bytes]),
        options: Options(
          contentType: normalizedMime,
          headers: {Headers.contentLengthHeader: bytes.length},
        ),
      );
      return ClipboardImageWriteResult.fromJson(
        Map<String, dynamic>.from(response.data as Map),
      );
    } on DioException catch (e) {
      _handleClipboardDioException(e, defaultMaxBytes: kMaxClipboardImageBytes);
    }
  }

  /// Lista o histórico volátil em memória da área de transferência do PC (até 20 itens).
  Future<ClipboardHistorySnapshot> getClipboardHistory() async {
    try {
      final response = await _transport.dio.get('/api/v1/clipboard/history');
      return ClipboardHistorySnapshot.fromJson(
        Map<String, dynamic>.from(response.data as Map),
      );
    } on DioException catch (e) {
      _handleClipboardDioException(e);
    }
  }

  /// Baixa os bytes de uma imagem armazenada no histórico em memória do PC.
  /// Quando [maxDimension] é informado, o host retorna uma miniatura em cache
  /// preservando proporção dentro do limite solicitado.
  Future<Uint8List?> getClipboardHistoryImage(
    String entryId, {
    int? maxDimension,
  }) async {
    try {
      final response = await _transport.dio.get<List<int>>(
        '/api/v1/clipboard/history/$entryId/image',
        queryParameters: maxDimension != null
            ? {'maxDimension': maxDimension}
            : null,
        options: Options(responseType: ResponseType.bytes),
      );
      final data = response.data;
      if (data == null || data.isEmpty) return null;
      return Uint8List.fromList(data);
    } on DioException catch (e) {
      if (e.response?.statusCode == 404) return null;
      _handleClipboardDioException(e, defaultMaxBytes: kMaxClipboardImageBytes);
    }
  }

  /// Restaura uma entrada do histórico para a área de transferência ativa do Windows.
  Future<ClipboardHistoryRestoreResult> restoreClipboardHistoryEntry(
    String entryId,
  ) async {
    try {
      final response = await _transport.dio.post(
        '/api/v1/clipboard/history/$entryId/restore',
      );
      return ClipboardHistoryRestoreResult.fromJson(
        Map<String, dynamic>.from(response.data as Map),
      );
    } on DioException catch (e) {
      _handleClipboardDioException(e);
    }
  }

  /// Limpa o histórico volátil em memória da área de transferência do PC.
  Future<int> clearClipboardHistory() async {
    try {
      final response = await _transport.dio.delete('/api/v1/clipboard/history');
      final data = response.data;
      if (data is Map) {
        return (data['cleared'] as num?)?.toInt() ?? 0;
      }
      return 0;
    } on DioException catch (e) {
      _handleClipboardDioException(e);
    }
  }
}
