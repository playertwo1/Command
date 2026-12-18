import 'dart:convert';
import 'dart:math';

import 'package:command/core/core.dart';
import 'package:crypto/crypto.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Serviço Guardião de PIN para Ações Críticas (Onda P0).
///
/// Persiste o estado de ativação em [SharedPreferences] e o hash SHA-256
/// com salt aleatório do PIN e do código de recuperação em [FlutterSecureStorage].
/// Nunca armazena o PIN nem o código de recuperação em texto puro após a criação.
class BiometricGuardService extends ChangeNotifier {
  static final BiometricGuardService instance = BiometricGuardService();

  static const String enabledPrefKey = 'biometric_guard_enabled';
  static const String pinHashStorageKey = 'biometric_guard_pin_hash';
  static const String pinSaltStorageKey = 'biometric_guard_pin_salt';
  static const String recoveryCodeHashStorageKey =
      'biometric_guard_recovery_hash';
  static const String recoveryCodeSaltStorageKey =
      'biometric_guard_recovery_salt';

  static const String _recoveryAlphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';

  final FlutterSecureStorage _secureStorage;
  final Future<SharedPreferences> Function() _prefsProvider;

  BiometricGuardService({
    FlutterSecureStorage? secureStorage,
    Future<SharedPreferences> Function()? prefsProvider,
  })  : _secureStorage = secureStorage ?? const FlutterSecureStorage(),
        _prefsProvider = prefsProvider ?? SharedPreferences.getInstance;

  bool _isGuardEnabled = false;
  String? _pinHash;
  String? _pinSalt;
  String? _recoveryCodeHash;
  String? _recoveryCodeSalt;
  bool _isLoaded = false;

  bool get isGuardEnabled => _isGuardEnabled;

  bool get hasPin =>
      _pinHash != null &&
      _pinHash!.isNotEmpty &&
      _pinSalt != null &&
      _pinSalt!.isNotEmpty;

  bool get hasRecoveryCode =>
      _recoveryCodeHash != null &&
      _recoveryCodeHash!.isNotEmpty &&
      _recoveryCodeSalt != null &&
      _recoveryCodeSalt!.isNotEmpty;

  bool get isLoaded => _isLoaded;

  static bool isValidPinFormat(String pin) => RegExp(r'^\d{4}$').hasMatch(pin);

  /// Gera um código de recuperação de uso único no formato `XXXX-XXXX`.
  static String generateRecoveryCode() {
    final random = Random.secure();
    String chunk() => List<String>.generate(
          4,
          (_) => _recoveryAlphabet[random.nextInt(_recoveryAlphabet.length)],
        ).join();
    return '${chunk()}-${chunk()}';
  }

  static String _normalizeRecoveryCode(String code) =>
      code.trim().toUpperCase().replaceAll(RegExp(r'[\s-]'), '');

  /// Carrega o estado persistido do guardião, o hash do PIN e o código de recuperação.
  Future<void> load() async {
    bool enabled = false;
    try {
      final prefs = await _prefsProvider();
      enabled = prefs.getBool(enabledPrefKey) ?? false;
    } catch (_) {
      enabled = false;
    }

    String? hash;
    String? salt;
    String? recoveryHash;
    String? recoverySalt;
    try {
      hash = await _secureStorage.read(key: pinHashStorageKey);
      salt = await _secureStorage.read(key: pinSaltStorageKey);
      recoveryHash = await _secureStorage.read(key: recoveryCodeHashStorageKey);
      recoverySalt = await _secureStorage.read(key: recoveryCodeSaltStorageKey);
    } catch (_) {
      // Keystore pode falhar após atualização ou restore; não deve travar o startup.
      hash = null;
      salt = null;
      recoveryHash = null;
      recoverySalt = null;
    }

    _pinHash = hash;
    _pinSalt = salt;
    _recoveryCodeHash = recoveryHash;
    _recoveryCodeSalt = recoverySalt;
    // Só mantém a proteção ativa se houver hash e salt válidos salvos.
    _isGuardEnabled = enabled && hasPin;
    _isLoaded = true;
    notifyListeners();
  }

