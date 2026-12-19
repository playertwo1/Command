import '../command_http_transport.dart';
import '../models/display_models.dart';

class StreamClient {
  final CommandHttpTransport _transport;

  StreamClient(this._transport);

  /// Lista os monitores conectados no PC para streaming e captura.
  Future<List<DisplayInfo>> getDisplays({String? deviceId}) async {
    final response = await _transport.dio.get(
      '/api/v1/stream/displays',
      options: _transport.deviceOptions(deviceId),
    );
    final raw = response.data;
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((item) => DisplayInfo.fromJson(Map<String, dynamic>.from(item)))
        .toList();
  }
}
