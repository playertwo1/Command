import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:material_ui/material_ui.dart';

import 'slider_deck_tile.dart';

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
  final SliderDeckClientSession<double> _session =
      SliderDeckClientSession<double>();
  double? _value;
  double _min = 0;
  double _max = 100;
  double _step = 1;
  String _unit = '%';
  String? _displayValue;
  bool _muted = false;
  bool _loading = true;
  bool _failed = false;
  bool _dragging = false;

  SliderBinding get _binding => SliderBinding.fromButton(widget.button);

  String _makeSignature() {
    final b = _binding;
    return '${PcStore.currentId}|${widget.button.id}|${b.target}|${b.entityId}';
  }

  @override
  void initState() {
    super.initState();
    _session.signature = _makeSignature();
    _loadValue();
  }

  @override
  void didUpdateWidget(covariant MixerSliderDeckButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = _makeSignature();
    if (next != _session.signature) {
      _session.signature = next;
      _dragging = false;
      _session.reset();
      _value = null;
      _displayValue = null;
      _loading = true;
      _failed = false;
      _loadValue();
    }
  }

  Future<void> _loadValue() async {
    final binding = _binding;
    final requestSignature = _session.signature!;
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
      final client = await _session.resolveClient(
        requestSignature: requestSignature,
        isMounted: () => mounted,
        clientFactory: widget.clientFactory,
      );
      if (client == null) return;
      final current = await client.getSliderValue(
        binding.target,
        binding.entityId,
      );
      if (!mounted || requestSignature != _session.signature) return;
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

  Future<void> _sendSliderValue(CommandClient client, double nextValue) async {
    final binding = _binding;
    if (!binding.isValid) {
      if (mounted) setState(() => _failed = true);
      return;
    }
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
  }

  void _onWriteFailure() {
    if (mounted) setState(() => _failed = true);
  }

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
    _session.queueWrite(
      snapped,
      send: _sendSliderValue,
      onClientUnavailable: _onWriteFailure,
      onError: _onWriteFailure,
    );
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
    _session.dispose();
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

    final useLive = liveUpdate != null && !_dragging && !_session.isBusy;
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
    final formatted = _formatValue(value, unit, displayValue);
    final status = isFailed
        ? tr('Controle indisponível')
        : _loading
        ? tr('Carregando controle…')
        : '$formatted${muted ? ' · ${tr('Mudo')}' : ''}';

    return SliderDeckTile(
      button: widget.button,
      label: label,
      status: status,
      loading: _loading,
      loadingSemanticsLabel: tr('Carregando controle…'),
      value: value,
      min: min,
      max: max,
      divisions: divisions,
      valueLabel: formatted,
      semanticFormatterCallback: (v) => _formatValue(v, unit, null),
      disabled: isFailed,
      isErrorStatus: isFailed,
      failed: widget.failed,
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      onDoubleTap: widget.onDoubleTap,
      onLongPressHint: widget.onLongPressHint,
      onDoubleTapHint: widget.onDoubleTapHint,
      onChanged: _queueValue,
      onChangeEnd: (_) {
        _dragging = false;
        _session.flushQueue(
          send: _sendSliderValue,
          onClientUnavailable: _onWriteFailure,
          onError: _onWriteFailure,
        );
      },
    );
  }
}
