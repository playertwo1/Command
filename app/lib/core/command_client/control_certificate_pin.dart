import 'package:crypto/crypto.dart';

bool matchesControlCertificatePin(
  List<int>? certificateDer,
  String expectedPin,
) =>
    certificateDer != null &&
    sha256.convert(certificateDer).toString() == expectedPin.toLowerCase();

/// Formats the first 8 hex characters of a SHA-256 certificate pin as `XXXX-XXXX`
/// to match the desktop pairing dialog check code.
String formatControlCertificateCheckCode(String sha256Pin) {
  final cleaned = sha256Pin.trim().toUpperCase();
  if (cleaned.length < 8) return cleaned;
  return '${cleaned.substring(0, 4)}-${cleaned.substring(4, 8)}';
}

/// Normalizes a user-entered certificate check code by stripping whitespace and hyphens.
String normalizeControlCertificateCheckCode(String raw) =>
    raw.replaceAll(RegExp(r'[\s-]+'), '').trim().toUpperCase();

