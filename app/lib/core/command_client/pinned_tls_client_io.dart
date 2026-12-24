import 'dart:io';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import 'control_certificate_pin.dart';
import 'pinned_tls_client.dart';

/// Creates a `dart:io` [HttpClient] with no trusted system CAs so every TLS
/// handshake must pass [badCertificateCallback] against the exact SHA-256 pin.
HttpClient createPinnedDartHttpClient(PinnedTlsConfig config) {
  final expectedHost = config.host.toLowerCase();
  final expectedPort = config.port;
  final expectedPin = config.certificatePin.toLowerCase();

  final client = HttpClient(context: SecurityContext(withTrustedRoots: false));
  client.badCertificateCallback =
      (X509Certificate cert, String host, int port) =>
          host.toLowerCase() == expectedHost &&
          port == expectedPort &&
          matchesControlCertificatePin(cert.der, expectedPin);
  return client;
}

HttpClientAdapter createPinnedDioAdapter(PinnedTlsConfig config) {
  final expectedHost = config.host.toLowerCase();
  final expectedPort = config.port;
  final expectedPin = config.certificatePin.toLowerCase();

  return IOHttpClientAdapter(
    createHttpClient: () => createPinnedDartHttpClient(config),
    validateCertificate: (certificate, host, port) =>
        certificate != null &&
        host.toLowerCase() == expectedHost &&
        port == expectedPort &&
        matchesControlCertificatePin(certificate.der, expectedPin),
  );
}

http.Client createPinnedHttpClient(PinnedTlsConfig config) =>
    IOClient(createPinnedDartHttpClient(config));
