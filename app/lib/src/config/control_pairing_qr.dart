import 'package:command/src/connection/constants.dart';
import 'package:command/src/connection/reconnection_fallback_service.dart';

class ControlPairingQr {
  const ControlPairingQr({
    required this.ip,
    required this.port,
    required this.ticket,
    required this.pin,
    this.httpPort = 4787,
    this.tailscaleIp,
  });

  final String ip;
  final int port;
  final int httpPort;
  final String ticket;
  final String pin;
  final String? tailscaleIp;

  static ControlPairingQr? tryParse(String value) {
    final uri = Uri.tryParse(value.trim());
    if (uri == null ||
        (uri.scheme != 'command' && uri.scheme != 'droiddeck') ||
        uri.host != 'control-pair') {
      return null;
    }
    final params = uri.queryParametersAll;
    if (params.values.any((values) => values.length != 1)) return null;
    final ip = params['ip']?.single;
    final rawTsIp = params['tsIp']?.single.trim();
    final portText = params['port']?.single;
    final httpPortText = params['httpPort']?.single;
    final ticket = params['ticket']?.single;
    final pin = params['pin']?.single.toLowerCase();
    final port = int.tryParse(portText ?? '');
    final httpPort = httpPortText == null
        ? int.parse(Constants.defaultPort)
        : int.tryParse(httpPortText);
    if (ip == null ||
        ip.isEmpty ||
        ip.length > 253 ||
        port != 4788 ||
        httpPort == null ||
        httpPort < 1 ||
        httpPort > 65535 ||
        ticket == null ||
        !RegExp(r'^[A-Za-z0-9_-]{22,128}$').hasMatch(ticket) ||
        pin == null ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(pin)) {
      return null;
    }
    final tailscaleIp =
        (rawTsIp != null &&
            rawTsIp.isNotEmpty &&
            rawTsIp.length <= 253 &&
            ReconnectionFallbackService.isTailscaleIp(rawTsIp))
        ? rawTsIp
        : null;
    return ControlPairingQr(
      ip: ip,
      port: port!,
      httpPort: httpPort,
      ticket: ticket,
      pin: pin,
      tailscaleIp: tailscaleIp,
    );
  }
}

class LegacyPairingQr {
  const LegacyPairingQr({
    required this.ip,
    required this.port,
    required this.apiKey,
  });

  final String ip;
  final String port;
  final String apiKey;

  static LegacyPairingQr? tryParse(String value) {
    final uri = Uri.tryParse(value.trim());
    if (uri == null ||
        (uri.scheme != 'command' && uri.scheme != 'droiddeck') ||
        uri.host == 'control-pair') {
      return null;
    }
    final ip = uri.queryParameters['ip'];
    final port = uri.queryParameters['port'] ?? Constants.defaultPort;
    final key = uri.queryParameters['key'];
    final parsedPort = int.tryParse(port);
    if (ip == null ||
        ip.isEmpty ||
        key == null ||
        key.isEmpty ||
        parsedPort == null ||
        parsedPort < 1 ||
        parsedPort > 65535) {
      return null;
    }
    return LegacyPairingQr(ip: ip, port: port, apiKey: key);
  }
}
