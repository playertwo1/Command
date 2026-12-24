import 'dart:convert';

import 'package:material_ui/material_ui.dart';

/// Lógica de leitura do estado de um dispositivo Tuya para exibição no botão.
///
/// Funções puras de propósito: dependem só do `status`/`functions` que o backend manda,
/// então dá para cobrir dimmer e RGB em teste — o que não seria possível pelo aparelho,
/// já que cada casa tem um conjunto diferente de dispositivos.

/// Ligado/desligado.
///
/// Usa o DP do próprio botão quando ele é booleano; senão procura o primeiro DP de
/// liga/desliga do aparelho — um botão de brilho também precisa saber se a luz está
/// acesa, para não pintar nível de algo apagado.
bool tuyaIsOn(Map status, String code) {
  final own = status[code];
  if (own is bool) return own;

  for (final entry in status.entries) {
    if (entry.value is bool && '${entry.key}'.startsWith('switch')) {
      return entry.value as bool;
    }
  }
  return false;
}

/// Nível 0..1 de um DP numérico (dimmer, temperatura de cor, velocidade de ventilador),
/// ou null quando o aparelho não tem nada dimerizável.
///
/// Escolhe o DP do próprio botão quando ele é Integer; senão procura um de brilho.
/// A faixa vem do `specifications` do aparelho — não dá para assumir 0..100: o
/// `bright_value_v2` típico vai de 10 a 1000.
double? tuyaLevel(Map status, Map functions, String code) {
  String? target;
  if ((functions[code] as Map?)?['type'] == 'Integer') {
    target = code;
  } else {
    for (final entry in functions.entries) {
      if ((entry.value as Map)['type'] == 'Integer' &&
          '${entry.key}'.startsWith('bright')) {
        target = '${entry.key}';
        break;
      }
    }
  }
  if (target == null) return null;

  final raw = status[target];
  if (raw is! num) return null;

  var min = 0.0;
  var max = 100.0;
  final values = (functions[target] as Map?)?['values'];
  if (values is String && values.isNotEmpty) {
    try {
      final parsed = jsonDecode(values) as Map;
      min = (parsed['min'] as num?)?.toDouble() ?? min;
      max = (parsed['max'] as num?)?.toDouble() ?? max;
    } catch (_) {
      // Faixa ilegível: cai no padrão 0..100 em vez de sumir com o indicador.
    }
  }
  if (max <= min) return null;

  return ((raw.toDouble() - min) / (max - min)).clamp(0.0, 1.0);
}

/// Cor real de um dispositivo RGB, ou null se ele não estiver em modo de cor.
///
/// A Tuya manda `colour_data_v2` como JSON {h,s,v}, com h em 0..360 e s/v em 0..1000.
/// Em modo branco esse campo continua preenchido com a última cor usada, por isso só
/// vale quando `work_mode == 'colour'` — senão uma lâmpada em branco apareceria colorida.
Color? tuyaColor(Map status) {
  if (status['work_mode'] != 'colour') return null;

  final raw = status['colour_data_v2'] ?? status['colour_data'];
  if (raw is! String || raw.isEmpty) return null;

  try {
    final hsv = jsonDecode(raw) as Map;
    final h = (hsv['h'] as num?)?.toDouble() ?? 0;
    final s = (hsv['s'] as num?)?.toDouble() ?? 0;
    final v = (hsv['v'] as num?)?.toDouble() ?? 0;

    return HSVColor.fromAHSV(
      1.0,
      h.clamp(0.0, 360.0),
      (s / 1000).clamp(0.0, 1.0),
      (v / 1000).clamp(0.0, 1.0),
    ).toColor();
  } catch (_) {
    return null;
  }
}

/// Ícone por categoria da Tuya. dj/dd/dc=luz, cz/pc=tomada, fs=ventilador, wk=termostato.
IconData tuyaIconFor(String? category, bool on) {
  switch (category) {
    case 'dj':
    case 'dd':
    case 'dc':
      return on ? Icons.lightbulb : Icons.lightbulb_outline;
    case 'cz':
    case 'pc':
      return on ? Icons.power : Icons.power_off;
    case 'fs':
      return Icons.mode_fan_off;
    case 'wk':
      return Icons.thermostat;
    default:
      return on ? Icons.toggle_on : Icons.toggle_off;
  }
}

