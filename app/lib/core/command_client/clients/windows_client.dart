import '../command_http_transport.dart';
import '../models/window_models.dart';

class WindowsClient {
  final CommandHttpTransport _transport;

  WindowsClient(this._transport);

  Future<List<DesktopWindowInfo>> listWindows() async {
    final res = await _transport.dio.get('/api/windows');
    final data = res.data;
    final raw = data is Map ? data['windows'] : data;
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((e) => DesktopWindowInfo.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  Future<void> focusWindow(int handle) async {
    await _transport.dio.post('/api/windows/$handle/focus');
  }

  Future<void> minimizeWindow(int handle) async {
    await _transport.dio.post('/api/windows/$handle/minimize');
  }

  Future<void> maximizeWindow(int handle) async {
    await _transport.dio.post('/api/windows/$handle/maximize');
  }

  Future<void> closeWindow(int handle, {required bool confirm}) async {
    await _transport.dio.post(
      '/api/windows/$handle/close',
      data: {'confirm': confirm},
    );
  }
}
