import 'package:dio/dio.dart';

import '../command_http_transport.dart';
import '../models/remote_input_models.dart';

class RemoteInputClient {
  final CommandHttpTransport _transport;

  RemoteInputClient(this._transport);

  Never _handleRemoteInputDioException(DioException e) {
    final statusCode = e.response?.statusCode;
    final data = e.response?.data;
    String? reason;
    String? activeDeviceId;
    if (data is Map) {
      reason = (data['error'] ?? data['reason'])?.toString();
      activeDeviceId = data['activeDeviceId']?.toString();
    }

    if (statusCode == 423) {
      throw RemoteInputLockedException(
        reason ?? 'Sessão do Windows bloqueada ou sem display ativo.',
      );
    } else if (statusCode == 403) {
      throw RemoteInputForbiddenException(
        reason ??
            'Dispositivo sem permissão para controle remoto (ViewerOnly).',
      );
    } else if (statusCode == 409) {
      if (reason != null && reason.toUpperCase() == 'NO_ACTIVE_SESSION') {
        throw RemoteInputSessionExpiredException(reason);
      }
      throw RemoteInputConflictException(
        reason ?? 'Outro dispositivo já está controlando esta sessão.',
        activeDeviceId,
      );
    } else if (statusCode == 413) {
      throw RemoteInputTextTooLargeException(
        reason ?? 'Texto excede o limite máximo permitido de 500 caracteres.',
      );
    } else if (statusCode == 429) {
      throw RemoteInputRateLimitException(
        reason ??
            'Taxa de eventos remotos excedeu o limite seguro (rate limit).',
      );
    }
    throw e;
  }

  /// Inicia uma sessão de controle remoto (Fase R1).
  Future<RemoteControlSessionInfo> startRemoteInputSession({
    String? deviceId,
  }) async {
    try {
      final response = await _transport.dio.post(
        '/api/v1/input/session/start',
        options: _transport.deviceOptions(deviceId),
      );
      return RemoteControlSessionInfo.fromJson(
        Map<String, dynamic>.from(response.data as Map),
      );
    } on DioException catch (e) {
      _handleRemoteInputDioException(e);
    }
  }

  /// Finaliza a sessão ativa de controle remoto (Fase R1).
  Future<void> endRemoteInputSession({String? deviceId}) async {
    try {
      await _transport.dio.post(
        '/api/v1/input/session/end',
        options: _transport.deviceOptions(deviceId),
      );
    } on DioException catch (e) {
      _handleRemoteInputDioException(e);
    }
  }

  /// Obtém o estado atual da sessão de controle remoto (Fase R1).
  Future<RemoteControlSessionInfo> getRemoteInputSession({
    String? deviceId,
  }) async {
    try {
      final response = await _transport.dio.get(
        '/api/v1/input/session',
        options: _transport.deviceOptions(deviceId),
      );
      return RemoteControlSessionInfo.fromJson(
        Map<String, dynamic>.from(response.data as Map),
      );
    } on DioException catch (e) {
      _handleRemoteInputDioException(e);
    }
  }

  /// Envia deslocamento relativo do cursor do mouse (dx, dy) (Fase R1).
  Future<void> sendMouseMove(double dx, double dy, {String? deviceId}) async {
    try {
      await _transport.dio.post(
        '/api/v1/input/move',
        data: {'dx': dx, 'dy': dy},
        options: _transport.deviceOptions(deviceId),
      );
    } on DioException catch (e) {
      _handleRemoteInputDioException(e);
    }
  }

  /// Envia clique ou ação de botão do mouse, opcionalmente com coordenadas normalizadas (Fase R1/R2).
  Future<void> sendMouseClick(
    String button, {
    String action = 'click',
    double? normalizedX,
    double? normalizedY,
    String? deviceId,
    String? displayId,
  }) async {
    try {
      await _transport.dio.post(
        '/api/v1/input/click',
        data: {
          'button': button,
          'action': action,
          if (normalizedX != null) 'normalizedX': normalizedX,
          if (normalizedY != null) 'normalizedY': normalizedY,
          if (displayId != null && displayId.isNotEmpty) 'displayId': displayId,
        },
        options: _transport.deviceOptions(deviceId),
      );
    } on DioException catch (e) {
      _handleRemoteInputDioException(e);
    }
  }

  /// Envia rolagem de roda do mouse (deltaX, deltaY) (Fase R1).
  Future<void> sendMouseScroll(
    int deltaX,
    int deltaY, {
    String? deviceId,
  }) async {
    try {
      await _transport.dio.post(
        '/api/v1/input/scroll',
        data: {'deltaX': deltaX, 'deltaY': deltaY},
        options: _transport.deviceOptions(deviceId),
      );
    } on DioException catch (e) {
      _handleRemoteInputDioException(e);
    }
  }

  /// Envia tecla ou atalho validado contra a allowlist (Fase R1).
  Future<void> sendKeyInput(String key, {String? deviceId}) async {
    try {
      await _transport.dio.post(
        '/api/v1/input/key',
        data: {'key': key},
        options: _transport.deviceOptions(deviceId),
      );
    } on DioException catch (e) {
      _handleRemoteInputDioException(e);
    }
  }

  /// Envia texto com limite máximo de 500 caracteres (Fase R1).
  Future<void> sendTextInput(String text, {String? deviceId}) async {
    try {
      await _transport.dio.post(
        '/api/v1/input/text',
        data: {'text': text},
        options: _transport.deviceOptions(deviceId),
      );
    } on DioException catch (e) {
      _handleRemoteInputDioException(e);
    }
  }
}
