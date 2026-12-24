import 'package:dio/dio.dart';

import '../command_http_transport.dart';
import '../models/window_models.dart';

class WindowsClient {
  final CommandHttpTransport _transport;

  WindowsClient(this._transport);

  Future<List<DesktopWindow>> getWindows() async {
    final response = await _transport.dio.get('/api/v1/windows');
    final data = response.data;
    if (data is! List) return const [];
    return data
        .whereType<Map>()
        .map((e) => DesktopWindow.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  Future<WindowActionResult> performWindowAction({
    required int handle,
    required String action,
    bool confirmed = false,
  }) async {
    try {
      final response = await _transport.dio.post(
        '/api/v1/windows/$handle/action',
        data: {
          'action': action,
          'confirmed': confirmed,
        },
      );
      return WindowActionResult.fromJson(
        Map<String, dynamic>.from(response.data as Map),
      );
    } on DioException catch (e) {
      final data = e.response?.data;
      if (data is Map) {
        return WindowActionResult.fromJson(Map<String, dynamic>.from(data));
      }
      rethrow;
    }
  }
}