  /// Salva um novo PIN de 4 dígitos como hash SHA-256 com salt aleatório.
  Future<void> setPin(String newPin) async {
    if (!isValidPinFormat(newPin)) {
      throw ArgumentError(
        tr('O PIN deve conter exatamente 4 dígitos numéricos.'),
      );
    }

    final salt = _generateSalt();
    final hash = _hashSecret(newPin, salt);

    await _secureStorage.write(key: pinSaltStorageKey, value: salt);
    await _secureStorage.write(key: pinHashStorageKey, value: hash);

    _pinSalt = salt;
    _pinHash = hash;
    notifyListeners();
  }

  /// Armazena apenas o hash SHA-256 com salt do código de recuperação de uso único.
  Future<void> setRecoveryCode(String recoveryCode) async {
    final normalized = _normalizeRecoveryCode(recoveryCode);
    if (normalized.length < 6) {
      throw ArgumentError('Código de recuperação inválido.');
    }

    final salt = _generateSalt();
    final hash = _hashSecret(normalized, salt);

    await _secureStorage.write(key: recoveryCodeSaltStorageKey, value: salt);
    await _secureStorage.write(key: recoveryCodeHashStorageKey, value: hash);

    _recoveryCodeSalt = salt;
    _recoveryCodeHash = hash;
    notifyListeners();
  }

  /// Verifica se o PIN informado corresponde ao hash armazenado.
  bool verifyPin(String candidate) {
    if (!hasPin || !isValidPinFormat(candidate)) {
      return false;
    }
    final expected = _hashSecret(candidate, _pinSalt!);
    return _constantTimeEquals(expected, _pinHash!);
  }

  /// Verifica se o código de recuperação informado corresponde ao hash armazenado.
  bool verifyRecoveryCode(String candidate) {
    if (!hasRecoveryCode) {
      return false;
    }
    final normalized = _normalizeRecoveryCode(candidate);
    if (normalized.isEmpty) {
      return false;
    }
    final expected = _hashSecret(normalized, _recoveryCodeSalt!);
    return _constantTimeEquals(expected, _recoveryCodeHash!);
  }

  /// Redefine o guardião usando o código de recuperação de uso único.
  /// Quando válido, remove o PIN e o código de recuperação e desativa a proteção.
  Future<bool> resetPinWithRecoveryCode(String candidate) async {
    if (!verifyRecoveryCode(candidate)) {
      return false;
    }
    await resetGuard();
    return true;
  }

  /// Limpa todas as chaves do PIN e código de recuperação e desativa a proteção.
  Future<void> resetGuard() async {
    await _secureStorage.delete(key: pinHashStorageKey);
    await _secureStorage.delete(key: pinSaltStorageKey);
    await _secureStorage.delete(key: recoveryCodeHashStorageKey);
    await _secureStorage.delete(key: recoveryCodeSaltStorageKey);

    final prefs = await _prefsProvider();
    await prefs.setBool(enabledPrefKey, false);

    _pinHash = null;
    _pinSalt = null;
    _recoveryCodeHash = null;
    _recoveryCodeSalt = null;
    _isGuardEnabled = false;
    notifyListeners();
  }

  /// Ativa ou desativa a proteção por PIN e persiste a preferência.
  Future<void> setGuardEnabled(bool value) async {
    if (value && !hasPin) {
      throw StateError(tr('Configure um PIN antes de ativar a proteção.'));
    }

    final prefs = await _prefsProvider();
    await prefs.setBool(enabledPrefKey, value);

    if (_isGuardEnabled != value) {
      _isGuardEnabled = value;
      notifyListeners();
    }
  }

  /// Método estático de conveniência delegando para a instância compartilhada.
  static Future<bool> confirm(
    BuildContext context, {
    required String actionTitle,
  }) {
    return instance.confirmCriticalAction(context, actionTitle: actionTitle);
  }

