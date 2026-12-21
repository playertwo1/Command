import 'package:command/core/core.dart';
import 'package:command/src/services/biometric_guard_service.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

Color _onDialogBg(Color color, Color dialogBg) => ensureMinContrast(
      color,
      dialogBg,
      minRatio: kWcagMinNormalTextContrast,
    );

InputDecoration _pinInputDecoration(
  CommandColors colors,
  Color accentOnSurface, {
  String? labelText,
  String? hintText,
  String? counterText,
  String? errorText,
}) {
  return InputDecoration(
    labelText: labelText,
    labelStyle: labelText != null
        ? TextStyle(color: colors.muted, fontSize: 13)
        : null,
    hintText: hintText,
    hintStyle: hintText != null
        ? TextStyle(color: colors.muted.withValues(alpha: 0.7))
        : null,
    filled: true,
    fillColor: colors.elevated,
    counterText: counterText,
    errorText: errorText,
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(color: colors.border),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(
        color: accentOnSurface,
        width: 2,
      ),
    ),
  );
}

ButtonStyle _pinPrimaryButtonStyle(Color backgroundColor) {
  return ElevatedButton.styleFrom(
    backgroundColor: backgroundColor,
    foregroundColor: bestForegroundColor(backgroundColor),
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(8),
    ),
  );
}

Widget _pinCancelButton(
  CommandColors colors, {
  required VoidCallback? onPressed,
}) {
  return TextButton(
    onPressed: onPressed,
    child: Text(
      tr('Cancelar'),
      style: TextStyle(color: colors.muted),
    ),
  );
}

class _PinGuardDialogShell extends StatelessWidget {
  final IconData icon;
  final double iconSize;
  final Color accentColor;
  final String title;
  final double titleFontSize;
  final List<Widget> contentChildren;
  final List<Widget> actions;

  const _PinGuardDialogShell({
    required this.icon,
    required this.iconSize,
    required this.accentColor,
    required this.title,
    required this.titleFontSize,
    required this.contentChildren,
    required this.actions,
  });

  @override
  Widget build(BuildContext context) {
    final colors = CommandColors.of(context);
    return AlertDialog(
      backgroundColor: colors.shell,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: colors.border, width: 1.5),
      ),
      title: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: accentColor.withValues(alpha: 0.15),
              shape: BoxShape.circle,
            ),
            child: Icon(
              icon,
              color: accentColor,
              size: iconSize,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                color: colors.foreground,
                fontWeight: FontWeight.bold,
                fontSize: titleFontSize,
              ),
            ),
          ),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: contentChildren,
        ),
      ),
      actions: actions,
    );
  }
}

class PinVerifyDialog extends StatefulWidget {
  final String actionTitle;
  final bool Function(String candidate) onVerify;
  final Future<bool> Function(BuildContext context)? onForgotPin;

  const PinVerifyDialog({
    super.key,
    required this.actionTitle,
    required this.onVerify,
    this.onForgotPin,
  });

  @override
  State<PinVerifyDialog> createState() => _PinVerifyDialogState();
}

class _PinVerifyDialogState extends State<PinVerifyDialog> {
  final TextEditingController _controller = TextEditingController();
  String? _errorMessage;

  @override
  void dispose() {
    _controller.clear();
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final candidate = _controller.text;
    if (widget.onVerify(candidate)) {
      _controller.clear();
      Navigator.of(context).pop(true);
    } else {
      setState(() {
        _errorMessage = tr('PIN incorreto. Tente novamente.');
      });
    }
  }

