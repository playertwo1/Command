import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../command_http_transport.dart';
import '../models/clipboard_models.dart';

class ClipboardClient {
  final CommandHttpTransport _transport;

  ClipboardClient(this._transport);

  Never _handleClipboardDioException(DioException e) {
    final statusCode = e.response?.statusCode;
    final data = e.response?.data;
    String? reason;
    if (data is Map) {
      reason = (data['error'] ?? data['message'])?.toString();
    }

    if (statusCode == 413) {
      throw ClipboardTooLargeException(
        reason ?? 'O texto excede o limite máximo de 64 KiB.',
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

  /// Lista o histórico volátil recente (até 20 itens) da área de transferência do PC.
  Future<List<ClipboardHistoryEntry>> getClipboardHistory() async {
    try {
      final response = await _transport.dio.get('/api/v1/clipboard/history');
      final data = response.data;
      final list = data is Map
          ? (data['items'] as List? ?? const [])
          : const [];
      return list
          .whereType<Map>()
          .map(
            (e) => ClipboardHistoryEntry.fromJson(Map<String, dynamic>.from(e)),
          )
          .toList();
    } on DioException catch (e) {
      _handleClipboardDioException(e);
    }
  }

  /// Limpa o histórico volátil em memória no PC.
  Future<void> clearClipboardHistory() async {
    try {
      await _transport.dio.delete('/api/v1/clipboard/history');
    } on DioException catch (e) {
      _handleClipboardDioException(e);
    }
  }

  /// Restaura um item do histórico volátil para a área de transferência ativa do PC.
  Future<void> restoreClipboardHistory(String id) async {
    try {
      await _transport.dio.post('/api/v1/clipboard/history/$id/restore');
    } on DioException catch (e) {
      _handleClipboardDioException(e);
    }
  }

  /// Lê a imagem PNG atual da área de transferência do PC (ou null se 204).
  Future<Uint8List?> getClipboardImage() async {
    try {
      final response = await _transport.dio.get<List<int>>(
        '/api/v1/clipboard/image',
        options: Options(responseType: ResponseType.bytes),
      );
      if (response.statusCode == 204 ||
          response.data == null ||
          response.data!.isEmpty) {
        return null;
      }
      return Uint8List.fromList(response.data!);
    } on DioException catch (e) {
      _handleClipboardDioException(e);
    }
  }

  /// Envia uma imagem PNG (até 8 MiB) para a área de transferência do PC.
  Future<void> sendClipboardImage(Uint8List pngBytes) async {
    try {
      await _transport.dio.post(
        '/api/v1/clipboard/image',
        data: {'pngBase64': base64Encode(pngBytes)},
      );
    } on DioException catch (e) {
      _handleClipboardDioException(e);
    }
  }
}
