import '../command_http_transport.dart';
import '../models/action_schema_models.dart';
import '../models/app_catalog_models.dart';

class AppsJobsClient {
  final CommandHttpTransport _transport;

  AppsJobsClient(this._transport);

  /// Lista os aplicativos autorizados na allowlist do PC.
  Future<List<AllowedApp>> getApps() async {
    final response = await _transport.dio.get('/api/apps');
    return (response.data as List)
        .map((e) => AllowedApp.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// Lista aplicativos em execução com janela aberta no PC (`GET /api/system/apps`).
  Future<List<FieldOption>> getSystemApps() async {
    final response = await _transport.dio.get('/api/system/apps');
    final data = response.data;
    return (data is List ? data : const [])
        .map(FieldOption.fromJson)
        .where((o) => o.value.isNotEmpty)
        .toList();
  }

  /// Atualiza o catálogo de aplicativos instalados no PC (`POST /api/installed-apps/refresh`).
  Future<List<FieldOption>> refreshInstalledApps() async {
    final response = await _transport.dio.post('/api/installed-apps/refresh');
    final data = response.data;
    return (data is List ? data : const [])
        .map(FieldOption.fromJson)
        .where((o) => o.value.isNotEmpty)
        .toList();
  }

  /// Inicia um aplicativo autorizado no PC com proteção contra repetição.
  Future<CommandJob> launchApp(
    String appId, {
    required String requestId,
    String? deviceId,
  }) async {
    final response = await _transport.dio.post(
      '/api/apps/$appId/launch',
      data: {'requestId': requestId, 'deviceId': deviceId},
    );
    return CommandJob.fromJson(response.data as Map<String, dynamic>);
  }

  /// Encerra um aplicativo autorizado com confirmação obrigatória.
  Future<CommandJob> killApp(
    String appId, {
    required String requestId,
    required bool confirmed,
    int? processId,
    DateTime? startTimeUtc,
    String? deviceId,
  }) async {
    final response = await _transport.dio.post(
      '/api/apps/$appId/kill',
      data: {
        'requestId': requestId,
        'confirmed': confirmed,
        'processId': processId,
        'startTimeUtc': startTimeUtc?.toIso8601String(),
        'deviceId': deviceId,
      },
    );
    return CommandJob.fromJson(response.data as Map<String, dynamic>);
  }

  /// Obtém histórico recente de execuções no PC.
  Future<List<CommandJob>> getJobs({String? deviceId, int limit = 50}) async {
    final response = await _transport.dio.get(
      '/api/jobs',
      queryParameters: {
        if (deviceId != null) 'deviceId': deviceId,
        'limit': limit,
      },
    );
    return (response.data as List)
        .map((e) => CommandJob.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// Limpa o histórico de execuções.
  Future<void> clearJobs({String? deviceId}) async {
    await _transport.dio.delete(
      '/api/jobs',
      queryParameters: {if (deviceId != null) 'deviceId': deviceId},
    );
  }
}
