import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/services/wake_on_lan_service.dart';
import 'package:material_ui/material_ui.dart';

import 'wake_config_dialog.dart';

class WakeUiState {
  const WakeUiState({
    this.status = WakeVerificationStatus.idle,
    this.attempt = 0,
    this.maxAttempts = WakeOnLanService.defaultMaxAttempts,
    this.summary,
    this.steps = const [],
  });

  final WakeVerificationStatus status;
  final int attempt;
  final int maxAttempts;
  final String? summary;
  final List<String> steps;

  bool get isActive =>
      status == WakeVerificationStatus.sending ||
      status == WakeVerificationStatus.sentWaiting;
}

WakeOnLanConfig? resolveEffectiveWolConfig({
  required WakeOnLanConfig? localSavedConfig,
  required SavedPc? targetPc,
  required String? savedMacAddress,
}) {
  if (localSavedConfig != null && localSavedConfig.isConfigured) {
    return localSavedConfig;
  }
  final fromPc = targetPc?.wolConfig;
  if (fromPc != null && fromPc.isConfigured) {
    return fromPc;
  }
  final legacyMac = savedMacAddress?.trim();
  if (legacyMac != null && legacyMac.isNotEmpty) {
    return WakeOnLanConfig(
      macAddress: legacyMac,
      expectedLocalIp: targetPc?.ip,
    );
  }
  return null;
}

Future<({WakeOnLanConfig config, bool wakeNow})?>
inspectAndShowWakeConfigDialog({
  required BuildContext context,
  required CommandClient? client,
  required String pcName,
  required WakeOnLanConfig? existingConfig,
  required String? targetPcIp,
  required bool sendAfterSave,
}) async {
  NetworkWakeInfo? inspectedInfo;
  String? inspectError;
  if (client != null) {
    try {
      inspectedInfo = await client.getWakeInfo();
    } catch (_) {
      inspectError = tr(
        'PC offline ou inacessível agora. Informe manualmente o MAC salvo da placa de rede deste PC.',
      );
    }
  }

  if (!context.mounted) return null;

  final initialMac = (existingConfig?.macAddress.isNotEmpty == true)
      ? existingConfig!.macAddress
      : (inspectedInfo?.macAddress ?? '');
  final initialBroadcast = (existingConfig?.broadcastIp.isNotEmpty == true)
      ? existingConfig!.broadcastIp
      : (inspectedInfo?.broadcastIp.isNotEmpty == true
            ? inspectedInfo!.broadcastIp
            : '255.255.255.255');
  final initialPort = existingConfig?.wolPort ?? inspectedInfo?.wolPort ?? 9;

  return showDialog<({WakeOnLanConfig config, bool wakeNow})>(
    context: context,
    builder: (_) => WakeConfigDialog(
      pcName: pcName,
      initialMac: initialMac,
      initialBroadcast: initialBroadcast,
      initialPort: initialPort,
      inspectedInfo: inspectedInfo,
      inspectError: inspectError,
      sendAfterSave: sendAfterSave,
      existingConfig: existingConfig,
      targetPcIp: targetPcIp,
    ),
  );
}

Future<void> persistWakeOnLanConfig({
  required SavedPc? targetPc,
  required WakeOnLanConfig config,
}) async {
  if (targetPc == null) return;
  try {
    await PcStore.setWakeOnLanConfig(targetPc.id, config);
  } catch (_) {
    // Testes de widget podem rodar sem SharedPreferences configurado
  }
}

Future<WakeUiState?> runWakeAndVerify({
  required String pcName,
  required WakeOnLanConfig config,
  required CommandClient? client,
  required SavedPc? targetPc,
  required WakePacketSender? wolSender,
  required WakeConnectionProbe? wolProbe,
  required Future<String?> Function()? localIpProvider,
  required int wolMaxAttempts,
  required Duration wolPollInterval,
  required bool Function() isCancelled,
  required ValueChanged<WakeUiState> onStateUpdate,
}) async {
  String? currentClientIp;
  if (localIpProvider != null) {
    try {
      currentClientIp = await localIpProvider();
    } catch (_) {}
  } else if (wolSender == null) {
    currentClientIp = await WakeOnLanService.detectLocalIpv4();
  }

  if (isCancelled()) return null;

  final probe =
      wolProbe ??
      (client == null
          ? null
          : () async {
              try {
                await client.ping();
                return true;
              } catch (_) {
                return false;
              }
            });

  onStateUpdate(
    WakeUiState(
      status: WakeVerificationStatus.sending,
      attempt: 0,
      maxAttempts: wolMaxAttempts,
      summary: tr('Enviando pedido Wake-on-LAN para {pcName}...', {
        'pcName': pcName,
      }),
    ),
  );

  final result = await WakeOnLanService.wakeAndVerify(
    targetName: pcName,
    macAddress: config.macAddress,
    broadcastIp: config.broadcastIp,
    port: config.wolPort,
    targetIp: config.expectedLocalIp ?? targetPc?.ip,
    interfaceType: config.interfaceType,
    currentClientIp: currentClientIp,
    sender: wolSender,
    probeConnection: probe,
    maxAttempts: wolMaxAttempts,
    pollInterval: wolPollInterval,
    isCancelled: isCancelled,
    onStatusChanged: (status, attempt, maxAttempts, message) {
      if (isCancelled()) return;
      onStateUpdate(
        WakeUiState(
          status: status,
          attempt: attempt,
          maxAttempts: maxAttempts,
          summary: message,
        ),
      );
    },
  );
  if (isCancelled() || result.cancelled) return null;
  return WakeUiState(
    status: result.status,
    attempt: result.attemptsUsed,
    maxAttempts: result.maxAttempts,
    summary: result.summary,
    steps: result.troubleshootingSteps,
  );
}
