import 'dart:async';
import 'dart:io';

import 'package:command/core/core.dart';
import 'package:http/http.dart' as http;

/// Retorna `true` quando [error] indica divergência de certificado TLS fixado
/// ou falha de handshake TLS (direto, embrulhado em [DioException], ou em texto).
bool isTlsCertificateMismatchError(Object? error) {
  if (error == null) return false;
  if (error is HandshakeException || error is TlsException) return true;
  if (error is DioException) {
    if (error.type == DioExceptionType.badCertificate) return true;
    final inner = error.error;
    if (inner != null && !identical(inner, error)) {
      if (isTlsCertificateMismatchError(inner)) return true;
    }
    final msg = error.message;
    if (msg != null && _matchesTlsMismatchText(msg)) return true;
  }
  return _matchesTlsMismatchText(error.toString());
}

bool _matchesTlsMismatchText(String text) {
  if (text.isEmpty) return false;
  final lower = text.toLowerCase();
  return lower.contains('tlsexception') ||
      lower.contains('handshakeexception') ||
      lower.contains('handshake error') ||
      lower.contains('tls handshake') ||
      lower.contains('ssl handshake') ||
      lower.contains('certificate_verify_failed') ||
      lower.contains('bad_certificate') ||
      lower.contains('bad certificate') ||
      lower.contains('certificate mismatch') ||
      lower.contains('certificado tls') ||
      lower.contains('certificado do pc');
}

/// Erro de rede em texto que diz o que fazer, sem despejar a exceção do Dio (ref. Command b4647a6).
String friendlyPcError(Object e) {
  if (isTlsCertificateMismatchError(e)) {
    return tr(
      'O certificado TLS do PC mudou e não corresponde ao pareamento salvo.\nRefaça o pareamento pelo QR.',
    );
  }
  if (e is DioException) {
    final status = e.response?.statusCode;
    if (status == 401) {
      return tr(
        'O PC não reconheceu este aparelho (a chave mudou ou é de outro PC).\nPareie de novo pelo QR.',
      );
    }
    if (status == 403) {
      return tr('Este aparelho não tem permissão para isso neste PC.');
    }
    if (e.response == null) {
      return tr(
        'O PC não respondeu. Confira se o Command está aberto nele e se os dois estão na mesma rede.',
      );
    }
    final data = e.response?.data;
    if (data is Map && data['error'] != null) return data['error'].toString();
    return tr('O PC recusou o pedido (HTTP {status}).', {'status': '$status'});
  }
  if (e is SocketException || e is TimeoutException || e is http.ClientException) {
    return tr(
      'O PC não respondeu. Confira se o Command está aberto nele e se os dois estão na mesma rede.',
    );
  }
  // StateError é lançado pelo próprio app com texto já traduzido; o resto é interno.
  if (e is StateError) return e.message;
  return tr('Algo deu errado. Tente novamente.');
}

/// Erro amigável específico para captura de tela, preservando códigos Windows (423/503).
String friendlyScreenshotError(Object e) {
  final raw = e.toString();
  if (e is DioException) {
    final data = e.response?.data;
    final code = (data is Map) ? data['code']?.toString() : null;
    final status = e.response?.statusCode;
    if (status == 423 || code == 'SESSION_LOCKED' || code == 'SECURE_DESKTOP') {
      return tr(
        'Acesso Bloqueado: A área de trabalho está bloqueada ou em tela segura do Windows (UAC). Desbloqueie o PC para capturar a tela.',
      );
    }
    if (status == 503 || code == 'NOT_INTERACTIVE') {
      return tr(
        'Sessão do Windows não interativa ou monitor indisponível.',
      );
    }
    if (data is Map && data['error'] != null) {
      return data['error'].toString();
    }
  } else if (raw.contains('423') ||
      raw.contains('SESSION_LOCKED') ||
      raw.contains('SECURE_DESKTOP')) {
    return tr(
      'Acesso Bloqueado: A área de trabalho está bloqueada ou em tela segura do Windows (UAC). Desbloqueie o PC para capturar a tela.',
    );
  } else if (raw.contains('503') || raw.contains('NOT_INTERACTIVE')) {
    return tr(
      'Sessão do Windows não interativa ou monitor indisponível.',
    );
  }
  return friendlyPcError(e);
}
