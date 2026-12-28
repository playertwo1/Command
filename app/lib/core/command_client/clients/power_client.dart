import 'package:dio/dio.dart';

import '../command_http_transport.dart';
import '../models/power_models.dart';

class PowerClient {
  final CommandHttpTransport _transport;

  PowerClient(this._transport);

  /// Obtém informações de rede física e MAC Address do PC para Wake-on-LAN (Onda v0.6 - W0).
  Future<NetworkWakeInfo> getWakeInfo() async {
    final response = await _transport.dio.get('/api/power/wake-info');
    return NetworkWakeInfo.fromJson(response.data as Map<String, dynamic>);
  }

  /// Executa lock, sleep, hibernate, logoff, shutdown, restart ou display_off.
  /// O servidor recusa sem confirmed=true.
  Future<PowerActionResult> executePowerAction({
    required String action,
    required bool confirmed,
    String? requestId,
    String? deviceId,
    int? delaySeconds,
    bool replaceExisting = false,
  }) async {
    try {
      final response = await _transport.dio.post(
        '/api/power/action',
        data: {
          'action': action,
          'confirmed': confirmed,
          if (requestId != null) 'requestId': requestId,
          if (deviceId != null) 'deviceId': deviceId,
          if (delaySeconds != null && delaySeconds > 0)
            'delaySeconds': delaySeconds,
          if (replaceExisting) 'replaceExisting': true,
        },
      );
      return PowerActionResult.fromJson(response.data as Map<String, dynamic>);
    } on DioException catch (e) {
      final data = e.response?.data;
      if (data is Map) {
        return PowerActionResult.fromJson(Map<String, dynamic>.from(data));
      }
      rethrow;
    }
  }

  /// Consulta o timer de ação de energia ativo no host (com fallback para servidores antigos).
  Future<ScheduledPowerAction> getPowerSchedule() async {
    try {
      final response = await _transport.dio.get('/api/power/schedule');
      return ScheduledPowerAction.fromJson(
        Map<String, dynamic>.from(response.data as Map),
      );
    } on DioException catch (e) {
      final code = e.response?.statusCode;
      if (code == 404 || code == 405 || code == 501) {
        return const ScheduledPowerAction.unsupportedOldBackend();
      }
      rethrow;
    }
  }

  /// Cancela o timer de ação de energia atualmente agendado no host.
  Future<CancelScheduledPowerActionResult> cancelPowerSchedule({
    String? scheduleId,
    String? requestId,
  }) async {
    try {
      final response = await _transport.dio.post(
        '/api/power/schedule/cancel',
        data: {
          if (scheduleId != null) 'scheduleId': scheduleId,
          if (requestId != null) 'requestId': requestId,
        },
      );
      return CancelScheduledPowerActionResult.fromJson(
        Map<String, dynamic>.from(response.data as Map),
      );
    } on DioException catch (e) {
      final data = e.response?.data;
      if (data is Map) {
        return CancelScheduledPowerActionResult.fromJson(
          Map<String, dynamic>.from(data),
        );
      }
      rethrow;
    }
  }

  /// Consulta somente leitura da compatibilidade e estado da política ao fechar a tampa.
  Future<LidPowerPolicyStatus> getLidPolicyStatus() async {
    try {
      final response = await _transport.dio.get('/api/power/lid-policy');
      return LidPowerPolicyStatus.fromJson(
        Map<String, dynamic>.from(response.data as Map),
      );
    } on DioException catch (e) {
      final code = e.response?.statusCode;
      if (code == 404 || code == 405 || code == 501) {
        return const LidPowerPolicyStatus(
          lidPresent: false,
          canModify: false,
          state: 'unsupported_old_backend',
          errorCode: 'UNSUPPORTED_OLD_BACKEND',
          errorMessage:
              'Este PC está com uma versão antiga do Command que ainda não suporta política da tampa.',
        );
      }
      rethrow;
    }
  }

  /// Altera ou restaura a política de fechamento da tampa somente na tomada (AC).
  Future<LidPowerPolicyStatus> setLidPolicy({
    required bool keepAwakeOnAc,
    required bool confirmed,
    String? requestId,
  }) async {
    try {
      final response = await _transport.dio.post(
        '/api/power/lid-policy',
        data: {
          'keepAwakeOnAc': keepAwakeOnAc,
          'confirmed': confirmed,
          if (requestId != null) 'requestId': requestId,
        },
      );
      return LidPowerPolicyStatus.fromJson(
        Map<String, dynamic>.from(response.data as Map),
      );
    } on DioException catch (e) {
      final data = e.response?.data;
      if (data is Map) {
        return LidPowerPolicyStatus.fromJson(Map<String, dynamic>.from(data));
      }
      rethrow;
    }
  }
}