  /// Método estático de conveniência para executar confirmação + verificação de PIN.
  static Future<bool> confirmAndAuthorize(
    BuildContext context, {
    required String actionTitle,
    required Future<bool> Function(BuildContext context) confirmDialog,
  }) {
    return instance.confirmAndAuthorizeCriticalAction(
      context,
      actionTitle: actionTitle,
      confirmDialog: confirmDialog,
    );
  }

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
    if (!_isGuardEnabled) {
      return true;
    }

    if (!hasPin) {
      return false;
    }

    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _PinVerifyDialog(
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
    final recoveryCode = generateRecoveryCode();
    final created = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _PinSetupDialog(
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
    if (!_isGuardEnabled) {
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
      builder: (_) => _PinVerifyDialog(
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
      builder: (_) => _PinSetupDialog(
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
      builder: (_) => _PinRecoveryDialog(
        hasRecoveryCode: hasRecoveryCode,
        onSubmitRecoveryCode: resetPinWithRecoveryCode,
        onResetGuard: resetGuard,
      ),
    );

    return reset ?? false;
  }

  static String _generateSalt() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  static String _hashSecret(String secret, String salt) {
    return sha256.convert(utf8.encode('$salt:$secret')).toString();
  }

  static bool _constantTimeEquals(String a, String b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }
}

class _PinVerifyDialog extends StatefulWidget {
  final String actionTitle;
  final bool Function(String candidate) onVerify;
  final Future<bool> Function(BuildContext context)? onForgotPin;

  const _PinVerifyDialog({
    required this.actionTitle,
    required this.onVerify,
    this.onForgotPin,
  });

  @override
  State<_PinVerifyDialog> createState() => _PinVerifyDialogState();
}

class _PinVerifyDialogState extends State<_PinVerifyDialog> {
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
    final status = StatusTheme.of(context);
    const dialogBg = Color(0xFF161424);
    final accentOnDark = ensureMinContrast(
      status.accent,
      dialogBg,
      minRatio: 4.5,
    );
    return AlertDialog(
      backgroundColor: dialogBg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: Color(0xFF2E2A4A), width: 1.5),
      ),
      title: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: accentOnDark.withValues(alpha: 0.15),
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.shield_outlined,
              color: accentOnDark,
              size: 24,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              tr('Guardião de Segurança'),
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.bold,
                fontSize: 18,
              ),
            ),
          ),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              tr('Ação protegida: {actionTitle}', {
                'actionTitle': widget.actionTitle,
              }),
              style: TextStyle(
                color: accentOnDark,
                fontWeight: FontWeight.w600,
                fontSize: 14,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              tr('Digite seu PIN de 4 dígitos para autorizar a operação crítica:'),
              style: const TextStyle(color: Colors.white70, fontSize: 13),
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
              style: const TextStyle(
                color: Colors.white,
                fontSize: 22,
                letterSpacing: 10,
                fontWeight: FontWeight.bold,
              ),
              decoration: InputDecoration(
                filled: true,
                fillColor: const Color(0xFF1E1B2E),
                counterText: '',
                errorText: _errorMessage,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: Color(0xFF2E2A4A)),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(
                    color: accentOnDark,
                    width: 2,
                  ),
                ),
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
                      color: accentOnDark,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            _controller.clear();
            Navigator.of(context).pop(false);
          },
          child: Text(
            tr('Cancelar'),
            style: const TextStyle(color: Colors.white60),
          ),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: accentOnDark,
            foregroundColor: dialogBg,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
            ),
          ),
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

class _PinSetupDialog extends StatefulWidget {
  final String title;
  final String subtitle;
  final String confirmButtonLabel;
  final String? recoveryCode;
  final Future<void> Function(String pin) onSubmit;

  const _PinSetupDialog({
    required this.title,
    required this.subtitle,
    required this.confirmButtonLabel,
    this.recoveryCode,
    required this.onSubmit,
  });

