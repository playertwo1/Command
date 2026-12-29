import 'package:command/core/core.dart';

/// Static catalogs and pure target helpers for [RoutineBuilderPage].
const List<String> kRoutineAllowedActionTypes = [
  'app.launch',
  'app.kill',
  'screenshot.capture',
  'system.shortcut',
  'media.control',
  'power.action',
  'delay',
];

const Map<String, String> kRoutineActionTypeLabels = {
  'app.launch': 'Iniciar Aplicativo',
  'app.kill': 'Encerrar Aplicativo',
  'screenshot.capture': 'Captura de Tela',
  'system.shortcut': 'Atalho do Teclado',
  'media.control': 'Controle de Mídia',
  'power.action': 'Energia do PC',
  'delay': 'Pausa / Espera',
};

const String kRoutineCustomShortcutValue = '__custom__';

const List<String> kRoutineCommonShortcuts = [
  'Win+D',
  'Alt+Tab',
  'Ctrl+C',
  'Ctrl+V',
  'Ctrl+Z',
  'Ctrl+S',
  'Win',
  'Esc',
  'Enter',
  'Space',
  'F5',
  'F11',
  'PRTSC',
];

const List<Map<String, String>> kRoutineMediaCommands = [
  {'id': 'play_pause', 'label': 'Reproduzir / Pausar'},
  {'id': 'next', 'label': 'Próxima Faixa'},
  {'id': 'prev', 'label': 'Faixa Anterior'},
  {'id': 'stop', 'label': 'Parar Reprodução'},
  {'id': 'volume_up', 'label': 'Aumentar Volume'},
  {'id': 'volume_down', 'label': 'Diminuir Volume'},
  {'id': 'mute', 'label': 'Mutar Áudio'},
];

const List<Map<String, String>> kRoutinePowerCommands = [
  {'id': 'lock', 'label': 'Bloquear Sessão (Lock)'},
  {'id': 'sleep', 'label': 'Suspender PC (Sleep)'},
];

const List<String> kRoutineFallbackAppIds = [
  'obsidian',
  'orbit',
  'notepad',
  'chrome',
  'spotify',
  'discord',
  'code',
];

/// Returns the default `targetId` for a given routine step [actionType].
String defaultRoutineTargetForAction(
  String actionType, {
  List<AllowedApp> availableApps = const [],
  String fallbackTarget = '',
}) {
  if (actionType == 'screenshot.capture') {
    return 'primary';
  }
  if (actionType == 'system.shortcut') {
    return 'Win+D';
  }
  if (actionType == 'media.control') {
    return 'play_pause';
  }
  if (actionType == 'power.action') {
    return 'lock';
  }
  if (actionType == 'delay') {
    return 'delay';
  }
  if (actionType == 'app.launch' || actionType == 'app.kill') {
    return availableApps.isNotEmpty ? availableApps.first.id : 'obsidian';
  }
  return fallbackTarget;
}

/// Resolved dropdown options and active selection for `app.launch` / `app.kill`.
class RoutineAppOptions {
  final List<String> options;
  final String selected;

  const RoutineAppOptions({required this.options, required this.selected});
}

/// Merges [availableApps] (or [kRoutineFallbackAppIds] when empty) with
/// [currentTargetId] so existing custom targets stay selectable.
RoutineAppOptions resolveRoutineAppOptions(
  List<AllowedApp> availableApps,
  String currentTargetId,
) {
  final baseApps = availableApps.isNotEmpty
      ? availableApps.map((a) => a.id).toList()
      : List<String>.from(kRoutineFallbackAppIds);
  final options = <String>[
    ...baseApps,
    if (currentTargetId.trim().isNotEmpty &&
        !baseApps.contains(currentTargetId))
      currentTargetId,
  ];
  final selected = options.contains(currentTargetId)
      ? currentTargetId
      : options.first;
  return RoutineAppOptions(options: options, selected: selected);
}
