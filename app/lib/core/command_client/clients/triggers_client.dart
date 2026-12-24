import '../command_http_transport.dart';
import '../models/trigger_models.dart';

class TriggersClient {
  final CommandHttpTransport _transport;

  TriggersClient(this._transport);

  Future<List<DeckTrigger>> list() async {
    final res = await _transport.dio.get('/api/triggers');
    final data = res.data;
    final raw = data is Map ? data['triggers'] : data;
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((e) => DeckTrigger.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  Future<DeckTrigger> create(DeckTrigger trigger) async {
    final res = await _transport.dio.post(
      '/api/triggers',
      data: trigger.toJson(),
    );
    return DeckTrigger.fromJson(Map<String, dynamic>.from(res.data as Map));
  }

  Future<DeckTrigger> update(String id, DeckTrigger trigger) async {
    final res = await _transport.dio.put(
      '/api/triggers/${Uri.encodeComponent(id)}',
      data: trigger.toJson(),
    );
    return DeckTrigger.fromJson(Map<String, dynamic>.from(res.data as Map));
  }

  Future<DeckTrigger> setEnabled(String id, bool enabled) async {
    final res = await _transport.dio.patch(
      '/api/triggers/${Uri.encodeComponent(id)}/enabled',
      data: {'enabled': enabled},
    );
    return DeckTrigger.fromJson(Map<String, dynamic>.from(res.data as Map));
  }

  Future<TriggerExecutionResult> test(String id) async {
    final res = await _transport.dio.post(
      '/api/triggers/${Uri.encodeComponent(id)}/test',
    );
    return TriggerExecutionResult.fromJson(
      Map<String, dynamic>.from(res.data as Map),
    );
  }

  Future<void> delete(String id) async {
    await _transport.dio.delete('/api/triggers/${Uri.encodeComponent(id)}');
  }
}
