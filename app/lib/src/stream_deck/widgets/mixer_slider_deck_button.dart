import 'dart:async';

import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_client_config.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:command/src/stream_deck/buttons/colors.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';

/// Resolves a [DeckButton]'s slider target and entityId, preserving backward
/// compatibility for legacy `mixer_slider` buttons (`deviceKind` / `deviceId`)
/// and Wave 3 `targetKind` / `targetId` parameters.
class SliderBinding {
  final String target;
  final String entityId;

  const SliderBinding({required this.target, required this.entityId});

  String get key => '$target|$entityId';
  bool get isValid => target.isNotEmpty && entityId.isNotEmpty;

  static SliderBinding fromButton(DeckButton button) {
    final params = button.dynamicParameters ?? const <String, String>{};
    return fromParameters(button.dynamicType, params);
  }

  static SliderBinding fromParameters(
    String? dynamicType,
    Map<String, String> params,
  ) {
    final explicitTarget = params['target']?.trim() ?? '';
    final explicitEntity = params['entityId']?.trim() ?? '';
    if (explicitTarget.isNotEmpty || explicitEntity.isNotEmpty) {
      return SliderBinding(target: explicitTarget, entityId: explicitEntity);
    }

    final legacyKind = params['targetKind']?.trim() ?? '';
    final legacyTargetId = params['targetId']?.trim() ?? '';
    if (dynamicType == 'display_brightness' ||
        legacyKind.isNotEmpty ||
        legacyTargetId.isNotEmpty) {
      final rawKind = dynamicType == 'display_brightness'
          ? 'display_brightness'
          : legacyKind;
      final normalizedTarget = rawKind == 'display_brightness'
          ? 'monitor_brightness'
          : rawKind == 'ha_light'
          ? 'homeassistant_light'
          : rawKind;
      final sep = legacyTargetId.indexOf(':');
      final entity = sep > 0
          ? legacyTargetId.substring(sep + 1)
          : legacyTargetId;
      return SliderBinding(target: normalizedTarget, entityId: entity);
    }

    if (dynamicType == 'mixer_slider' || params.containsKey('deviceId')) {
      final isInput = params['deviceKind'] == 'input';
      return SliderBinding(
        target: isInput ? 'audio_input' : 'audio_output',
        entityId: params['deviceId']?.trim() ?? '',
      );
    }

    return const SliderBinding(target: '', entityId: '');
  }
}

/// Unified multi-target deck slider tile supporting both `slider` and legacy
/// `mixer_slider` buttons via `/api/v1/slider/*` and live `ReceiveSliderValue` updates.
class MixerSliderDeckButton extends StatefulWidget {
  final DeckButton button;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback? onDoubleTap;
  final String? onLongPressHint;
  final String? onDoubleTapHint;
  final bool failed;
  final CommandClient Function(SavedPc pc)? clientFactory;

