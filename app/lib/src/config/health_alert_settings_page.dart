import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';
import '../services/health_alert_service.dart';

/// Tela de Configuração dos Limiares de Alerta de Recursos (Command v0.2 - S6)
class HealthAlertSettingsPage extends StatefulWidget {
  final HealthAlertService? service;

  const HealthAlertSettingsPage({super.key, this.service});

  @override
  State<HealthAlertSettingsPage> createState() =>
      _HealthAlertSettingsPageState();
}

class _HealthAlertSettingsPageState extends State<HealthAlertSettingsPage> {
  late HealthAlertService _service;
  late double _cpu;
  late double _ram;
  late double _temp;
  late double _disk;
  late int _battery;
  late int _cooldown;

  late double _initialCpu;
  late double _initialRam;
  late double _initialTemp;
  late double _initialDisk;
  late int _initialBattery;
  late int _initialCooldown;

  bool _allowPopAfterSave = false;
  bool _isConfirmingDiscard = false;

  @override
  void initState() {
    super.initState();
    _service = widget.service ?? HealthAlertService.instance;
    _cpu = _service.thresholds.cpuPercent;
    _ram = _service.thresholds.ramPercent;
    _temp = _service.thresholds.tempC;
    _disk = _service.thresholds.diskPercent;
    _battery = _service.thresholds.batteryLowPercent;
    _cooldown = _service.thresholds.cooldownSeconds;
    _captureInitialValues();
  }

  void _captureInitialValues() {
    _initialCpu = _cpu;
    _initialRam = _ram;
    _initialTemp = _temp;
    _initialDisk = _disk;
    _initialBattery = _battery;
    _initialCooldown = _cooldown;
  }

  bool get _isDirty =>
      _cpu != _initialCpu ||
      _ram != _initialRam ||
      _temp != _initialTemp ||
      _disk != _initialDisk ||
      _battery != _initialBattery ||
      _cooldown != _initialCooldown;

  bool get _isAtDefaults {
    final def = HealthThresholds.defaults();
    return _cpu == def.cpuPercent &&
        _ram == def.ramPercent &&
        _temp == def.tempC &&
        _disk == def.diskPercent &&
        _battery == def.batteryLowPercent &&
        _cooldown == def.cooldownSeconds;
  }

  Future<void> _restoreDefaults() async {
    if (_isAtDefaults) {
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          SnackBar(
            content: Text(tr('Os limiares já estão nos valores padrão.')),
          ),
        );
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Restaurar valores padrão?')),
        content: Text(
          tr(
            'Os limiares serão redefinidos para os valores padrão. Salve para aplicar as alterações.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr('Cancelar')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr('Restaurar')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    final def = HealthThresholds.defaults();
    setState(() {
      _cpu = def.cpuPercent;
      _ram = def.ramPercent;
      _temp = def.tempC;
      _disk = def.diskPercent;
      _battery = def.batteryLowPercent;
      _cooldown = def.cooldownSeconds;
    });
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text(
            tr(
              'Valores padrão restaurados. Toque em Salvar Limiares para aplicar.',
            ),
          ),
        ),
      );
  }

