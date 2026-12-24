import 'dart:io';

import 'package:command/core/command_client/control_certificate_pin.dart';
import 'package:command/core/command_client/pinned_tls_client.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';

import 'control_pairing_credential.dart';
import 'control_pairing_qr.dart';

String resolveControlPairingPlatform([String? operatingSystem]) {
  final raw = (operatingSystem ?? Platform.operatingSystem)
      .trim()
      .toLowerCase();
  switch (raw) {
    case 'android':
      return 'Android';
    case 'ios':
      return 'iOS';
    case 'windows':
      return 'Windows';
    case 'macos':
      return 'macOS';
    case 'linux':
      return 'Linux';
    default:
      return raw.isEmpty ? 'Unknown' : raw;
  }
}

String resolveControlPairingDeviceName({
  String? hostname,
  String? operatingSystem,
}) {
  final platform = resolveControlPairingPlatform(operatingSystem);
  final rawHost = (hostname ?? Platform.localHostname).trim();
  final normalizedHost = rawHost.toLowerCase();
  if (rawHost.isNotEmpty &&
      normalizedHost != 'localhost' &&
      normalizedHost != '127.0.0.1' &&
      normalizedHost != '::1') {
    return rawHost.length <= 64 ? rawHost : rawHost.substring(0, 64);
  }
  return 'Command $platform';
}

Map<String, dynamic> buildControlPairingExchangePayload(
  String ticket, {
  String? hostname,
  String? operatingSystem,
}) {
  return {
    'ticket': ticket,
    'deviceName': resolveControlPairingDeviceName(
      hostname: hostname,
      operatingSystem: operatingSystem,
    ),
    'platform': resolveControlPairingPlatform(operatingSystem),
  };
}

Future<ControlPairingCredential> exchangeControlPairingTicket(
  ControlPairingQr qr,
) async {
  final uri = Uri(
    scheme: 'https',
    host: qr.ip,
    port: qr.port,
    path: '/api/v1/pairing/exchange',
  );
  final dio = createPinnedDio(
    PinnedTlsConfig(host: qr.ip, port: qr.port, certificatePin: qr.pin),
    options: BaseOptions(
      connectTimeout: const Duration(seconds: 5),
      receiveTimeout: const Duration(seconds: 5),
      sendTimeout: const Duration(seconds: 5),
      followRedirects: false,
    ),
  );

  try {
    final response = await dio.postUri<Map<String, dynamic>>(
      uri,
      data: buildControlPairingExchangePayload(qr.ticket),
      options: Options(contentType: Headers.jsonContentType),
    );
    final data = response.data;
    final deviceId = data?['deviceId'];
    final credential = data?['credential'];
    final apiKey = data?['apiKey'];
    if (deviceId is! String ||
        !RegExp(r'^[0-9a-fA-F-]{36}$').hasMatch(deviceId) ||
        credential is! String ||
        !RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(credential) ||
        (apiKey != null &&
            (apiKey is! String || apiKey.isEmpty || apiKey.length > 256))) {
      throw const FormatException('Invalid pairing response.');
    }
    return ControlPairingCredential(
      deviceId: deviceId,
      credential: credential,
      apiKey: apiKey as String?,
    );
  } finally {
    dio.close(force: true);
  }
}

Map<String, dynamic> buildControlPairingPinExchangePayload(
  String pin, {
  String? hostname,
  String? operatingSystem,
}) {
  return {
    'pin': pin.replaceAll(RegExp(r'[\s-]+'), ''),
    'deviceName': resolveControlPairingDeviceName(
      hostname: hostname,
      operatingSystem: operatingSystem,
    ),
    'platform': resolveControlPairingPlatform(operatingSystem),
  };
}

/// Exchanges a 6-digit PIN over HTTPS (port 4788) while capturing the peer TLS
/// certificate's SHA-256 fingerprint. If [request.expectedCheckCode] is provided,
/// the TLS handshake fails closed before transmitting the PIN whenever the
/// certificate's short check code does not match.
Future<ControlPairingCredential> exchangeControlPairingPin(
  ControlPairingPinRequest request,
) async {
  final expectedHost = request.host.trim().toLowerCase();
  final expectedPort = request.port;
  final expectedCheckCode = request.expectedCheckCode == null
      ? ''
      : normalizeControlCertificateCheckCode(request.expectedCheckCode!);

  final uri = Uri(
    scheme: 'https',
    host: request.host.trim(),
    port: expectedPort,
    path: '/api/v1/pairing/exchange-pin',
  );

  String? capturedPin;
  var checkCodeMismatch = false;

  final dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 5),
      receiveTimeout: const Duration(seconds: 5),
      sendTimeout: const Duration(seconds: 5),
      followRedirects: false,
    ),
  );
  dio.httpClientAdapter = IOHttpClientAdapter(
    createHttpClient: () {
      final client = HttpClient(
        context: SecurityContext(withTrustedRoots: false),
      );
      client.badCertificateCallback =
          (X509Certificate cert, String host, int port) {
            if (host.toLowerCase() != expectedHost || port != expectedPort) {
              return false;
            }
            final pin = sha256.convert(cert.der).toString().toLowerCase();
            if (expectedCheckCode.isNotEmpty) {
              final actualCode = normalizeControlCertificateCheckCode(
                formatControlCertificateCheckCode(pin),
              );
              if (actualCode != expectedCheckCode) {
                checkCodeMismatch = true;
                return false;
              }
            }
            if (capturedPin != null && capturedPin != pin) {
              checkCodeMismatch = true;
              return false;
            }
            capturedPin = pin;
            return true;
          };
      return client;
    },
  );

  try {
    final response = await dio.postUri<Map<String, dynamic>>(
      uri,
      data: buildControlPairingPinExchangePayload(request.pin),
      options: Options(contentType: Headers.jsonContentType),
    );
    final data = response.data;
    final deviceId = data?['deviceId'];
    final credential = data?['credential'];
    final apiKey = data?['apiKey'];
    final serverCertPin = data?['certificatePin'];
    if (deviceId is! String ||
        !RegExp(r'^[0-9a-fA-F-]{36}$').hasMatch(deviceId) ||
        credential is! String ||
        !RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(credential) ||
        apiKey is! String ||
        apiKey.isEmpty ||
        apiKey.length > 256 ||
        serverCertPin is! String ||
        !RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(serverCertPin)) {
      throw const ControlPairingPinException(
        ControlPairingPinErrorKind.invalidResponse,
        'Invalid PIN pairing response.',
      );
    }

    final normalizedServerPin = serverCertPin.toLowerCase();
    if (capturedPin == null || capturedPin != normalizedServerPin) {
      throw const ControlPairingPinException(
        ControlPairingPinErrorKind.certificateMismatch,
        'Server TLS certificate fingerprint did not match response pin.',
      );
    }

    return ControlPairingCredential(
      deviceId: deviceId,
      credential: credential,
      apiKey: apiKey,
      certificatePin: capturedPin,
    );
  } on DioException catch (e) {
    if (checkCodeMismatch) {
      throw const ControlPairingPinException(
        ControlPairingPinErrorKind.certificateMismatch,
        'Certificate check code mismatch.',
      );
    }
    final statusCode = e.response?.statusCode;
    if (statusCode == 401) {
      throw const ControlPairingPinException(
        ControlPairingPinErrorKind.invalidPin,
      );
    }
    if (statusCode == 429) {
      throw const ControlPairingPinException(
        ControlPairingPinErrorKind.rateLimited,
      );
    }
    throw ControlPairingPinException(
      ControlPairingPinErrorKind.network,
      e.message,
    );
  } finally {
    dio.close(force: true);
  }
}
