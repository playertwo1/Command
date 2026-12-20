import 'dart:convert';
import 'dart:math';

import 'package:command/core/i18n/i18n.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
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

