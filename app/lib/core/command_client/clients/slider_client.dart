import '../command_http_transport.dart';
import '../models/slider_models.dart';

class SliderClient {
  final CommandHttpTransport _transport;

  SliderClient(this._transport);

  Future<List<SliderTargetCategory>> getTargets() async {
    final response = await _transport.dio.get('/api/v1/slider/targets');
    final data = response.data;
    if (data is! List) return const [];
    return data
        .whereType<Map>()
        .map(
          (e) => SliderTargetCategory.fromJson(Map<String, dynamic>.from(e)),
        )
        .toList();
  }

  Future<SliderValue> getValue(String target, String entityId) async {
    final response = await _transport.dio.get(
      '/api/v1/slider/value',
      queryParameters: {'target': target, 'entityId': entityId},
    );
    return SliderValue.fromJson(
      Map<String, dynamic>.from(response.data as Map),
    );
  }

  Future<SliderValue> setValue(
    String target,
    String entityId,
    double value,
  ) async {
    final response = await _transport.dio.put(
      '/api/v1/slider/value',
      data: {'target': target, 'entityId': entityId, 'value': value},
    );
    return SliderValue.fromJson(
      Map<String, dynamic>.from(response.data as Map),
    );
  }
}
