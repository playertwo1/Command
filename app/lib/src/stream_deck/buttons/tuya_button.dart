import 'package:command/core/core.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:material_ui/material_ui.dart';

import '../tuya_display.dart';
import 'button_look.dart';
import 'colors.dart';

/// Casa inteligente (Tuya): estado, nível e cor reais do aparelho.
///
/// O estado vem do push, nunca de inversão otimista: o toque só marca "enviando" e o botão
/// muda quando o retorno confirma (ou mostra falha após [tuyaConfirmTimeout]).
class TuyaButtonRenderer extends ButtonRenderer {
  const TuyaButtonRenderer();

  /// Toques aguardando confirmação, por `deviceId/code`.
  static final Map<String, TuyaPending> pending = {};

  (String, String)? _target(ButtonLook look) {
    final deviceId = look.params['deviceId'];
    final code = look.params['code'];
    return deviceId == null || code == null ? null : (deviceId, code);
  }

  Map<String, dynamic>? _device(Map<String, dynamic> state, String deviceId) {
    for (final d in (state['devices'] as List? ?? const [])) {
      if ((d as Map)['id'] == deviceId) return Map<String, dynamic>.from(d);
    }
    return null;
  }

  @override
  Widget build(ButtonLook look) {
    final target = _target(look);
    if (target == null) {
      // Ainda sem aparelho escolhido.
      return look.tile(active: false, icon: look.icon(), label: look.ownLabel);
    }
    final (deviceId, code) = target;
    final device = _device(
      Injector.get<SignalRService>().tuyaState.value,
      deviceId,
    );
    final status = device?['status'] as Map? ?? const {};
    final functions = device?['functions'] as Map? ?? const {};

    final on = tuyaIsOn(status, code);
    final level = tuyaLevel(status, functions, code);
    final rgb = tuyaColor(status);
    final label = look.ownLabel ?? (device?['name'] as String?);
    final phase = tuyaPhase(
      state: Injector.get<SignalRService>().tuyaState.value,
      device: device,
      code: code,
      pending: pending['$deviceId/$code'],
      now: DateTime.now(),
      backend: tuyaBackendPhase(
        Injector.get<SignalRService>().tuyaState.value,
        deviceId,
        code,
      ),
    );
    final phaseLabel = tuyaPhaseLabel(phase);

    // A cor real (RGB) vence a "cor ativa": a sala pintada de roxo aparece roxa. Sobre
    // fundo claro o DeckTile já troca o texto para escuro.
    return DeckTile(
      color: look.color,
      active: on,
      activeColor: rgb ?? look.activeColor,
      failed: look.failed,
      onTap: look.onTap,
      onLongPress: look.onLongPress,
      onDoubleTap: look.onDoubleTap,
      onLongPressHint: look.onLongPressHint,
      onDoubleTapHint: look.onDoubleTapHint,
      radius: look.button.cornerRadius?.toDouble(),
      borderWidth: look.button.borderWidth?.toDouble(),
      borderColor: parseHexColor(look.button.borderColor),
      haptic: look.button.haptic,
      child: Builder(
        builder: (context) {
          final fg = DeckTile.foregroundOf(context);
          return Stack(
            children: [
              // Preenchimento proporcional ao nível, do rodapé para cima. Apagado, some.
              if (level != null && on)
                Positioned.fill(
                  child: FractionallySizedBox(
                    alignment: Alignment.bottomCenter,
                    heightFactor: level,
                    child: Container(color: fg.withValues(alpha: 0.18)),
                  ),
                ),
              Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      tuyaIconFor(device?['category'] as String?, on),
                      size: 24,
                    ),
                    if (label != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        label,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 12,
                          overflow: TextOverflow.ellipsis,
                        ),
                        maxLines: 1,
                      ),
                    ],
                    if (phaseLabel != null)
                      Text(
                        phaseLabel,
                        style: TextStyle(
                          color: fg.withValues(alpha: 0.85),
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    if (level != null && on)
                      Text(
                        '${(level * 100).round()}%',
                        style: TextStyle(
                          color: fg.withValues(alpha: 0.85),
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  @override
  void optimisticTap(ButtonLook look, SignalRService signalR) {
    // Sem inversão otimista: só registra o toque como "enviando". O push confirma.
    final target = _target(look);
    if (target == null || look.op('toggle') != 'toggle') return;
    final (deviceId, code) = target;
    final device = _device(signalR.tuyaState.value, deviceId);
    final current = (device?['status'] as Map?)?[code] == true;
    pending['$deviceId/$code'] = TuyaPending(current, DateTime.now());
    // Reemite o snapshot para repintar; ao fim do prazo repinta de novo (vira falha se nada confirmou).
    signalR.tuyaState.value = Map<String, dynamic>.from(
      signalR.tuyaState.value,
    );
    Future.delayed(tuyaConfirmTimeout, () {
      // Mantém a marca: o botão mostra "Falha" até o próximo toque ou retorno do push.
      signalR.tuyaState.value = Map<String, dynamic>.from(
        signalR.tuyaState.value,
      );
    });
  }
}