  @override
  State<_PinSetupDialog> createState() => _PinSetupDialogState();
}

class _PinSetupDialogState extends State<_PinSetupDialog> {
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

  InputDecoration _pinDecoration(
    String label,
    Color accentOnDark, {
    String? errorText,
  }) {
    return InputDecoration(
      labelText: label,
      labelStyle: const TextStyle(color: Colors.white60, fontSize: 13),
      filled: true,
      fillColor: const Color(0xFF1E1B2E),
      counterText: '',
      errorText: errorText,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: Color(0xFF2E2A4A)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(
          color: accentOnDark,
          width: 2,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final status = StatusTheme.of(context);
    const dialogBg = Color(0xFF161424);
    final accentOnDark = ensureMinContrast(
      status.accent,
      dialogBg,
      minRatio: 4.5,
    );
    final recoveryCode = widget.recoveryCode;
    return AlertDialog(
      backgroundColor: dialogBg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: Color(0xFF2E2A4A), width: 1.5),
      ),
      title: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: accentOnDark.withValues(alpha: 0.15),
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.key_outlined,
              color: accentOnDark,
              size: 22,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              widget.title,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.bold,
                fontSize: 17,
              ),
            ),
          ),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.subtitle,
              style: const TextStyle(color: Colors.white70, fontSize: 13),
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
              style: const TextStyle(
                color: Colors.white,
                fontSize: 20,
                letterSpacing: 10,
                fontWeight: FontWeight.bold,
              ),
              decoration: _pinDecoration(tr('Novo PIN (4 dígitos)'), accentOnDark),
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
              style: const TextStyle(
                color: Colors.white,
                fontSize: 20,
                letterSpacing: 10,
                fontWeight: FontWeight.bold,
              ),
              decoration: _pinDecoration(
                tr('Confirmar PIN'),
                accentOnDark,
                errorText: _errorMessage,
              ),
              onSubmitted: (_) => _submit(),
            ),
            if (recoveryCode != null) ...[
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFF1E1B2E),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: accentOnDark.withValues(alpha: 0.4),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.vpn_key_outlined,
                          color: accentOnDark,
                          size: 16,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            tr('Código de recuperação (uso único)'),
                            style: const TextStyle(
                              color: Colors.white,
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
                              color: accentOnDark,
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
                            _copiedRecoveryCode
                                ? Icons.check
                                : Icons.copy_outlined,
                            size: 16,
                            color: accentOnDark,
                          ),
                          label: Text(
                            _copiedRecoveryCode ? tr('Copiado.') : tr('Copiar'),
                            style: TextStyle(
                              color: accentOnDark,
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
                      style: const TextStyle(
                        color: Colors.white60,
                        fontSize: 11,
                        height: 1.3,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _isSaving
              ? null
              : () {
                  _pinController.clear();
                  _confirmController.clear();
                  Navigator.of(context).pop(false);
                },
          child: Text(
            tr('Cancelar'),
            style: const TextStyle(color: Colors.white60),
          ),
        ),
        ElevatedButton(
          key: const Key('btn_pin_setup_confirm'),
          style: ElevatedButton.styleFrom(
            backgroundColor: accentOnDark,
            foregroundColor: dialogBg,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
            ),
          ),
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

class _PinRecoveryDialog extends StatefulWidget {
  final bool hasRecoveryCode;
  final Future<bool> Function(String candidate) onSubmitRecoveryCode;
  final Future<void> Function() onResetGuard;

  const _PinRecoveryDialog({
    required this.hasRecoveryCode,
    required this.onSubmitRecoveryCode,
    required this.onResetGuard,
  });

  @override
  State<_PinRecoveryDialog> createState() => _PinRecoveryDialogState();
}

class _PinRecoveryDialogState extends State<_PinRecoveryDialog> {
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
    final status = StatusTheme.of(context);
    const dialogBg = Color(0xFF161424);
    final accentOnDark = ensureMinContrast(
      status.accent,
      dialogBg,
      minRatio: 4.5,
    );
    final errorOnDark = ensureMinContrast(
      status.error,
      dialogBg,
      minRatio: 4.5,
    );
    final warningOnDark = ensureMinContrast(
      status.warning,
      dialogBg,
      minRatio: 4.5,
    );
    return AlertDialog(
      backgroundColor: dialogBg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: Color(0xFF2E2A4A), width: 1.5),
      ),
      title: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: accentOnDark.withValues(alpha: 0.15),
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.lock_reset_outlined,
              color: accentOnDark,
              size: 22,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              tr('Recuperar Guardião de PIN'),
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.bold,
                fontSize: 17,
              ),
            ),
          ),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (_fallbackResetStep == 0) ...[
              if (widget.hasRecoveryCode) ...[
                Text(
                  tr(
                    'Digite o código de recuperação salvo ao criar seu PIN para redefinir a proteção:',
                  ),
                  style: const TextStyle(color: Colors.white70, fontSize: 13),
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const Key('field_recovery_code'),
                  controller: _codeController,
                  textCapitalization: TextCapitalization.characters,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    letterSpacing: 2,
                    fontFamily: 'monospace',
                    fontWeight: FontWeight.bold,
                  ),
                  decoration: InputDecoration(
                    hintText: 'XXXX-XXXX',
                    hintStyle: const TextStyle(color: Colors.white30),
                    filled: true,
                    fillColor: const Color(0xFF1E1B2E),
                    errorText: _errorMessage,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(color: Color(0xFF2E2A4A)),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(
                        color: accentOnDark,
                        width: 2,
                      ),
                    ),
                  ),
                  onSubmitted: (_) => _submitCode(),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    key: const Key('btn_recovery_code_submit'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: accentOnDark,
                      foregroundColor: dialogBg,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    onPressed: _isWorking ? null : _submitCode,
                    child: Text(
                      tr('Redefinir com código'),
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
                const Divider(height: 24, color: Color(0xFF2E2A4A)),
              ],
              Text(
                tr(
                  'Perdeu o código de recuperação? Você pode redefinir o Guardião de PIN localmente.',
                ),
                style: const TextStyle(color: Colors.white70, fontSize: 12),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                key: const Key('btn_reset_guard_step1'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: errorOnDark,
                  side: BorderSide(color: errorOnDark),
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
                  color: warningOnDark,
                  fontWeight: FontWeight.bold,
                  fontSize: 14,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                tr(
                  'Redefinir o Guardião de PIN apagará o PIN salvo e o código de recuperação deste aparelho e desativará a exigência de PIN em ações críticas.',
                ),
                style: const TextStyle(
                  color: Colors.white70,
                  fontSize: 13,
                  height: 1.35,
                ),
              ),
            ] else ...[
              Text(
                tr('Etapa 2 de 2: Confirmação final'),
                style: TextStyle(
                  color: errorOnDark,
                  fontWeight: FontWeight.bold,
                  fontSize: 14,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                tr(
                  'Confirme que deseja apagar as chaves do PIN e desativar o Guardião de Segurança agora. Você poderá configurar um novo PIN depois.',
                ),
                style: const TextStyle(
                  color: Colors.white70,
                  fontSize: 13,
                  height: 1.35,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _isWorking
              ? null
              : () {
                  _codeController.clear();
                  Navigator.of(context).pop(false);
                },
          child: Text(
            tr('Cancelar'),
            style: const TextStyle(color: Colors.white60),
          ),
        ),
        if (_fallbackResetStep == 1)
          ElevatedButton(
            key: const Key('btn_reset_guard_step2'),
            style: ElevatedButton.styleFrom(
              backgroundColor: warningOnDark,
              foregroundColor: dialogBg,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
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
            style: ElevatedButton.styleFrom(
              backgroundColor: errorOnDark,
              foregroundColor: dialogBg,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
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
