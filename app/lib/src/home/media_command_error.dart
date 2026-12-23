import 'package:command/core/core.dart';

/// Texto para o usuário quando o PC recusa um comando de mídia. O backend nunca
/// redireciona o comando para outra sessão: ele responde com um código (`error`) e o
/// app explica o que fazer.
String describeMediaCommandError(Object error) {
  if (error is DioException) {
    final response = error.response;
    if (response == null) {
      return tr('O PC não respondeu ao comando de mídia.');
    }
    final data = response.data;
    final code = data is Map ? data['error'] : null;
    switch (code) {
      case 'ambiguous':
        return tr(
          'Há mais de uma aba ou janela com este player e o Windows não as distingue. Pause ou feche as outras e tente de novo.',
        );
      case 'not_found':
        return tr(
          'Este player não está mais ativo no PC. Abra-o de novo e atualize a lista.',
        );
      case 'no_session':
        return tr('Nenhum player de mídia ativo no PC.');
      case 'rejected':
        return tr('O player não aceitou este comando.');
      case 'session_gone':
        return tr('O player foi fechado antes do comando chegar.');
      case 'invalid_position':
        return tr('Posição de reprodução inválida.');
      case 'unavailable':
        return tr('O controle de mídia do Windows não está respondendo.');
    }
    return tr('Não foi possível enviar o comando de mídia.');
  }
  return tr('Não foi possível enviar o comando de mídia.');
}
