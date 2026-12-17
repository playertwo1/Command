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
        reason ?? 'Dispositivo não autorizado para acessar a área de transferência.',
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
        data: {
          'text': text,
          'openUrl': openUrl,
        },
      );
      return ClipboardWriteResult.fromJson(
        Map<String, dynamic>.from(response.data as Map),
      );
    } on DioException catch (e) {
      _handleClipboardDioException(e);
    }
  }
}
