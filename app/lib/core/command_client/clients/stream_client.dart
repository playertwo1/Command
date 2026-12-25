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

  /// Consulta se o modo privacidade do host está ativo.
  Future<bool> getPrivacyMode({String? deviceId}) async {
    final response = await _transport.dio.get(
      '/api/v1/stream/privacy',
      options: _transport.deviceOptions(deviceId),
    );
    final data = response.data;
    if (data is Map) {
      return data['enabled'] == true;
    }
    return false;
  }

  /// Ativa ou desativa o modo privacidade do host (curtain + bloqueio local).
  Future<bool> setPrivacyMode(bool enabled, {String? deviceId}) async {
    final response = await _transport.dio.post(
      '/api/v1/stream/privacy',
      data: {'enabled': enabled},
      options: _transport.deviceOptions(deviceId),
    );
    final data = response.data;
    if (data is Map) {
      return data['enabled'] == true;
    }
    return enabled;
  }

  /// Consulta se o PC possui cabo virtual de áudio pronto para receber microfone do celular.
  Future<Map<String, dynamic>> getMicUplinkStatus({String? deviceId}) async {
    final response = await _transport.dio.get(
      '/api/v1/stream/mic/status',
      options: _transport.deviceOptions(deviceId),
    );
    final data = response.data;
    if (data is Map) {
      return Map<String, dynamic>.from(data);
    }
    return const {'ready': false, 'active': false};
  }

  /// Monta a URL WebSocket autenticada para envio de áudio do microfone ao PC.
  String buildMicUplinkWebSocketUrl({String? deviceId}) {
    final base = _transport.dio.options.baseUrl.replaceAll(RegExp(r'/+$'), '');
    final wsBase = base
        .replaceFirst(RegExp(r'^https://', caseSensitive: false), 'wss://')
        .replaceFirst(RegExp(r'^http://', caseSensitive: false), 'ws://');
    final query = (deviceId != null && deviceId.trim().isNotEmpty)
        ? '?deviceId=${Uri.encodeQueryComponent(deviceId.trim())}'
        : '';
    return '$wsBase/api/v1/stream/mic$query';
  }
}
