import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// Minimum payload size to offload SHA-256 hashing to a background isolate.
/// Below this threshold, hashing takes microseconds (less than isolate spawn
/// overhead) and remains compatible with FakeAsync widget tests.
const int _isolateThresholdBytes = 64 * 1024;

/// Computes the lowercase hex SHA-256 digest of [bytes].
///
/// Payloads of at least 64 KiB are hashed on a background isolate using
/// [TransferableTypedData] to avoid main-isolate stalls and buffer copy
/// overhead.
Future<String> computeSha256Hex(Uint8List bytes) {
  if (bytes.length < _isolateThresholdBytes) {
    return Future<String>.value(sha256.convert(bytes).toString().toLowerCase());
  }
  final transferable = TransferableTypedData.fromList([bytes]);
  return Isolate.run(() {
    final view = transferable.materialize().asUint8List();
    return sha256.convert(view).toString().toLowerCase();
  });
}
