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
              style: TextStyle(color: cmd.muted, fontSize: 13, height: 1.3),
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
            child: Text(tr('Cancelar'), style: TextStyle(color: cmd.muted)),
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

/// Result returned when a user confirms a protected power action that supports
/// optional delayed execution.
class PowerActionConfirmationResult {
  final int delaySeconds;

  const PowerActionConfirmationResult({this.delaySeconds = 0});

  bool get isDelayed => delaySeconds > 0;
}

const List<({int seconds, String labelKey})> _powerDelayPresets = [
  (seconds: 0, labelKey: 'Agora'),
  (seconds: 900, labelKey: '15 min'),
  (seconds: 1800, labelKey: '30 min'),
  (seconds: 3600, labelKey: '1 h'),
  (seconds: 7200, labelKey: '2 h'),
];

Future<PowerActionConfirmationResult?> confirmProtectedPowerActionWithDelay({
  required BuildContext context,
  required BiometricGuardService guard,
  required String title,
  required String headerText,
  required String description,
  String? warningText,
  required String confirmLabel,
  required String guardActionTitle,
  bool canExecute = true,
  bool allowDelay = true,
}) async {
  int selectedDelaySeconds = 0;
  bool customSelected = false;
  final customMinutesController = TextEditingController(text: '45');
  String? customError;

  final chosenDelay = await showDialog<int>(
    context: context,
    builder: (ctx) {
      final cmd = CommandTheme.of(ctx);
      final scheme = Theme.of(ctx).colorScheme;
      return StatefulBuilder(
        builder: (ctx, setDialogState) {
          final effectiveConfirmLabel =
              (customSelected || selectedDelaySeconds > 0)
              ? tr('Agendar ação')
              : confirmLabel;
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
            content: SingleChildScrollView(
              child: Column(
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
                      style: TextStyle(
                        color: cmd.warning,
                        fontSize: 12,
                        height: 1.3,
                      ),
                    ),
                  ],
                  if (allowDelay) ...[
                    const SizedBox(height: 14),
                    Text(
                      tr('Quando executar'),
                      style: TextStyle(
                        color: scheme.onSurface,
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final preset in _powerDelayPresets)
                          ChoiceChip(
                            key: ValueKey('power-delay-${preset.seconds}'),
                            label: Text(tr(preset.labelKey)),
                            selected:
                                !customSelected &&
                                selectedDelaySeconds == preset.seconds,
                            onSelected: (_) {
                              setDialogState(() {
                                customSelected = false;
                                customError = null;
                                selectedDelaySeconds = preset.seconds;
                              });
                            },
                          ),
                        ChoiceChip(
                          key: const ValueKey('power-delay-custom'),
                          label: Text(tr('Personalizado')),
                          selected: customSelected,
                          onSelected: (_) {
                            setDialogState(() {
                              customSelected = true;
                              customError = null;
                            });
                          },
                        ),
                      ],
                    ),
                    if (customSelected) ...[
                      const SizedBox(height: 10),
                      TextField(
                        key: const ValueKey('power-delay-custom-input'),
                        controller: customMinutesController,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                          labelText: tr('Atraso em minutos (1 a 1440)'),
                          errorText: customError,
                          isDense: true,
                        ),
                      ),
                    ],
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(null),
                child: Text(tr('Cancelar'), style: TextStyle(color: cmd.muted)),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: scheme.primary,
                  foregroundColor: scheme.onPrimary,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                onPressed: () {
                  if (allowDelay && customSelected) {
                    final minutes = int.tryParse(
                      customMinutesController.text.trim(),
                    );
                    if (minutes == null || minutes < 1 || minutes > 1440) {
                      setDialogState(() {
                        customError = tr(
                          'Informe um valor entre 1 e 1440 minutos.',
                        );
                      });
                      return;
                    }
                    Navigator.of(ctx).pop(minutes * 60);
                    return;
                  }
                  Navigator.of(ctx).pop(selectedDelaySeconds);
                },
                child: Text(
                  effectiveConfirmLabel,
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
            ],
          );
        },
      );
    },
  );

  customMinutesController.dispose();

  if (chosenDelay == null || !canExecute || !context.mounted) return null;

  final authorized = await guard.confirmCriticalAction(
    context,
    actionTitle: guardActionTitle,
  );
  if (!authorized || !context.mounted) return null;
  return PowerActionConfirmationResult(delaySeconds: chosenDelay);
}

Future<PowerActionConfirmationResult?> confirmHostPowerAction({
  required BuildContext context,
  required BiometricGuardService guard,
  required String pcName,
  required String action,
  required String actionName,
  required bool canExecute,
}) {
  final endsSession =
      action == 'shutdown' || action == 'restart' || action == 'logoff';
  final isHibernate = action == 'hibernate';
  final description = endsSession
      ? (action == 'logoff'
            ? tr(
                'A sessão atual do Windows será encerrada. Aplicativos abertos serão fechados e o trabalho não salvo pode ser perdido.',
              )
            : tr(
                'A sessão será encerrada. A conexão com este PC cai e o trabalho não salvo pode ser perdido.',
              ))
      : isHibernate
      ? tr(
          'O PC salvará a sessão atual em disco e será desligado. A conexão será interrompida até que o computador seja religado.',
        )
      : tr(
          'Atenção: Ao bloquear ou suspender o PC, a captura de tela ficará indisponível até o desbloqueio local.',
        );
  final confirmLabel = switch (action) {
    'restart' => tr('Reiniciar agora'),
    'shutdown' => tr('Desligar agora'),
    'logoff' => tr('Sair agora'),
    'hibernate' => tr('Hibernar agora'),
    _ => tr('Confirmar Agora'),
  };
  return confirmProtectedPowerActionWithDelay(
    context: context,
    guard: guard,
    title: (endsSession || isHibernate)
        ? actionName
        : tr('Confirmar Controle de Sessão'),
    headerText: tr(
      'PC-alvo: {pcName}\nDeseja realmente executar "{actionName}"?',
      {'pcName': pcName, 'actionName': actionName},
    ),
    description: description,
    confirmLabel: confirmLabel,
    guardActionTitle: actionName,
    canExecute: canExecute,
  );
}

Future<PowerActionConfirmationResult?> confirmDisplayOffAction({
  required BuildContext context,
  required BiometricGuardService guard,
  required String pcName,
  required bool canExecute,
}) => confirmProtectedPowerActionWithDelay(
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