/// Fase do botão: disponível → enviando → confirmado | falha; offline/desatualizado
/// quando o aparelho ou o push caem. Espelha `TuyaButtonPhase` do backend.
enum TuyaPhase { available, sending, confirmed, failed, offline, stale }

/// Quanto o botão espera o retorno do push antes de declarar falha.
const tuyaConfirmTimeout = Duration(seconds: 5);

/// Marca de um toque aguardando confirmação: o valor do DP no momento do toque e quando.
class TuyaPending {
  const TuyaPending(this.from, this.at);
  final bool from;
  final DateTime at;
}

/// Decide a fase a mostrar. Pura de propósito (relógio injetado) para testar com aparelho
/// fake. Não existe inversão otimista do estado: "ligado" só muda quando o push confirma.
///
/// [state] é o snapshot de `tuyaState`; [device] null = aparelho sumiu da conta.
TuyaPhase tuyaPhase({
  required Map state,
  required Map? device,
  required String code,
  TuyaPending? pending,
  required DateTime now,
  TuyaPhase? backend,
}) {
  if (device == null) return TuyaPhase.failed;
  if (device['online'] == false) return TuyaPhase.offline;
  if (state['connected'] != true || state['push'] != true) {
    return TuyaPhase.stale;
  }

  // O PC (TuyaService) é a fonte da verdade quando já publicou a fase do botão: ele é
  // quem vê o push confirmar. Sem isso (PC antigo, nada tocado ainda) vale o fallback local.
  if (backend == TuyaPhase.sending ||
      backend == TuyaPhase.failed ||
      backend == TuyaPhase.confirmed) {
    return backend!;
  }

  if (pending != null) {
    final current = (device['status'] as Map? ?? const {})[code];
    if (current is bool && current != pending.from) return TuyaPhase.confirmed;
    if (now.difference(pending.at) >= tuyaConfirmTimeout) {
      return TuyaPhase.failed;
    }
    return TuyaPhase.sending;
  }
  return TuyaPhase.available;
}

/// Fase publicada pelo PC para o par aparelho/DP (`state['buttons']['id/code']['phase']`),
/// ou null se ele ainda não publicou nada ou mandou uma fase desconhecida.
TuyaPhase? tuyaBackendPhase(Map state, String deviceId, String code) {
  final buttons = state['buttons'];
  if (buttons is! Map) return null;
  final entry = buttons['$deviceId/$code'];
  if (entry is! Map) return null;
  final name = entry['phase'];
  for (final p in TuyaPhase.values) {
    if (p.name == name) return p;
  }
  return null;
}

/// Texto curto do selo de fase (null quando não há o que avisar).
String? tuyaPhaseLabel(TuyaPhase phase) => switch (phase) {
  TuyaPhase.available || TuyaPhase.confirmed => null,
  TuyaPhase.sending => 'Enviando…',
  TuyaPhase.failed => 'Falha',
  TuyaPhase.offline => 'Offline',
  TuyaPhase.stale => 'Desatualizado',
};

/// Brilho só quando o aparelho declara um DP inteiro de brilho.
bool tuyaSupportsBrightness(Map functions) =>
    tuyaBrightnessCode(functions) != null;

const String tuyaUnassignedRoom = 'Sem cômodo';

const Set<String> tuyaAllowedCategories = {'dj', 'dd', 'dc', 'cz', 'pc', 'kg'};

/// Somente categorias seguras de luz, interruptor e tomada.
bool tuyaIsAllowedCategory(String? category) {
  if (category == null) return false;
  return tuyaAllowedCategories.contains(category.trim().toLowerCase());
}

/// Dispositivo permitido na UI: se `category` vier preenchida, precisa ser luz/tomada.
bool tuyaIsAllowedDevice(Map device) {
  return tuyaIsAllowedCategory(device['category']?.toString());
}

/// Somente DPs seguros de energia, brilho, temperatura de cor e cor.
bool tuyaIsAllowedFunction(String code, Map fn, {String? category}) {
  final type = ('${fn['type'] ?? ''}').trim().toLowerCase();
  if (type == 'boolean') return _isTuyaSwitchCode(code);
  if (!tuyaIsLightCategory(category ?? fn['category']?.toString())) {
    return false;
  }
  if (type == 'integer') {
    return code.startsWith('bright') || code.startsWith('temp_value');
  }
  if (type == 'json') {
    return code == 'colour_data' || code == 'colour_data_v2';
  }
  if (type == 'enum') return code == 'work_mode';
  return false;
}

