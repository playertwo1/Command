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
    this.localContrastOverrides = const {},
    this.updatingInputMonitorId,
    required this.onRetryLoad,
    required this.onBrightnessChanged,
    required this.onBrightnessChangeEnd,
    this.onContrastChanged,
    this.onContrastChangeEnd,
    this.onSelectInputSource,
    required this.onSelectMode,
  });

  final bool isConnected;
  final DisplayControlState? state;
  final bool isLoading;
  final String? fetchError;
  final bool isUpdatingMode;
  final Map<String, int> localBrightnessOverrides;
  final Map<String, int> localContrastOverrides;
  final String? updatingInputMonitorId;
  final VoidCallback onRetryLoad;
  final void Function(String monitorId, int brightness) onBrightnessChanged;
  final void Function(String monitorId, int brightness) onBrightnessChangeEnd;
  final void Function(String monitorId, int contrast)? onContrastChanged;
  final void Function(String monitorId, int contrast)? onContrastChangeEnd;
  final void Function(String monitorId, DisplayInputSourceOption input)?
  onSelectInputSource;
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
      final loadingText = tr('Consultando monitores conectados...');
      content = AccessibleStatusRegion(
        announcement: loadingText,
        assertiveness: Assertiveness.polite,
        child: Text(
          loadingText,
          style: TextStyle(color: cmd.muted, fontSize: 12),
        ),
      );
    } else if (fetchError != null && current == null) {
      content = AccessibleStatusRegion(
        announcement: fetchError!,
        assertiveness: Assertiveness.assertive,
        child: Row(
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
              child: Text(
                tr('Recarregar'),
                style: const TextStyle(fontSize: 12),
              ),
            ),
          ],
        ),
      );
    } else if (current == null) {
      content = const SizedBox.shrink();
    } else if (current.isOldBackend) {
      final oldBackendMessage =
          current.errorMessage ??
          tr(
            'Host desatualizado: atualize o Command no PC para controlar brilho e projeção.',
          );
      content = AccessibleStatusRegion(
        announcement: oldBackendMessage,
        assertiveness: Assertiveness.assertive,
        child: Text(
          oldBackendMessage,
          style: TextStyle(color: cmd.muted, fontSize: 12),
        ),
      );
    } else if (current.state == 'no_interactive_session') {
      final sessionMessage =
          current.errorMessage ??
          tr('Nenhuma sessão interativa ativa disponível no PC.');
      content = AccessibleStatusRegion(
        announcement: sessionMessage,
        assertiveness: Assertiveness.assertive,
        child: Text(
          sessionMessage,
          style: TextStyle(color: cmd.warning, fontSize: 12),
        ),
      );
    } else {
      final readOnlyMessage = tr(
        'Modo somente leitura: este dispositivo não tem permissão para alterar brilho ou projeção.',
      );
      content = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (fetchError != null)
            Padding(
              key: const ValueKey('display-inline-error'),
              padding: const EdgeInsets.only(bottom: 8),
              child: StatusBanner(
                tone: StatusBannerTone.error,
                icon: Icons.error_outline,
                liveRegion: true,
                announcement: fetchError!,
                trailing: TextButton(
                  key: const ValueKey('display-inline-retry-button'),
                  onPressed: isLoading ? null : onRetryLoad,
                  child: Text(
                    tr('Recarregar'),
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
                child: Text(fetchError!, style: const TextStyle(fontSize: 12)),
              ),
            ),
          if (!current.canModify)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: AccessibleStatusRegion(
                announcement: readOnlyMessage,
                assertiveness: Assertiveness.assertive,
                child: Text(
                  readOnlyMessage,
                  style: TextStyle(color: cmd.warning, fontSize: 12),
                ),
              ),
            ),
          AccessibleSectionHeader.section(
            title: tr('Modo de projeção'),
            headingLevel: 4,
            titleStyle: TextStyle(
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
          AccessibleSectionHeader.section(
            title: tr('Brilho dos monitores'),
            headingLevel: 4,
            titleStyle: TextStyle(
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
                    if (!monitor.supportsBrightness &&
                        !monitor.supportsContrast &&
                        !monitor.supportsInputSource)
                      Text(
                        monitor.unsupportedReason ??
                            tr(
                              'Este monitor não suporta controle de brilho pelo PC.',
                            ),
                        style: TextStyle(color: cmd.muted, fontSize: 12),
                      ),
                    if (monitor.supportsContrast) ...[
                      const SizedBox(height: 6),
                      Builder(
                        builder: (_) {
                          final contrastValue =
                              (localContrastOverrides[monitor.monitorId] ??
                                      monitor.contrast ??
                                      50)
                                  .clamp(0, 100);
                          final contrastEnabled =
                              current.canModify &&
                              onContrastChanged != null &&
                              onContrastChangeEnd != null;
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Icon(
                                    Icons.contrast,
                                    size: 14,
                                    color: contrastEnabled ? accent : cmd.muted,
                                  ),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      tr('Contraste'),
                                      style: TextStyle(
                                        color: cmd.muted,
                                        fontSize: 12,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                  ),
                                  Text(
                                    '$contrastValue%',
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
                                  'display-contrast-slider-${monitor.monitorId}',
                                ),
                                label: tr('Contraste de {monitor}', {
                                  'monitor': monitor.friendlyName,
                                }),
                                value: contrastValue.toDouble(),
                                min: 0,
                                max: 100,
                                divisions: 100,
                                valueLabel: '$contrastValue%',
                                semanticFormatterCallback: (v) =>
                                    '${v.round()}%',
                                onChanged: contrastEnabled
                                    ? (v) => onContrastChanged!(
                                        monitor.monitorId,
                                        v.round().clamp(0, 100),
                                      )
                                    : null,
                                onChangeEnd: contrastEnabled
                                    ? (v) => onContrastChangeEnd!(
                                        monitor.monitorId,
                                        v.round().clamp(0, 100),
                                      )
                                    : null,
                              ),
                            ],
                          );
                        },
                      ),
                    ],
                    if (monitor.supportsInputSource &&
                        monitor.availableInputs.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        tr('Entrada de vídeo'),
                        style: TextStyle(
                          color: cmd.muted,
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: monitor.availableInputs.map((input) {
                          final isSelected =
                              monitor.inputSource?.toLowerCase() ==
                              input.name.toLowerCase();
                          final isBusy =
                              updatingInputMonitorId == monitor.monitorId;
                          final chipEnabled =
                              current.canModify &&
                              !isBusy &&
                              onSelectInputSource != null;
                          return ChoiceChip(
                            key: ValueKey(
                              'display-input-${monitor.monitorId}-${input.name}',
                            ),
                            label: Text(
                              input.label,
                              style: TextStyle(
                                fontSize: 12,
                                color: isSelected
                                    ? scheme.onPrimary
                                    : scheme.onSurface,
                              ),
                            ),
                            selected: isSelected,
                            selectedColor: accent,
                            onSelected: chipEnabled
                                ? (_) => onSelectInputSource!(
                                    monitor.monitorId,
                                    input,
                                  )
                                : null,
                          );
                        }).toList(),
                      ),
                    ],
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
            trailing: (activeModeBadge == null && !isConnected)
                ? null
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (activeModeBadge != null)
                        AccessibleBadge(
                          key: const ValueKey('display-active-mode-badge'),
                          label: activeModeBadge,
                          tintColor: accent,
                          usePrimaryToken: true,
                          borderRadius: 999,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                        ),
                      if (isConnected) ...[
                        const SizedBox(width: 4),
                        IconButton(
                          key: const ValueKey('display-refresh-button'),
                          tooltip: tr('Atualizar monitores'),
                          visualDensity: VisualDensity.compact,
                          constraints: const BoxConstraints(
                            minWidth: 36,
                            minHeight: 36,
                          ),
                          padding: EdgeInsets.zero,
                          onPressed: isLoading ? null : onRetryLoad,
                          icon: isLoading
                              ? SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: AccessibleProgressIndicator(
                                    strokeWidth: 2,
                                    semanticsLabel: tr(
                                      'Atualizando monitores...',
                                    ),
                                  ),
                                )
                              : const Icon(Icons.refresh, size: 16),
                        ),
                      ],
                    ],
                  ),
          ),
          const SizedBox(height: 8),
          content,
        ],
      ),
    );
  }
}
