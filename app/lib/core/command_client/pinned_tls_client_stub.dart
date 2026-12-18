import 'package:dio/dio.dart';
import 'package:http/http.dart' as http;

import 'pinned_tls_client.dart';

HttpClientAdapter createPinnedDioAdapter(PinnedTlsConfig config) =>
    throw UnsupportedError('Pinned TLS requires dart:io.');

http.Client createPinnedHttpClient(PinnedTlsConfig config) =>
    throw UnsupportedError('Pinned TLS requires dart:io.');
