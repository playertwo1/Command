import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// Web-safe fallback computing the lowercase hex SHA-256 digest of [bytes].
Future<String> computeSha256Hex(Uint8List bytes) async {
  return sha256.convert(bytes).toString().toLowerCase();
}