  Future<void> _handleForgotPin() async {
    final onForgotPin = widget.onForgotPin;
    if (onForgotPin == null) return;
    final wasReset = await onForgotPin(context);
    if (wasReset && mounted) {
      _controller.clear();
      Navigator.of(context).pop(false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = CommandColors.of(context);
    final accentOnSurface = _onDialogBg(
      StatusTheme.of(context).accent,
      colors.shell,
    );
    return _PinGuardDialogShell(
      icon: Icons.shield_outlined,
      iconSize: 24,
      accentColor: accentOnSurface,
      title: tr('Guardião de Segurança'),
      titleFontSize: 18,
      contentChildren: [
        Text(
          tr('Ação protegida: {actionTitle}', {
            'actionTitle': widget.actionTitle,
          }),
          style: TextStyle(
            color: accentOnSurface,
            fontWeight: FontWeight.w600,
            fontSize: 14,
          ),
        ),
        const SizedBox(height: 12),
        Text(
          tr('Digite seu PIN de 4 dígitos para autorizar a operação crítica:'),
          style: TextStyle(color: colors.muted, fontSize: 13),
        ),
        const SizedBox(height: 16),
        LabeledTextField(
          fieldKey: const Key('field_pin_verify'),
          controller: _controller,
          autofocus: true,
          labelText: tr('PIN de 4 dígitos'),
          hintText: tr('Digite 4 números'),
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          maxLength: 4,
          obscureText: true,
          textAlign: TextAlign.center,
          style: TextStyle(
            color: colors.foreground,
            fontSize: 22,
            letterSpacing: 10,
            fontWeight: FontWeight.bold,
          ),
          decoration: _pinInputDecoration(
            colors,
            accentOnSurface,
            counterText: '',
            errorText: _errorMessage,
          ),
          onSubmitted: (_) => _submit(),
        ),
        if (widget.onForgotPin != null) ...[
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              key: const Key('btn_forgot_pin'),
              onPressed: _handleForgotPin,
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text(
                tr('Esqueci meu PIN'),
                style: TextStyle(
                  color: accentOnSurface,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ],
      ],
      actions: [
        _pinCancelButton(
          colors,
          onPressed: () {
            _controller.clear();
            Navigator.of(context).pop(false);
          },
        ),
        ElevatedButton(
          style: _pinPrimaryButtonStyle(accentOnSurface),
          onPressed: _submit,
          child: Text(
            tr('Autorizar'),
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
        ),
      ],
    );
  }
}

class PinSetupDialog extends StatefulWidget {
  final String title;
  final String subtitle;
  final String confirmButtonLabel;
  final String? recoveryCode;
  final Future<void> Function(String pin) onSubmit;

  const PinSetupDialog({
    super.key,
    required this.title,
    required this.subtitle,
    required this.confirmButtonLabel,
    this.recoveryCode,
    required this.onSubmit,
  });

  @override
  State<PinSetupDialog> createState() => _PinSetupDialogState();
}

class _PinSetupDialogState extends State<PinSetupDialog> {
  final TextEditingController _pinController = TextEditingController();
  final TextEditingController _confirmController = TextEditingController();
  String? _errorMessage;
  bool _isSaving = false;
  bool _copiedRecoveryCode = false;

  @override
  void dispose() {
    _pinController.clear();
    _confirmController.clear();
    _pinController.dispose();
    _confirmController.dispose();
    super.dispose();
  }

  Future<void> _copyRecoveryCode() async {
    final code = widget.recoveryCode;
    if (code == null) return;
    await Clipboard.setData(ClipboardData(text: code));
    if (mounted) {
      setState(() {
        _copiedRecoveryCode = true;
      });
    }
  }

  Future<void> _submit() async {
    if (_isSaving) return;

    final pin = _pinController.text;
    final confirm = _confirmController.text;

    if (!BiometricGuardService.isValidPinFormat(pin)) {
      setState(() {
        _errorMessage = tr('Digite um PIN numérico de 4 dígitos.');
      });
      return;
    }

    if (pin != confirm) {
      setState(() {
        _errorMessage = tr('Os PINs não coincidem.');
      });
      return;
    }

    setState(() {
      _isSaving = true;
      _errorMessage = null;
    });

    try {
      await widget.onSubmit(pin);
      _pinController.clear();
      _confirmController.clear();
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _isSaving = false;
          _errorMessage = tr('Não foi possível salvar o PIN. Tente novamente.');
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = CommandColors.of(context);
    final accentOnSurface = _onDialogBg(
      StatusTheme.of(context).accent,
      colors.shell,
    );
    final recoveryCode = widget.recoveryCode;
    return _PinGuardDialogShell(
      icon: Icons.key_outlined,
      iconSize: 22,
      accentColor: accentOnSurface,
      title: widget.title,
      titleFontSize: 17,
      contentChildren: [
        Text(
          widget.subtitle,
          style: TextStyle(color: colors.muted, fontSize: 13),
        ),
        const SizedBox(height: 16),
        TextField(
          key: const Key('field_pin_new'),
          controller: _pinController,
          autofocus: true,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          maxLength: 4,
          obscureText: true,
          textAlign: TextAlign.center,
          style: TextStyle(
            color: colors.foreground,
            fontSize: 20,
            letterSpacing: 10,
            fontWeight: FontWeight.bold,
          ),
          decoration: _pinInputDecoration(
            colors,
            accentOnSurface,
            labelText: tr('Novo PIN (4 dígitos)'),
            counterText: '',
          ),
          textInputAction: TextInputAction.next,
        ),
        const SizedBox(height: 12),
        TextField(
          key: const Key('field_pin_confirm'),
          controller: _confirmController,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          maxLength: 4,
          obscureText: true,
          textAlign: TextAlign.center,
          style: TextStyle(
            color: colors.foreground,
            fontSize: 20,
            letterSpacing: 10,
            fontWeight: FontWeight.bold,
          ),
          decoration: _pinInputDecoration(
            colors,
            accentOnSurface,
            labelText: tr('Confirmar PIN'),
            counterText: '',
            errorText: _errorMessage,
          ),
          onSubmitted: (_) => _submit(),
        ),
        if (recoveryCode != null) ...[
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: colors.elevated,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: accentOnSurface.withValues(alpha: 0.4),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.vpn_key_outlined,
                      color: accentOnSurface,
                      size: 16,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        tr('Código de recuperação (uso único)'),
                        style: TextStyle(
                          color: colors.foreground,
                          fontWeight: FontWeight.w600,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: SelectableText(
                        recoveryCode,
                        key: const Key('recovery_code_display'),
                        style: TextStyle(
                          color: accentOnSurface,
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 2,
                          fontFamily: 'monospace',
                        ),
                      ),
                    ),
                    TextButton.icon(
                      key: const Key('btn_copy_recovery_code'),
                      onPressed: _copyRecoveryCode,
                      icon: Icon(
                        _copiedRecoveryCode ? Icons.check : Icons.copy_outlined,
                        size: 16,
                        color: accentOnSurface,
                      ),
                      label: Text(
                        _copiedRecoveryCode ? tr('Copiado.') : tr('Copiar'),
                        style: TextStyle(
                          color: accentOnSurface,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  tr(
                    'Guarde este código em local seguro. Ele não será exibido novamente após salvar.',
                  ),
                  style: TextStyle(
                    color: colors.muted,
                    fontSize: 12,
                    height: 1.3,
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
      actions: [
        _pinCancelButton(
          colors,
          onPressed: _isSaving
              ? null
              : () {
                  _pinController.clear();
                  _confirmController.clear();
                  Navigator.of(context).pop(false);
                },
        ),
        ElevatedButton(
          key: const Key('btn_pin_setup_confirm'),
          style: _pinPrimaryButtonStyle(accentOnSurface),
          onPressed: _isSaving ? null : _submit,
          child: Text(
            widget.confirmButtonLabel,
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
        ),
      ],
    );
  }
}

class PinRecoveryDialog extends StatefulWidget {
  final bool hasRecoveryCode;
  final Future<bool> Function(String candidate) onSubmitRecoveryCode;
  final Future<void> Function() onResetGuard;

  const PinRecoveryDialog({
    super.key,
    required this.hasRecoveryCode,
    required this.onSubmitRecoveryCode,
    required this.onResetGuard,
  });

  @override
  State<PinRecoveryDialog> createState() => _PinRecoveryDialogState();
}

class _PinRecoveryDialogState extends State<PinRecoveryDialog> {
  final TextEditingController _codeController = TextEditingController();
  String? _errorMessage;
  bool _isWorking = false;
  int _fallbackResetStep = 0;

  @override
  void dispose() {
    _codeController.clear();
    _codeController.dispose();
    super.dispose();
  }

  Future<void> _submitCode() async {
    if (_isWorking) return;
    setState(() {
      _isWorking = true;
      _errorMessage = null;
    });

    final ok = await widget.onSubmitRecoveryCode(_codeController.text);
    if (!mounted) return;
    if (ok) {
      _codeController.clear();
      Navigator.of(context).pop(true);
    } else {
      setState(() {
        _isWorking = false;
        _errorMessage = tr('Código de recuperação inválido. Tente novamente.');
      });
    }
  }

  Future<void> _confirmFallbackReset() async {
    if (_isWorking) return;
    setState(() {
      _isWorking = true;
      _errorMessage = null;
    });

    await widget.onResetGuard();
    if (mounted) {
      _codeController.clear();
      Navigator.of(context).pop(true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = CommandColors.of(context);
    final status = StatusTheme.of(context);
    final accentOnSurface = _onDialogBg(status.accent, colors.shell);
    final errorOnSurface = _onDialogBg(status.error, colors.shell);
    final warningOnSurface = _onDialogBg(status.warning, colors.shell);
    return _PinGuardDialogShell(
      icon: Icons.lock_reset_outlined,
      iconSize: 22,
      accentColor: accentOnSurface,
      title: tr('Recuperar Guardião de PIN'),
      titleFontSize: 17,
      contentChildren: [
        if (_fallbackResetStep == 0) ...[
          if (widget.hasRecoveryCode) ...[
            Text(
              tr(
                'Digite o código de recuperação salvo ao criar seu PIN para redefinir a proteção:',
              ),
              style: TextStyle(color: colors.muted, fontSize: 13),
            ),
            const SizedBox(height: 12),
            LabeledTextField(
              fieldKey: const Key('field_recovery_code'),
              controller: _codeController,
              labelText: tr('Código de recuperação'),
              hintText: 'XXXX-XXXX',
              textCapitalization: TextCapitalization.characters,
              style: TextStyle(
                color: colors.foreground,
                fontSize: 16,
                letterSpacing: 2,
                fontFamily: 'monospace',
                fontWeight: FontWeight.bold,
              ),
              decoration: _pinInputDecoration(
                colors,
                accentOnSurface,
                hintText: 'XXXX-XXXX',
                errorText: _errorMessage,
              ),
              onSubmitted: (_) => _submitCode(),
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                key: const Key('btn_recovery_code_submit'),
                style: _pinPrimaryButtonStyle(accentOnSurface),
                onPressed: _isWorking ? null : _submitCode,
                child: Text(
                  tr('Redefinir com código'),
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
            ),
            Divider(height: 24, color: colors.border),
          ],
          Text(
            tr(
              'Perdeu o código de recuperação? Você pode redefinir o Guardião de PIN localmente.',
            ),
            style: TextStyle(color: colors.muted, fontSize: 12),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            key: const Key('btn_reset_guard_step1'),
            style: OutlinedButton.styleFrom(
              foregroundColor: errorOnSurface,
              side: BorderSide(color: errorOnSurface),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            onPressed: _isWorking
                ? null
                : () => setState(() => _fallbackResetStep = 1),
            icon: const Icon(Icons.warning_amber_rounded, size: 18),
            label: Text(tr('Redefinir Guardião de PIN')),
          ),
        ] else if (_fallbackResetStep == 1) ...[
          Text(
            tr('Etapa 1 de 2: Aviso de segurança'),
            style: TextStyle(
              color: warningOnSurface,
              fontWeight: FontWeight.bold,
              fontSize: 14,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            tr(
              'Redefinir o Guardião de PIN apagará o PIN salvo e o código de recuperação deste aparelho e desativará a exigência de PIN em ações críticas.',
            ),
            style: TextStyle(
              color: colors.muted,
              fontSize: 13,
              height: 1.35,
            ),
          ),
        ] else ...[
          Text(
            tr('Etapa 2 de 2: Confirmação final'),
            style: TextStyle(
              color: errorOnSurface,
              fontWeight: FontWeight.bold,
              fontSize: 14,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            tr(
              'Confirme que deseja apagar as chaves do PIN e desativar o Guardião de Segurança agora. Você poderá configurar um novo PIN depois.',
            ),
            style: TextStyle(
              color: colors.muted,
              fontSize: 13,
              height: 1.35,
            ),
          ),
        ],
      ],
      actions: [
        _pinCancelButton(
          colors,
          onPressed: _isWorking
              ? null
              : () {
                  _codeController.clear();
                  Navigator.of(context).pop(false);
                },
        ),
        if (_fallbackResetStep == 1)
          ElevatedButton(
            key: const Key('btn_reset_guard_step2'),
            style: _pinPrimaryButtonStyle(warningOnSurface),
            onPressed: _isWorking
                ? null
                : () => setState(() => _fallbackResetStep = 2),
            child: Text(
              tr('Continuar'),
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
        if (_fallbackResetStep == 2)
          ElevatedButton(
            key: const Key('btn_reset_guard_confirm'),
            style: _pinPrimaryButtonStyle(errorOnSurface),
            onPressed: _isWorking ? null : _confirmFallbackReset,
            child: Text(
              tr('Confirmar redefinição'),
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
      ],
    );
  }
}
