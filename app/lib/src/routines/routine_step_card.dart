import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';

import 'routine_builder_catalogs.dart';
import 'routine_target_selector.dart';

/// Stateless editor card for a single step inside [RoutineBuilderPage].
class RoutineStepCard extends StatelessWidget {
  final RoutineStepData step;
  final int index;
  final int stepCount;
  final bool isSaving;
  final List<AllowedApp> availableApps;
  final bool isLoadingApps;
  final String? appsLoadError;
  final TextEditingController? shortcutController;
  final VoidCallback onMoveUp;
  final VoidCallback onMoveDown;
  final VoidCallback onRemove;
  final ValueChanged<String> onActionTypeChanged;
  final ValueChanged<String> onTargetChanged;
  final ValueChanged<String> onShortcutPresetSelected;
  final ValueChanged<int> onDelayChanged;
  final ValueChanged<bool> onContinueOnErrorChanged;
  final VoidCallback onRetryLoadApps;

  const RoutineStepCard({
    super.key,
    required this.step,
    required this.index,
    required this.stepCount,
    required this.isSaving,
    required this.availableApps,
    required this.isLoadingApps,
    required this.appsLoadError,
    required this.shortcutController,
    required this.onMoveUp,
    required this.onMoveDown,
    required this.onRemove,
    required this.onActionTypeChanged,
    required this.onTargetChanged,
    required this.onShortcutPresetSelected,
    required this.onDelayChanged,
    required this.onContinueOnErrorChanged,
    required this.onRetryLoadApps,
  });

  @override
  Widget build(BuildContext context) {
    final colors = CommandColors.of(context);
    final accent = ensureMinContrast(
      StatusTheme.of(context).accent,
      colors.elevated,
      minRatio: kWcagMinNormalTextContrast,
    );
    final onAccent = bestForegroundColor(accent);
    final canMoveUp = !isSaving && index > 0;
    final canMoveDown = !isSaving && index < stepCount - 1;
    final canDrag = !isSaving && stepCount > 1;
    final dragTooltip = tr('Arrastar para reordenar passo {n}', {
      'n': index + 1,
    });
    final resolvedActionType =
        kRoutineAllowedActionTypes.contains(step.actionType)
        ? step.actionType
        : kRoutineAllowedActionTypes.first;

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: colors.elevated,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: accent.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 12,
                backgroundColor: accent,
                child: Text(
                  '${index + 1}',
                  style: TextStyle(
                    color: onAccent,
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  tr('Passo {n}', {'n': index + 1}),
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: colors.foreground,
                    fontWeight: FontWeight.bold,
                    fontSize: 14,
                  ),
                ),
              ),
              AccessibleIconButton(
                icon: Icon(
                  Icons.arrow_upward,
                  color: canMoveUp
                      ? colors.muted
                      : colors.muted.withValues(alpha: 0.35),
                  size: 20,
                ),
                tooltip: tr('Mover passo {n} para cima', {'n': index + 1}),
                visualDensity: VisualDensity.compact,
                onPressed: canMoveUp ? onMoveUp : null,
              ),
              AccessibleIconButton(
                icon: Icon(
                  Icons.arrow_downward,
                  color: canMoveDown
                      ? colors.muted
                      : colors.muted.withValues(alpha: 0.35),
                  size: 20,
                ),
                tooltip: tr('Mover passo {n} para baixo', {'n': index + 1}),
                visualDensity: VisualDensity.compact,
                onPressed: canMoveDown ? onMoveDown : null,
              ),
              ReorderableDragStartListener(
                index: index,
                enabled: canDrag,
                child: Tooltip(
                  message: dragTooltip,
                  child: Semantics(
                    label: dragTooltip,
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: Icon(
                        Icons.drag_handle,
                        color: canDrag
                            ? colors.muted
                            : colors.muted.withValues(alpha: 0.35),
                        size: 20,
                      ),
                    ),
                  ),
                ),
              ),
              AccessibleIconButton(
                icon: Icon(
                  Icons.delete_outline,
                  color: isSaving
                      ? colors.muted.withValues(alpha: 0.35)
                      : colors.danger,
                  size: 20,
                ),
                tooltip: tr('Remover passo {n}', {'n': index + 1}),
                visualDensity: VisualDensity.compact,
                onPressed: isSaving ? null : onRemove,
              ),
            ],
          ),
          const SizedBox(height: 10),

          // Dropdown ActionType
          DropdownButtonFormField<String>(
            key: ValueKey('step_action_${step.stepId}_$resolvedActionType'),
            initialValue: resolvedActionType,
            dropdownColor: colors.surface,
            style: TextStyle(color: colors.foreground, fontSize: 13),
            decoration: InputDecoration(
              labelText: tr('Tipo de Ação'),
              labelStyle: TextStyle(color: colors.muted),
              filled: true,
              fillColor: colors.surface,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 8,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            items: kRoutineAllowedActionTypes.map((type) {
              return DropdownMenuItem<String>(
                value: type,
                child: Text(tr(kRoutineActionTypeLabels[type] ?? type)),
              );
            }).toList(),
            onChanged: isSaving
                ? null
                : (val) {
                    if (val != null) {
                      onActionTypeChanged(val);
                    }
                  },
          ),
          const SizedBox(height: 10),

          // Seletor de Target dinâmico dependendo do ActionType
          RoutineTargetSelector(
            step: step,
            isSaving: isSaving,
            availableApps: availableApps,
            isLoadingApps: isLoadingApps,
            appsLoadError: appsLoadError,
            shortcutController: shortcutController,
            onTargetChanged: onTargetChanged,
            onShortcutPresetSelected: onShortcutPresetSelected,
            onRetryLoadApps: onRetryLoadApps,
          ),
          const SizedBox(height: 10),

          // Slider / Input de Delay (ms)
          Row(
            children: [
              Icon(Icons.timer_outlined, color: accent, size: 18),
              const SizedBox(width: 8),
              Text(
                tr('Delay após ação: {delayMs} ms', {'delayMs': step.delayMs}),
                style: TextStyle(color: colors.muted, fontSize: 12),
              ),
            ],
          ),
          LabeledSlider(
            label: tr('Delay após ação do passo {n}', {'n': index + 1}),
            value: step.delayMs.toDouble().clamp(0.0, 5000.0),
            min: 0,
            max: 5000,
            divisions: 10,
            valueLabel: '${step.delayMs} ms',
            semanticFormatterCallback: (val) => '${val.round()} ms',
            activeColor: accent,
            onChanged: (val) => onDelayChanged(val.toInt()),
          ),

          // Switch Continuar se falhar
          LabeledSwitchRow(
            label: tr('Continuar se falhar'),
            labelStyle: TextStyle(color: colors.foreground, fontSize: 13),
            activeThumbColor: accent,
            value: step.continueOnError,
            onChanged: onContinueOnErrorChanged,
          ),
        ],
      ),
    );
  }
}
