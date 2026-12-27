import 'package:dio/dio.dart';

import '../command_http_transport.dart';
import '../models/diagnostics_models.dart';

class DiagnosticsClient {
  final CommandHttpTransport _transport;

  DiagnosticsClient(this._transport);

  /// Consulta os serviços do Windows permitidos na allowlist de monitoramento (S3/S5).
  Future<List<WindowsServiceItem>> getServices({List<String>? names}) async {
    final Map<String, dynamic> query = {};
    if (names != null && names.isNotEmpty) {
      query['names'] = names.join(',');
    }
    final response = await _transport.dio.get(
      '/api/services',
      queryParameters: query.isNotEmpty ? query : null,
    );
    final list = response.data as List<dynamic>;
    return list
        .map((e) => WindowsServiceItem.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// Consulta os processos que mais consomem memória e CPU no PC (S3/S5).
  Future<TopProcessesData> getTopProcesses({int count = 5}) async {
    final response = await _transport.dio.get(
      '/api/processes/top',
      queryParameters: {'count': count},
    );
    return TopProcessesData.fromJson(response.data as Map<String, dynamic>);
  }

  /// Solicita o encerramento protegido de um processo específico por PID.
  Future<ProcessTerminateResult> terminateProcess({
    required int pid,
    required String requestId,
    String mode = 'graceful',
    DateTime? expectedStartTimeUtc,
    bool confirmed = true,
  }) async {
    try {
      final response = await _transport.dio.post(
        '/api/v1/processes/$pid/terminate',
        data: {
          'confirmed': confirmed,
          'requestId': requestId,
          'mode': mode,
          if (expectedStartTimeUtc != null)
            'expectedStartTimeUtc': expectedStartTimeUtc
                .toUtc()
                .toIso8601String(),
        },
      );
      final data = response.data is Map<String, dynamic>
          ? response.data as Map<String, dynamic>
          : const <String, dynamic>{};
      final status = (data['status'] ?? data['Status'] ?? 'succeeded')
          .toString();
      return ProcessTerminateResult(
        success: status != 'failed',
        status: status,
        errorMessage: (data['errorMessage'] ?? data['ErrorMessage'])
            ?.toString(),
        statusCode: response.statusCode,
      );
    } on DioException catch (e) {
      final data = e.response?.data;
      String? errorCode;
      String? errorMessage;
      if (data is Map<String, dynamic>) {
        errorCode = (data['errorCode'] ?? data['ErrorCode'])?.toString();
        errorMessage =
            (data['error'] ??
                    data['Error'] ??
                    data['errorMessage'] ??
                    data['ErrorMessage'])
                ?.toString();
      }
      return ProcessTerminateResult(
        success: false,
        errorCode: errorCode,
        errorMessage: errorMessage ?? e.message,
        statusCode: e.response?.statusCode,
      );
    }
  }

  /// Realiza um ping de diagnóstico no servidor medindo o RTT (Round-Trip Time) em milissegundos (S8).
  Future<PingResult> ping() async {
    final sw = Stopwatch()..start();
    final response = await _transport.dio.get('/api/ping');
    sw.stop();
    final latencyMs = sw.elapsedMilliseconds;
    final map = response.data is Map<String, dynamic>
        ? response.data as Map<String, dynamic>
        : <String, dynamic>{};
    return PingResult.fromJson(map, latencyMs);
  }

  /// Consulta o diagnóstico de rede da Bridge (`GET /api/v1/diagnostics/network`).
  /// Retorna `null` graciosamente quando uma Bridge mais antiga responde HTTP 404.
  Future<PcNetworkDiagnosticsReport?> getNetworkDiagnostics({
    Duration? timeout,
  }) async {
    try {
      final response = await _transport.dio.get(
        '/api/v1/diagnostics/network',
        options: timeout != null
            ? Options(sendTimeout: timeout, receiveTimeout: timeout)
            : null,
      );
      if (response.data is Map<String, dynamic>) {
        return PcNetworkDiagnosticsReport.fromJson(
          response.data as Map<String, dynamic>,
        );
      }
      return null;
    } on DioException catch (e) {
      if (e.response?.statusCode == 404) {
        return null;
      }
      rethrow;
    }
  }

  /// Consulta o tail sanitizado dos logs do servidor (`GET /api/v1/diagnostics/logs`).
  /// Retorna `null` graciosamente quando uma Bridge mais antiga responde HTTP 404.
  Future<PcServerLogsResponse?> getServerLogs({
    int limit = 200,
    String? minLevel,
    bool sanitize = true,
    Duration? timeout,
  }) async {
    final query = <String, dynamic>{
      'limit': limit,
      'sanitize': sanitize,
      if (minLevel != null && minLevel.isNotEmpty) 'minLevel': minLevel,
    };
    try {
      final response = await _transport.dio.get(
        '/api/v1/diagnostics/logs',
        queryParameters: query,
        options: timeout != null
            ? Options(sendTimeout: timeout, receiveTimeout: timeout)
            : null,
      );
      if (response.data is Map<String, dynamic>) {
        return PcServerLogsResponse.fromJson(
          response.data as Map<String, dynamic>,
        );
      }
      return null;
    } on DioException catch (e) {
      if (e.response?.statusCode == 404) {
        return null;
      }
      rethrow;
    }
  }
}
