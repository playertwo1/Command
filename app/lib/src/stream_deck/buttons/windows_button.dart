import 'package:command/core/core.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:material_ui/material_ui.dart';

import 'button_look.dart';

/// Ações do Windows: "trocar áudio" acende quando o dispositivo já é o padrão.
class WindowsButtonRenderer extends ButtonRenderer {
  const WindowsButtonRenderer();

  @override
  Widget build(ButtonLook look) {
    final signalR = Injector.get<SignalRService>();
    final ws = signalR.stateOf('ReceiveWindowsState');
    final displayState = signalR.displayState.value;
    final params = look.params;
    IconData icon;
    String label;
    var active = false;
    switch (look.op('setDefaultAudio')) {
      case 'lock':
        (icon, label) = (Icons.lock, tr('Travar'));
      case 'sleep':
        (icon, label) = (Icons.bedtime, tr('Suspender'));
      case 'displayoff':
        (icon, label) = (Icons.desktop_access_disabled, tr('Desligar tela'));
      case 'setdisplaymode':
        final targetMode = (params['displayMode'] ?? '').trim().toLowerCase();
        final currentMode =
            (displayState?.projectionMode ??
                    ws['displayMode']?.toString() ??
                    '')
                .trim()
                .toLowerCase();
        active = targetMode.isNotEmpty && currentMode == targetMode;
        (icon, label) = switch (targetMode) {
          'internal' => (Icons.laptop, tr('Tela do PC')),
          'clone' => (Icons.control_point_duplicate, tr('Duplicar')),
          'extend' => (Icons.view_week_outlined, tr('Estender')),
          'external' => (Icons.tv, tr('Segunda tela')),
          _ => (Icons.desktop_windows, tr('Projeção')),
        };
      case 'setbrightness':
        final pct = params['brightness']?.trim();
        icon = Icons.brightness_6;
        label = pct != null && pct.isNotEmpty
            ? '${tr('Brilho')} $pct%'
            : tr('Brilho');
      default:
        final input = params['deviceKind'] == 'input';
        final current = ws[input ? 'defaultInput' : 'defaultOutput'];
        final alt = params['altDeviceId'];
        final hasAlt = alt != null && alt.isNotEmpty && alt != 'none';
        // Com alternância, o ícone diz qual dos dois está valendo; sem ela, o botão
        // acende quando o dispositivo escolhido já é o padrão.
        final onMain = current != null && current == params['deviceId'];
        active = !hasAlt && onMain;
        icon = input
            ? Icons.mic
            : (hasAlt && !onMain ? Icons.speaker : Icons.headphones);
        label = input ? tr('Microfone') : tr('Saída de áudio');
    }
    return look.tile(
      active: active,
      icon: look.hasOwnIcon ? look.icon() : Icon(icon, size: 30),
      label: look.ownLabel ?? label,
    );
  }
}
