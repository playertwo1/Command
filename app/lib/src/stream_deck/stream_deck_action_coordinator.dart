import 'dart:async';

import 'package:command/core/core.dart';
import 'package:command/src/security/pin_guard_prompts.dart';
import 'package:command/src/services/android_shortcut_service.dart';
import 'package:command/src/services/biometric_guard_service.dart';
import 'package:command/src/stream_deck/stream_deck_controller.dart';
import 'package:command/src/stream_deck/stream_deck_sync_coordinator.dart';
import 'package:collection/collection.dart';
import 'package:material_ui/material_ui.dart';

/// Coordinates Android shortcut execution, button gesture dispatch, power
/// confirmation / biometric guards, and offline/failure notifications.
class StreamDeckActionCoordinator {
  StreamDeckActionCoordinator({
    required this.controller,
    required this.sync,
    required this.guardProvider,
    required this.isMounted,
  });

  final StreamDeckController controller;
  final StreamDeckSyncCoordinator sync;
  final BiometricGuardService Function() guardProvider;
  final bool Function() isMounted;

  bool needsPowerConfirm(DeckAction? action) {
    if (action == null || action.type != 'windows') return false;
    final op = action.parameters['operation'];
    return op == 'shutdown' || op == 'restart';
  }

  Future<void> handleDeckButtonShortcut(
    BuildContext context,
    AndroidShortcutRequest request,
  ) async {
    final profileId = request.profileId?.trim();
    final buttonId = request.buttonId?.trim();
    if (profileId == null ||
        profileId.isEmpty ||
        buttonId == null ||
        buttonId.isEmpty) {
      return;
    }
    if (controller.profiles.value.isEmpty) {
      await controller.loadProfiles();
    }
    if (!isMounted() || !context.mounted) return;
    final profile = controller.profiles.value
        .where((p) => p.id == profileId)
        .firstOrNull;
    final button = profile?.buttons.where((b) => b.id == buttonId).firstOrNull;
    if (profile == null || button == null) {
      final messenger = ScaffoldMessenger.of(context);
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            tr(
              'Botão do Deck não encontrado. Atualize o Deck para sincronizar.',
            ),
          ),
        ),
      );
      return;
    }

    controller.currentProfile.value = profile;
    final label = (button.label?.trim().isNotEmpty == true)
        ? button.label!.trim()
        : button.id;
    final authorized = await guardProvider().confirmAndAuthorizeCriticalAction(
      context,
      actionTitle: label,
      confirmDialog: (dialogContext) =>
          _confirmDeckButton(dialogContext, label),
    );
    if (!authorized || !isMounted() || !context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    if (controller.offline.value) {
      offlineNotice(messenger);
      return;
    }
    final ok = await controller.executeButtonAction(button, confirmed: true);
    if (!ok && isMounted()) {
      actionFailureNotice(messenger);
    }
  }

  /// Trata um gesto: abre pasta (open_profile), volta (back) ou executa a ação.
  Future<void> handlePress(
    BuildContext context,
    DeckButton button,
    List<DeckProfile> profiles, {
    String gesture = 'tap',
  }) async {
    // Botão de monitor ou de informação sem ação: só mostra, o toque não faz nada.
    if (gesture == 'tap' &&
        (button.dynamicType?.isNotEmpty ?? false) &&
        button.action == null &&
        !button.toggle) {
      return;
    }
    final action = button.actionFor(gesture);
    final type = action?.type;
    if (type == 'open_profile') {
      final targetId = action!.parameters['profileId'];
      final target = profiles.where((p) => p.id == targetId).firstOrNull;
      if (target != null) {
        sync.openFolder(target);
      }
      return;
    }
    if (type == 'back') {
      sync.goBack(profiles);
      return;
    }
    if (type == 'page_next') {
      controller.nextPage();
      return;
    }
    if (type == 'page_prev') {
      controller.prevPage();
      return;
    }
    if (type == 'page_goto') {
      final pageTarget =
          action!.parameters['page'] ?? action.parameters['pageId'] ?? '1';
      controller.goToPage(pageTarget);
      return;
    }
    // Dois estados vai ao PC mesmo sem ação: o toque alterna o estado lá.
    if (action == null && !(gesture == 'tap' && button.toggle)) return;
    if (needsPowerConfirm(action)) {
      final operation = action!.parameters['operation'] ?? '';
      final actionTitle = operation == 'restart'
          ? tr('Reiniciar o PC')
          : tr('Desligar o PC');
      final authorized = await guardProvider()
          .confirmAndAuthorizeCriticalAction(
            context,
            actionTitle: actionTitle,
            confirmDialog: (dialogContext) =>
                _confirmPower(dialogContext, operation),
          );
      if (!authorized || !isMounted() || !context.mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      if (controller.offline.value) {
        offlineNotice(messenger);
        return;
      }
      unawaited(
        controller
            .executeButtonAction(button, gesture: gesture, confirmed: true)
            .then((ok) {
              if (!ok && isMounted()) actionFailureNotice(messenger);
            }),
      );
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    if (controller.offline.value) {
      offlineNotice(messenger);
      return;
    }
    unawaited(
      controller.executeButtonAction(button, gesture: gesture).then((ok) {
        if (!ok) actionFailureNotice(messenger);
      }),
    );
  }

  Future<bool> _confirmDeckButton(
    BuildContext context,
    String buttonLabel,
  ) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Confirmar botão do Deck')),
        content: Text(
          tr('Executar "{label}" no PC agora?', {'label': buttonLabel}),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr('Cancelar')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr('Confirmar')),
          ),
        ],
      ),
    );
    return ok == true;
  }

  Future<bool> _confirmPower(BuildContext context, String operation) async {
    final restart = operation == 'restart';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(restart ? tr('Reiniciar o PC') : tr('Desligar o PC')),
        content: Text(
          restart ? tr('Reiniciar o PC agora?') : tr('Desligar o PC agora?'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr('Cancelar')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr('Confirmar')),
          ),
        ],
      ),
    );
    return ok == true;
  }

  void offlineNotice(ScaffoldMessengerState messenger) {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            tr('O PC não respondeu. Confira se o Command está aberto nele.'),
          ),
          duration: const Duration(seconds: 3),
        ),
      );
  }

  void actionFailureNotice(ScaffoldMessengerState messenger) {
    final message = controller.actionFailure.value;
    if (message == null) {
      offlineNotice(messenger);
      return;
    }
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(message), duration: const Duration(seconds: 5)),
      );
  }
}
