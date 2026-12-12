import 'package:command/core/core.dart';

/// Erro de rede em texto que diz o que fazer, sem despejar a exceção do Dio (ref. Command b4647a6).
String friendlyPcError(Object e) {
  if (e is DioException) {
    final status = e.response?.statusCode;
    if (status == 401) {
      return tr(
        'O PC não reconheceu este aparelho (a chave mudou ou é de outro PC).\nPareie de novo pelo QR.',
      );
    }
    if (status == 403)
      return tr('Este aparelho não tem permissão para isso neste PC.');
    if (e.response == null) {
      return tr(
        'O PC não respondeu. Confira se o Command está aberto nele e se os dois estão na mesma rede.',
      );
    }
    final data = e.response?.data;
    if (data is Map && data['error'] != null) return data['error'].toString();
    return tr('O PC recusou o pedido (HTTP {status}).', {'status': '$status'});
  }
  return e.toString();
}
