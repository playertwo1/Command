class ControlPairingCredential {
  const ControlPairingCredential({
    required this.deviceId,
    required this.credential,
    this.apiKey,
    this.certificatePin,
  });

  final String deviceId;
  final String credential;
  final String? apiKey;
  final String? certificatePin;
}

class ControlPairingPinRequest {
  const ControlPairingPinRequest({
    required this.host,
    required this.pin,
    this.port = 4788,
    this.httpPort = 4787,
    this.expectedCheckCode,
  });

  final String host;
  final String pin;
  final int port;
  final int httpPort;
  final String? expectedCheckCode;
}

enum ControlPairingPinErrorKind {
  invalidPin,
  rateLimited,
  certificateMismatch,
  invalidResponse,
  network,
}

class ControlPairingPinException implements Exception {
  const ControlPairingPinException(this.kind, [this.message]);

  final ControlPairingPinErrorKind kind;
  final String? message;

  @override
  String toString() =>
      'ControlPairingPinException($kind${message != null ? ': $message' : ''})';
}

