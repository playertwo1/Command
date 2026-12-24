import 'dart:convert';

import 'package:command/core/core.dart';
import 'package:command/src/home/friendly_pc_error.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:command/src/stream_deck/actions/editors/action_editor.dart';
import 'package:command/src/stream_deck/tuya_display.dart';
import 'package:material_ui/material_ui.dart';

/// Casa inteligente Tuya/Smart Life: o campo de valor se adapta ao tipo de cada
/// função do aparelho (vindo do `specifications` dele).
class TuyaActionEditor extends StatefulWidget {
  final ActionEditorArgs args;

  const TuyaActionEditor({super.key, required this.args});

  @override
  State<TuyaActionEditor> createState() => _TuyaActionEditorState();
}

class _TuyaActionEditorState extends State<TuyaActionEditor> {
  String _op = 'toggle';
  String? _roomFilter;
  String? _deviceId;
  String? _code;
  String _value = '';

  SignalRService get _signalR => Injector.get<SignalRService>();

  @override
  void initState() {
    super.initState();
    final p = widget.args.initial;
    _op = p['operation'] ?? 'toggle';
    _deviceId = p['deviceId'];
    _code = p['code'];
    _value = p['value'] ?? '';
    _loadState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _emit());
  }

  void _emit() {
    final params = <String, String>{'operation': _op};
    if (_deviceId != null) params['deviceId'] = _deviceId!;
    if (_code != null) params['code'] = _code!;
    if (_op == 'brightness') {
      // Em % (0..100); o PC converte para a faixa real do aparelho.
      params['value'] = _value.isEmpty ? '100' : _value;
    } else if (_op == 'set') {
      params['value'] = _value;
      // O backend precisa do tipo para converter a string no que a Tuya espera
      // (mandar "true" onde ela quer booleano faz a API recusar).
      params['valueType'] = _function()?['type'] ?? 'String';
    }
    widget.args.onChanged(params);
  }

  void _update(VoidCallback change) {
    setState(change);
    _emit();
  }

  // Num botão novo o snapshot pode não ter chegado ainda (só vem em broadcast raro):
  // sem isto os campos abririam dizendo "conta não vinculada" com a conta pareada.
  void _loadState() {
    Injector.get<CommandClient>()
        .getTuyaState()
        .then((s) {
          if (s != null && mounted) {
            setState(
              () => _signalR.tuyaState.value = Map<String, dynamic>.from(s),
            );
            _emit();
          }
        })
        .catchError((_) {});
  }

  /// A chave de agrupamento é fixa em português; só o rótulo exibido é traduzido.
  static String _roomLabel(String room) =>
      room == tuyaUnassignedRoom ? tr('Sem cômodo') : room;

  List<Map<String, dynamic>> _devices() =>
      (_signalR.tuyaState.value['devices'] as List? ?? const [])
          .whereType<Map>()
          .where(tuyaIsAllowedDevice)
          .map((d) => Map<String, dynamic>.from(d))
          .toList();

  Map<String, dynamic>? _device() {
    for (final d in _devices()) {
      if (d['id'] == _deviceId) return d;
    }
    return null;
  }

  /// Metadados da funcao escolhida (type/values), vindos do `specifications` do
  /// proprio aparelho -- e o que faz o campo de valor se adaptar sozinho.
  Map<String, dynamic>? _function() {
    final device = _device();
    if (device == null || _code == null) return null;
    final fns = device['functions'] as Map? ?? const {};
    final fn = fns[_code];
    return fn == null ? null : Map<String, dynamic>.from(fn as Map);
  }

  /// Os limites vem como JSON cru da Tuya: {"min":10,"max":1000} ou {"range":[...]}.
  Map<String, dynamic> _values() {
    final raw = _function()?['values'];
    if (raw is! String || raw.isEmpty) return const {};
    try {
      return Map<String, dynamic>.from(jsonDecode(raw) as Map);
    } catch (_) {
      return const {};
    }
  }

  @override
  Widget build(BuildContext context) {
    final paired = _signalR.tuyaState.value['paired'] == true;
    final devices = _devices();

    if (!paired) {
      return Card(
        color: CommandColors.of(context).warningContainer,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                tr('Conta Tuya não vinculada'),
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 4),
              Text(
                tr(
                  'Vincule sua conta Smart Life em Configurações → Casa inteligente '
                  'para escolher um dispositivo.',
                ),
                style: const TextStyle(fontSize: 12),
              ),
            ],
          ),
        ),
      );
    }

    final device = _device();
    final fn = _function();
    final type = fn?['type'] as String?;
    final grouped = tuyaGroupDevicesByRoom(devices);
    final hasRooms =
        grouped.length > 1 ||
        (grouped.length == 1 && !grouped.containsKey(tuyaUnassignedRoom));
    final activeRoom = (_roomFilter != null && grouped.containsKey(_roomFilter))
        ? _roomFilter
        : null;
    final visibleGroups = activeRoom == null
        ? grouped
        : <String, List<Map<String, dynamic>>>{
            activeRoom: grouped[activeRoom]!,
          };
    final visibleDevices = [for (final list in visibleGroups.values) ...list];
    final deviceItems = <DropdownMenuItem<String>>[];
    for (final entry in visibleGroups.entries) {
      if (hasRooms) {
        deviceItems.add(
          DropdownMenuItem<String>(
            enabled: false,
            value: '__room__:${entry.key}',
            child: Text(
              _roomLabel(entry.key),
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: Theme.of(context).colorScheme.primary,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        );
      }
      for (final dev in entry.value) {
        deviceItems.add(
          DropdownMenuItem<String>(
            value: dev['id'] as String,
            child: Text(
              dev['online'] == true
                  ? '${dev['name']}'
                  : tr('{name} (offline)', {'name': dev['name']}),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        );
      }
    }

    final allowedFunctions = <String, Map<String, dynamic>>{};
    if (device != null) {
      final rawFns = device['functions'] as Map? ?? const {};
      for (final e in rawFns.entries) {
        final fCode = '${e.key}';
        final fMap = e.value is Map
            ? Map<String, dynamic>.from(e.value as Map)
            : const <String, dynamic>{};
        if (tuyaIsAllowedFunction(
          fCode,
          fMap,
          category: device['category']?.toString(),
        )) {
          allowedFunctions[fCode] = fMap;
        }
      }
    }

    final selectedDevice = visibleDevices.any((d) => d['id'] == _deviceId)
        ? _deviceId
        : null;
    final selectedFunction = allowedFunctions.containsKey(_code) ? _code : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (hasRooms) ...[
          DropdownButtonFormField<String>(
            key: const ValueKey('tuya-room-filter'),
            initialValue: activeRoom ?? '',
            isExpanded: true,
            decoration: InputDecoration(
              labelText: tr('Cômodo'),
              border: const OutlineInputBorder(),
            ),
            items: [
              DropdownMenuItem(value: '', child: Text(tr('Todos os cômodos'))),
              ...grouped.entries.map(
                (e) => DropdownMenuItem(
                  value: e.key,
                  child: Text(
                    '${_roomLabel(e.key)} (${e.value.length})',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ],
            onChanged: (v) => _update(() {
              _roomFilter = (v == null || v.isEmpty) ? null : v;
              if (_roomFilter != null &&
                  _deviceId != null &&
                  !(grouped[_roomFilter]?.any((d) => d['id'] == _deviceId) ??
                      false)) {
                _deviceId = null;
                _code = null;
                _value = '';
              }
            }),
          ),
          const SizedBox(height: 12),
        ],
        KeyedSubtree(
          key: const ValueKey('tuya-device-dropdown'),
          child: DropdownButtonFormField<String>(
            key: ValueKey(
              'tuya-device_${activeRoom ?? ''}_${visibleDevices.length}_$selectedDevice',
            ),
            initialValue: selectedDevice,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: tr('Dispositivo'),
              border: const OutlineInputBorder(),
              helperText: devices.isEmpty
                  ? tr('Nenhum dispositivo — atualize em Configurações')
                  : null,
            ),
            items: deviceItems,
            onChanged: (v) {
              if (v == null || v.startsWith('__room__:')) return;
              _update(() {
                _deviceId = v;
                // Trocar de aparelho invalida a funcao: os DPs sao de cada modelo.
                _code = null;
                _value = '';
              });
            },
          ),
        ),
        const SizedBox(height: 12),
        if (device != null) ...[
          KeyedSubtree(
            key: const ValueKey('tuya-function-dropdown'),
            child: DropdownButtonFormField<String>(
              key: ValueKey(
                'tuya-fn_${_deviceId}_${allowedFunctions.length}_$selectedFunction',
              ),
              initialValue: selectedFunction,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: tr('O que controlar'),
                border: const OutlineInputBorder(),
              ),
              items: allowedFunctions.entries
                  .map(
                    (e) => DropdownMenuItem(
                      value: e.key,
                      child: Text(
                        '${e.key}  -  ${e.value['type']}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  )
                  .toList(),
              onChanged: (v) => _update(() {
                _code = v;
                _value = '';
                // So booleano pode alternar; o resto exige um valor explicito. DP de brilho
                // do aparelho usa o controle em % (so oferecido quando ele declara brilho).
                _op = _function()?['type'] == 'Boolean'
                    ? 'toggle'
                    : (v != null && tuyaBrightnessCode(allowedFunctions) == v
                          ? 'brightness'
                          : 'set');
              }),
            ),
          ),
          const SizedBox(height: 12),
        ],
        if (fn != null) ...[
          if (type == 'Boolean')
            DropdownButtonFormField<String>(
              key: ValueKey('tuya-bool-op_${_deviceId}_${_code}_$_op'),
              initialValue: (_op == 'toggle' || _op == 'set') ? _op : null,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: tr('Ação'),
                border: const OutlineInputBorder(),
              ),
              items: [
                DropdownMenuItem(
                  value: 'toggle',
                  child: Text(tr('Alternar (liga/desliga)')),
                ),
                DropdownMenuItem(
                  value: 'set',
                  child: Text(tr('Sempre ligar / sempre desligar')),
                ),
              ],
              onChanged: (v) => _update(() => _op = v ?? 'toggle'),
            ),
          if (type == 'Boolean' && _op == 'set') ...[
            const SizedBox(height: 12),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(_value == 'true' ? tr('Ligar') : tr('Desligar')),
              value: _value == 'true',
              onChanged: (v) => _update(() => _value = v ? 'true' : 'false'),
            ),
          ],
          if (type == 'Integer' && _isBrightnessDp(device))
            ..._brightnessFields(),
          if (type == 'Integer' &&
              !(_isBrightnessDp(device) && _op == 'brightness'))
            ..._integerField(),
          if (type == 'Enum') ..._enumField(),
          if (type == 'Json' &&
              (_code == 'colour_data' || _code == 'colour_data_v2'))
            TextFormField(
              initialValue: _value,
              decoration: InputDecoration(
                labelText: tr('Cor (HSV JSON)'),
                border: const OutlineInputBorder(),
                helperText: tr('Formato Tuya: {"h":0,"s":1000,"v":1000}'),
              ),
              onChanged: (v) {
                _value = v;
                _emit();
              },
            ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: _test,
            icon: const Icon(Icons.play_arrow),
            label: Text(tr('Testar agora')),
          ),
        ],
        EditorHint(
          tr(
            'O estado do botão acompanha o aparelho em tempo real; use "Cor ativa" '
            'para ele acender quando estiver ligado.',
          ),
        ),
      ],
    );
  }

  /// O DP escolhido é o brilho que o aparelho declara (oferecemos % só nesse caso).
  bool _isBrightnessDp(Map<String, dynamic>? device) =>
      device != null &&
      _code != null &&
      tuyaBrightnessCode(device['functions'] as Map? ?? const {}) == _code;

  /// Brilho em % (0..100): independe da faixa do modelo (10..1000, 0..255...).
  List<Widget> _brightnessFields() {
    final pct = (double.tryParse(_value) ?? 100).clamp(0.0, 100.0);
    return [
      const SizedBox(height: 12),
      DropdownButtonFormField<String>(
        key: ValueKey('tuya-bright-op_${_deviceId}_${_code}_$_op'),
        initialValue: _op == 'brightness' ? 'brightness' : 'set',
        isExpanded: true,
        decoration: InputDecoration(
          labelText: tr('Ação'),
          border: const OutlineInputBorder(),
        ),
        items: [
          DropdownMenuItem(value: 'brightness', child: Text(tr('Brilho em %'))),
          DropdownMenuItem(
            value: 'set',
            child: Text(tr('Valor bruto do aparelho')),
          ),
        ],
        onChanged: (v) => _update(() {
          _op = v ?? 'brightness';
          _value = '';
        }),
      ),
      if (_op == 'brightness') ...[
        const SizedBox(height: 12),
        Text(
          tr('Brilho: {value}%', {'value': pct.round()}),
          style: const TextStyle(fontSize: 12),
        ),
        LabeledSlider(
          sliderKey: const ValueKey('tuya-brightness-slider'),
          label: tr('Brilho'),
          min: 0,
          max: 100,
          divisions: 100,
          value: pct,
          valueLabel: '${pct.round()}%',
          semanticFormatterCallback: (val) => '${val.round()}%',
          onChanged: (v) => _update(() => _value = '${v.round()}'),
        ),
      ],
    ];
  }

  List<Widget> _integerField() {
    final values = _values();
    final min = (values['min'] as num?)?.toDouble() ?? 0;
    final max = (values['max'] as num?)?.toDouble() ?? 100;
    final unit = values['unit'] as String? ?? '';
    final current = double.tryParse(_value) ?? min;
    final clamped = current.clamp(min, max);

    return [
      const SizedBox(height: 12),
      Text(
        tr('Valor: {value}{unit}', {'value': clamped.round(), 'unit': unit}),
        style: const TextStyle(fontSize: 12),
      ),
      LabeledSlider(
        label: tr('Valor'),
        min: min,
        max: max,
        // Faixas grandes (brilho vai de 10 a 1000) ficariam travadas com poucas
        // divisoes; sem divisions o slider e continuo e arredondamos no fim.
        value: clamped.toDouble(),
        valueLabel: '${clamped.round()}',
        semanticFormatterCallback: (val) => '${val.round()}$unit',
        onChanged: (v) => _update(() => _value = '${v.round()}'),
      ),
      EditorHint(
        tr('Faixa: {min} a {max}{unit}', {
          'min': min.round(),
          'max': max.round(),
          'unit': unit,
        }),
      ),
    ];
  }

  List<Widget> _enumField() {
    final range = (_values()['range'] as List? ?? const [])
        .map((e) => '$e')
        .toList();
    final selectedEnum = range.contains(_value) ? _value : null;

    return [
      const SizedBox(height: 12),
      DropdownButtonFormField<String>(
        key: ValueKey(
          'tuya-enum_${_deviceId}_${_code}_${range.length}_$selectedEnum',
        ),
        initialValue: selectedEnum,
        isExpanded: true,
        decoration: InputDecoration(
          labelText: tr('Valor'),
          border: const OutlineInputBorder(),
        ),
        items: range
            .map((v) => DropdownMenuItem(value: v, child: Text(v)))
            .toList(),
        onChanged: (v) => _update(() => _value = v ?? ''),
      ),
    ];
  }

  Future<void> _test() async {
    if (_deviceId == null || _code == null) return;

    final device = _device();
    final fn = _function();
    if (device == null ||
        !tuyaIsAllowedDevice(device) ||
        fn == null ||
        !tuyaIsAllowedFunction(
          _code!,
          fn,
          category: device['category']?.toString(),
        )) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(tr('Função não permitida para este dispositivo.')),
        ),
      );
      return;
    }

    final type = fn['type'];
    Object? value;
    if (_op == 'toggle') {
      // Espelha o backend: inverte a partir do ultimo estado conhecido.
      final status = device['status'] as Map? ?? const {};
      value = !(status[_code] == true);
    } else if (_op == 'brightness') {
      if (!_isBrightnessDp(device)) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              tr('Este dispositivo não suporta controle de brilho.'),
            ),
          ),
        );
        return;
      }
      final fns = device['functions'] as Map? ?? const {};
      value = tuyaPercentToRaw(fns, _code!, double.tryParse(_value) ?? 100);
      if (value == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(tr('Faixa de brilho ilegível; comando não enviado.')),
          ),
        );
        return;
      }
    } else if (type == 'Boolean') {
      value = _value == 'true';
    } else if (type == 'Integer') {
      value = int.tryParse(_value) ?? 0;
    } else {
      value = _value;
    }

    try {
      await Injector.get<CommandClient>().sendTuyaCommand(
        _deviceId!,
        _code!,
        value,
      );
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(tr('Comando enviado.'))));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(friendlyPcError(e))));
      }
    }
  }
}
