import 'dart:async';

import 'package:command/core/core.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;

import '../services/mdns_discovery_service.dart';
import 'connection_event_log.dart';
import 'constants.dart';
import 'pc_store.dart';
import 'troubleshooter_network_helpers.dart';
import 'troubleshooter_probes.dart';
import 'troubleshooter_usb_flow.dart';

/// Resultado de uma sondagem TCP simples (ex.: porta de controle HTTPS 4788).
enum TcpProbeOutcome { reachable, refused, timeout, error }

/// Resultado completo de uma execução do Connection Troubleshooter.
class ConnectionTroubleshootResult {
  final DateTime timestampUtc;
  final List<ConnectionCheckResult> checks;
  final List<DiscoveredCommandDevice> discoveredDevices;
  final String? localWifiIp;
  final String? targetIp;
  final PcNetworkDiagnosticsReport? pcNetworkDiagnostics;

  const ConnectionTroubleshootResult({
    required this.timestampUtc,
    required this.checks,
    this.discoveredDevices = const [],
    this.localWifiIp,
    this.targetIp,
    this.pcNetworkDiagnostics,
  });

  bool get hasFailures =>
      checks.any((c) => c.status == TroubleshootStatus.fail);
  bool get hasWarnings =>
      checks.any((c) => c.status == TroubleshootStatus.warning);
}

/// Executa verificações sequenciais de conectividade LAN/Bridge no celular,
/// respeitando timeout <= 5s por etapa e registrando eventos sanitizados.
class ConnectionTroubleshooterService {
  static const Duration defaultCheckTimeout = Duration(seconds: 3);
  static const int defaultControlPort = 4788;

  final Future<String?> Function()? _getLocalWifiIp;
  final Future<List<DiscoveredCommandDevice>> Function(Duration timeout)?
  _discoverDevices;
  final TroubleshooterProbes _probes;
  final ConnectionEventLog _eventLog;

  ConnectionTroubleshooterService({
    Future<String?> Function()? getLocalWifiIp,
    Future<List<DiscoveredCommandDevice>> Function(Duration timeout)?
    discoverDevices,
    http.Client? httpClient,
    http.Client Function(PinnedTlsConfig config)? pinnedClientFactory,
    Future<TcpProbeOutcome> Function(String host, int port, Duration timeout)?
    probeTcpPort,
    ConnectionEventLog? eventLog,
  }) : _getLocalWifiIp = getLocalWifiIp,
       _discoverDevices = discoverDevices,
       _probes = TroubleshooterProbes(
         httpClient: httpClient,
         pinnedClientFactory: pinnedClientFactory ?? createPinnedHttpClient,
         probeTcpPort: probeTcpPort,
       ),
       _eventLog = eventLog ?? ConnectionEventLog.instance;

  /// Retorna true se dois endereços IPv4 pertencem à mesma sub-rede /24.
  static bool isSameIpv4Subnet(String a, String b) =>
      isSameIpv4SubnetHelper(a, b);

  /// Constrói a lista inicial de verificações no estado pendente.
  static List<ConnectionCheckResult> initialChecks({
    ConnectionTransport transport = ConnectionTransport.lan,
    int? usbControlPort,
  }) => buildInitialTroubleshootChecks(
    transport: transport,
    usbControlPort: usbControlPort,
  );

