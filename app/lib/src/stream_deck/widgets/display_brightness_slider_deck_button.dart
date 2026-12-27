import 'dart:async';

import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_client_config.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:command/src/stream_deck/buttons/colors.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';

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
  CommandClient? _client;
  bool _ownsClient = false;
  String? _ownerPcId;
  int? _brightness;
  bool _loading = true;
  bool _failed = false;
  bool _unsupported = false;
  String? _statusMessage;
  bool _sending = false;
  int? _pendingBrightness;
  Timer? _debounce;
  String? _signature;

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
    _signature = _makeSignature();
    _loadState();
  }

  void _closeOwnedClient() {
    final existing = _client;
    final owns = _ownsClient;
    _client = null;
    _ownsClient = false;
    if (owns && existing != null) {
      existing.close();
    }
  }

  @override
  void didUpdateWidget(covariant DisplayBrightnessSliderDeckButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = _makeSignature();
    if (next != _signature) {
      _signature = next;
      _debounce?.cancel();
      _pendingBrightness = null;
      _closeOwnedClient();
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
    final requestSignature = _signature;
    try {
      CommandClient client;
      var ownsClient = false;
      String? ownerPcId;
      if (kIsWeb) {
        client = Injector.get<CommandClient>();
        ownerPcId = PcStore.currentId;
      } else {
        final pc = await PcStore.current();
        if (pc == null) {
          client = Injector.get<CommandClient>();
          ownerPcId = PcStore.currentId;
        } else {
          client = (widget.clientFactory ?? createCommandClientForPc)(pc);
          ownsClient = true;
          ownerPcId = pc.id;
        }
      }
      if (!mounted || requestSignature != _signature) {
        if (ownsClient) {
          client.close();
        }
        return;
      }
      _closeOwnedClient();
      _client = client;
      _ownsClient = ownsClient;
      _ownerPcId = ownerPcId;
      final state = await client.getDisplayState();
      if (!mounted || requestSignature != _signature) return;
      setState(() {
        _applyDisplayState(state);
        _loading = false;
      });
    } catch (_) {
      if (!mounted || requestSignature != _signature) return;
      setState(() {
        _loading = false;
        _failed = true;
        _statusMessage = tr('Brilho indisponível');
      });
    }
  }

  bool get _stillTargetsSelectedPc => kIsWeb || _ownerPcId == PcStore.currentId;

  void _queueBrightness(double value) {
    final brightness = value.round().clamp(0, 100);
    setState(() {
      _brightness = brightness;
      _failed = false;
    });
    _pendingBrightness = brightness;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 100), _drainQueue);
  }

  Future<void> _drainQueue() async {
    if (_sending || _pendingBrightness == null) return;
    _sending = true;
    try {
      while (_pendingBrightness != null) {
        final brightness = _pendingBrightness!;
        _pendingBrightness = null;
        final client = _client;
        if (client == null || !_stillTargetsSelectedPc) {
          if (mounted) setState(() => _failed = true);
          break;
        }
        try {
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
                _statusMessage =
                    result.errorMessage ?? tr('Brilho indisponível');
              }
            });
          }
        } catch (_) {
          _pendingBrightness = null;
          if (mounted) {
            setState(() {
              _failed = true;
              _statusMessage = tr('Brilho indisponível');
            });
          }
          break;
        }
      }
    } finally {
      _sending = false;
      if (_pendingBrightness != null) unawaited(_drainQueue());
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _closeOwnedClient();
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
    if (!_sending && _pendingBrightness == null && signalR != null) {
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
    final foreground = DeckTile.foregroundOf(context);
    final disabled = _failed || _unsupported;
    final status = _loading
        ? tr('Carregando brilho…')
        : _statusMessage ?? '${brightness.round()}%';

    return DeckTile(
      color: parseHexColor(widget.button.backgroundColor),
      failed: widget.failed,
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      onDoubleTap: widget.onDoubleTap,
      onLongPressHint: widget.onLongPressHint,
      onDoubleTapHint: widget.onDoubleTapHint,
      radius: widget.button.cornerRadius?.toDouble(),
      borderWidth: widget.button.borderWidth?.toDouble(),
      borderColor: parseHexColor(widget.button.borderColor),
      haptic: widget.button.haptic,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                color: foreground.withValues(alpha: 0.8),
              ),
            ),
            Expanded(
              child: _loading
                  ? Center(
                      child: SizedBox.square(
                        dimension: 18,
                        child: AccessibleProgressIndicator(
                          strokeWidth: 2,
                          semanticsLabel: tr('Carregando brilho do monitor…'),
                        ),
                      ),
                    )
                  : LabeledSlider(
                      label: label,
                      value: brightness,
                      min: 0,
                      max: 100,
                      divisions: 100,
                      valueLabel: '${brightness.round()}%',
                      semanticFormatterCallback: (value) => '${value.round()}%',
                      onChanged: disabled ? null : _queueBrightness,
                      onChangeEnd: disabled
                          ? null
                          : (_) {
                              _debounce?.cancel();
                              _drainQueue();
                            },
                    ),
            ),
            Text(
              status,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                color: _failed
                    ? Theme.of(context).colorScheme.error
                    : foreground,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
