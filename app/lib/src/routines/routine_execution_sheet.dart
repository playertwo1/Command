import 'package:command/core/core.dart';
import 'package:command/src/security/pin_guard_prompts.dart';
import 'package:command/src/services/biometric_guard_service.dart';
import 'package:material_ui/material_ui.dart';

/// Rótulo amigável para cada `actionType` de passo de rotina.
String formatRoutineActionLabel(RoutineStepData step) {
  switch (step.actionType) {
    case 'app.launch':
      return tr('Iniciar aplicativo: {target}', {'target': step.targetId});
    case 'app.kill':
      return tr('Encerrar aplicativo: {target}', {'target': step.targetId});
    case 'screenshot.capture':
      return tr('Capturar tela ({target})', {'target': step.targetId});
    case 'system.shortcut':
      return tr('Atalho de teclado: {target}', {'target': step.targetId});
    case 'media.control':
      return tr('Controle de mídia: {target}', {'target': step.targetId});
    case 'power.action':
      return tr('Energia do PC: {target}', {'target': step.targetId});
    case 'delay':
      return tr('Aguardar {ms} ms', {'ms': step.delayMs});
    default:
      return '${step.actionType}: ${step.targetId}';
  }
}

/// Ícone representativo para um passo de rotina.
IconData iconForRoutineStep(String actionType) {
  switch (actionType) {
    case 'app.launch':
      return Icons.launch_rounded;
    case 'app.kill':
      return Icons.close_rounded;
    case 'screenshot.capture':
      return Icons.screenshot_monitor_outlined;
    case 'system.shortcut':
      return Icons.keyboard_outlined;
    case 'media.control':
      return Icons.music_note_outlined;
    case 'power.action':
      return Icons.power_settings_new_rounded;
    case 'delay':
      return Icons.timer_outlined;
    default:
      return Icons.play_arrow_rounded;
  }
}

/// Executa uma rotina respeitando confirmação explícita e verificação do PIN de 4 dígitos.
///
/// Retorna o [RoutineExecutionResult] se a rotina foi executada, ou `null` se
/// o usuário cancelou a confirmação ou falhou/cancelou o PIN.
Future<RoutineExecutionResult?> confirmAndExecuteRoutine({
  required BuildContext context,
  required CommandClient client,
  required RoutineDefinitionData routine,
  required BiometricGuardService guardService,
  String? targetPcId,
  String? targetPcName,
  VoidCallback? onBeforeExecute,
}) async {
  if (routine.requiresConfirmation) {
    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => RoutineConfirmationSheet(
        routine: routine,
        targetPcName: targetPcName,
        pinGuardEnabled: guardService.isGuardEnabled,
      ),
    );
    if (confirmed != true || !context.mounted) {
      return null;
    }
  }

  if (guardService.isGuardEnabled) {
    final authorized = await guardService.confirmCriticalAction(
      context,
      actionTitle: tr('Executar rotina: {name}', {'name': routine.name}),
    );
    if (!authorized || !context.mounted) {
      return null;
    }
  }

  onBeforeExecute?.call();
  return client.executeRoutine(
    routine.id,
    confirmed: true,
    deviceId: targetPcId,
  );
}

/// Folha de confirmação exibida antes de executar uma rotina do PC.
class RoutineConfirmationSheet extends StatelessWidget {
  const RoutineConfirmationSheet({
    super.key,
    required this.routine,
    required this.pinGuardEnabled,
    this.targetPcName,
  });

  final RoutineDefinitionData routine;
  final bool pinGuardEnabled;
  final String? targetPcName;

  static const Color _surfaceBg = Color(0xFF161424);
  static const Color _stepBg = Color(0xFF1E1B2E);
  static const Color _borderColor = Color(0xFF2E2A4A);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = ensureMinContrast(
      StatusTheme.of(context).accent,
      _surfaceBg,
      minRatio: kWcagMinNormalTextContrast,
    );
    final onAccent = bestForegroundColor(accent);
    final stepCountLabel = routine.steps.length == 1
        ? tr('1 passo')
        : tr('{count} passos', {'count': routine.steps.length});

    return SafeArea(
      child: Container(
        decoration: const BoxDecoration(
          color: _surfaceBg,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          border: Border(
            top: BorderSide(color: _borderColor, width: 1.5),
            left: BorderSide(color: _borderColor, width: 1.5),
            right: BorderSide(color: _borderColor, width: 1.5),
          ),
        ),
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.16),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.auto_awesome,
                      color: accent,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          tr('Confirmar execução'),
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: accent,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          routine.name,
                          style: theme.textTheme.titleMedium?.copyWith(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (routine.description.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(
                  routine.description,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: Colors.white70,
                  ),
                ),
              ],
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  _MetaChip(
                    icon: Icons.format_list_numbered_rounded,
                    label: stepCountLabel,
                  ),
                  if (targetPcName != null && targetPcName!.isNotEmpty)
                    _MetaChip(
                      icon: Icons.computer_rounded,
                      label: targetPcName!,
                    ),
                  if (routine.isPreset)
                    _MetaChip(
                      icon: Icons.verified_outlined,
                      label: tr('Preset'),
                    ),
                ],
              ),
              if (routine.steps.isNotEmpty) ...[
                const SizedBox(height: 14),
                Container(
                  decoration: BoxDecoration(
                    color: _stepBg,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: _borderColor),
                  ),
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (var i = 0; i < routine.steps.length; i++) ...[
                        if (i > 0)
                          const Divider(
                            height: 16,
                            color: _borderColor,
                          ),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              iconForRoutineStep(routine.steps[i].actionType),
                              size: 16,
                              color: accent,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '${i + 1}. ${formatRoutineActionLabel(routine.steps[i])}',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                  if (routine.steps[i].delayMs > 0 &&
                                      routine.steps[i].actionType != 'delay')
                                    Text(
                                      tr('Espera após passo: {ms} ms', {
                                        'ms': routine.steps[i].delayMs,
                                      }),
                                      style: const TextStyle(
                                        color: Colors.white54,
                                        fontSize: 11,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ],
              if (pinGuardEnabled) ...[
                const SizedBox(height: 12),
                Row(
                  children: [
                    Icon(Icons.lock_outline, size: 16, color: accent),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        tr('O PIN de 4 dígitos será solicitado a seguir.'),
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      key: const Key('btn_routine_confirm_cancel'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white70,
                        side: const BorderSide(color: _borderColor),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                      onPressed: () => Navigator.of(context).pop(false),
                      child: Text(tr('Cancelar')),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton.icon(
                      key: const Key('btn_routine_confirm_execute'),
                      style: FilledButton.styleFrom(
                        backgroundColor: accent,
                        foregroundColor: onAccent,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                      onPressed: () => Navigator.of(context).pop(true),
                      icon: Icon(
                        pinGuardEnabled
                            ? Icons.lock_outline
                            : Icons.play_arrow_rounded,
                        size: 18,
                      ),
                      label: Text(
                        tr('Executar'),
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MetaChip extends StatelessWidget {
  const _MetaChip({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final accent = ensureMinContrast(
      StatusTheme.of(context).accent,
      const Color(0xFF1E1B2E),
      minRatio: kWcagMinNonTextContrast,
    );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: const Color(0xFF1E1B2E),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: const Color(0xFF2E2A4A)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: accent),
          const SizedBox(width: 5),
          Text(
            label,
            style: const TextStyle(
              color: Colors.white70,
              fontSize: 11.5,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}
