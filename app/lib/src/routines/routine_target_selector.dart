import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';

import 'routine_builder_catalogs.dart';

/// Action-specific target selector widget rendered inside [RoutineStepCard].
class RoutineTargetSelector extends StatelessWidget {
  final RoutineStepData step;
  final bool isSaving;
  final List<AllowedApp> availableApps;
  final bool isLoadingApps;
  final String? appsLoadError;
  final TextEditingController? shortcutController;
  final ValueChanged<String> onTargetChanged;
  final ValueChanged<String> onShortcutPresetSelected;
  final VoidCallback onRetryLoadApps;

  const RoutineTargetSelector({
    super.key,
    required this.step,
    required this.isSaving,
    required this.availableApps,
    required this.isLoadingApps,
    required this.appsLoadError,
    required this.shortcutController,
    required this.onTargetChanged,
    required this.onShortcutPresetSelected,
    required this.onRetryLoadApps,
  });

  @override
  Widget build(BuildContext context) {
    final colors = CommandColors.of(context);
    if (step.actionType == 'delay') {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: colors.border),
        ),
        child: Text(
          tr('Pausa temporal (ajuste os milissegundos no controle abaixo)'),
          style: TextStyle(color: colors.muted, fontSize: 12),
        ),
      );
    }

    if (step.actionType == 'screenshot.capture') {
      return DropdownButtonFormField<String>(
        key: ValueKey('target_screenshot_${step.stepId}'),
        initialValue: 'primary',
        dropdownColor: colors.surface,
        style: TextStyle(color: colors.foreground, fontSize: 13),
        decoration: InputDecoration(
          labelText: tr('Monitor de Captura'),
          labelStyle: TextStyle(color: colors.muted),
          filled: true,
          fillColor: colors.surface,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 8,
          ),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
        ),
        items: [
          DropdownMenuItem(
            value: 'primary',
            child: Text(tr('Monitor Principal')),
          ),
        ],
        onChanged: (_) {},
      );
    }

    if (step.actionType == 'media.control') {
      final currentTarget =
          kRoutineMediaCommands.any((m) => m['id'] == step.targetId)
          ? step.targetId
          : kRoutineMediaCommands.first['id']!;
      return DropdownButtonFormField<String>(
        key: ValueKey('target_media_${step.stepId}_$currentTarget'),
        initialValue: currentTarget,
        dropdownColor: colors.surface,
        style: TextStyle(color: colors.foreground, fontSize: 13),
        decoration: InputDecoration(
          labelText: tr('Comando de Mídia'),
          labelStyle: TextStyle(color: colors.muted),
          filled: true,
          fillColor: colors.surface,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 8,
          ),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
        ),
        items: kRoutineMediaCommands.map((item) {
          return DropdownMenuItem<String>(
            value: item['id'],
            child: Text(tr(item['label']!)),
          );
        }).toList(),
        onChanged: (val) {
          if (val != null) {
            onTargetChanged(val);
          }
        },
      );
    }

    if (step.actionType == 'power.action') {
      final currentTarget =
          kRoutinePowerCommands.any((p) => p['id'] == step.targetId)
          ? step.targetId
          : kRoutinePowerCommands.first['id']!;
      return DropdownButtonFormField<String>(
        key: ValueKey('target_power_${step.stepId}_$currentTarget'),
        initialValue: currentTarget,
        dropdownColor: colors.surface,
        style: TextStyle(color: colors.foreground, fontSize: 13),
        decoration: InputDecoration(
          labelText: tr('Ação de Energia'),
          labelStyle: TextStyle(color: colors.muted),
          filled: true,
          fillColor: colors.surface,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 8,
          ),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
        ),
        items: kRoutinePowerCommands.map((item) {
          return DropdownMenuItem<String>(
            value: item['id'],
            child: Text(tr(item['label']!)),
          );
        }).toList(),
        onChanged: (val) {
          if (val != null) {
            onTargetChanged(val);
          }
        },
      );
    }

    if (step.actionType == 'system.shortcut') {
      final isCommon = kRoutineCommonShortcuts.contains(step.targetId);
      final currentTarget = isCommon
          ? step.targetId
          : kRoutineCustomShortcutValue;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DropdownButtonFormField<String>(
            key: ValueKey('target_shortcut_${step.stepId}_$currentTarget'),
            initialValue: currentTarget,
            dropdownColor: colors.surface,
            style: TextStyle(color: colors.foreground, fontSize: 13),
            decoration: InputDecoration(
              labelText: tr('Atalhos Predefinidos'),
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
            items: [
              ...kRoutineCommonShortcuts.map((sc) {
                return DropdownMenuItem<String>(value: sc, child: Text(sc));
              }),
              DropdownMenuItem<String>(
                value: kRoutineCustomShortcutValue,
                child: Text(tr('Personalizado')),
              ),
            ],
            onChanged: isSaving
                ? null
                : (val) {
                    if (val == null || val == kRoutineCustomShortcutValue) {
                      return;
                    }
                    onShortcutPresetSelected(val);
                  },
          ),
          const SizedBox(height: 6),
          TextFormField(
            key: ValueKey('target_shortcut_input_${step.stepId}'),
            controller: shortcutController,
            enabled: !isSaving,
            style: TextStyle(color: colors.foreground, fontSize: 13),
            decoration: InputDecoration(
              labelText: tr(
                'Ou digite tecla/atalho personalizado (ex: Ctrl+Shift+Esc)',
              ),
              labelStyle: TextStyle(color: colors.muted, fontSize: 12),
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
            onChanged: (val) => onTargetChanged(val.trim()),
          ),
        ],
      );
    }

    // Caso padrão: app.launch ou app.kill
    final resolved = resolveRoutineAppOptions(availableApps, step.targetId);
    final appOptions = resolved.options;
    final currentApp = resolved.selected;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DropdownButtonFormField<String>(
          key: ValueKey(
            'target_app_${step.stepId}_${step.actionType}_${appOptions.length}_$currentApp',
          ),
          initialValue: currentApp,
          dropdownColor: colors.surface,
          style: TextStyle(color: colors.foreground, fontSize: 13),
          decoration: InputDecoration(
            labelText: step.actionType == 'app.kill'
                ? tr('Aplicativo a Encerrar')
                : tr('Aplicativo a Iniciar'),
            labelStyle: TextStyle(color: colors.muted),
            filled: true,
            fillColor: colors.surface,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 8,
            ),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
          ),
          items: appOptions.map((target) {
            final appMatch = availableApps
                .where((a) => a.id == target)
                .firstOrNull;
            final label = appMatch != null
                ? '${appMatch.name} ($target)'
                : target;
            return DropdownMenuItem<String>(value: target, child: Text(label));
          }).toList(),
          onChanged: isSaving
              ? null
              : (val) {
                  if (val != null) {
                    onTargetChanged(val);
                  }
                },
        ),
        if (isLoadingApps) ...[
          const SizedBox(height: 6),
          Row(
            children: [
              const SizedBox(
                width: 14,
                height: 14,
                child: AccessibleProgressIndicator.decorative(strokeWidth: 2),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  tr('Carregando aplicativos...'),
                  style: TextStyle(color: colors.muted, fontSize: 12),
                ),
              ),
            ],
          ),
        ] else if (appsLoadError != null) ...[
          const SizedBox(height: 6),
          Row(
            children: [
              Icon(
                Icons.warning_amber_rounded,
                color: colors.warning,
                size: 16,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  tr(
                    'Não foi possível carregar os aplicativos do PC. Usando lista padrão.',
                  ),
                  style: TextStyle(color: colors.warning, fontSize: 12),
                ),
              ),
              TextButton(
                onPressed: isSaving ? null : onRetryLoadApps,
                child: Text(tr('Tentar novamente')),
              ),
            ],
          ),
        ],
      ],
    );
  }
}
