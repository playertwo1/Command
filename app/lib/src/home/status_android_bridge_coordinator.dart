import 'dart:async';
import 'dart:io';

import 'package:command/core/core.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../connection/pc_store.dart';
import '../routines/routine_execution_sheet.dart';
import '../routines/routine_shortcut_store.dart';
import '../services/android_background_bridge.dart';
import '../services/android_shortcut_service.dart';
import '../services/biometric_guard_service.dart';
import '../services/wake_on_lan_service.dart';
import '../transfers/android_share_upload_helper.dart';
import '../transfers/share_text_sheet.dart';
import 'friendly_pc_error.dart';
import 'pc_overview_controller.dart';

export '../services/android_shortcut_service.dart' show AndroidShortcutRequest;
export '../services/biometric_guard_service.dart' show BiometricGuardService;
export '../services/wake_on_lan_service.dart' show WakePacketSender;

/// Coordinates Android shortcut dispatch and inbound share-upload channel
/// handling on behalf of [StatusPage].
class StatusAndroidBridgeCoordinator {
  StatusAndroidBridgeCoordinator({
    required PcOverviewController Function() getOverviewController,
    required BuildContext Function() getContext,
    required bool Function() isMounted,
    ValueNotifier<AndroidShortcutRequest?>? shortcutRequestNotifier,
    BiometricGuardService? guardService,
    WakePacketSender? wakePacketSender,
    void Function({bool promptRoutineBinding})? onOpenActionsTab,
    bool? isAndroidOverride,
  }) : _getOverviewController = getOverviewController,
       _getContext = getContext,
       _isMounted = isMounted,
       _shortcutRequestNotifier = shortcutRequestNotifier,
       _guardService = guardService,
       _wakePacketSender = wakePacketSender,
       _onOpenActionsTab = onOpenActionsTab,
       _isAndroidOverride = isAndroidOverride;

  final PcOverviewController Function() _getOverviewController;
  final BuildContext Function() _getContext;
  final bool Function() _isMounted;
  ValueNotifier<AndroidShortcutRequest?>? _shortcutRequestNotifier;
  BiometricGuardService? _guardService;
  WakePacketSender? _wakePacketSender;
  void Function({bool promptRoutineBinding})? _onOpenActionsTab;
  final bool? _isAndroidOverride;

  bool _shareReady = false;
  bool _shortcutReady = false;

  bool get _isAndroid => _isAndroidOverride ?? (!kIsWeb && Platform.isAndroid);

  PcOverviewController get _overviewController => _getOverviewController();

  void attach() {
    _shortcutRequestNotifier?.addListener(_onShortcutRequestChanged);
    if (_isAndroid) {
      androidShareUploadChannel.setMethodCallHandler((call) async {
        if (call.method == 'pending' && _shareReady) {
          await receiveSharedFiles();
        }
      });
    }
  }

  void updateConfig({
    ValueNotifier<AndroidShortcutRequest?>? shortcutRequestNotifier,
    BiometricGuardService? guardService,
    WakePacketSender? wakePacketSender,
    void Function({bool promptRoutineBinding})? onOpenActionsTab,
  }) {
    _guardService = guardService;
    _wakePacketSender = wakePacketSender;
    _onOpenActionsTab = onOpenActionsTab;
    if (_shortcutRequestNotifier != shortcutRequestNotifier) {
      _shortcutRequestNotifier?.removeListener(_onShortcutRequestChanged);
      _shortcutRequestNotifier = shortcutRequestNotifier;
      _shortcutRequestNotifier?.addListener(_onShortcutRequestChanged);
      if (_shortcutReady) consumePendingShortcutRequest();
    }
  }

  void markReady() {
    _shareReady = true;
    _shortcutReady = true;
    if (_isAndroid) {
      unawaited(receiveSharedFiles());
    }
    consumePendingShortcutRequest();
  }

  void detach() {
    _shortcutRequestNotifier?.removeListener(_onShortcutRequestChanged);
    if (_isAndroid) {
      androidShareUploadChannel.setMethodCallHandler(null);
    }
  }

  void _onShortcutRequestChanged() {
    if (!_shortcutReady) return;
    consumePendingShortcutRequest();
  }

  static bool isStatusShortcut(AndroidShortcutAction action) =>
      action == AndroidShortcutAction.statusPc ||
      action == AndroidShortcutAction.workMode ||
      action == AndroidShortcutAction.wakeOnLan;

  void consumePendingShortcutRequest() {
    final notifier = _shortcutRequestNotifier;
    final request = notifier?.value;
    if (request == null || !_isMounted() || !isStatusShortcut(request.action)) {
      return;
    }
    notifier!.value = null;
    unawaited(executeShortcutRequest(request));
  }

  Future<void> executeShortcutRequest(AndroidShortcutRequest request) async {
    if (!_isMounted()) return;
    switch (request.action) {
      case AndroidShortcutAction.statusPc:
        await _overviewController.loadPc();
        await _overviewController.loadAppsAndJobs();
        return;
      case AndroidShortcutAction.workMode:
        await _executeWorkModeShortcut(routineId: request.routineId);
        return;
      case AndroidShortcutAction.wakeOnLan:
        await _executeWakeOnLanShortcut();
        return;
      case AndroidShortcutAction.captureScreen:
      case AndroidShortcutAction.openActions:
      case AndroidShortcutAction.openAudio:
      case AndroidShortcutAction.wolSetup:
      case AndroidShortcutAction.deckButton:
        return;
    }
  }

