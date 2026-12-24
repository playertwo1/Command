import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';

/// Display brightness sliders and projection mode switches (`internal`,
/// `clone`, `extend`, `external`) rendered inside [PowerControlCard].
class DisplayControlSection extends StatefulWidget {
  final CommandClient? client;

  const DisplayControlSection({super.key, this.client});

  @override
  State<DisplayControlSection> createState() => _DisplayControlSectionState();
}

class _DisplayControlSectionState extends State<DisplayControlSection> {
  DisplayCapabilities? _capabilities;
  final Map<String, double> _localBrightness = {};
  bool _loading = false;
  bool _busyProjection = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant DisplayControlSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.client != oldWidget.client) {
      _capabilities = null;
      _localBrightness.clear();
      _load();
    }
  }

  Future<void> _load() async {
    final client = widget.client;
    if (client == null) return;
    if (mounted) setState(() => _loading = true);
    try {
      final caps = await client.displayControl.getCapabilities();
      if (!mounted) return;
      setState(() {
        _capabilities = caps;
        _localBrightness
          ..clear()
          ..addEntries(
            caps.monitors.map((m) => MapEntry(m.id, m.brightness.toDouble())),
          );
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _capabilities = null;
        _loading = false;
      });
    }
  }

  Future<void> _setBrightness(String monitorId, double value) async {
    final client = widget.client;
    if (client == null) return;
    try {
      await client.displayControl.setBrightness(monitorId, value.round());
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('Não foi possível ajustar o brilho.'))),
      );
    }
  }

  Future<void> _setProjection(String mode) async {
    final client = widget.client;
    if (client == null || _busyProjection) return;
    setState(() => _busyProjection = true);
    try {
      await client.displayControl.setProjectionMode(mode);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('Modo de projeção atualizado.'))),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(tr('Não foi possível alterar o modo de projeção.')),
        ),
      );
    } finally {
      if (mounted) setState(() => _busyProjection = false);
    }
  }

  String _modeLabel(String mode) => switch (mode) {
    'internal' => tr('Tela do PC'),
    'clone' => tr('Duplicar'),
    'extend' => tr('Estender'),
    'external' => tr('Segunda tela'),
    _ => mode,
  };

  @override
  Widget build(BuildContext context) {
    final caps = _capabilities;
    if (_loading || caps == null) return const SizedBox.shrink();
    if (caps.monitors.isEmpty && !caps.projectionSupported) {
      return const SizedBox.shrink();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 16),
        const Divider(),
        const SizedBox(height: 8),
        AccessibleSectionHeader(title: tr('Monitores e projeção')),
        const SizedBox(height: 8),
        for (final monitor in caps.monitors)
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.brightness_6_outlined, size: 16),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      monitor.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ),
                  Text(
                    '${(_localBrightness[monitor.id] ?? monitor.brightness.toDouble()).round()}%',
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                ],
              ),
              LabeledSlider(
                label: monitor.name.trim().isNotEmpty
                    ? monitor.name
                    : tr('Brilho'),
                value:
                    (_localBrightness[monitor.id] ??
                            monitor.brightness.toDouble())
                        .clamp(0, 100),
                min: 0,
                max: 100,
                divisions: 100,
                valueLabel:
                    '${(_localBrightness[monitor.id] ?? monitor.brightness.toDouble()).round()}%',
                semanticFormatterCallback: (v) => '${v.round()}%',
                onChanged: (v) =>
                    setState(() => _localBrightness[monitor.id] = v),
                onChangeEnd: (v) => _setBrightness(monitor.id, v),
              ),
            ],
          ),
        if (caps.projectionSupported &&
            caps.supportedProjectionModes.isNotEmpty)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final mode in caps.supportedProjectionModes)
                OutlinedButton(
                  key: ValueKey('display_projection_$mode'),
                  onPressed: _busyProjection
                      ? null
                      : () => _setProjection(mode),
                  child: Text(_modeLabel(mode)),
                ),
            ],
          ),
      ],
    );
  }
}
