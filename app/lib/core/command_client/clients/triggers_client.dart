import '../command_http_transport.dart';
import '../models/trigger_models.dart';

class TriggersClient {
  final CommandHttpTransport _transport;

  TriggersClient(this._transport);

  Future<List<DeckTriggerData>> getTriggers() async {
    final response = await _transport.dio.get('/api/triggers');
    return (response.data as List)
        .map((e) => DeckTriggerData.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<DeckTriggerData> saveTrigger(DeckTriggerData trigger) async {
    final response = await _transport.dio.post(
      '/api/triggers',
      data: trigger.toJson(),
    );
    return DeckTriggerData.fromJson(response.data as Map<String, dynamic>);
  }

  Future<void> deleteTrigger(String id) async {
    await _transport.dio.delete('/api/triggers/$id');
  }

  Future<TriggerTestResult> testTrigger(String id) async {
    final response = await _transport.dio.post('/api/triggers/$id/test');
    return TriggerTestResult.fromJson(response.data as Map<String, dynamic>);
  }
}