  Future<void> _executeWorkModeShortcut({String? routineId}) async {
    final client = _overviewController.targetClient;
    if (client == null) {
      showShareErrorSnackBar(
        _getContext(),
        tr('Nenhum PC pareado para executar a rotina.'),
      );
      return;
    }

    final pcId = _overviewController.targetPc?.id;
    final explicitId = routineId?.trim();
    final effectiveId = (explicitId != null && explicitId.isNotEmpty)
        ? explicitId
        : await RoutineShortcutStore.getBoundRoutineId(pcId: pcId);

    if (effectiveId == null || effectiveId.isEmpty) {
      _onOpenActionsTab?.call(promptRoutineBinding: true);
      if (_isMounted()) {
        showShareErrorSnackBar(
          _getContext(),
          tr(
            'Nenhuma rotina vinculada ao Atalho Android. Escolha uma em Ações.',
          ),
        );
      }
      return;
    }

    try {
      final routines = await client.getRoutines();
      if (!_isMounted()) return;
      final target = BackgroundActionExecutor.selectWorkModeRoutine(
        routines,
        preferredId: effectiveId,
      );
      if (target == null) {
        _onOpenActionsTab?.call(promptRoutineBinding: true);
        showShareErrorSnackBar(
          _getContext(),
          tr(
            'A rotina vinculada não foi encontrada no PC. Escolha outra em Ações.',
          ),
        );
        return;
      }

      final guard = _guardService ?? BiometricGuardService.instance;
      final result = await confirmAndExecuteRoutine(
        context: _getContext(),
        client: client,
        routine: target,
        guardService: guard,
        targetPcId: pcId,
        targetPcName: _overviewController.targetPc?.name,
      );
      if (!_isMounted() || result == null) return;

      showShareErrorSnackBar(
        _getContext(),
        tr('Rotina "{name}" executada.', {'name': target.name}),
      );
      unawaited(_overviewController.fetchJobs());
    } catch (e) {
      if (_isMounted()) {
        showShareErrorSnackBar(
          _getContext(),
          tr('Falha ao executar rotina: {error}', {
            'error': friendlyPcError(e),
          }),
        );
      }
    }
  }

  Future<void> _executeWakeOnLanShortcut() async {
    final pc = _overviewController.targetPc;
    if (pc == null) {
      showShareErrorSnackBar(
        _getContext(),
        tr('Nenhum PC pareado para enviar Wake-on-LAN.'),
      );
      return;
    }
    final wol = pc.wolConfig;
    if (wol == null || !wol.isConfigured) {
      showShareErrorSnackBar(
        _getContext(),
        tr('Wake-on-LAN não configurado para {name}.', {'name': pc.name}),
      );
      return;
    }
    try {
      final sent = await WakeOnLanService.sendWakeOnLan(
        macAddress: wol.macAddress,
        broadcastIp: wol.broadcastIp,
        port: wol.wolPort,
        sender: _wakePacketSender,
      );
      if (_isMounted()) {
        showShareErrorSnackBar(
          _getContext(),
          sent
              ? tr('Pacote Wake-on-LAN enviado para {name}.', {'name': pc.name})
              : tr('Falha ao enviar Wake-on-LAN para {name}.', {
                  'name': pc.name,
                }),
        );
      }
    } catch (e) {
      if (_isMounted()) {
        showShareErrorSnackBar(
          _getContext(),
          tr('Falha ao enviar Wake-on-LAN para {name}.', {'name': pc.name}),
        );
      }
    }
  }

  Future<void> receiveSharedFiles() async {
    if (!_isMounted() || _overviewController.uploadingInbound) return;
    _overviewController.setUploadingInbound(true);
    try {
      while (_isMounted()) {
        final source = await androidShareUploadChannel
            .invokeMapMethod<String, dynamic>('next');
        if (source == null) break;
        final isText = source['type'] == 'text';
        final client = _overviewController.targetClient;
        if (client == null || !_isMounted()) {
          if (!isText && source['id'] != null) {
            await releaseAndroidSharedFile(source['id'] as String);
          }
          if (client == null && _isMounted()) {
            showShareErrorSnackBar(
              _getContext(),
              isText
                  ? tr('Pareie um PC e compartilhe o texto novamente.')
                  : tr('Pareie um PC e compartilhe o arquivo novamente.'),
            );
          }
          if (!_isMounted()) return;
        } else if (isText) {
          final text = source['text'] as String? ?? '';
          if (text.isNotEmpty && _isMounted()) {
            await _showTextShareSheet(
              client: client,
              target: _overviewController.targetPc,
              text: text,
              subject: source['subject'] as String?,
            );
          }
        } else {
          await showAndroidShareUpload(
            context: _getContext(),
            source: source,
            client: client,
            targetPc: _overviewController.targetPc,
            onCompleted: _overviewController.fetchJobs,
          );
        }
      }
    } on MissingPluginException {
      // Android-only share receiver.
    } on PlatformException {
      if (_isMounted()) {
        showShareErrorSnackBar(
          _getContext(),
          tr(
            'A origem não permite retomar a leitura. Salve uma cópia local e escolha-a no Command.',
          ),
        );
      }
    } finally {
      if (_isMounted()) _overviewController.setUploadingInbound(false);
    }
  }

  Future<void> _showTextShareSheet({
    required CommandClient client,
    required SavedPc? target,
    required String text,
    String? subject,
  }) {
    return showModalBottomSheet<void>(
      context: _getContext(),
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => ShareTextSheet(
        text: text,
        subject: subject,
        client: client,
        targetPc: target,
      ),
    );
  }
}
