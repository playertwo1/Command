import 'dart:async';
import 'dart:io';

import 'package:command/src/home/friendly_pc_error.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

void main() {
  final req = RequestOptions(path: '/api/v1/services');
  DioException withStatus(int code, [Object? data]) => DioException(
    requestOptions: req,
    response: Response(requestOptions: req, statusCode: code, data: data),
  );

  test('sem resposta vira orientação de rede, sem texto do Dio', () {
    final msg = friendlyPcError(
      DioException(requestOptions: req, type: DioExceptionType.connectionError),
    );
    expect(msg, contains('O PC não respondeu'));
    expect(msg, isNot(contains('DioException')));
  });

  test(
    'SocketException, TimeoutException e http.ClientException viram orientação de rede',
    () {
      for (final error in [
        const SocketException('Connection refused'),
        TimeoutException('Request timed out'),
        http.ClientException(
          'Connection closed before full header was received',
        ),
      ]) {
        final msg = friendlyPcError(error);
        expect(msg, contains('O PC não respondeu'));
        expect(msg, isNot(contains('SocketException')));
        expect(msg, isNot(contains('TimeoutException')));
        expect(msg, isNot(contains('ClientException')));
        expect(isTlsCertificateMismatchError(error), isFalse);
      }
    },
  );

  test('TlsException e HandshakeException orientam re-pareamento via QR', () {
    for (final error in [
      const TlsException('CERTIFICATE_VERIFY_FAILED'),
      const HandshakeException('Handshake error in client'),
      DioException(requestOptions: req, type: DioExceptionType.badCertificate),
      DioException(
        requestOptions: req,
        type: DioExceptionType.connectionError,
        error: const HandshakeException('CERTIFICATE_VERIFY_FAILED'),
      ),
      DioException(
        requestOptions: req,
        type: DioExceptionType.unknown,
        error: const TlsException('Pin mismatch'),
      ),
      http.ClientException(
        'HandshakeException: Handshake error in client (CERTIFICATE_VERIFY_FAILED)',
      ),
    ]) {
      expect(isTlsCertificateMismatchError(error), isTrue);
      final msg = friendlyPcError(error);
      expect(msg, contains('certificado TLS'));
      expect(msg, contains('QR'));
      expect(msg, isNot(contains('O PC não respondeu')));
      expect(msg, isNot(contains('Algo deu errado')));
    }
  });

  test('401 pede novo pareamento', () {
    expect(friendlyPcError(withStatus(401)), contains('Pareie de novo'));
  });

  test('403 explica falta de permissão', () {
    expect(friendlyPcError(withStatus(403)), contains('permissão'));
  });

  test('erro do servidor usa a mensagem do corpo', () {
    expect(friendlyPcError(withStatus(500, {'error': 'Falhou X'})), 'Falhou X');
    expect(friendlyPcError(withStatus(500)), contains('HTTP 500'));
  });

  test('erro interno não vaza a exceção crua', () {
    expect(
      friendlyPcError(const FormatException('boom')),
      'Algo deu errado. Tente novamente.',
    );
    expect(
      friendlyPcError(StateError('PC não conectado.')),
      'PC não conectado.',
    );
  });
}