  const MixerSliderDeckButton({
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
  State<MixerSliderDeckButton> createState() => _MixerSliderDeckButtonState();
}

class _MixerSliderDeckButtonState extends State<MixerSliderDeckButton> {
  CommandClient? _client;
  bool _ownsClient = false;
  String? _ownerPcId;
  double? _value;
  double _min = 0;
  double _max = 100;
  double _step = 1;
  String _unit = '%';
  String? _displayValue;
  bool _muted = false;
  bool _loading = true;
  bool _failed = false;
  bool _sending = false;
  bool _dragging = false;
  double? _pendingValue;
  Timer? _debounce;
  String? _signature;

  SliderBinding get _binding => SliderBinding.fromButton(widget.button);

  String _makeSignature() {
    final b = _binding;
    return '${PcStore.currentId}|${widget.button.id}|${b.target}|${b.entityId}';
  }

  @override
  void initState() {
    super.initState();
    _signature = _makeSignature();
    _loadValue();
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
  void didUpdateWidget(covariant MixerSliderDeckButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = _makeSignature();
    if (next != _signature) {
      _signature = next;
      _debounce?.cancel();
      _pendingValue = null;
      _dragging = false;
      _closeOwnedClient();
      _value = null;
      _displayValue = null;
      _loading = true;
      _failed = false;
      _loadValue();
    }
  }

  Future<void> _loadValue() async {
    final binding = _binding;
    final requestSignature = _signature;
    if (!binding.isValid) {
      if (mounted) {
        setState(() {
          _loading = false;
          _failed = true;
        });
      }
      return;
    }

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
      final current = await client.getSliderValue(
        binding.target,
        binding.entityId,
      );
      if (!mounted || requestSignature != _signature) return;
      setState(() {
        _applySliderValue(current);
        _loading = false;
        _failed = !current.available;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  void _applySliderValue(SliderValue current) {
    final min = current.min;
    final max = current.max > min ? current.max : min + 100;
    _min = min;
    _max = max;
    _step = current.step > 0 ? current.step : 1;
    _unit = current.unit;
    _value = current.value.clamp(min, max).toDouble();
    _muted = current.muted;
    _displayValue = current.displayValue;
  }

  bool get _stillTargetsSelectedPc => kIsWeb || _ownerPcId == PcStore.currentId;

  void _queueValue(double rawValue) {
    final clamped = rawValue.clamp(_min, _max).toDouble();
    final snapped = _step > 0
        ? (((clamped - _min) / _step).round() * _step + _min)
              .clamp(_min, _max)
              .toDouble()
        : clamped;
    setState(() {
      _dragging = true;
      _value = snapped;
      _displayValue = null;
      _failed = false;
    });
    _pendingValue = snapped;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 100), _drainQueue);
  }

  Future<void> _drainQueue() async {
    if (_sending || _pendingValue == null) return;
    _sending = true;
    final binding = _binding;
    try {
      while (_pendingValue != null) {
        final nextValue = _pendingValue!;
        _pendingValue = null;
        final client = _client;
        if (client == null || !_stillTargetsSelectedPc || !binding.isValid) {
          if (mounted) setState(() => _failed = true);
          break;
        }
        try {
          final result = await client.setSliderValue(
            binding.target,
            binding.entityId,
            nextValue,
          );
          if (mounted) {
            setState(() {
              _applySliderValue(result);
              _failed = !result.available;
            });
          }
        } catch (_) {
          _pendingValue = null;
          if (mounted) setState(() => _failed = true);
          break;
        }
      }
    } finally {
      _sending = false;
      if (_pendingValue != null) unawaited(_drainQueue());
    }
  }

  String _formatValue(double val, String unit, String? displayValue) {
    if (displayValue != null && displayValue.isNotEmpty) {
      return displayValue;
    }
    final formattedNumber = val == val.roundToDouble()
        ? val.round().toString()
        : val.toStringAsFixed(1);
    return unit.isEmpty ? formattedNumber : '$formattedNumber$unit';
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _closeOwnedClient();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final binding = _binding;
    SliderValue? liveUpdate;
    if (binding.isValid) {
      SignalRService? signalR;
      try {
        signalR = Injector.get<SignalRService>();
      } catch (_) {}
      if (signalR != null) {
        final map = signalR.sliderValues.watch(context);
        liveUpdate = map[binding.key];
      }
    }

    final useLive =
        liveUpdate != null && !_dragging && !_sending && _pendingValue == null;
    final min = useLive ? liveUpdate.min : _min;
    final rawMax = useLive ? liveUpdate.max : _max;
    final max = rawMax > min ? rawMax : min + 100;
    final step = (useLive ? liveUpdate.step : _step) > 0
        ? (useLive ? liveUpdate.step : _step)
        : 1.0;
    final unit = useLive ? liveUpdate.unit : _unit;
    final value = (useLive ? liveUpdate.value : (_value ?? min))
        .clamp(min, max)
        .toDouble();
    final muted = useLive ? liveUpdate.muted : _muted;
    final displayValue = useLive ? liveUpdate.displayValue : _displayValue;
    final isFailed = useLive ? !liveUpdate.available : _failed;

    final divisionsRaw = ((max - min) / step).round();
    final divisions = divisionsRaw > 0 && divisionsRaw <= 500
        ? divisionsRaw
        : null;

    final label = widget.button.label?.trim().isNotEmpty == true
        ? widget.button.label!.trim()
        : tr('Controle deslizante');
    final foreground = DeckTile.foregroundOf(context);
    final formatted = _formatValue(value, unit, displayValue);
    final status = isFailed
        ? tr('Controle indisponível')
        : _loading
        ? tr('Carregando controle…')
        : '$formatted${muted ? ' · ${tr('Mudo')}' : ''}';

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
                          semanticsLabel: tr('Carregando controle…'),
                        ),
                      ),
                    )
                  : LabeledSlider(
                      label: label,
                      value: value,
                      min: min,
                      max: max,
                      divisions: divisions,
                      valueLabel: formatted,
                      semanticFormatterCallback: (v) =>
                          _formatValue(v, unit, null),
                      onChanged: isFailed ? null : _queueValue,
                      onChangeEnd: isFailed
                          ? null
                          : (_) {
                              _dragging = false;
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
                color: isFailed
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
