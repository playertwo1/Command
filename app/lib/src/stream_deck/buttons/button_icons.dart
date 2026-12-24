import 'package:command/core/i18n/en/en.dart';
import 'package:command/core/i18n/i18n.dart';
import 'package:material_ui/material_ui.dart';

/// Ícones por nome: os que o usuário escolhe para um botão (gravados em `iconName`) e os
/// que o PC cita no catálogo de ações (`ActionSchema.icon`). Os nomes ficam gravados nos
/// perfis, então só acrescente: não renomeie.
const Map<String, IconData> buttonIcons = {
  'play': Icons.play_arrow,
  'pause': Icons.pause,
  'volume_up': Icons.volume_up,
  'volume_off': Icons.volume_off,
  'mic': Icons.mic,
  'mic_off': Icons.mic_off,
  'keyboard': Icons.keyboard,
  'launch': Icons.rocket_launch,
  'home': Icons.home,
  'settings': Icons.settings,
  'code': Icons.code,
  'videocam': Icons.videocam,
  'videocam_off': Icons.videocam_off,
  'call_end': Icons.call_end,
  'folder': Icons.folder,
  'save': Icons.save,
  'delete': Icons.delete,
  'visibility': Icons.visibility,
  'visibility_off': Icons.visibility_off,
  'lightbulb': Icons.lightbulb,
  'lightbulb_outline': Icons.lightbulb_outline,
  'power': Icons.power_settings_new,
  'power_off': Icons.power_off,
  'notifications': Icons.notifications,
  'notifications_off': Icons.notifications_off,
  'lock': Icons.lock,
  'lock_open': Icons.lock_open,
  'headphones': Icons.headphones,
  'speaker': Icons.speaker,
  'music_note': Icons.music_note,
  'camera': Icons.photo_camera,
  'chat': Icons.chat,
  'favorite': Icons.favorite,
  'favorite_border': Icons.favorite_border,
  'star': Icons.star,
  'flag': Icons.flag,
  'bolt': Icons.bolt,
  'timer': Icons.timer,
  'gamepad': Icons.sports_esports,
  'wifi': Icons.wifi,
  'wifi_off': Icons.wifi_off,
  'brightness': Icons.brightness_6,
  'public': Icons.public,
  // Usados pelo catálogo de ações do PC.
  'web_asset': Icons.web_asset,
  'playlist_play': Icons.playlist_play,
  'headset_mic': Icons.headset_mic,
  'campaign': Icons.campaign,
  'arrow_back': Icons.arrow_back,
  'http': Icons.http,
  'computer': Icons.computer,
  'sports_esports': Icons.sports_esports,
  'extension': Icons.extension,
  'sensors': Icons.sensors,
  'smart_display': Icons.smart_display,
  'thermostat': Icons.thermostat,
  'memory': Icons.memory,
  'schedule': Icons.schedule,
  'mouse': Icons.mouse,
  'screenshot': Icons.screenshot_monitor,
  'movie': Icons.movie,
  'graphic_eq': Icons.graphic_eq,
  'coffee': Icons.coffee,
  'menu_book': Icons.menu_book,
  'calculate': Icons.calculate,
  'mail': Icons.mail,
  'cloud': Icons.cloud,
  'download': Icons.download,
  'link': Icons.link,
  'restart': Icons.restart_alt,
  'bedtime': Icons.bedtime,
};

const iconCategories = <String, List<String>>{
  'Mídia': [
    'play',
    'pause',
    'playlist_play',
    'music_note',
    'headphones',
    'headset_mic',
    'speaker',
    'volume_up',
    'volume_off',
    'mic',
    'mic_off',
    'movie',
    'graphic_eq',
    'smart_display',
  ],
  'Câmera e Chamadas': [
    'videocam',
    'videocam_off',
    'call_end',
    'camera',
    'chat',
    'campaign',
    'mail',
  ],
  'Sistema': [
    'power',
    'power_off',
    'lock',
    'lock_open',
    'restart',
    'bedtime',
    'computer',
    'settings',
    'screenshot',
    'mouse',
    'timer',
    'schedule',
    'brightness',
  ],
  'Trabalho': [
    'code',
    'keyboard',
    'folder',
    'save',
    'delete',
    'launch',
    'calculate',
    'menu_book',
    'coffee',
    'link',
    'public',
    'web_asset',
    'http',
    'extension',
  ],
  'Status': [
    'wifi',
    'wifi_off',
    'notifications',
    'notifications_off',
    'lightbulb',
    'lightbulb_outline',
    'thermostat',
    'memory',
    'sensors',
    'cloud',
    'download',
    'bolt',
  ],
  'Geral': [
    'home',
    'arrow_back',
    'visibility',
    'visibility_off',
    'favorite',
    'favorite_border',
    'star',
    'flag',
    'gamepad',
    'sports_esports',
  ],
};

IconData buttonIconData(String name) =>
    buttonIcons[name.toLowerCase()] ?? Icons.extension;

