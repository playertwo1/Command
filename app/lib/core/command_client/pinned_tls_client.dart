import 'package:dio/dio.dart';
import 'package:http/http.dart' as http;

import 'pinned_tls_client_stub.dart'
    if (dart.library.io) 'pinned_tls_client_io.dart'
    as impl;

/// Configuration for a pinned TLS connection to a Windows Bridge HTTPS listener.
class PinnedTlsConfig {
  final String host;
  final int port;
  final String certificatePin;

  const PinnedTlsConfig({
    required this.host,
    required this.port,
    required this.certificatePin,
  });

  /// Extracts host and port from an `https://` [baseUrl] when [certificatePin] is present.
  static PinnedTlsConfig? tryFromBaseUrl(
    String baseUrl,
    String? certificatePin,
  ) {
    if (certificatePin == null || certificatePin.trim().isEmpty) return null;
    final uri = Uri.tryParse(baseUrl.trim());
    if (uri == null ||
        uri.scheme.toLowerCase() != 'https' ||
        uri.host.isEmpty) {
      return null;
    }
    return PinnedTlsConfig(
      host: uri.host,
      port: uri.hasPort ? uri.port : 4788,
      certificatePin: certificatePin.trim().toLowerCase(),
    );
  }

  String get _normalizedHost => host.trim().toLowerCase();
  String get _normalizedPin => certificatePin.trim().toLowerCase();

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PinnedTlsConfig &&
          runtimeType == other.runtimeType &&
          _normalizedHost == other._normalizedHost &&
          port == other.port &&
          _normalizedPin == other._normalizedPin;

  @override
  int get hashCode => Object.hash(_normalizedHost, port, _normalizedPin);
}

/// Creates a Dio [HttpClientAdapter] that fails closed unless the server
/// presents a certificate matching [config.certificatePin] on [config.host]:[config.port].
HttpClientAdapter createPinnedDioAdapter(PinnedTlsConfig config) =>
    impl.createPinnedDioAdapter(config);

/// Creates a [Dio] instance configured with [createPinnedDioAdapter].
Dio createPinnedDio(PinnedTlsConfig config, {BaseOptions? options}) {
  final dio = Dio(options);
  dio.httpClientAdapter = createPinnedDioAdapter(config);
  return dio;
}

/// Creates a `package:http` [http.Client] pinned to [config.certificatePin].
http.Client createPinnedHttpClient(PinnedTlsConfig config) =>
    impl.createPinnedHttpClient(config);
