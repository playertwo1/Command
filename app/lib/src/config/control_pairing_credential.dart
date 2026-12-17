class ControlPairingCredential {
  const ControlPairingCredential({
    required this.deviceId,
    required this.credential,
    this.apiKey,
  });

  final String deviceId;
  final String credential;
  final String? apiKey;
}
