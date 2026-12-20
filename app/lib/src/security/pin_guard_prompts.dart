import 'package:command/core/core.dart';
import 'package:command/src/security/pin_guard_dialogs.dart';
import 'package:command/src/services/biometric_guard_service.dart';
import 'package:material_ui/material_ui.dart';

/// Orquestração de diálogos Material para o [BiometricGuardService].
extension BiometricGuardPrompts on BiometricGuardService {
  /// Executa a confirmação explícita da ação crítica e, se a proteção por PIN
  /// estiver ativada, solicita a verificação do PIN na mesma ordem consistente.
  Future<bool> confirmAndAuthorizeCriticalAction(
    BuildContext context, {
    required String actionTitle,
    required Future<bool> Function(BuildContext context) confirmDialog,
  }) async {
    final confirmed = await confirmDialog(context);
    if (!confirmed || !context.mounted) {
      return false;
    }

    return confirmCriticalAction(context, actionTitle: actionTitle);
  }

  /// Solicita autorização via PIN para operações críticas se a proteção estiver ativada.
  Future<bool> confirmCriticalAction(
    BuildContext context, {
    required String actionTitle,
  }) async {
    if (!isGuardEnabled) {
      return true;
    }

    if (!hasPin) {
      return false;
    }

    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PinVerifyDialog(
        actionTitle: actionTitle,
        onVerify: verifyPin,
        onForgotPin: (dialogContext) =>
            promptRecoverOrResetGuard(dialogContext),
      ),
    );

    return result ?? false;
  }

  /// Solicita criação e confirmação de um novo PIN de 4 dígitos, gera um código
  /// de recuperação de uso único e ativa a proteção.
  Future<bool> promptSetupPinAndEnable(BuildContext context) async {
    final recoveryCode = BiometricGuardService.generateRecoveryCode();
    final created = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PinSetupDialog(
        title: tr('Configurar PIN de Segurança'),
        subtitle: tr(
          'Crie um PIN de 4 dígitos para proteger comandos de sessão, backups e rotinas:',
        ),
        confirmButtonLabel: tr('Salvar e Ativar'),
        recoveryCode: recoveryCode,
        onSubmit: (pin) async {
          await setPin(pin);
          await setRecoveryCode(recoveryCode);
          await setGuardEnabled(true);
        },
      ),
    );

    return created ?? false;
  }

  /// Solicita o PIN atual para desativar a proteção.
  Future<bool> promptDisableGuard(BuildContext context) async {
    if (!isGuardEnabled) {
      return true;
    }

    final authorized = await confirmCriticalAction(
      context,
      actionTitle: tr('Desativar proteção por PIN'),
    );
    if (!authorized) {
      return false;
    }

    await setGuardEnabled(false);
    return true;
  }

  /// Verifica o PIN atual e permite definir um novo PIN de 4 dígitos.
  Future<bool> promptChangePin(BuildContext context) async {
    if (!hasPin) {
      return promptSetupPinAndEnable(context);
    }

    final authorized = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PinVerifyDialog(
        actionTitle: tr('Alterar PIN'),
        onVerify: verifyPin,
        onForgotPin: (dialogContext) =>
            promptRecoverOrResetGuard(dialogContext),
      ),
    );
    if (authorized != true || !context.mounted) {
      return false;
    }

    final updated = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PinSetupDialog(
        title: tr('Alterar PIN'),
        subtitle: tr('Digite e confirme o novo PIN de 4 dígitos:'),
        confirmButtonLabel: tr('Salvar PIN'),
        onSubmit: setPin,
      ),
    );

    return updated ?? false;
  }

  /// Abre o fluxo local de recuperação por código de uso único ou redefinição
  /// em duas etapas do Guardião de PIN.
  Future<bool> promptRecoverOrResetGuard(BuildContext context) async {
    final reset = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PinRecoveryDialog(
        hasRecoveryCode: hasRecoveryCode,
        onSubmitRecoveryCode: resetPinWithRecoveryCode,
        onResetGuard: resetGuard,
      ),
    );

    return reset ?? false;
  }
}
