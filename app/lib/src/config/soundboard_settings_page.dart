import 'package:command/core/core.dart';
import 'package:command/src/home/friendly_pc_error.dart';
import 'package:material_ui/material_ui.dart';

import 'integration_settings_widgets.dart';

/// Configuração da soundboard (MyInstants): escolhe o dispositivo de saída "cabo"
/// (que vai pro Discord/OBS via VB-Cable/Voicemeeter) e um "monitor" opcional (pra você
/// ouvir), além do volume. O backend toca os sons nesses dispositivos.
class SoundboardSettingsPage extends StatefulWidget {
  const SoundboardSettingsPage({super.key});

  @override
  State<SoundboardSettingsPage> createState() => _SoundboardSettingsPageState();
}

class _SoundboardSettingsPageState extends State<SoundboardSettingsPage> {
  bool _loading = true;
  String? _loadError;
  bool _busy = false;
  List<Map<String, String>> _devices = [];
  String? _cableDeviceId;
  String? _monitorDeviceId;
  bool _monitorEnabled = false;
  double _volume = 100;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        _loading = true;
        _loadError = null;
      });
    }
    final client = Injector.get<CommandClient>();
    try {
      final devices = await client.getSoundDevices(throwOnError: true);
      final cfg = await client.getSoundboardConfig(throwOnError: true);
      if (!mounted) return;
      setState(() {
        _devices = devices;
        if (cfg != null) {
          _cableDeviceId = (cfg['cableDeviceId'] as String?)?.isEmpty ?? true
              ? null
              : cfg['cableDeviceId'] as String?;
          _monitorDeviceId =
              (cfg['monitorDeviceId'] as String?)?.isEmpty ?? true
              ? null
              : cfg['monitorDeviceId'] as String?;
          _monitorEnabled = cfg['monitorEnabled'] == true;
          _volume = ((cfg['volume'] as num?)?.toDouble() ?? 100).clamp(0, 100);
        }
        _loading = false;
        _loadError = null;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _loadError = friendlyPcError(e);
        });
      }
    }
  }

  void _snack(String m) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
    }
  }

  Future<void> _save() async {
    setState(() => _busy = true);
    try {
      await Injector.get<CommandClient>().saveSoundboardConfig(
        cableDeviceId: _cableDeviceId,
        monitorDeviceId: _monitorDeviceId,
        monitorEnabled: _monitorEnabled,
        volume: _volume.round(),
      );
      _snack(tr('Configuração da soundboard salva.'));
    } catch (e) {
      _snack(friendlyPcError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _stopTest() async {
    try {
      await Injector.get<CommandClient>().stopSounds();
    } catch (e) {
      _snack(friendlyPcError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    return IntegrationSettingsScaffold(
      title: 'Soundboard',
      loading: _loading,
      loadingTitle: tr('Carregando configurações do Soundboard…'),
      errorMessage: _loadError,
      onRetry: _load,
      children: [
        _guideCard(),
        const SizedBox(height: 16),
        _deviceDropdown(
          label: tr('Saída "cabo" (vai pro Discord/OBS)'),
          helper: tr(
            'Ex.: "CABLE Input" (VB-Cable). Vazio = dispositivo padrão do Windows.',
          ),
          value: _cableDeviceId,
          allowNull: true,
          onChanged: (v) => setState(() => _cableDeviceId = v),
        ),
        const SizedBox(height: 16),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(tr('Tocar também no monitor')),
          subtitle: Text(tr('Pra você ouvir o som (fone/alto-falante)')),
          value: _monitorEnabled,
          onChanged: (v) => setState(() => _monitorEnabled = v),
        ),
        if (_monitorEnabled) ...[
          const SizedBox(height: 8),
          _deviceDropdown(
            label: tr('Saída "monitor"'),
            helper: tr('Seu fone/alto-falante.'),
            value: _monitorDeviceId,
            allowNull: false,
            onChanged: (v) => setState(() => _monitorDeviceId = v),
          ),
        ],
        const SizedBox(height: 24),
        Text(tr('Volume: {percent}%', {'percent': _volume.round()})),
        LabeledSlider(
          label: tr('Volume do soundboard'),
          value: _volume,
          min: 0,
          max: 100,
          divisions: 100,
          valueLabel: '${_volume.round()}%',
          semanticFormatterCallback: (val) => '${val.round()}%',
          onChanged: (v) => setState(() => _volume = v),
        ),
        const SizedBox(height: 8),
        IntegrationActionRow(
          busy: _busy,
          secondaryLabel: tr('Parar tudo'),
          secondaryIcon: Icons.stop,
          onSecondaryPressed: _stopTest,
          primaryLabel: tr('Salvar'),
          primaryIcon: Icons.save,
          onPrimaryPressed: _save,
        ),
      ],
    );
  }

  Widget _deviceDropdown({
    required String label,
    required String helper,
    required String? value,
    required bool allowNull,
    required ValueChanged<String?> onChanged,
  }) {
    final ids = _devices.map((d) => d['id']).toSet();
    final items = <DropdownMenuItem<String?>>[
      if (allowNull)
        DropdownMenuItem<String?>(
          value: null,
          child: Text(tr('Dispositivo padrão do Windows')),
        ),
      ..._devices.map(
        (d) => DropdownMenuItem<String?>(
          value: d['id'],
          child: Text(
            d['name'] ?? d['id'] ?? '',
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ),
    ];
    return LabeledDropdownFormField<String?>(
      labelText: label,
      initialValue: (value != null && ids.contains(value)) ? value : null,
      isExpanded: true,
      decoration: InputDecoration(
        helperText: helper,
        helperMaxLines: 3,
        border: const OutlineInputBorder(),
      ),
      items: items,
      onChanged: onChanged,
    );
  }

  Widget _guideCard() {
    return IntegrationGuideCard(
      title: tr('Como levar o som pro Discord / live'),
      steps: [
        tr('Instale o VB-Cable (grátis) e reinicie o PC.'),
        tr(
          'Aqui, escolha a saída "cabo" = "CABLE Input (VB-Audio Virtual Cable)".',
        ),
        tr(
          'No Discord: Configurações de Voz → Dispositivo de entrada = "CABLE Output".',
        ),
        tr(
          'No OBS: adicione uma "Captura de Entrada de Áudio" do "CABLE Output".',
        ),
      ],
      trailing: [
        const SizedBox(height: 8),
        Text(
          tr(
            'Quer sua voz + os sons juntos no Discord? Use o Voicemeeter pra mixar mic + soundboard '
            'numa saída virtual só. Na live/OBS mic e cabo entram como fontes separadas.',
          ),
          style: TextStyle(
            fontSize: 12,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}
