import 'package:command/core/core.dart';
import 'package:command/src/security/pin_guard_prompts.dart';
import 'package:command/src/services/biometric_guard_service.dart';
import 'package:material_ui/material_ui.dart';

/// Shows a confirmation dialog for a protected power/display/lid action and,
/// when confirmed and [canExecute] is true, authorizes it via [guard].
Future<bool> confirmProtectedPowerAction({
  required BuildContext context,
  required BiometricGuardService guard,
  required String title,
  required String headerText,
  required String description,
  String? warningText,
  required String confirmLabel,
  required String guardActionTitle,
  bool canExecute = true,
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) {
      final cmd = CommandTheme.of(ctx);
      final scheme = Theme.of(ctx).colorScheme;
      return AlertDialog(
        backgroundColor: cmd.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: cmd.border),
        ),
        title: Text(
          title,
          style: TextStyle(
            color: scheme.onSurface,
            fontWeight: FontWeight.bold,
          ),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              headerText,
              style: TextStyle(
                color: scheme.primary,
                fontWeight: FontWeight.bold,
                fontSize: 14,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              description,
              style: TextStyle(
                color: cmd.muted,
                fontSize: 13,
                height: 1.3,
              ),
            ),
            if (warningText != null) ...[
              const SizedBox(height: 8),
              Text(
                warningText,
                style: TextStyle(color: cmd.warning, fontSize: 12, height: 1.3),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(
              tr('Cancelar'),
              style: TextStyle(color: cmd.muted),
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: scheme.primary,
              foregroundColor: scheme.onPrimary,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(
              confirmLabel,
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
        ],
      );
    },
  );

  if (confirmed != true || !canExecute || !context.mounted) return false;

  final authorized = await guard.confirmCriticalAction(
    context,
    actionTitle: guardActionTitle,
  );
  return authorized && context.mounted;
}

Future<bool> confirmHostPowerAction({
  required BuildContext context,
  required BiometricGuardService guard,
  required String pcName,
  required String action,
  required String actionName,
  required bool canExecute,
}) {
  final endsSession = action == 'shutdown' || action == 'restart';
  return confirmProtectedPowerAction(
    context: context,
    guard: guard,
    title: endsSession ? actionName : tr('Confirmar Controle de Sessão'),
    headerText: tr(
      'PC-alvo: {pcName}\nDeseja realmente executar "{actionName}"?',
      {'pcName': pcName, 'actionName': actionName},
    ),
    description: endsSession
        ? tr(
            'A sessão será encerrada. A conexão com este PC cai e o trabalho não salvo pode ser perdido.',
          )
        : tr(
            'Atenção: Ao bloquear ou suspender o PC, a captura de tela ficará indisponível até o desbloqueio local.',
          ),
    confirmLabel: endsSession
        ? (action == 'restart' ? tr('Reiniciar agora') : tr('Desligar agora'))
        : tr('Confirmar Agora'),
    guardActionTitle: actionName,
    canExecute: canExecute,
  );
}

Future<bool> confirmDisplayOffAction({
  required BuildContext context,
  required BiometricGuardService guard,
  required String pcName,
  required bool canExecute,
}) => confirmProtectedPowerAction(
  context: context,
  guard: guard,
  title: tr('Desligar tela do PC'),
  headerText: tr('PC-alvo: {pcName}', {'pcName': pcName}),
  description: tr(
    'Apaga as telas conectadas a este PC sem bloquear a sessão, suspender ou desligar. O Command e as tarefas em execução continuam ativos.',
  ),
  warningText: tr(
    'Aviso: mexer no mouse ou teclado pode acender a tela novamente, e nem todos os monitores confirmam o estado físico.',
  ),
  confirmLabel: tr('Desligar tela'),
  guardActionTitle: tr('Desligar tela do PC'),
  canExecute: canExecute,
);

Future<bool> confirmLidPolicyAction({
  required BuildContext context,
  required BiometricGuardService guard,
  required String pcName,
  required bool targetKeepAwake,
  required String prevLabel,
}) {
  final actionTitle = targetKeepAwake
      ? tr('Manter PC ligado com a tampa fechada')
      : tr('Restaurar política da tampa');
  return confirmProtectedPowerAction(
    context: context,
    guard: guard,
    title: actionTitle,
    headerText: tr('PC-alvo: {pcName}', {'pcName': pcName}),
    description: targetKeepAwake
        ? tr(
            'Configura "Não fazer nada" ao fechar a tampa somente na tomada, no plano de energia ativo. A configuração na bateria não será alterada.',
          )
        : tr(
            'Restaura a política anterior na tomada ({prevLabel}) sem alterar a configuração na bateria.',
            {'prevLabel': prevLabel},
          ),
    warningText: targetKeepAwake
        ? tr(
            'Aviso: não guarde o notebook ligado em bolsa ou mochila fechada (risco de superaquecimento).',
          )
        : null,
    confirmLabel: targetKeepAwake
        ? tr('Ativar na tomada')
        : tr('Restaurar agora'),
    guardActionTitle: actionTitle,
  );
}
