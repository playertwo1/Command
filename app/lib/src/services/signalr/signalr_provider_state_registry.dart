import 'package:command/core/core.dart';
import 'package:logging/logging.dart';

typedef SignalREventRegistrar =
    void Function(
      String event,
      void Function(List<Object?>? arguments) handler,
    );

/// Manages dynamic action-provider SignalR state events, their snapshots
/// (with `_receivedAt` timestamps), and routing to dedicated provider signals.
class SignalRProviderStateRegistry {
  static const Set<String> dedicatedEvents = {
    'ReceiveObsState',
    'ReceiveDiscordState',
    'ReceiveTuyaState',
  };

  SignalRProviderStateRegistry({
    required Signal<Map<String, Map<String, dynamic>>> actionStates,
    required Signal<Map<String, dynamic>> obsState,
    required Signal<Map<String, dynamic>> discordState,
    required Signal<Map<String, dynamic>> tuyaState,
    required SignalREventRegistrar registerEvent,
    int Function()? nowMs,
    Logger? logger,
  }) : _actionStates = actionStates,
       _obsState = obsState,
       _discordState = discordState,
       _tuyaState = tuyaState,
       _registerEvent = registerEvent,
       _nowMs = nowMs ?? _defaultNowMs,
       _logger = logger ?? Logger('SignalRProviderStateRegistry');

  static int _defaultNowMs() => DateTime.now().millisecondsSinceEpoch;

  final Signal<Map<String, Map<String, dynamic>>> _actionStates;
  final Signal<Map<String, dynamic>> _obsState;
  final Signal<Map<String, dynamic>> _discordState;
  final Signal<Map<String, dynamic>> _tuyaState;
  final SignalREventRegistrar _registerEvent;
  final int Function() _nowMs;
  final Logger _logger;

  final Set<String> _stateEvents = {
    // Botões de dois estados ligados, botões de informação e variáveis personalizadas (não vêm do schema).
    'ReceiveButtonToggles',
    'ReceiveInfoState',
    'ReceiveNowPlaying',
    'ReceiveVariablesUpdate',
    'ReceiveSliderValue',
    'ReceiveClipboardImageUpdate',
  };

  Iterable<String> get stateEvents => _stateEvents;

  /// Assina um evento de estado de provedor. Idempotente; vale também depois de
  /// reconectar (init re-registra tudo).
  void listenState(String event) {
    if (!_stateEvents.add(event)) return;
    _registerStateHandler(event, _registerEvent);
  }

  /// Registra todos os eventos de estado acumulados na conexão informada.
  void bindAll(SignalREventRegistrar registerEvent) {
    for (final event in _stateEvents) {
      _registerStateHandler(event, registerEvent);
    }
  }

  void _registerStateHandler(
    String event,
    SignalREventRegistrar registerEvent,
  ) {
    // Os eventos que já têm signal próprio continuam nele.
    if (dedicatedEvents.contains(event)) {
      return;
    }
    registerEvent(event, (arguments) {
      if (arguments == null || arguments.isEmpty) return;
      try {
        seedState(event, Map<String, dynamic>.from(arguments[0] as Map));
      } catch (e) {
        _logger.warning('Error parsing $event: $e');
      }
    });
  }

  /// Guarda o estado de um provedor. `_receivedAt` (ms) deixa o app extrapolar valores
  /// que andam sozinhos, como o tempo de um timer, sem o PC mandar a cada segundo.
  void seedState(String event, Map<String, dynamic> state) {
    _actionStates.value = {
      ..._actionStates.value,
      event: {...state, '_receivedAt': _nowMs()},
    };
  }

  /// Estado atual publicado num evento de provedor ({} se nada chegou ainda).
  Map<String, dynamic> stateOf(String event) {
    switch (event) {
      case 'ReceiveObsState':
        return _obsState.value;
      case 'ReceiveDiscordState':
        return _discordState.value;
      case 'ReceiveTuyaState':
        return _tuyaState.value;
      default:
        return _actionStates.value[event] ?? const {};
    }
  }
}
