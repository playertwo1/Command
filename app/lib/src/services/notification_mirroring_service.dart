import 'dart:io';

import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/services/mobile_notification_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// App instalado no Android elegível para a allowlist de espelhamento.
class InstalledAndroidApp {
  const InstalledAndroidApp({
    required this.packageName,
    required this.appLabel,
    this.iconBytes,
  });

  final String packageName;
  final String appLabel;
  final Uint8List? iconBytes;
}

/// Contrato da camada nativa (`command/notification_mirror`) para permitir testes isolados
/// e degradação graciosa caso a permissão seja revogada ou fora do Android.
abstract class NotificationMirrorPlatformAdapter {
  Future<bool> isPermissionGranted();
  Future<bool> openPermissionSettings();
  Future<List<InstalledAndroidApp>> getInstalledApps();
  Future<void> syncConfig({
    required bool enabled,
    required Set<String> allowedPackages,
  });
  Future<void> syncTarget({
    required String baseUrl,
    String? controlCertificatePin,
    String? apiKey,
    required String acceptLanguage,
    String? controlCredential,
  });
  Future<void> clearTarget();
}

class MethodChannelNotificationMirrorAdapter
    implements NotificationMirrorPlatformAdapter {
  const MethodChannelNotificationMirrorAdapter();

  static const MethodChannel _channel = MethodChannel(
    'command/notification_mirror',
  );

  bool get _isAndroid => !kIsWeb && Platform.isAndroid;

  @override
  Future<bool> isPermissionGranted() async {
    if (!_isAndroid) return false;
    try {
      final granted = await _channel.invokeMethod<bool>('isPermissionGranted');
      return granted == true;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<bool> openPermissionSettings() async {
    if (!_isAndroid) return false;
    try {
      final opened = await _channel.invokeMethod<bool>(
        'openPermissionSettings',
      );
      return opened == true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<List<InstalledAndroidApp>> getInstalledApps() async {
    if (!_isAndroid) return const [];
    try {
      final raw = await _channel.invokeMethod<List<dynamic>>(
        'getInstalledApps',
      );
      if (raw == null) return const [];
      final apps = <InstalledAndroidApp>[];
      for (final item in raw) {
        if (item is Map) {
          final pkg = item['packageName']?.toString().trim() ?? '';
          final label = item['appLabel']?.toString().trim() ?? '';
          final rawIcon = item['iconBytes'];
          final iconBytes = rawIcon is Uint8List && rawIcon.isNotEmpty
              ? rawIcon
              : null;
          if (pkg.isNotEmpty) {
            apps.add(
              InstalledAndroidApp(
                packageName: pkg,
                appLabel: label.isEmpty ? pkg : label,
                iconBytes: iconBytes,
              ),
            );
          }
        }
      }
      return apps;
    } on MissingPluginException {
      return const [];
    }
  }

  @override
  Future<void> syncConfig({
    required bool enabled,
    required Set<String> allowedPackages,
  }) async {
    if (!_isAndroid) return;
    try {
      await _channel.invokeMethod<void>('setConfig', {
        'enabled': enabled,
        'allowedPackages': allowedPackages.toList()..sort(),
      });
    } on MissingPluginException {
      // Degradação graciosa caso o canal nativo não esteja disponível.
    }
  }

  @override
  Future<void> syncTarget({
    required String baseUrl,
    String? controlCertificatePin,
    String? apiKey,
    required String acceptLanguage,
    String? controlCredential,
  }) async {
    if (!_isAndroid) return;
    try {
      await _channel.invokeMethod<void>('setTarget', {
        'baseUrl': baseUrl,
        'controlCertificatePin': controlCertificatePin,
        'apiKey': apiKey,
        'acceptLanguage': acceptLanguage,
        'controlCredential': controlCredential,
      });
    } catch (_) {
      // Degradação graciosa caso o canal nativo não esteja disponível.
    }
  }

  @override
  Future<void> clearTarget() async {
    if (!_isAndroid) return;
    try {
      await _channel.invokeMethod<void>('clearTarget');
    } catch (_) {
      // Degradação graciosa caso o canal nativo não esteja disponível.
    }
  }
}

/// Gerencia a configuração opt-in de espelhamento Android -> Windows,
/// sincronização com o `NotificationListenerService` nativo e sanitização/truncagem dos payloads.
class NotificationMirroringService {
  static final NotificationMirroringService instance =
      NotificationMirroringService();

  /// Hook opcional para testes interceptarem sincronizações de alvo disparadas por [PcStore].
  @visibleForTesting
  static Future<void> Function(SavedPc? pc)? targetSyncOverride;

  static const String enabledPrefKey = 'notification_mirror_enabled';
  static const String allowedPackagesPrefKey =
      'notification_mirror_allowed_packages';
  static const String commandPackageName = 'br.com.guimaraesdona.companion';

  static const Duration maxNotificationAge = Duration(seconds: 30);
  static const int maxAppLabelLength = 80;
  static const int maxTitleLength = 120;
  static const int maxBodyLength = 500;

  NotificationMirroringService({
    NotificationMirrorPlatformAdapter? adapter,
    Future<SharedPreferences> Function()? prefsProvider,
    Future<SavedPc?> Function()? loadCurrentPc,
  }) : _adapter = adapter ?? const MethodChannelNotificationMirrorAdapter(),
       _prefsProvider = prefsProvider ?? SharedPreferences.getInstance,
       _loadCurrentPc = loadCurrentPc ?? PcStore.current;

  final NotificationMirrorPlatformAdapter _adapter;
  final Future<SharedPreferences> Function() _prefsProvider;
  final Future<SavedPc?> Function() _loadCurrentPc;

  bool _enabled = false;
  Set<String> _allowedPackages = <String>{};

  bool get isEnabled => _enabled;
  Set<String> get allowedPackages => Set<String>.unmodifiable(_allowedPackages);

  /// Sincroniza o PC ativo (ou limpa o alvo quando `null`) com o forwarder nativo Android.
  static Future<void> syncActivePcTarget(SavedPc? pc) async {
    final override = targetSyncOverride;
    if (override != null) {
      await override(pc);
      return;
    }
    await instance.syncTarget(pc);
  }

  Future<void> syncTarget(SavedPc? pc) async {
    if (pc == null) {
      await _adapter.clearTarget();
      return;
    }
    await _adapter.syncTarget(
      baseUrl: pc.baseUrl,
      controlCertificatePin: pc.controlCertificatePin,
      apiKey: pc.apiKey,
      acceptLanguage: AppLanguage.header,
      controlCredential: pc.controlCredential,
    );
  }

  /// Carrega estado salvo (opt-in: false e allowlist vazia por padrão) e sincroniza com o Android.
  Future<void> load() async {
    try {
      final prefs = await _prefsProvider();
      _enabled = prefs.getBool(enabledPrefKey) ?? false;
      final savedList =
          prefs.getStringList(allowedPackagesPrefKey) ?? const <String>[];
      _allowedPackages = savedList
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty && e != commandPackageName)
          .toSet();
    } catch (_) {
      _enabled = false;
      _allowedPackages = <String>{};
      rethrow;
    }
    await _adapter.syncConfig(
      enabled: _enabled,
      allowedPackages: _allowedPackages,
    );
    try {
      final currentPc = await _loadCurrentPc();
      await syncTarget(currentPc);
    } catch (_) {
      // Não falhar o carregamento se PcStore não estiver disponível.
    }
  }

  Future<bool> isPermissionGranted() => _adapter.isPermissionGranted();

  Future<bool> openPermissionSettings() => _adapter.openPermissionSettings();

  Future<List<InstalledAndroidApp>> getInstalledApps() async {
    final apps = await _adapter.getInstalledApps();
    return apps
        .where((a) => a.packageName != commandPackageName)
        .toList(growable: false);
  }

  Future<void> setEnabled(bool enabled) async {
    final previousEnabled = _enabled;
    _enabled = enabled;
    try {
      await _persistAndSync();
    } catch (_) {
      _enabled = previousEnabled;
      rethrow;
    }
  }

  Future<void> setPackageAllowed(String packageName, bool allowed) async {
    final cleaned = packageName.trim();
    if (cleaned.isEmpty || cleaned == commandPackageName) {
      return;
    }
    final previousPackages = Set<String>.from(_allowedPackages);
    if (allowed) {
      _allowedPackages.add(cleaned);
    } else {
      _allowedPackages.remove(cleaned);
    }
    try {
      await _persistAndSync();
    } catch (_) {
      _allowedPackages = previousPackages;
      rethrow;
    }
  }

  Future<void> _persistAndSync() async {
    final prefs = await _prefsProvider();
    await prefs.setBool(enabledPrefKey, _enabled);
    await prefs.setStringList(
      allowedPackagesPrefKey,
      _allowedPackages.toList()..sort(),
    );
    await _adapter.syncConfig(
      enabled: _enabled,
      allowedPackages: _allowedPackages,
    );
  }

  /// Sanitiza e trunca um payload de notificação antes do envio ao PC.
  /// Retorna `null` se inválido, do próprio Command, vazio ou com mais de 30s.
  static MirroredNotificationPayload? prepareMirrorPayload({
    required String notificationKey,
    required String packageName,
    required String appLabel,
    required String title,
    required String text,
    required DateTime timestamp,
    DateTime? now,
  }) {
    final cleanKey = notificationKey.trim();
    final cleanPkg = packageName.trim();
    if (cleanKey.isEmpty ||
        cleanPkg.isEmpty ||
        cleanPkg == commandPackageName) {
      return null;
    }

    final referenceNow = (now ?? DateTime.now()).toUtc();
    final utcTimestamp = timestamp.toUtc();
    if (referenceNow.difference(utcTimestamp) > maxNotificationAge) {
      return null;
    }

    final safeAppLabel = _truncate(
      MobileNotificationService.sanitizeNotificationText(
        appLabel.trim().isEmpty ? cleanPkg : appLabel.trim(),
      ),
      maxAppLabelLength,
    );
    final safeTitle = _truncate(
      MobileNotificationService.sanitizeNotificationText(title.trim()),
      maxTitleLength,
    );
    final safeText = _truncate(
      MobileNotificationService.sanitizeNotificationText(text.trim()),
      maxBodyLength,
    );

    if (safeTitle.isEmpty && safeText.isEmpty) {
      return null;
    }

    return MirroredNotificationPayload(
      notificationKey: cleanKey,
      packageName: cleanPkg,
      appLabel: safeAppLabel,
      title: safeTitle,
      text: safeText,
      timestamp: utcTimestamp,
    );
  }

  static String _truncate(String value, int maxLength) {
    if (value.length <= maxLength) return value;
    if (maxLength <= 1) return value.substring(0, maxLength);
    return '${value.substring(0, maxLength - 1)}…';
  }
}
