import '../command_http_transport.dart';
import '../models/routine_models.dart';

class RoutinesClient {
  final CommandHttpTransport _transport;

  RoutinesClient(this._transport);

  /// Lista todas as rotinas e modos de ambiente configurados no PC (Onda v0.5 - M1/M2).
  Future<List<RoutineDefinitionData>> getRoutines() async {
    final response = await _transport.dio.get('/api/routines');
    return (response.data as List)
        .map((e) => RoutineDefinitionData.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// Salva ou atualiza uma rotina customizada no PC (Onda v0.5 - M2).
  Future<RoutineDefinitionData> saveRoutine(
    RoutineDefinitionData routine,
  ) async {
    final response = await _transport.dio.post(
      '/api/routines',
      data: routine.toJson(),
    );
    return RoutineDefinitionData.fromJson(
      response.data as Map<String, dynamic>,
    );
  }

  /// Remove uma rotina customizada do PC (Onda v0.5 - M2).
  Future<void> deleteRoutine(String id) async {
    await _transport.dio.delete('/api/routines/$id');
  }

  /// Executa uma rotina passo a passo com confirmação obrigatória (Onda v0.5 - M1/M2).
  Future<RoutineExecutionResult> executeRoutine(
    String id, {
    bool confirmed = true,
    String? deviceId,
  }) async {
    final response = await _transport.dio.post(
      '/api/routines/$id/execute',
      queryParameters: {'confirmed': confirmed},
      options: _transport.deviceOptions(deviceId),
    );
    return RoutineExecutionResult.fromJson(
      response.data as Map<String, dynamic>,
    );
  }
}