bool tuyaIsLightCategory(String? category) =>
    const {'dj', 'dd', 'dc'}.contains(category?.trim().toLowerCase());

bool _isTuyaSwitchCode(String code) {
  if (code == 'switch' || code == 'switch_led' || code == 'switch_all') {
    return true;
  }
  if (!code.startsWith('switch_')) return false;
  var suffix = code.substring('switch_'.length);
  if (suffix.startsWith('led_')) {
    suffix = suffix.substring('led_'.length);
  } else if (suffix.startsWith('usb_')) {
    suffix = suffix.substring('usb_'.length);
  } else if (suffix.startsWith('usb')) {
    suffix = suffix.substring('usb'.length);
  }
  if (suffix.isEmpty) return false;
  return RegExp(r'^\d+$').hasMatch(suffix);
}

/// Nome do cômodo do dispositivo, ou [tuyaUnassignedRoom] quando não informado.
String tuyaDeviceRoom(Map device) {
  final raw = (device['roomName'] as String?)?.trim() ?? '';
  final room = raw.isEmpty ? tuyaUnassignedRoom : raw;
  final homeName = (device['homeName'] as String?)?.trim() ?? '';
  final home = homeName.isNotEmpty
      ? homeName
      : ((device['homeId'] as String?)?.trim() ?? '');
  return home.isEmpty || room == tuyaUnassignedRoom ? room : '$home · $room';
}

/// Agrupa dispositivos permitidos por cômodo (ordem alfabética, "Sem cômodo" por último).
Map<String, List<Map<String, dynamic>>> tuyaGroupDevicesByRoom(List devices) {
  final grouped = <String, List<Map<String, dynamic>>>{};
  for (final item in devices) {
    if (item is! Map || !tuyaIsAllowedDevice(item)) continue;
    final dev = Map<String, dynamic>.from(item);
    final room = tuyaDeviceRoom(dev);
    grouped.putIfAbsent(room, () => []).add(dev);
  }

  for (final list in grouped.values) {
    list.sort(
      (a, b) => '${a['name'] ?? ''}'.toLowerCase().compareTo(
        '${b['name'] ?? ''}'.toLowerCase(),
      ),
    );
  }

  final keys = grouped.keys.toList()
    ..sort((a, b) {
      if (a == tuyaUnassignedRoom && b != tuyaUnassignedRoom) return 1;
      if (b == tuyaUnassignedRoom && a != tuyaUnassignedRoom) return -1;
      return a.toLowerCase().compareTo(b.toLowerCase());
    });

  return {for (final k in keys) k: grouped[k]!};
}

/// DP de brilho do aparelho (prefere `bright_value_v2`), ou null. Espelha o backend.
String? tuyaBrightnessCode(Map functions) {
  final codes = [
    for (final e in functions.entries)
      if ('${e.key}'.startsWith('bright') &&
          (e.value as Map)['type'] == 'Integer')
        '${e.key}',
  ];
  if (codes.contains('bright_value_v2')) return 'bright_value_v2';
  return codes.isEmpty ? null : codes.first;
}

/// Converte 0..100 % na faixa real do DP (ex.: 10..1000), respeitando o passo.
/// null se a faixa não puder ser lida — melhor não enviar do que enviar valor errado.
int? tuyaPercentToRaw(Map functions, String code, double percent) {
  final values = (functions[code] as Map?)?['values'];
  if (values is! String || values.isEmpty) return null;
  try {
    final parsed = jsonDecode(values) as Map;
    final min = (parsed['min'] as num?)?.toDouble();
    final max = (parsed['max'] as num?)?.toDouble();
    if (min == null || max == null || max <= min) return null;
    var step = (parsed['step'] as num?)?.toDouble() ?? 1;
    if (step <= 0) step = 1;
    final p = percent.clamp(0.0, 100.0) / 100.0;
    final raw = min + (p * (max - min) / step).roundToDouble() * step;
    return raw.clamp(min, max).round();
  } catch (_) {
    return null;
  }
}
