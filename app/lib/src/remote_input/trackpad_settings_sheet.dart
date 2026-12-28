import 'package:command/core/core.dart';
import 'package:command/src/remote_input/trackpad_settings.dart';
import 'package:material_ui/material_ui.dart';

/// Displays the modal bottom sheet for adjusting trackpad pointer sensitivity,
/// two-finger scroll speed, and scroll direction.
Future<void> showTrackpadSettingsSheet({
  required BuildContext context,
  required TrackpadSettings initialSettings,
  required ValueChanged<TrackpadSettings> onChanged,
  required Future<void> Function() onReset,
  bool gyroAvailable = false,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => TrackpadSettingsSheet(
      initialSettings: initialSettings,
      onChanged: onChanged,
      onReset: onReset,
      gyroAvailable: gyroAvailable,
    ),
  );
}

class TrackpadSettingsSheet extends StatefulWidget {
  final TrackpadSettings initialSettings;
  final ValueChanged<TrackpadSettings> onChanged;
  final Future<void> Function() onReset;
  final bool gyroAvailable;

  const TrackpadSettingsSheet({
    super.key,
    required this.initialSettings,
    required this.onChanged,
    required this.onReset,
    this.gyroAvailable = false,
  });

  @override
  State<TrackpadSettingsSheet> createState() => _TrackpadSettingsSheetState();
}

class _TrackpadSettingsSheetState extends State<TrackpadSettingsSheet> {
  static const int _sliderDivisions = 55;

  late TrackpadSettings _settings;

  @override
  void initState() {
    super.initState();
    _settings = TrackpadSettings.sanitized(
      pointerSensitivity: widget.initialSettings.pointerSensitivity,
      scrollSpeed: widget.initialSettings.scrollSpeed,
      invertScroll: widget.initialSettings.invertScroll,
      gyroMouseEnabled: widget.initialSettings.gyroMouseEnabled,
      gyroSensitivity: widget.initialSettings.gyroSensitivity,
    );
  }

  void _apply(TrackpadSettings updated) {
    final sanitized = TrackpadSettings.sanitized(
      pointerSensitivity: updated.pointerSensitivity,
      scrollSpeed: updated.scrollSpeed,
      invertScroll: updated.invertScroll,
      gyroMouseEnabled: updated.gyroMouseEnabled,
      gyroSensitivity: updated.gyroSensitivity,
    );
    setState(() => _settings = sanitized);
    widget.onChanged(sanitized);
  }

  Future<void> _handleReset() async {
    await widget.onReset();
    if (!mounted) return;
    setState(() => _settings = TrackpadSettings.defaults);
  }

  String _formatMultiplier(double value) => '${value.toStringAsFixed(2)}×';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final cmd = CommandTheme.of(context);

