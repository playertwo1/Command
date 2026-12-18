import '../command_http_transport.dart';
import '../models/pairing_models.dart';

class PairingClient {
  final CommandHttpTransport _transport;

  PairingClient(this._transport);

  /// Cria uma nova sessão temporária de pareamento (somente loopback no PC).
  Future<PairingSession> createPairingSession() async {
    final response = await _transport.dio.post('/api/v1/pairing/session');
    return PairingSession.fromJson(
      Map<String, dynamic>.from(response.data as Map),
    );
  }

  /// Consulta o estado atual (`pending`, `paired` ou `expired`) da sessão.
  Future<PairingSessionStatus> getPairingSessionStatus(String sessionId) async {
    final response = await _transport.dio.get(
      '/api/v1/pairing/session/${Uri.encodeComponent(sessionId)}',
    );
    return PairingSessionStatus.fromJson(
      Map<String, dynamic>.from(response.data as Map),
    );
  }
}