  /// Executa todas as verificações sequencialmente, notificando [onUpdate] a cada passo.
  Future<ConnectionTroubleshootResult> run({
    SavedPc? pc,
    String? targetIp,
    String? targetPort,
    Duration checkTimeout = defaultCheckTimeout,
    void Function(List<ConnectionCheckResult> checks)? onUpdate,
  }) async {
    final boundedTimeout = checkTimeout > const Duration(seconds: 5)
        ? const Duration(seconds: 5)
        : checkTimeout;

    final effectiveIp = cleanTroubleshooterHost(targetIp ?? pc?.ip);
    final transport = resolveConnectionTransport(pc: pc, targetIp: effectiveIp);

    if (transport == ConnectionTransport.usb) {
      return runUsbTroubleshootFlow(
        pc: pc,
        effectiveIp: effectiveIp ?? '127.0.0.1',
        boundedTimeout: boundedTimeout,
        probes: _probes,
        eventLog: _eventLog,
        onUpdate: onUpdate,
      );
    }

    final checks = initialChecks();
    void emit() => onUpdate?.call(List.unmodifiable(checks));
    emit();

    final effectivePort =
        int.tryParse(targetPort ?? pc?.port ?? Constants.defaultPort) ?? 4787;
    final apiKey = pc?.apiKey;

    _eventLog.record(
      category: 'troubleshooter',
      message: effectiveIp != null
          ? 'Iniciando diagnóstico de conexão para $effectiveIp:$effectivePort'
          : 'Iniciando diagnóstico de descoberta na rede local',
      targetHost: effectiveIp,
    );

    // 1. Wi-Fi local
    checks[0] = checks[0].copyWith(
      status: TroubleshootStatus.running,
      summary: tr('Verificando interface Wi-Fi do celular…'),
    );
    emit();
    final wifiSw = Stopwatch()..start();
    final localWifiIp = await resolveLocalWifiIp(
      boundedTimeout,
      override: _getLocalWifiIp,
    );
    wifiSw.stop();
    checks[0] = buildWifiCheckResult(
      checks[0],
      localWifiIp,
      wifiSw.elapsedMilliseconds,
    );
    emit();

    // 2. Comparação de sub-rede
    checks[1] = checks[1].copyWith(
      status: TroubleshootStatus.running,
      summary: tr('Comparando sub-rede do celular e do PC…'),
    );
    emit();
    final subnetSw = Stopwatch()..start();
    checks[1] = evaluateSubnetCheck(
      checks[1],
      localWifiIp: localWifiIp,
      savedPcIp: effectiveIp,
      elapsedMs: subnetSw.elapsedMilliseconds,
    );
    emit();

    // 3. Descoberta mDNS e UDP
    checks[2] = checks[2].copyWith(
      status: TroubleshootStatus.running,
      summary: tr('Procurando PCs Command via mDNS (UDP 5353) e UDP 7573…'),
    );
    emit();
    final discSw = Stopwatch()..start();
    List<DiscoveredCommandDevice> discovered = const [];
    try {
      final discoverFn =
          _discoverDevices ??
          (t) => MdnsDiscoveryService().discoverDevices(timeout: t);
      discovered = await discoverFn(boundedTimeout).timeout(
        boundedTimeout + const Duration(milliseconds: 500),
        onTimeout: () => const [],
      );
    } catch (_) {
      discovered = const [];
    }
    discSw.stop();
    checks[2] = discovered.isNotEmpty
        ? checks[2].copyWith(
            status: TroubleshootStatus.pass,
            summary: tr('{count} PC(s) encontrado(s) na rede (ex.: {name}).', {
              'count': '${discovered.length}',
              'name': discovered.first.name,
            }),
            durationMs: discSw.elapsedMilliseconds,
          )
        : checks[2].copyWith(
            status: TroubleshootStatus.warning,
            summary: tr(
              'Nenhum PC respondeu à descoberta mDNS (UDP 5353) ou broadcast UDP 7573.',
            ),
            remediation: tr(
              'No Windows, clique com o botão direito no ícone do Command na bandeja e use "Liberar no firewall (rede local)" ou "Diagnóstico de rede…". Verifique também se o roteador não isola clientes Wi-Fi.',
            ),
            durationMs: discSw.elapsedMilliseconds,
          );
    emit();

    final probeHost = effectiveIp ?? discovered.firstOrNull?.ip;
    final probePort = effectiveIp != null
        ? effectivePort
        : (discovered.firstOrNull?.port ?? effectivePort);
    final probeControlPort =
        int.tryParse(pc?.controlPort ?? '') ??
        discovered.firstOrNull?.controlPort ??
        defaultControlPort;
    final certificatePin = pc?.controlCertificatePin?.trim();
    final usePinnedControl = !kIsWeb && (pc?.hasPinnedControl ?? false);

    // 4. HTTP /api/ping
    checks[3] = checks[3].copyWith(
      status: TroubleshootStatus.running,
      summary: tr('Testando /api/ping na porta HTTP {port}…', {
        'port': '$probePort',
      }),
    );
    emit();
    checks[3] = (probeHost == null || probeHost.isEmpty)
        ? checks[3].copyWith(
            status: TroubleshootStatus.warning,
            summary: tr(
              'Nenhum IP de PC salvo ou descoberto para testar /api/ping.',
            ),
            remediation: kIsWeb
                ? tr(
                    'Pareie o PC pelo QR Code na bandeja do Windows ou informe o IP manualmente em Configurações.',
                  )
                : tr(
                    'Abra Configurações e pareie o PC pelo QR Code exibido na bandeja do Windows.',
                  ),
            durationMs: 0,
          )
        : await _probes.probeHttpPing(probeHost, probePort, boundedTimeout);
    final httpReachable = checks[3].status == TroubleshootStatus.pass;
    emit();

    // 5. Porta HTTPS de controle
    checks[4] = checks[4].copyWith(
      title: httpsControlCheckTitle(probeControlPort),
      status: TroubleshootStatus.running,
      summary: tr('Verificando porta HTTPS {port}…', {
        'port': '$probeControlPort',
      }),
    );
    emit();
    checks[4] = (probeHost == null || probeHost.isEmpty)
        ? checks[4].copyWith(
            status: TroubleshootStatus.warning,
            summary: tr(
              'Sem endereço do PC para verificar a porta HTTPS 4788.',
            ),
            durationMs: 0,
          )
        : await _probes.probeHttpsControlPort(
            probeHost,
            probeControlPort,
            boundedTimeout,
            certificatePin: certificatePin,
          );
    final httpsControlReachable = checks[4].status == TroubleshootStatus.pass;
    emit();

    // 6. Autenticação (Bearer HTTPS ou API Key legada)
    checks[5] = checks[5].copyWith(
      title: usePinnedControl
          ? tr('Autenticação (Bearer HTTPS)')
          : tr('Autenticação (API Key)'),
      status: TroubleshootStatus.running,
      summary: usePinnedControl
          ? tr('Validando credencial do dispositivo via HTTPS…')
          : tr('Validando chave de autenticação (API Key)…'),
    );
    emit();

    final authResult = await _probes.runLanAuthStep(
      base: checks[5],
      httpsCheck: checks[4],
      pc: pc,
      probeHost: probeHost,
      probePort: probePort,
      probeControlPort: probeControlPort,
      certificatePin: certificatePin,
      apiKey: apiKey,
      usePinnedControl: usePinnedControl,
      httpReachable: httpReachable,
      httpsControlReachable: httpsControlReachable,
      timeout: boundedTimeout,
    );
    checks[5] = authResult.check;
    emit();

    return finalizeTroubleshootResult(
      eventLog: _eventLog,
      checks: checks,
      targetHost: probeHost,
      discoveredDevices: discovered,
      localWifiIp: localWifiIp,
      pcNetworkDiagnostics: authResult.diagnostics,
      okMessage: 'Diagnóstico concluído sem falhas críticas',
      failureMessage: (ids) => 'Diagnóstico concluído com falhas em: $ids',
    );
  }
}
