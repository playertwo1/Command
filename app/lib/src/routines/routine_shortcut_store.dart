import 'dart:io';

import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/services/biometric_guard_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Vínculo explícito de uma rotina do PC ao atalho Android (`Modo Trabalho`) e widget.
class RoutineShortcutBinding {
  const RoutineShortcutBinding({
    required this.routineId,
    required this.routineName,
    this.requiresConfirmation = true,
  });

  final String routineId;
  final String routineName;
  final bool requiresConfirmation;

  @override
  bool operator ==(Object other) =>
      other is RoutineShortcutBinding &&
      other.routineId == routineId &&
      other.routineName == routineName &&
      other.requiresConfirmation == requiresConfirmation;

  @override
  int get hashCode => Object.hash(routineId, routineName, requiresConfirmation);
}

/// Persiste qual rotina está vinculada ao atalho Android / widget por PC pareado
/// e sincroniza esse estado com o `CommandWidgetProvider` nativo no Android.
class RoutineShortcutStore {
  static const String _routineIdKey = 'android_shortcut_routine_id';
  static const String _routineNameKey = 'android_shortcut_routine_name';
  static const String _routineConfirmKey =
      'android_shortcut_routine_requires_confirmation';
  static const MethodChannel _channel = MethodChannel(
    'command/android_shortcuts',
  );

  static String routineIdPrefKey([String? pcId]) =>
      PcStore.scoped(_routineIdKey, pcId);

  static String routineNamePrefKey([String? pcId]) =>
      PcStore.scoped(_routineNameKey, pcId);

  static String routineConfirmPrefKey([String? pcId]) =>
      PcStore.scoped(_routineConfirmKey, pcId);

  /// Lê o vínculo de rotina salvo para o PC informado (ou PC atual).
  static Future<RoutineShortcutBinding?> getBinding({
    String? pcId,
    SharedPreferences? prefs,
  }) async {
    try {
      final store = prefs ?? await SharedPreferences.getInstance();
      final id = store.getString(routineIdPrefKey(pcId))?.trim();
      if (id == null || id.isEmpty) {
        return null;
      }
      final name = store.getString(routineNamePrefKey(pcId))?.trim();
      final requiresConfirmation =
          store.getBool(routineConfirmPrefKey(pcId)) ?? true;
      return RoutineShortcutBinding(
        routineId: id,
        routineName: (name != null && name.isNotEmpty) ? name : id,
        requiresConfirmation: requiresConfirmation,
      );
    } catch (_) {
      return null;
    }
  }

  /// Retorna apenas o ID da rotina vinculada ao PC informado (ou `null` se não houver).
  static Future<String?> getBoundRoutineId({
    String? pcId,
    SharedPreferences? prefs,
  }) async {
    final binding = await getBinding(pcId: pcId, prefs: prefs);
    return binding?.routineId;
  }

  /// Salva o vínculo explícito da rotina para o PC e atualiza o widget Android.
  static Future<void> setBinding({
    required String? pcId,
    required RoutineDefinitionData routine,
    SharedPreferences? prefs,
    bool? pinGuardEnabled,
  }) async {
    final store = prefs ?? await SharedPreferences.getInstance();
    await store.setString(routineIdPrefKey(pcId), routine.id);
    await store.setString(routineNamePrefKey(pcId), routine.name);
    await store.setBool(
      routineConfirmPrefKey(pcId),
      routine.requiresConfirmation,
    );
    await syncAndroidWidget(
      pcId: pcId,
      prefs: store,
      pinGuardEnabled: pinGuardEnabled,
    );
  }

  /// Remove o vínculo da rotina para o PC informado e atualiza o widget Android.
  static Future<void> clearBinding({
    required String? pcId,
    SharedPreferences? prefs,
    bool? pinGuardEnabled,
  }) async {
    final store = prefs ?? await SharedPreferences.getInstance();
    await store.remove(routineIdPrefKey(pcId));
    await store.remove(routineNamePrefKey(pcId));
    await store.remove(routineConfirmPrefKey(pcId));
    await syncAndroidWidget(
      pcId: pcId,
      prefs: store,
      pinGuardEnabled: pinGuardEnabled,
    );
  }

  /// Remove as chaves de vínculo ao excluir um PC pareado do [PcStore].
  static Future<void> removeForPc(
    String pcId, {
    SharedPreferences? prefs,
  }) async {
    final store = prefs ?? await SharedPreferences.getInstance();
    await store.remove(routineIdPrefKey(pcId));
    await store.remove(routineNamePrefKey(pcId));
    await store.remove(routineConfirmPrefKey(pcId));
  }

  /// Envia o estado atual de vínculo e proteção por PIN para o widget Android.
  static Future<void> syncAndroidWidget({
    String? pcId,
    SharedPreferences? prefs,
    bool? pinGuardEnabled,
  }) async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      final store = prefs ?? await SharedPreferences.getInstance();
      final effectivePcId = pcId ?? PcStore.currentId;
      final binding = await getBinding(pcId: effectivePcId, prefs: store);
      final pinActive =
          pinGuardEnabled ??
          (BiometricGuardService.instance.isGuardEnabled ||
              (store.getBool(BiometricGuardService.enabledPrefKey) ?? false));

      await _channel.invokeMethod<void>('updateWidgetRoutineBinding', {
        'pcId': effectivePcId,
        'routineId': binding?.routineId,
        'routineName': binding?.routineName,
        'requiresConfirmation': binding?.requiresConfirmation ?? true,
        'pinGuardEnabled': pinActive,
      });
    } on MissingPluginException {
      // Ambiente de teste ou headless sem canal de atividade.
    } on PlatformException {
      // Não interrompe fluxo do app se o launcher/widget falhar ao atualizar.
    }
  }
}
