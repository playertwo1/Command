import '../command_http_transport.dart';
import '../models/slider_models.dart';

class SliderClient {
  final CommandHttpTransport _transport;

  SliderClient(this._transport);

  Future<List<SliderTarget>> listTargets() async {
    final res = await _transport.dio.get('/api/v1/slider/targets');
    final data = res.data;
    final raw = data is Map ? data['targets'] : data;
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((e) => SliderTarget.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  Future<SliderValue> getValue(String targetId) async {
    final res = await _transport.dio.get(
      '/api/v1/slider/value',
      queryParameters: {'targetId': targetId},
    );
    return SliderValue.fromJson(Map<String, dynamic>.from(res.data as Map));
  }

  Future<SliderValue> setValue(String targetId, double value) async {
    final res = await _transport.dio.post(
      '/api/v1/slider/value',
      data: {'targetId': targetId, 'value': value},
    );
    return SliderValue.fromJson(Map<String, dynamic>.from(res.data as Map));
  }
}
