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
/// com salt aleatório do PIN em [FlutterSecureStorage]. Nunca armazena
/// o PIN em texto puro após a validação.
class BiometricGuardService extends ChangeNotifier {
  static final BiometricGuardService instance = BiometricGuardService();

  static const String enabledPrefKey = 'biometric_guard_enabled';
  static const String pinHashStorageKey = 'biometric_guard_pin_hash';
  static const String pinSaltStorageKey = 'biometric_guard_pin_salt';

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
  bool _isLoaded = false;

  bool get isGuardEnabled => _isGuardEnabled;

  bool get hasPin =>
      _pinHash != null &&
      _pinHash!.isNotEmpty &&
      _pinSalt != null &&
      _pinSalt!.isNotEmpty;

  bool get isLoaded => _isLoaded;

  static bool isValidPinFormat(String pin) => RegExp(r'^\d{4}$').hasMatch(pin);

  /// Carrega o estado persistido do guardião e o hash do PIN.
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
    try {
      hash = await _secureStorage.read(key: pinHashStorageKey);
      salt = await _secureStorage.read(key: pinSaltStorageKey);
    } catch (_) {
      // Keystore pode falhar após atualização ou restore; não deve travar o startup.
      hash = null;
      salt = null;
    }

    _pinHash = hash;
    _pinSalt = salt;
    // Só mantém a proteção ativa se houver hash e salt válidos salvos.
    _isGuardEnabled = enabled && hasPin;
    _isLoaded = true;
    notifyListeners();
  }

  /// Salva um novo PIN de 4 dígitos como hash SHA-256 com salt aleatório.
  Future<void> setPin(String newPin) async {
    if (!isValidPinFormat(newPin)) {
      throw ArgumentError('O PIN deve conter exatamente 4 dígitos numéricos.');
    }

    final salt = _generateSalt();
    final hash = _hashPin(newPin, salt);

    await _secureStorage.write(key: pinSaltStorageKey, value: salt);
    await _secureStorage.write(key: pinHashStorageKey, value: hash);

    _pinSalt = salt;
    _pinHash = hash;
    notifyListeners();
  }

  /// Verifica se o PIN informado corresponde ao hash armazenado.
  bool verifyPin(String candidate) {
    if (!hasPin || !isValidPinFormat(candidate)) {
      return false;
    }
    final expected = _hashPin(candidate, _pinSalt!);
    return _constantTimeEquals(expected, _pinHash!);
  }

  /// Ativa ou desativa a proteção por PIN e persiste a preferência.
  Future<void> setGuardEnabled(bool value) async {
    if (value && !hasPin) {
      throw StateError('Configure um PIN antes de ativar a proteção.');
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
      ),
    );

    return result ?? false;
  }

  /// Solicita criação e confirmação de um novo PIN de 4 dígitos e ativa a proteção.
  Future<bool> promptSetupPinAndEnable(BuildContext context) async {
    final created = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _PinSetupDialog(
        title: 'Configurar PIN de Segurança',
        subtitle:
            'Crie um PIN de 4 dígitos para proteger comandos de sessão, backups e rotinas:',
        confirmButtonLabel: 'Salvar e Ativar',
        onSubmit: (pin) async {
          await setPin(pin);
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
      actionTitle: 'Desativar proteção por PIN',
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
        actionTitle: 'Alterar PIN',
        onVerify: verifyPin,
      ),
    );
    if (authorized != true || !context.mounted) {
      return false;
    }

    final updated = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _PinSetupDialog(
        title: 'Alterar PIN',
        subtitle: 'Digite e confirme o novo PIN de 4 dígitos:',
        confirmButtonLabel: 'Salvar PIN',
        onSubmit: setPin,
      ),
    );

    return updated ?? false;
  }

  static String _generateSalt() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  static String _hashPin(String pin, String salt) {
    return sha256.convert(utf8.encode('$salt:$pin')).toString();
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

  const _PinVerifyDialog({
    required this.actionTitle,
    required this.onVerify,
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
        _errorMessage = 'PIN incorreto. Tente novamente.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final cmd = CommandTheme.of(context);
    final scheme = Theme.of(context).colorScheme;

    return AlertDialog(
      backgroundColor: cmd.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: cmd.border, width: 1.5),
      ),
      title: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: scheme.primary.withValues(alpha: 0.15),
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.shield_outlined,
              color: scheme.primary,
              size: 24,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'Guardião de Segurança',
              style: TextStyle(
                color: scheme.onSurface,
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
              'Ação protegida: ${widget.actionTitle}',
              style: TextStyle(
                color: scheme.primary,
                fontWeight: FontWeight.w600,
                fontSize: 14,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'Digite seu PIN de 4 dígitos para autorizar a operação crítica:',
              style: TextStyle(color: cmd.muted, fontSize: 13),
            ),
            const SizedBox(height: 16),
            TextField(
              key: const Key('field_pin_verify'),
              controller: _controller,
              autofocus: true,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              maxLength: 4,
              obscureText: true,
              textAlign: TextAlign.center,
              style: cmd.telemetryStyle.copyWith(
                color: scheme.onSurface,
                fontSize: 22,
                letterSpacing: 10,
                fontWeight: FontWeight.bold,
              ),
              decoration: InputDecoration(
                filled: true,
                fillColor: cmd.elevated,
                counterText: '',
                errorText: _errorMessage,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: cmd.border),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: cmd.border),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(
                    color: scheme.primary,
                    width: 2,
                  ),
                ),
              ),
              onSubmitted: (_) => _submit(),
            ),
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
            'Cancelar',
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
          onPressed: _submit,
          child: const Text(
            'Autorizar',
            style: TextStyle(fontWeight: FontWeight.bold),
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
  final Future<void> Function(String pin) onSubmit;

  const _PinSetupDialog({
    required this.title,
    required this.subtitle,
    required this.confirmButtonLabel,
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

  @override
  void dispose() {
    _pinController.clear();
    _confirmController.clear();
    _pinController.dispose();
    _confirmController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_isSaving) return;

    final pin = _pinController.text;
    final confirm = _confirmController.text;

    if (!BiometricGuardService.isValidPinFormat(pin)) {
      setState(() {
        _errorMessage = 'Digite um PIN numérico de 4 dígitos.';
      });
      return;
    }

    if (pin != confirm) {
      setState(() {
        _errorMessage = 'Os PINs não coincidem.';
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
          _errorMessage = 'Não foi possível salvar o PIN. Tente novamente.';
        });
      }
    }
  }

  InputDecoration _pinDecoration(
    CommandTheme cmd,
    ColorScheme scheme,
    String label, {
    String? errorText,
  }) {
    return InputDecoration(
      labelText: label,
      labelStyle: TextStyle(color: cmd.muted, fontSize: 13),
      filled: true,
      fillColor: cmd.elevated,
      counterText: '',
      errorText: errorText,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: cmd.border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: cmd.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(
          color: scheme.primary,
          width: 2,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cmd = CommandTheme.of(context);
    final scheme = Theme.of(context).colorScheme;

    return AlertDialog(
      backgroundColor: cmd.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: cmd.border, width: 1.5),
      ),
      title: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: scheme.primary.withValues(alpha: 0.15),
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.key_outlined,
              color: scheme.primary,
              size: 22,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              widget.title,
              style: TextStyle(
                color: scheme.onSurface,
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
              style: TextStyle(color: cmd.muted, fontSize: 13),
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
              style: cmd.telemetryStyle.copyWith(
                color: scheme.onSurface,
                fontSize: 20,
                letterSpacing: 10,
                fontWeight: FontWeight.bold,
              ),
              decoration: _pinDecoration(cmd, scheme, 'Novo PIN (4 dígitos)'),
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
              style: cmd.telemetryStyle.copyWith(
                color: scheme.onSurface,
                fontSize: 20,
                letterSpacing: 10,
                fontWeight: FontWeight.bold,
              ),
              decoration: _pinDecoration(
                cmd,
                scheme,
                'Confirmar PIN',
                errorText: _errorMessage,
              ),
              onSubmitted: (_) => _submit(),
            ),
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
            'Cancelar',
            style: TextStyle(color: cmd.muted),
          ),
        ),
        ElevatedButton(
          key: const Key('btn_pin_setup_confirm'),
          style: ElevatedButton.styleFrom(
            backgroundColor: scheme.primary,
            foregroundColor: scheme.onPrimary,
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
