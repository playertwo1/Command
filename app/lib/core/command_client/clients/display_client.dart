import 'package:dio/dio.dart';

import '../command_http_transport.dart';
import '../models/display_models.dart';

class DisplayClient {
  final CommandHttpTransport _transport;

  DisplayClient(this._transport);

  /// Consulta estado atual dos monitores conectados (brilho e modo de projeção).
  Future<DisplayControlState> getDisplayState() async {
    try {
      final response = await _transport.dio.get('/api/v1/display/state');
      return DisplayControlState.fromJson(
        Map<String, dynamic>.from(response.data as Map),
      );
    } on DioException catch (e) {
      final code = e.response?.statusCode;
      if (code == 404 || code == 405 || code == 501) {
        return DisplayControlState.unsupportedOldBackend;
      }
      rethrow;
    }
  }

  /// Ajusta o brilho (0..100) de um monitor específico ou de todos ("all").
  Future<DisplayControlResult> setBrightness({
    required String monitorId,
    required int brightness,
    String? requestId,
  }) async {
    try {
      final response = await _transport.dio.put(
        '/api/v1/display/brightness',
        data: {
          'monitorId': monitorId,
          'brightness': brightness.clamp(0, 100),
          if (requestId != null) 'requestId': requestId,
        },
      );
      return DisplayControlResult.fromJson(
        Map<String, dynamic>.from(response.data as Map),
      );
    } on DioException catch (e) {
      final data = e.response?.data;
      if (data is Map) {
        return DisplayControlResult.fromJson(Map<String, dynamic>.from(data));
      }
      rethrow;
    }
  }

  /// Altera o modo de projeção do Windows (internal, clone, extend, external).
  Future<DisplayControlResult> setDisplayMode({
    required String mode,
    String? requestId,
  }) async {
    try {
      final response = await _transport.dio.post(
        '/api/v1/display/mode',
        data: {'mode': mode, if (requestId != null) 'requestId': requestId},
      );
      return DisplayControlResult.fromJson(
        Map<String, dynamic>.from(response.data as Map),
      );
    } on DioException catch (e) {
      final data = e.response?.data;
      if (data is Map) {
        return DisplayControlResult.fromJson(Map<String, dynamic>.from(data));
      }
      rethrow;
    }
  }

  /// Ajusta o contraste DDC/CI (0..100) de um monitor externo.
  Future<DisplayControlResult> setContrast({
    required String monitorId,
    required int contrast,
    String? requestId,
  }) async {
    try {
      final response = await _transport.dio.put(
        '/api/v1/display/contrast',
        data: {
          'monitorId': monitorId,
          'contrast': contrast.clamp(0, 100),
          if (requestId != null) 'requestId': requestId,
        },
      );
      return DisplayControlResult.fromJson(
        Map<String, dynamic>.from(response.data as Map),
      );
    } on DioException catch (e) {
      final data = e.response?.data;
      if (data is Map) {
        return DisplayControlResult.fromJson(Map<String, dynamic>.from(data));
      }
      rethrow;
    }
  }

  /// Altera a entrada de vídeo DDC/CI (MCCS VCP 0x60) de um monitor externo.
  Future<DisplayControlResult> setInputSource({
    required String monitorId,
    String? inputSource,
    int? inputCode,
    String? requestId,
  }) async {
    try {
      final response = await _transport.dio.put(
        '/api/v1/display/input',
        data: {
          'monitorId': monitorId,
          if (inputSource != null) 'inputSource': inputSource,
          if (inputCode != null) 'inputCode': inputCode,
          if (requestId != null) 'requestId': requestId,
        },
      );
      return DisplayControlResult.fromJson(
        Map<String, dynamic>.from(response.data as Map),
      );
    } on DioException catch (e) {
      final data = e.response?.data;
      if (data is Map) {
        return DisplayControlResult.fromJson(Map<String, dynamic>.from(data));
      }
      rethrow;
    }
  }
}
