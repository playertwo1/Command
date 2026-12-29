import 'package:command/core/core.dart';
import 'package:flutter/foundation.dart' show kIsWeb;

import '../services/mdns_discovery_service.dart';
import 'connection_event_log.dart';
import 'connection_troubleshooter_service.dart';
import 'constants.dart';
import 'pc_store.dart';
import 'troubleshooter_network_helpers.dart';
import 'troubleshooter_probes.dart';

/// Shared result recording and [ConnectionTroubleshootResult] construction for
/// both LAN and USB diagnostic flows.
ConnectionTroubleshootResult finalizeTroubleshootResult({
  required ConnectionEventLog eventLog,
  required List<ConnectionCheckResult> checks,
  required String? targetHost,
  required String okMessage,
  required String Function(String failedIds) failureMessage,
  List<DiscoveredCommandDevice> discoveredDevices = const [],
  String? localWifiIp,
  PcNetworkDiagnosticsReport? pcNetworkDiagnostics,
}) {
  final nowUtc = DateTime.now().toUtc();
  eventLog.recordTroubleshootResult(
    checks,
    timestampUtc: nowUtc,
    pcNetworkDiagnostics: pcNetworkDiagnostics,
  );

  final failedIds = checks
      .where((c) => c.status == TroubleshootStatus.fail)
      .map((c) => c.id)
      .toList();
  eventLog.record(
    category: 'troubleshooter',
    level: failedIds.isEmpty
        ? ConnectionEventLevel.info
        : ConnectionEventLevel.warning,
    message: failedIds.isEmpty
        ? okMessage
        : failureMessage(failedIds.join(', ')),
    targetHost: targetHost,
  );

  return ConnectionTroubleshootResult(
    timestampUtc: nowUtc,
    checks: List.unmodifiable(checks),
    discoveredDevices: discoveredDevices,
    localWifiIp: localWifiIp,
    targetIp: targetHost,
    pcNetworkDiagnostics: pcNetworkDiagnostics,
  );
}

/// Runs the 3-step USB Bridge diagnostic flow (ADB reverse route, HTTPS control
/// port, and pinned Bearer auth).
Future<ConnectionTroubleshootResult> runUsbTroubleshootFlow({
  required SavedPc? pc,
  required String effectiveIp,
  required Duration boundedTimeout,
  required TroubleshooterProbes probes,
  required ConnectionEventLog eventLog,
  void Function(List<ConnectionCheckResult> checks)? onUpdate,
}) async {
  final usbPort =
      int.tryParse(
        pc?.effectiveControlPort ?? Constants.defaultUsbControlPort,
      ) ??
      4789;
  final checks = ConnectionTroubleshooterService.initialChecks(
    transport: ConnectionTransport.usb,
    usbControlPort: usbPort,
  );
  void emit() => onUpdate?.call(List.unmodifiable(checks));
  emit();

  eventLog.record(
    category: 'troubleshooter',
    message: 'Iniciando diagnóstico da Ponte USB para $effectiveIp:$usbPort',
    targetHost: effectiveIp,
  );

  // 1. Rota da Ponte USB (loopback ADB reverse)
  checks[0] = checks[0].copyWith(
    status: TroubleshootStatus.pass,
    summary: tr('Ponte USB configurada em {host}:{port} (ADB reverse).', {
      'host': effectiveIp,
      'port': '$usbPort',
    }),
    durationMs: 0,
  );
  emit();

  // 2. Porta HTTPS de controle (4789)
  final certificatePin = pc?.controlCertificatePin?.trim();
  final usePinnedControl = !kIsWeb && (pc?.hasPinnedControl ?? false);
  checks[1] = checks[1].copyWith(
    title: httpsControlCheckTitle(usbPort),
    status: TroubleshootStatus.running,
    summary: tr('Verificando porta HTTPS {port} via Ponte USB…', {
      'port': '$usbPort',
    }),
  );
  emit();

  checks[1] = await probes.probeHttpsControlPort(
    effectiveIp,
    usbPort,
    boundedTimeout,
    certificatePin: certificatePin,
    isUsb: true,
  );
  final httpsControlReachable = checks[1].status == TroubleshootStatus.pass;
  emit();

  // 3. Autenticação Bearer HTTPS
  checks[2] = checks[2].copyWith(
    status: TroubleshootStatus.running,
    summary: tr('Validando credencial do dispositivo via HTTPS…'),
  );
  emit();

  PcNetworkDiagnosticsReport? pcNetworkDiagnostics;
  if (!usePinnedControl) {
    checks[2] = checks[2].copyWith(
      status: TroubleshootStatus.warning,
      summary: tr(
        'Credencial HTTPS fixada não encontrada para este PC na Ponte USB.',
      ),
      remediation: tr(
        'Refaça o pareamento pelo QR Code na bandeja do Windows para habilitar a autenticação via Ponte USB.',
      ),
      durationMs: 0,
    );
  } else if (!httpsControlReachable) {
    checks[2] = checks[2].copyWith(
      status: TroubleshootStatus.warning,
      summary: checks[1].requiresRepair
          ? tr(
              'Verificação ignorada porque o certificado HTTPS da Bridge não foi validado.',
            )
          : tr(
              'Verificação ignorada porque a porta HTTPS da Ponte USB não respondeu.',
            ),
      remediation: checks[1].requiresRepair
          ? tr(
              'Refaça o pareamento via QR para atualizar o certificado antes de validar o token.',
            )
          : tr(
              'Verifique o cabo USB, aceite a depuração USB no Android e confirme que a Ponte USB está ativa na bandeja do Windows.',
            ),
      durationMs: 0,
    );
  } else {
    final authProbe = await probes.probePinnedAuth(
      effectiveIp,
      usbPort,
      certificatePin!,
      pc!.controlCredential!,
      boundedTimeout,
    );
    checks[2] = authProbe.check;
    pcNetworkDiagnostics = authProbe.diagnostics;
  }
  emit();

  return finalizeTroubleshootResult(
    eventLog: eventLog,
    checks: checks,
    targetHost: effectiveIp,
    okMessage: 'Diagnóstico da Ponte USB concluído sem falhas críticas',
    failureMessage: (ids) =>
        'Diagnóstico da Ponte USB concluído com falhas em: $ids',
    pcNetworkDiagnostics: pcNetworkDiagnostics,
  );
}