    return Material(
      color: theme.scaffoldBackgroundColor,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      clipBehavior: Clip.antiAlias,
      child: Container(
        decoration: BoxDecoration(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          border: Border.all(
            color: scheme.primary.withValues(alpha: 0.3),
            width: 1,
          ),
        ),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AccessibleSectionHeader.sheet(
                  leading: Icon(
                    Icons.settings_outlined,
                    color: scheme.primary,
                    size: 22,
                  ),
                  title: tr('Configurações do trackpad'),
                  trailing: AccessibleIconButton(
                    key: const Key('trackpad-settings-close-button'),
                    icon: const Icon(Icons.close, size: 20),
                    tooltip: tr('Fechar'),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ),
                const SizedBox(height: 16),
                _MultiplierSliderSection(
                  label: tr('Sensibilidade do cursor'),
                  valueText: _formatMultiplier(_settings.pointerSensitivity),
                  sliderKey: const Key('trackpad-pointer-sensitivity-slider'),
                  value: _settings.pointerSensitivity,
                  min: TrackpadSettings.minPointerSensitivity,
                  max: TrackpadSettings.maxPointerSensitivity,
                  divisions: _sliderDivisions,
                  onChanged: (value) =>
                      _apply(_settings.copyWith(pointerSensitivity: value)),
                ),
                const SizedBox(height: 12),
                _MultiplierSliderSection(
                  label: tr('Velocidade da rolagem'),
                  valueText: _formatMultiplier(_settings.scrollSpeed),
                  sliderKey: const Key('trackpad-scroll-speed-slider'),
                  value: _settings.scrollSpeed,
                  min: TrackpadSettings.minScrollSpeed,
                  max: TrackpadSettings.maxScrollSpeed,
                  divisions: _sliderDivisions,
                  onChanged: (value) =>
                      _apply(_settings.copyWith(scrollSpeed: value)),
                ),
                const SizedBox(height: 8),
                Material(
                  color: cmd.surface,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: BorderSide(color: cmd.border),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: SwitchListTile(
                    key: const Key('trackpad-invert-scroll-switch'),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 2,
                    ),
                    title: Text(
                      tr('Inverter direção da rolagem'),
                      style: TextStyle(
                        color: scheme.onSurface,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    subtitle: Text(
                      tr(
                        'Inverte o sentido da rolagem com dois dedos (rolagem natural)',
                      ),
                      style: TextStyle(color: cmd.muted, fontSize: 12),
                    ),
                    value: _settings.invertScroll,
                    onChanged: (value) =>
                        _apply(_settings.copyWith(invertScroll: value)),
                  ),
                ),
                if (widget.gyroAvailable) ...[
                  const SizedBox(height: 12),
                  Material(
                    color: cmd.surface,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                      side: BorderSide(color: cmd.border),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: SwitchListTile(
                      key: const Key('trackpad-gyro-mouse-switch'),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 2,
                      ),
                      title: Text(
                        tr('Modo Air-Mouse (giroscópio)'),
                        style: TextStyle(
                          color: scheme.onSurface,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      subtitle: Text(
                        tr(
                          'Move o cursor inclinando o celular quando nenhum dedo toca no trackpad',
                        ),
                        style: TextStyle(color: cmd.muted, fontSize: 12),
                      ),
                      value: _settings.gyroMouseEnabled,
                      onChanged: (value) =>
                          _apply(_settings.copyWith(gyroMouseEnabled: value)),
                    ),
                  ),
                  if (_settings.gyroMouseEnabled) ...[
                    const SizedBox(height: 12),
                    _MultiplierSliderSection(
                      label: tr('Sensibilidade do Air-Mouse'),
                      valueText: _formatMultiplier(_settings.gyroSensitivity),
                      sliderKey: const Key('trackpad-gyro-sensitivity-slider'),
                      value: _settings.gyroSensitivity,
                      min: TrackpadSettings.minGyroSensitivity,
                      max: TrackpadSettings.maxGyroSensitivity,
                      divisions: _sliderDivisions,
                      onChanged: (value) =>
                          _apply(_settings.copyWith(gyroSensitivity: value)),
                    ),
                  ],
                ],
                const SizedBox(height: 16),
                Align(
                  alignment: Alignment.centerRight,
                  child: OutlinedButton.icon(
                    key: const Key('trackpad-settings-reset-button'),
                    onPressed: _settings.isDefault ? null : _handleReset,
                    icon: const Icon(Icons.restart_alt, size: 18),
                    label: Text(tr('Restaurar padrões')),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MultiplierSliderSection extends StatelessWidget {
  final String label;
  final String valueText;
  final Key sliderKey;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final ValueChanged<double> onChanged;

  const _MultiplierSliderSection({
    required this.label,
    required this.valueText,
    required this.sliderKey,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final cmd = CommandTheme.of(context);

    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
      decoration: BoxDecoration(
        color: cmd.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cmd.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    color: scheme.onSurface,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              AccessibleBadge(
                label: valueText,
                tintColor: scheme.primary,
                usePrimaryToken: true,
                surfaceColor: cmd.surface,
                textStyle: cmd.telemetryStyle.copyWith(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
          LabeledSlider(
            sliderKey: sliderKey,
            label: label,
            value: value,
            min: min,
            max: max,
            divisions: divisions,
            valueLabel: valueText,
            semanticFormatterCallback: (v) => '${v.toStringAsFixed(2)}×',
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }
}
