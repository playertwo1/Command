/// Sessão temporária de pareamento gerada pelo PC para exibição no configurador web.
class PairingSession {
  final String sessionId;
  final String qrPngBase64;
  final DateTime expiresAtUtc;
  final String lanIp;
  final int httpPort;
  final int httpsPort;
  final String? tailscaleIp;
  final String pin;
  final String certificateCheckCode;
  final String pairingUri;

  const PairingSession({
    required this.sessionId,
    required this.qrPngBase64,
    required this.expiresAtUtc,
    required this.lanIp,
    required this.httpPort,
    required this.httpsPort,
    this.tailscaleIp,
    this.pin = '',
    this.certificateCheckCode = '',
    this.pairingUri = '',
  });

  factory PairingSession.fromJson(Map<String, dynamic> json) {
    final expiresRaw = json['expiresAtUtc']?.toString() ?? '';
    final parsedExpires =
        DateTime.tryParse(expiresRaw)?.toUtc() ??
        DateTime.now().toUtc().add(const Duration(minutes: 2));
    return PairingSession(
      sessionId: json['sessionId']?.toString() ?? '',
      qrPngBase64: json['qrPngBase64']?.toString() ?? '',
      expiresAtUtc: parsedExpires,
      lanIp: json['lanIp']?.toString() ?? '',
      httpPort: (json['httpPort'] as num?)?.toInt() ?? 4787,
      httpsPort: (json['httpsPort'] as num?)?.toInt() ?? 4788,
      tailscaleIp: json['tailscaleIp']?.toString(),
      pin: json['pin']?.toString() ?? '',
      certificateCheckCode: json['certificateCheckCode']?.toString() ?? '',
      pairingUri: json['pairingUri']?.toString() ?? '',
    );
  }
}

/// Estado atual de uma sessão de pareamento consultado via polling.
class PairingSessionStatus {
  final String sessionId;
  final String status;
  final DateTime expiresAtUtc;
  final String? deviceId;
  final DateTime? pairedAtUtc;

  const PairingSessionStatus({
    required this.sessionId,
    required this.status,
    required this.expiresAtUtc,
    this.deviceId,
    this.pairedAtUtc,
  });

  bool get isPending => status == 'pending';
  bool get isPaired => status == 'paired';
  bool get isExpired => status == 'expired';

  factory PairingSessionStatus.fromJson(Map<String, dynamic> json) {
    final expiresRaw = json['expiresAtUtc']?.toString() ?? '';
    final pairedRaw = json['pairedAtUtc']?.toString();
    return PairingSessionStatus(
      sessionId: json['sessionId']?.toString() ?? '',
      status: (json['status']?.toString() ?? 'pending').toLowerCase(),
      expiresAtUtc:
          DateTime.tryParse(expiresRaw)?.toUtc() ?? DateTime.now().toUtc(),
      deviceId: json['deviceId']?.toString(),
      pairedAtUtc: pairedRaw != null
          ? DateTime.tryParse(pairedRaw)?.toUtc()
          : null,
    );
  }
}
