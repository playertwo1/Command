import 'config.dart';
import 'core.dart';
import 'deck.dart';
import 'editors.dart';
import 'screens.dart';

/// Traduções para inglês, por área do app (não é const: a mesma chave pode aparecer em
/// mais de um arquivo; vale a última). Chave = texto em português, exatamente como
/// aparece no código (com os placeholders {nome}).
final Map<String, String> enStrings = {
  ...enCore,
  ...enDeck,
  ...enEditors,
  ...enConfig,
  ...enScreens,
  // Accessibility tooltips & labels
  'Ativar som': 'Unmute',
  'Silenciar': 'Mute',
  'Ativar microfone': 'Unmute microphone',
  'Silenciar microfone': 'Mute microphone',
  'Faixa anterior': 'Previous track',
  'Pausar': 'Pause',
  'Reproduzir': 'Play',
  'Próxima faixa': 'Next track',
  'Pausar transmissão': 'Pause stream',
  'Iniciar transmissão': 'Start stream',
  'Salvar rotina': 'Save routine',
  'Remover passo': 'Remove step',
  'Mostrar senha': 'Show password',
  'Ocultar senha': 'Hide password',
  'Mostrar segredo': 'Show secret',
  'Ocultar segredo': 'Hide secret',
  'Enviar comando': 'Send command',
  'Recarregar perfis': 'Reload profiles',
  'Remover ação': 'Remove action',
  'Buscar sons': 'Search sounds',
  'Buscando sons': 'Searching sounds',
  'Código de recuperação': 'Recovery code',
  'Carregando espelhamento de notificações…': 'Loading notification mirroring…',
  'Carregando configurações do Soundboard…': 'Loading Soundboard settings…',
  'Carregando configurações de áudio em ligações…':
      'Loading call audio settings…',
  // Accent color names
  'Azul': 'Blue',
  'Ciano': 'Cyan',
  'Verde-água': 'Teal',
  'Laranja': 'Orange',
  'Rosa': 'Pink',
  'Roxo': 'Purple',
  'Violeta': 'Violet',
};
