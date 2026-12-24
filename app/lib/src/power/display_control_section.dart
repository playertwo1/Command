import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';

class DisplayControlSection extends StatelessWidget {
  const DisplayControlSection({
    super.key,
    required this.isConnected,
    required this.state,
    required this.isLoading,
    required this.fetchError,
    required this.isUpdatingMode,
    required this.localBrightnessOverrides,
    required this.onRetryLoad,
    required this.onBrightnessChanged,
    required this.onBrightnessChangeEnd,
    required this.onSelectMode,
  });

  final bool isConnected;
  final DisplayControlState? state;
  final bool isLoading;
  final String? fetchError;
  final bool isUpdatingMode;
  final Map<String, int> localBrightnessOverrides;
  final VoidCallback onRetryLoad;
  final void Function(String monitorId, int brightness) onBrightnessChanged;
  final void Function(String monitorId, int brightness) onBrightnessChangeEnd;
  final ValueChanged<String> onSelectMode;

  static const _modes = [
    (id: 'internal', label: 'Tela do PC', icon: Icons.laptop),
    (id: 'clone', label: 'Duplicar', icon: Icons.control_point_duplicate),
    (id: 'extend', label: 'Estender', icon: Icons.view_week_outlined),
    (id: 'external', label: 'Segunda tela', icon: Icons.tv),
  ];

  static String modeLabel(String mode) {
    for (final item in _modes) {
      if (item.id == mode) return tr(item.label);
    }
    return tr('Desconhecido');
  }

  @override
  Widget build(BuildContext context) {
    final cmd = CommandTheme.of(context);
    final scheme = Theme.of(context).colorScheme;
    final accent = scheme.primary;
    final error = cmd.danger;
    final current = state;

    Widget content;
    if (!isConnected) {
      content = Text(
        tr('Conecte-se ao PC para controlar o brilho e o modo de projeção.'),
        style: TextStyle(color: cmd.muted, fontSize: 12),
      );
    } else if (isLoading && current == null) {
      content = Text(
        tr('Consultando monitores conectados...'),
        style: TextStyle(color: cmd.muted, fontSize: 12),
      );
    } else if (fetchError != null && current == null) {
      content = Row(
        children: [
          Icon(Icons.error_outline, size: 15, color: error),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              fetchError!,
              style: TextStyle(color: error, fontSize: 12),
            ),
          ),
          TextButton(
            onPressed: onRetryLoad,
            child: Text(tr('Recarregar'), style: const TextStyle(fontSize: 12)),
          ),
        ],
      );
    } else if (current == null) {
      content = const SizedBox.shrink();
    } else if (current.isOldBackend) {
      content = Text(
        current.errorMessage ??
            tr(
              'Host desatualizado: atualize o Command no PC para controlar brilho e projeção.',
            ),
        style: TextStyle(color: cmd.muted, fontSize: 12),
      );
    } else if (current.state == 'no_interactive_session') {
      content = Text(
        current.errorMessage ??
            tr('Nenhuma sessão interativa ativa disponível no PC.'),
        style: TextStyle(color: cmd.warning, fontSize: 12),
      );
    } else {
      content = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!current.canModify)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                tr(
                  'Modo somente leitura: este dispositivo não tem permissão para alterar brilho ou projeção.',
                ),
                style: TextStyle(color: cmd.warning, fontSize: 12),
              ),
            ),
          Text(
            tr('Modo de projeção'),
            style: TextStyle(
              color: cmd.muted,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: _modes.map((m) {
              final selected = current.projectionMode == m.id;
              final enabled = current.canModify && !isUpdatingMode;
              return ChoiceChip(
                key: ValueKey('display-mode-${m.id}'),
                avatar: Icon(
                  m.icon,
                  size: 16,
                  color: selected ? scheme.onPrimary : cmd.muted,
                ),
                label: Text(
                  tr(m.label),
                  style: TextStyle(
                    fontSize: 12,
                    color: selected ? scheme.onPrimary : scheme.onSurface,
                  ),
                ),
                selected: selected,
                selectedColor: accent,
                onSelected: enabled ? (_) => onSelectMode(m.id) : null,
              );
            }).toList(),
          ),
          const SizedBox(height: 12),
          Text(
            tr('Brilho dos monitores'),
            style: TextStyle(
              color: cmd.muted,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          if (current.displays.isEmpty)
            Text(
              tr('Nenhum monitor detectado na sessão atual.'),
              style: TextStyle(color: cmd.muted, fontSize: 12),
            )
          else
            ...current.displays.map((monitor) {
              final value =
                  (localBrightnessOverrides[monitor.monitorId] ??
                          monitor.brightness ??
                          0)
                      .clamp(0, 100);
              final sliderEnabled =
                  current.canModify && monitor.supportsBrightness;
              final methodTag = switch (monitor.controlMethod) {
                'wmi' => 'WMI',
                'ddcci' => 'DDC/CI',
                _ => tr('Sem suporte'),
              };
              return Padding(
                key: ValueKey('display-monitor-${monitor.monitorId}'),
                padding: const EdgeInsets.only(bottom: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          monitor.isInternal
                              ? Icons.laptop_windows
                              : Icons.monitor,
                          size: 15,
                          color: sliderEnabled ? accent : cmd.muted,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            monitor.friendlyName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: scheme.onSurface,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            color: (sliderEnabled ? accent : cmd.muted)
                                .withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            methodTag,
                            style: TextStyle(
                              color: sliderEnabled ? accent : cmd.muted,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          monitor.supportsBrightness ? '$value%' : '—',
                          style: TextStyle(
                            color: cmd.muted,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                    LabeledSlider(
                      sliderKey: ValueKey(
                        'display-slider-${monitor.monitorId}',
                      ),
                      label: tr('Brilho de {monitor}', {
                        'monitor': monitor.friendlyName,
                      }),
                      value: value.toDouble(),
                      min: 0,
                      max: 100,
                      divisions: 100,
                      valueLabel: '$value%',
                      semanticFormatterCallback: (v) => '${v.round()}%',
                      onChanged: sliderEnabled
                          ? (v) => onBrightnessChanged(
                              monitor.monitorId,
                              v.round().clamp(0, 100),
                            )
                          : null,
                      onChangeEnd: sliderEnabled
                          ? (v) => onBrightnessChangeEnd(
                              monitor.monitorId,
                              v.round().clamp(0, 100),
                            )
                          : null,
                    ),
                    if (!monitor.supportsBrightness)
                      Text(
                        monitor.unsupportedReason ??
                            tr(
                              'Este monitor não suporta controle de brilho (DDC/CI indisponível).',
                            ),
                        style: TextStyle(color: cmd.muted, fontSize: 12),
                      ),
                  ],
                ),
              );
            }),
        ],
      );
    }

    final activeModeBadge =
        current != null &&
            !current.isOldBackend &&
            current.projectionMode != 'unknown'
        ? modeLabel(current.projectionMode)
        : null;

    return Container(
      key: const ValueKey('display-control-section'),
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: cmd.elevated,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: cmd.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AccessibleSectionHeader.card(
            leading: Icon(Icons.brightness_6_outlined, size: 16, color: accent),
            leadingSpacing: 8,
            title: tr('Tela e brilho'),
            titleStyle: TextStyle(
              color: scheme.onSurface,
              fontWeight: FontWeight.w600,
              fontSize: 13,
            ),
            trailing: activeModeBadge == null
                ? null
                : Container(
                    key: const ValueKey('display-active-mode-badge'),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      activeModeBadge,
                      style: TextStyle(
                        color: accent,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
          ),
          const SizedBox(height: 8),
          content,
        ],
      ),
    );
  }
}