const Map<String, String> _buttonIconNamesPt = {
  'play': 'Reproduzir',
  'pause': 'Pausar',
  'volume_up': 'Aumentar volume',
  'volume_off': 'Sem som',
  'mic': 'Microfone',
  'mic_off': 'Microfone mudo',
  'keyboard': 'Teclado',
  'launch': 'Abrir aplicativo',
  'home': 'Início',
  'settings': 'Configurações',
  'code': 'Código',
  'videocam': 'Câmera de vídeo',
  'videocam_off': 'Câmera desligada',
  'call_end': 'Encerrar chamada',
  'folder': 'Pasta',
  'save': 'Salvar',
  'delete': 'Excluir',
  'visibility': 'Visível',
  'visibility_off': 'Oculto',
  'lightbulb': 'Lâmpada acesa',
  'lightbulb_outline': 'Lâmpada apagada',
  'power': 'Ligar ou desligar',
  'power_off': 'Desligar',
  'notifications': 'Notificações',
  'notifications_off': 'Notificações silenciadas',
  'lock': 'Bloquear',
  'lock_open': 'Desbloquear',
  'headphones': 'Fones de ouvido',
  'speaker': 'Alto-falante',
  'music_note': 'Música',
  'camera': 'Câmera',
  'chat': 'Conversa',
  'favorite': 'Favorito',
  'favorite_border': 'Favorito contorno',
  'star': 'Estrela',
  'flag': 'Bandeira',
  'bolt': 'Energia',
  'timer': 'Temporizador',
  'gamepad': 'Controle de jogo',
  'wifi': 'Wi-Fi',
  'wifi_off': 'Sem Wi-Fi',
  'brightness': 'Brilho',
  'public': 'Web',
  'web_asset': 'Janela web',
  'playlist_play': 'Lista de reprodução',
  'headset_mic': 'Headset',
  'campaign': 'Anúncio',
  'arrow_back': 'Voltar',
  'http': 'HTTP',
  'computer': 'Computador',
  'sports_esports': 'Jogos',
  'extension': 'Extensão',
  'sensors': 'Sensores',
  'smart_display': 'Tela inteligente',
  'thermostat': 'Temperatura',
  'memory': 'Memória',
  'schedule': 'Relógio',
  'mouse': 'Mouse',
  'screenshot': 'Captura de tela',
  'movie': 'Filme',
  'graphic_eq': 'Equalizador',
  'coffee': 'Café',
  'menu_book': 'Livro',
  'calculate': 'Calculadora',
  'mail': 'E-mail',
  'cloud': 'Nuvem',
  'download': 'Download',
  'link': 'Link',
  'restart': 'Reiniciar',
  'bedtime': 'Suspender',
};

/// Nome localizado legível para leitores de tela e tooltips de um ícone do deck.
String buttonIconLabel(String name) {
  final key = name.toLowerCase();
  final pt = _buttonIconNamesPt[key];
  if (pt != null) return tr(pt);
  return name.replaceAll('_', ' ');
}

const Map<String, List<String>> _buttonIconKeywords = {
  'videocam': ['video', 'webcam', 'camera', 'cam'],
  'videocam_off': ['video', 'webcam', 'camera', 'cam', 'off'],
  'call_end': ['call', 'hangup', 'phone', 'chamada', 'telefone', 'desligar'],
  'lightbulb': ['light', 'lamp', 'luz', 'lampada', 'tuya', 'smart'],
  'lightbulb_outline': ['light', 'lamp', 'luz', 'lampada', 'off'],
  'camera': ['photo', 'foto', 'snapshot', 'picture'],
  'gamepad': ['game', 'gaming', 'controller', 'jogo', 'controle'],
  'sports_esports': ['game', 'gaming', 'esports', 'controller', 'jogo'],
  'mic': ['microphone', 'audio', 'voice', 'voz'],
  'mic_off': ['mute', 'microphone', 'silenciar', 'mudo'],
  'volume_off': ['mute', 'silent', 'mudo', 'silenciar'],
  'bedtime': ['sleep', 'dormir', 'suspender'],
  'launch': ['rocket', 'open', 'app', 'abrir'],
};

/// Normaliza texto para busca bilíngue sem diferenciar acentos ou maiúsculas.
String normalizeIconSearchText(String input) {
  final lower = input.trim().toLowerCase();
  if (lower.isEmpty) return '';
  const from = 'áàâãäéèêëíìîïóòôõöúùûüçñ';
  const to = 'aaaaaeeeeiiiiooooouuuucn';
  final buf = StringBuffer();
  for (var i = 0; i < lower.length; i++) {
    final ch = lower[i];
    final idx = from.indexOf(ch);
    buf.write(idx >= 0 ? to[idx] : ch);
  }
  return buf.toString();
}

String? _categoryOfBuiltInIcon(String iconKey) {
  for (final entry in iconCategories.entries) {
    if (entry.value.contains(iconKey)) return entry.key;
  }
  return null;
}

/// Verifica se um ícone embutido corresponde a uma consulta em português ou inglês.
bool builtInIconMatchesQuery(String iconKey, String query) {
  final normalized = normalizeIconSearchText(query);
  if (normalized.isEmpty) return true;
  final tokens = normalized.split(RegExp(r'\s+')).where((t) => t.isNotEmpty);

  final key = iconKey.toLowerCase();
  final pt = _buttonIconNamesPt[key] ?? '';
  final en = pt.isNotEmpty ? (enStrings[pt] ?? '') : '';
  final catPt = _categoryOfBuiltInIcon(key) ?? '';
  final catEn = catPt.isNotEmpty ? (enStrings[catPt] ?? '') : '';
  final keywords = _buttonIconKeywords[key]?.join(' ') ?? '';

  final haystack = normalizeIconSearchText(
    '$key ${key.replaceAll('_', ' ')} $pt $en $catPt $catEn $keywords',
  );

  for (final token in tokens) {
    if (!haystack.contains(token)) return false;
  }
  return true;
}

/// Retorna todas as chaves de ícones embutidos que combinam com [query], preservando
/// a ordem das categorias (e sem duplicatas).
List<String> searchBuiltInIcons(String query, {String? category}) {
  final keys = category != null
      ? (iconCategories[category] ?? const <String>[])
      : [for (final list in iconCategories.values) ...list];
  if (query.trim().isEmpty) return List<String>.from(keys);
  return keys.where((k) => builtInIconMatchesQuery(k, query)).toList();
}
