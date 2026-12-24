import 'dart:async';

import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_client_config.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:command/src/stream_deck/buttons/colors.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';

/// Controle local deslizante no deck: suporta o formato legado `mixer_slider`
/// (`deviceKind` + `deviceId`) e alvos unificados `/api/v1/slider` (`targetKind`
/// + `targetId`, incluindo brilho de monitor, áudio de app, OBS, Discord e luzes).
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
  int? _volume;
  bool _muted = false;
  bool _loading = true;
  bool _failed = false;
  bool _sending = false;
  int? _pendingVolume;
  Timer? _debounce;
  String? _signature;
  String? _targetLabel;
  String _unit = '%';

  Map<String, String> get _parameters =>
      widget.button.dynamicParameters ?? const <String, String>{};

  bool get _isUnifiedSlider =>
      widget.button.dynamicType == 'slider' ||
      widget.button.dynamicType == 'display_brightness' ||
      (_parameters['targetKind']?.isNotEmpty ?? false);

  String get _targetKind {
    if (widget.button.dynamicType == 'display_brightness') {
      return 'display_brightness';
    }
    return _parameters['targetKind'] ?? '';
  }

  String get _targetId => _parameters['targetId'] ?? '';

  String get _deviceId => _parameters['deviceId'] ?? '';

  bool get _isInput => _parameters['deviceKind'] == 'input';

  String _makeSignature() {
    if (_isUnifiedSlider) {
      return '${PcStore.currentId}|${widget.button.id}|unified|$_targetKind|$_targetId';
    }
    return '${PcStore.currentId}|${widget.button.id}|$_deviceId|${_isInput ? 'input' : 'output'}';
  }

  @override
  void initState() {
    super.initState();
    _signature = _makeSignature();
    _loadDevice();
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
      _pendingVolume = null;
      _closeOwnedClient();
      _volume = null;
      _targetLabel = null;
      _loading = true;
      _failed = false;
      _loadDevice();
    }
  }

  Future<void> _loadDevice() async {
    final requestSignature = _signature;
    if (_isUnifiedSlider) {
      if (_targetKind.isEmpty) {
        if (mounted) {
          setState(() {
            _loading = false;
            _failed = true;
          });
        }
        return;
      }
    } else if (_deviceId.isEmpty) {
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

      if (_isUnifiedSlider) {
        final allTargets = await client.sliders.listTargets();
        final targets = allTargets
            .where((t) => t.category == _targetKind)
            .toList();
        if (!mounted || requestSignature != _signature) return;
        SliderTarget? matched;
        if (_targetId.isNotEmpty) {
          final fullId = _targetId.contains(':')
              ? _targetId
              : '$_targetKind:$_targetId';
          for (final t in targets) {
            if (t.targetId == _targetId || t.targetId == fullId) {
              matched = t;
              break;
            }
          }
        } else if (targets.isNotEmpty) {
          matched = targets.first;
        }
        if (matched == null) {
          setState(() {
            _loading = false;
            _failed = true;
          });
          return;
        }
        setState(() {
          _volume = matched!.value.round().clamp(0, 100);
          _muted = false;
          _targetLabel = matched.label;
          _unit = matched.unit.isEmpty ? '%' : matched.unit;
          _loading = false;
          _failed = false;
        });
      } else {
        final current = _isInput
            ? await client.getInput(_deviceId)
            : await client.getOutput(_deviceId);
        if (!mounted || requestSignature != _signature) return;
        setState(() {
          _volume = current.volume.clamp(0, 100).toInt();
          _muted = current.mute;
          _unit = '%';
          _loading = false;
          _failed = false;
        });
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  bool get _stillTargetsSelectedPc => kIsWeb || _ownerPcId == PcStore.currentId;

  void _queueVolume(double value) {
    final volume = value.round().clamp(0, 100).toInt();
    setState(() {
      _volume = volume;
      _failed = false;
    });
    _pendingVolume = volume;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 100), _drainQueue);
  }

  Future<void> _drainQueue() async {
    if (_sending || _pendingVolume == null) return;
    _sending = true;
    try {
      while (_pendingVolume != null) {
        final volume = _pendingVolume!;
        _pendingVolume = null;
        final client = _client;
        if (client == null || !_stillTargetsSelectedPc) {
          if (mounted) setState(() => _failed = true);
          break;
        }
        try {
          if (_isUnifiedSlider) {
            final effectiveId = _targetId.isNotEmpty
                ? (_targetId.contains(':')
                      ? _targetId
                      : '$_targetKind:$_targetId')
                : '$_targetKind:primary';
            final updated = await client.sliders.setValue(
              effectiveId,
              volume.toDouble(),
            );
            if (mounted) {
              setState(() {
                _volume = updated.value.round().clamp(0, 100);
                _failed = false;
              });
            }
          } else {
            final result = _isInput
                ? await client.setInput(_deviceId, MixerData(volume: volume))
                : await client.setOutput(_deviceId, MixerData(volume: volume));
            if (mounted) {
              setState(() {
                _volume = result.volume.clamp(0, 100).toInt();
                _muted = result.mute;
                _failed = false;
              });
            }
          }
        } catch (_) {
          _pendingVolume = null;
          if (mounted) setState(() => _failed = true);
          break;
        }
      }
    } finally {
      _sending = false;
      if (_pendingVolume != null) unawaited(_drainQueue());
    }
  }

  int? _resolveLiveSignalRValue(BuildContext context) {
    if (!_isUnifiedSlider || _sending || _pendingVolume != null) return null;
    try {
      final signalR = Injector.get<SignalRService>();
      final allStates = signalR.actionStates.watch(context);
      final state = allStates['ReceiveSliderValue'];
      if (state == null) return null;
      final targetId = state['targetId']?.toString() ?? '';
      final expectedFull = _targetId.isEmpty
          ? null
          : (_targetId.contains(':') ? _targetId : '$_targetKind:$_targetId');
      if (expectedFull != null) {
        if (targetId != expectedFull) return null;
      } else if (!targetId.startsWith('$_targetKind:')) {
        return null;
      }
      final value = (state['value'] as num?)?.round();
      return value?.clamp(0, 100);
    } catch (_) {
      return null;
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
    final liveValue = _resolveLiveSignalRValue(context);
    final effectiveInt = liveValue ?? _volume ?? 0;
    final volume = effectiveInt.clamp(0, 100).toInt().toDouble();
    final fallbackLabel = _targetLabel?.trim().isNotEmpty == true
        ? _targetLabel!.trim()
        : (_isUnifiedSlider
              ? tr('Controle deslizante')
              : tr('Volume do dispositivo'));
    final label = widget.button.label?.trim().isNotEmpty == true
        ? widget.button.label!.trim()
        : fallbackLabel;
    final foreground = DeckTile.foregroundOf(context);
    final status = _failed
        ? (_isUnifiedSlider
              ? tr('Controle indisponível')
              : tr('Volume indisponível'))
        : _loading
        ? tr('Carregando…')
        : '${volume.round()}$_unit${_muted ? ' · ${tr('Mudo')}' : ''}';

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
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          semanticsLabel: tr('Carregando volume…'),
                        ),
                      ),
                    )
                  : LabeledSlider(
                      label: label,
                      value: volume,
                      min: 0,
                      max: 100,
                      divisions: 100,
                      valueLabel: '${volume.round()}$_unit',
                      semanticFormatterCallback: (value) =>
                          '${value.round()}$_unit',
                      onChanged: _failed ? null : _queueVolume,
                      onChangeEnd: _failed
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
