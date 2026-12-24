import 'dart:io';

import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Sincroniza um snapshot leve dos perfis e botões salvos do Stream Deck
/// para o Android (`SharedPreferences` nativo via `command/android_shortcuts`),
/// permitindo que widgets configuráveis, Device Controls e o Quick Settings Tile
/// exibam e disparem botões do Deck sem payloads pesados de imagem base64.
class DeckShortcutSyncStore {
  static const MethodChannel _defaultChannel = MethodChannel(
    'command/android_shortcuts',
  );

  static const Set<String> _uiOnlyActionTypes = {'open_profile', 'back'};

  /// Indica se um botão do Deck pode ser executado por superfícies do SO Android.
  static bool isTriggerableButton(DeckButton button) {
    final id = button.id.trim();
    if (id.isEmpty) return false;
    final actionType = button.action?.type.trim().toLowerCase();
    if (actionType != null && _uiOnlyActionTypes.contains(actionType)) {
      return false;
    }
    return button.action != null || button.toggle;
  }

  /// Constrói um mapa leve contendo apenas metadados necessários para o Android
  /// (profileId, buttonId, label, toggle, iconName), omitindo payloads base64.
  static Map<String, dynamic> buildCompactSnapshot(
    List<DeckProfile> profiles, {
    String? pcId,
    String? pcName,
  }) {
    final compactProfiles = <Map<String, dynamic>>[];

    for (final profile in profiles) {
      final profileId = profile.id.trim();
      if (profileId.isEmpty) continue;

      final buttons = <Map<String, dynamic>>[];
      for (final button in profile.buttons) {
        if (!isTriggerableButton(button)) continue;
        final rawLabel = button.label?.trim();
        final rawActiveLabel = button.activeLabel?.trim();
        final fallbackLabel =
            (rawActiveLabel != null && rawActiveLabel.isNotEmpty)
            ? rawActiveLabel
            : (button.action?.type.trim().isNotEmpty == true
                  ? button.action!.type.trim()
                  : button.id.trim());
        final label = (rawLabel != null && rawLabel.isNotEmpty)
            ? rawLabel
            : fallbackLabel;

        buttons.add({
          'id': button.id.trim(),
          'label': label,
          'toggle': button.toggle,
          if (button.iconName != null && button.iconName!.trim().isNotEmpty)
            'iconName': button.iconName!.trim(),
          if (rawActiveLabel != null && rawActiveLabel.isNotEmpty)
            'activeLabel': rawActiveLabel,
          if (button.activeIconName != null &&
              button.activeIconName!.trim().isNotEmpty)
            'activeIconName': button.activeIconName!.trim(),
          'row': button.row,
          'column': button.column,
        });
      }

      compactProfiles.add({
        'id': profileId,
        'name': profile.name.trim().isEmpty ? profileId : profile.name.trim(),
        'isFolder': profile.isFolder,
        'isDefault': profile.isDefault,
        'buttons': buttons,
      });
    }

    return {
      if (pcId != null && pcId.trim().isNotEmpty) 'pcId': pcId.trim(),
      if (pcName != null && pcName.trim().isNotEmpty) 'pcName': pcName.trim(),
      'profiles': compactProfiles,
    };
  }

  /// Envia o catálogo compacto do Deck ao Android para atualizar widgets,
  /// Device Controls e opções do Quick Settings Tile.
  static Future<void> syncProfiles(
    List<DeckProfile> profiles, {
    String? pcId,
    String? pcName,
    MethodChannel? channel,
    bool forcePlatform = false,
  }) async {
    if (!forcePlatform && (kIsWeb || !Platform.isAndroid)) return;

    try {
      String? effectivePcId = pcId ?? PcStore.currentId;
      String? effectivePcName = pcName;
      if (effectivePcName == null || effectivePcName.trim().isEmpty) {
        final currentPc = await PcStore.current();
        effectivePcId ??= currentPc?.id;
        effectivePcName = currentPc?.name;
      }

      final payload = buildCompactSnapshot(
        profiles,
        pcId: effectivePcId,
        pcName: effectivePcName,
      );
      await (channel ?? _defaultChannel).invokeMethod<void>(
        'syncDeckCatalog',
        payload,
      );
    } on MissingPluginException {
      // Ambiente de teste ou headless sem canal de atividade.
    } on PlatformException {
      // Não interrompe o fluxo do app se o launcher/widget falhar ao atualizar.
    } catch (_) {
      // Degrada silenciosamente.
    }
  }
}
