import '../command_http_transport.dart';
import '../models/display_control_models.dart';

class DisplayControlClient {
  final CommandHttpTransport _transport;

  DisplayControlClient(this._transport);

  Future<DisplayCapabilities> getCapabilities() async {
    final res = await _transport.dio.get('/api/display/capabilities');
    return DisplayCapabilities.fromJson(
      Map<String, dynamic>.from(res.data as Map),
    );
  }

  Future<void> setBrightness(String monitorId, int brightness) async {
    await _transport.dio.post(
      '/api/display/brightness',
      data: {'monitorId': monitorId, 'brightness': brightness.clamp(0, 100)},
    );
  }

  Future<void> setProjectionMode(String mode) async {
    await _transport.dio.post('/api/display/projection', data: {'mode': mode});
  }
}
