import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:material_ui/material_ui.dart';

import 'slider_deck_tile.dart';

/// Controle contínuo de brilho de monitor no Stream Deck.
/// Usa o endpoint tipado `/api/v1/display/brightness` com debounce de 100 ms e coalescing.
class DisplayBrightnessSliderDeckButton extends StatefulWidget {
  final DeckButton button;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback? onDoubleTap;
  final String? onLongPressHint;
  final String? onDoubleTapHint;
  final bool failed;
  final CommandClient Function(SavedPc pc)? clientFactory;

  const DisplayBrightnessSliderDeckButton({
    super.key,
    required this.button,
    required this.onTap,
    required this.onLongPress,
    this.onDoubleTap,
    this.onLongPressHint,
    this.onDoubleTapHint,
    this.failed = false,
    this.clientFactory,
  });

  @override
  State<DisplayBrightnessSliderDeckButton> createState() =>
      _DisplayBrightnessSliderDeckButtonState();
}

class _DisplayBrightnessSliderDeckButtonState
    extends State<DisplayBrightnessSliderDeckButton> {
  final SliderDeckClientSession<int> _session = SliderDeckClientSession<int>();
  int? _brightness;
  bool _loading = true;
  bool _failed = false;
  bool _unsupported = false;
  String? _statusMessage;

  Map<String, String> get _parameters =>
      widget.button.dynamicParameters ?? const <String, String>{};

  String get _monitorId {
    final raw = _parameters['monitorId']?.trim();
    return (raw == null || raw.isEmpty) ? 'all' : raw;
  }

  String _makeSignature() =>
      '${PcStore.currentId}|${widget.button.id}|$_monitorId';

  @override
  void initState() {
    super.initState();
    _session.signature = _makeSignature();
    _loadState();
  }

  @override
  void didUpdateWidget(covariant DisplayBrightnessSliderDeckButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = _makeSignature();
    if (next != _session.signature) {
      _session.signature = next;
      _session.reset();
      _brightness = null;
      _loading = true;
      _failed = false;
      _unsupported = false;
      _statusMessage = null;
      _loadState();
    }
  }

  void _applyDisplayState(DisplayControlState state) {
    if (state.isOldBackend) {
      _unsupported = true;
      _failed = false;
      _statusMessage = tr('Atualize o Command no PC');
      return;
    }

    if (!state.canModify) {
      _unsupported = true;
      _failed = false;
      _statusMessage = tr('Somente leitura');
      return;
    }

    if (_monitorId.toLowerCase() == 'all') {
      final controllable = state.displays
          .where((d) => d.supportsBrightness)
          .toList();
      if (controllable.isEmpty) {
        _unsupported = true;
        _failed = false;
        _statusMessage = tr('Sem suporte a brilho');
        return;
      }
      final values = controllable
          .map((d) => d.brightness)
          .whereType<int>()
          .toList();
      final avg = values.isEmpty
          ? 0
          : (values.reduce((a, b) => a + b) / values.length).round();
      _brightness = avg.clamp(0, 100);
      _unsupported = false;
      _failed = false;
      _statusMessage = null;
      return;
    }

    DisplayMonitorState? matched;
    for (final display in state.displays) {
      if (display.monitorId.toLowerCase() == _monitorId.toLowerCase()) {
        matched = display;
        break;
      }
    }

    if (matched == null) {
      _unsupported = true;
      _failed = false;
      _statusMessage = tr('Monitor indisponível');
      return;
    }

    if (!matched.supportsBrightness) {
      _unsupported = true;
      _failed = false;
      _statusMessage = tr('Sem suporte DDC/CI');
      return;
    }

    _brightness = (matched.brightness ?? 0).clamp(0, 100);
    _unsupported = false;
    _failed = false;
    _statusMessage = null;
  }

  Future<void> _loadState() async {
    final requestSignature = _session.signature!;
    try {
      final client = await _session.resolveClient(
        requestSignature: requestSignature,
        isMounted: () => mounted,
        clientFactory: widget.clientFactory,
      );
      if (client == null) return;
      final state = await client.getDisplayState();
      if (!mounted || requestSignature != _session.signature) return;
      setState(() {
        _applyDisplayState(state);
        _loading = false;
      });
    } catch (_) {
      if (!mounted || requestSignature != _session.signature) return;
      setState(() {
        _loading = false;
        _failed = true;
        _statusMessage = tr('Brilho indisponível');
      });
    }
  }

  Future<void> _sendBrightness(CommandClient client, int brightness) async {
    final result = await client.setDisplayBrightness(
      monitorId: _monitorId,
      brightness: brightness,
    );
    if (mounted) {
      setState(() {
        if (result.success && result.displayState != null) {
          _applyDisplayState(result.displayState!);
        } else if (!result.success) {
          _failed = true;
          _statusMessage = result.errorMessage ?? tr('Brilho indisponível');
        }
      });
    }
  }

  void _onClientUnavailable() {
    if (mounted) setState(() => _failed = true);
  }

  void _onWriteError() {
    if (mounted) {
      setState(() {
        _failed = true;
        _statusMessage = tr('Brilho indisponível');
      });
    }
  }

  void _queueBrightness(double value) {
    final brightness = value.round().clamp(0, 100);
    setState(() {
      _brightness = brightness;
      _failed = false;
    });
    _session.queueWrite(
      brightness,
      send: _sendBrightness,
      onClientUnavailable: _onClientUnavailable,
      onError: _onWriteError,
    );
  }

  @override
  void dispose() {
    _session.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Sincroniza atualizações em tempo real do SignalR quando não estamos arrastando.
    int? liveBrightness = _brightness;
    SignalRService? signalR;
    try {
      signalR = Injector.get<SignalRService>();
    } catch (_) {
      signalR = null;
    }
    if (!_session.isBusy && signalR != null) {
      final live = signalR.displayState.watch(context);
      if (live != null && !live.isOldBackend && live.displays.isNotEmpty) {
        if (_monitorId.toLowerCase() == 'all') {
          final controllable = live.displays
              .where((d) => d.supportsBrightness)
              .toList();
          final values = controllable
              .map((d) => d.brightness)
              .whereType<int>()
              .toList();
          if (values.isNotEmpty) {
            liveBrightness = (values.reduce((a, b) => a + b) / values.length)
                .round()
                .clamp(0, 100);
          }
        } else {
          for (final d in live.displays) {
            if (d.monitorId.toLowerCase() == _monitorId.toLowerCase() &&
                d.brightness != null) {
              liveBrightness = d.brightness!.clamp(0, 100);
              break;
            }
          }
        }
      }
    }

    final brightness = (liveBrightness ?? 0).clamp(0, 100).toDouble();
    final label = widget.button.label?.trim().isNotEmpty == true
        ? widget.button.label!.trim()
        : tr('Brilho da tela');
    final disabled = _failed || _unsupported;
    final status = _loading
        ? tr('Carregando brilho…')
        : _statusMessage ?? '${brightness.round()}%';

    return SliderDeckTile(
      button: widget.button,
      label: label,
      status: status,
      loading: _loading,
      loadingSemanticsLabel: tr('Carregando brilho do monitor…'),
      value: brightness,
      min: 0,
      max: 100,
      divisions: 100,
      valueLabel: '${brightness.round()}%',
      semanticFormatterCallback: (value) => '${value.round()}%',
      disabled: disabled,
      isErrorStatus: _failed,
      failed: widget.failed,
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      onDoubleTap: widget.onDoubleTap,
      onLongPressHint: widget.onLongPressHint,
      onDoubleTapHint: widget.onDoubleTapHint,
      onChanged: _queueBrightness,
      onChangeEnd: (_) => _session.flushQueue(
        send: _sendBrightness,
        onClientUnavailable: _onClientUnavailable,
        onError: _onWriteError,
      ),
    );
  }
}
