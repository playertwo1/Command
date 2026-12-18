import 'package:dio/dio.dart';

import '../command_http_transport.dart';
import '../models/security_update_models.dart';

class SecurityUpdatesClient {
  final CommandHttpTransport _transport;

  SecurityUpdatesClient(this._transport);

  /// Lista todas as permissões RBAC de dispositivos conhecidos (Onda P0).
  Future<List<DevicePermissionModel>> getSecurityDevices() async {
    final response = await _transport.dio.get('/api/v1/security/devices');
    final data = response.data;
    if (data is List) {
      return data
          .map((e) => DevicePermissionModel.fromJson(
              Map<String, dynamic>.from(e as Map)))
          .toList();
    }
    return [];
  }

  /// Define a role RBAC de um dispositivo (ex: admin, operator, viewer) (Onda P0).
  Future<DevicePermissionModel> setDeviceRole(
      String deviceId, String role) async {
    final response = await _transport.dio.post(
      '/api/v1/security/devices/role',
      data: {'deviceId': deviceId, 'role': role},
    );
    return DevicePermissionModel.fromJson(
        Map<String, dynamic>.from(response.data as Map));
  }

  /// Lista todos os dispositivos pareados na Bridge (metadados, papel e sessão ativa).
  Future<List<PairedDeviceModel>> getPairedDevices() async {
    final response = await _transport.dio.get('/api/v1/pairing/devices');
    final data = response.data;
    if (data is List) {
      return data
          .map((e) => PairedDeviceModel.fromJson(
              Map<String, dynamic>.from(e as Map)))
          .toList();
    }
    return [];
  }

  /// Revoga a credencial de um dispositivo pareado e encerra eventual sessão ativa.
  Future<void> revokePairedDevice(String deviceId) async {
    await _transport.dio.post(
      '/api/v1/pairing/devices/${Uri.encodeComponent(deviceId)}/revoke',
    );
  }

  /// Obtém o log de auditoria de segurança (Onda P0).
  Future<List<SecurityAuditEntryModel>> getSecurityAudit(
      {int limit = 100}) async {
    final response = await _transport.dio.get(
      '/api/v1/security/audit',
      queryParameters: {'limit': limit},
    );
    final data = response.data;
    if (data is List) {
      return data
          .map((e) => SecurityAuditEntryModel.fromJson(
              Map<String, dynamic>.from(e as Map)))
          .toList();
    }
    return [];
  }

  /// Exporta backup criptografado com chave derivada por PBKDF2/Argon2 e AES-GCM (Onda P1).
  Future<EncryptedBackupEnvelopeModel> exportEncryptedBackup(
      String passphrase) async {
    final response = await _transport.dio.post(
      '/api/v1/backup/encrypted/export',
      data: {'passphrase': passphrase},
    );
    return EncryptedBackupEnvelopeModel.fromJson(
        Map<String, dynamic>.from(response.data as Map));
  }

  /// Restaura dados a partir de um envelope criptografado validado (Onda P1).
  Future<EncryptedBackupRestoreResultModel> restoreEncryptedBackup(
    EncryptedBackupEnvelopeModel envelope,
    String passphrase, {
    bool stripPrivileged = false,
  }) async {
    try {
      final response = await _transport.dio.post(
        '/api/v1/backup/encrypted/restore',
        data: {
          'passphrase': passphrase,
          'envelope': envelope.toJson(),
          'stripPrivileged': stripPrivileged,
        },
      );
      return EncryptedBackupRestoreResultModel.fromJson(
          Map<String, dynamic>.from(response.data as Map));
    } on DioException catch (e) {
      final data = e.response?.data;
      if (e.response?.statusCode == 403 && data is Map) {
        return EncryptedBackupRestoreResultModel.fromJson(
            Map<String, dynamic>.from(data));
      }
      rethrow;
    }
  }

  /// Consulta o status de atualizações e canal do sistema (Onda P2).
  Future<UpdateStatusModel> getUpdateStatus() async {
    final response = await _transport.dio.get('/api/v1/system/update/status');
    return UpdateStatusModel.fromJson(
        Map<String, dynamic>.from(response.data as Map));
  }

  /// Obtém métricas de estabilidade e integridade da bridge (Onda P2).
  Future<SystemStabilityModel> getSystemStability() async {
    final response = await _transport.dio.get('/api/v1/system/stability');
    return SystemStabilityModel.fromJson(
        Map<String, dynamic>.from(response.data as Map));
  }
}
