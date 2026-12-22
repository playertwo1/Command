import 'package:command/core/core.dart';
import 'package:logging/logging.dart';

/// Merges Tuya snapshot, button phase, and MQTT device status deltas into
/// [tuyaState] using immutable map reassignment so reactive signals notify.
class SignalRTuyaStateMerger {
  SignalRTuyaStateMerger({
    required Signal<Map<String, dynamic>> tuyaState,
    Logger? logger,
  }) : _tuyaState = tuyaState,
       _logger = logger ?? Logger('SignalRTuyaStateMerger');

  final Signal<Map<String, dynamic>> _tuyaState;
  final Logger _logger;

  /// Funde a fase de um botão Tuya no snapshot. Reatribui o mapa inteiro (mutar em
  /// profundidade não dispara o signal).
  void applyButtonState(Map<String, dynamic> msg) {
    final key = '${msg['deviceId']}/${msg['code']}';
    final snapshot = Map<String, dynamic>.from(_tuyaState.value);
    final buttons = Map<String, dynamic>.from(
      snapshot['buttons'] as Map? ?? const {},
    );
    buttons[key] = msg;
    snapshot['buttons'] = buttons;
    _tuyaState.value = snapshot;
  }

  /// Funde o delta de status de um aparelho Tuya no snapshot atual.
  void applyDeviceState(Map<String, dynamic> msg) {
    final deviceId = msg['deviceId'];
    final changes = Map<String, dynamic>.from(msg['status'] as Map);

    final snapshot = Map<String, dynamic>.from(_tuyaState.value);
    final devices = List<dynamic>.from(
      snapshot['devices'] as List? ?? const [],
    );

    final index = devices.indexWhere((d) => (d as Map)['id'] == deviceId);
    if (index < 0) {
      return; // aparelho fora do cache: ignora até a próxima enumeração
    }

    final device = Map<String, dynamic>.from(devices[index] as Map);
    device['status'] = {
      ...Map<String, dynamic>.from(device['status'] as Map? ?? const {}),
      ...changes,
    };
    devices[index] = device;

    // Reatribui o mapa inteiro: mutar em profundidade não dispara o signal.
    snapshot['devices'] = devices;
    _tuyaState.value = snapshot;
  }

  void handleReceiveTuyaState(List<Object?>? arguments) {
    if (arguments == null || arguments.isEmpty) return;
    try {
      _tuyaState.value = Map<String, dynamic>.from(arguments[0] as Map);
    } catch (e) {
      _logger.warning('Error parsing ReceiveTuyaState: $e');
    }
  }

  void handleReceiveTuyaButtonState(List<Object?>? arguments) {
    if (arguments == null || arguments.isEmpty) return;
    try {
      applyButtonState(Map<String, dynamic>.from(arguments[0] as Map));
    } catch (e) {
      _logger.warning('Error parsing ReceiveTuyaButtonState: $e');
    }
  }

  void handleReceiveTuyaDeviceState(List<Object?>? arguments) {
    if (arguments == null || arguments.isEmpty) return;
    try {
      applyDeviceState(Map<String, dynamic>.from(arguments[0] as Map));
    } catch (e) {
      _logger.warning('Error parsing ReceiveTuyaDeviceState: $e');
    }
  }
}
