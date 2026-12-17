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
}