  Future<void> _confirmDiscardAndPop() async {
    if (_isConfirmingDiscard) return;
    _isConfirmingDiscard = true;
    try {
      final discard = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(tr('Descartar as alterações?')),
          content: Text(
            tr(
              'Os limiares de alerta têm mudanças que ainda não foram salvas.',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(tr('Continuar editando')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr('Descartar')),
            ),
          ],
        ),
      );
      if (discard == true && mounted) {
        setState(() {
          _allowPopAfterSave = true;
        });
        if (Navigator.of(context).canPop()) {
          Navigator.of(context).pop();
        }
      }
    } finally {
      _isConfirmingDiscard = false;
    }
  }

  Future<void> _save() async {
    final newThresholds = HealthThresholds(
      cpuPercent: _cpu,
      ramPercent: _ram,
      tempC: _temp,
      diskPercent: _disk,
      batteryLowPercent: _battery,
      cooldownSeconds: _cooldown,
    );
    await _service.saveThresholds(newThresholds);
    if (mounted) {
      setState(() {
        _captureInitialValues();
        _allowPopAfterSave = true;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(tr('Limiares de alerta salvos com sucesso!')),
          backgroundColor: CommandColors.of(context).success,
        ),
      );
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = CommandColors.of(context);
    final canPop = _allowPopAfterSave || !_isDirty;

    return PopScope(
      canPop: canPop,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _confirmDiscardAndPop();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(tr('Limiares de Alerta')),
          actions: [
            IconButton(
              icon: const Icon(Icons.restart_alt),
              tooltip: tr('Restaurar padrões'),
              onPressed: _restoreDefaults,
            ),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              tr(
                'Configure os limites para disparo de alertas visuais no painel móvel.',
              ),
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),

            // CPU
            _buildSliderSection(
              title: tr('Uso de CPU'),
              valueText: '${_cpu.toStringAsFixed(0)}%',
              value: _cpu,
              min: 50,
              max: 100,
              divisions: 50,
              icon: Icons.memory,
              activeColor: theme.colorScheme.primary,
              semanticFormatterCallback: (v) => '${v.round()}%',
              onChanged: (v) => setState(() => _cpu = v),
            ),
            const Divider(),

            // RAM
            _buildSliderSection(
              title: tr('Uso de Memória RAM'),
              valueText: '${_ram.toStringAsFixed(0)}%',
              value: _ram,
              min: 50,
              max: 100,
              divisions: 50,
              icon: Icons.storage,
              activeColor: colors.info,
              semanticFormatterCallback: (v) => '${v.round()}%',
              onChanged: (v) => setState(() => _ram = v),
            ),
            const Divider(),

            // Temperatura
            _buildSliderSection(
              title: tr('Temperatura Máxima (CPU/GPU)'),
              valueText: '${_temp.toStringAsFixed(0)}°C',
              value: _temp,
              min: 60,
              max: 105,
              divisions: 45,
              icon: Icons.thermostat,
              activeColor: colors.warning,
              semanticFormatterCallback: (v) => '${v.round()}°C',
              onChanged: (v) => setState(() => _temp = v),
            ),
            const Divider(),

            // Disco
            _buildSliderSection(
              title: tr('Uso de Armazenamento'),
              valueText: '${_disk.toStringAsFixed(0)}%',
              value: _disk,
              min: 70,
              max: 99,
              divisions: 29,
              icon: Icons.disc_full_outlined,
              activeColor: colors.danger,
              semanticFormatterCallback: (v) => '${v.round()}%',
              onChanged: (v) => setState(() => _disk = v),
            ),
            const Divider(),

            // Bateria
            _buildSliderSection(
              title: tr('Bateria Restante Baixa'),
              valueText: '$_battery%',
              value: _battery.toDouble(),
              min: 5,
              max: 30,
              divisions: 25,
              icon: Icons.battery_alert,
              activeColor: colors.danger,
              semanticFormatterCallback: (v) => '${v.round()}%',
              onChanged: (v) => setState(() => _battery = v.toInt()),
            ),
            const Divider(),

            // Cooldown
            _buildSliderSection(
              title: tr('Tempo de Cooldown'),
              valueText: '$_cooldown s',
              value: _cooldown.toDouble(),
              min: 15,
              max: 300,
              divisions: 19,
              icon: Icons.timer_outlined,
              activeColor: theme.colorScheme.primary,
              semanticFormatterCallback: (v) => '${v.round()} s',
              onChanged: (v) => setState(() => _cooldown = v.toInt()),
            ),

            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: _save,
              icon: const Icon(Icons.check),
              label: Text(tr('Salvar Limiares')),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSliderSection({
    required String title,
    required String valueText,
    required double value,
    required double min,
    required double max,
    required int divisions,
    required IconData icon,
    required Color activeColor,
    required SemanticFormatterCallback semanticFormatterCallback,
    required ValueChanged<double> onChanged,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Icon(icon, size: 18, color: activeColor),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Text(
              valueText,
              style: TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 14,
                color: activeColor,
                fontFamily: 'monospace',
              ),
            ),
          ],
        ),
        LabeledSlider(
          label: title,
          value: value,
          min: min,
          max: max,
          divisions: divisions,
          activeColor: activeColor,
          semanticFormatterCallback: semanticFormatterCallback,
          onChanged: onChanged,
        ),
      ],
    );
  }
}
