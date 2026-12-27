import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:command/core/core.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;
import 'package:network_info_plus/network_info_plus.dart';

import '../services/mdns_discovery_service.dart';
import 'connection_event_log.dart';
import 'constants.dart';
import 'pc_store.dart';
import 'reconnection_fallback_service.dart';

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
  final http.Client? _httpClient;
  final http.Client Function(PinnedTlsConfig config) _pinnedClientFactory;
  final Future<TcpProbeOutcome> Function(
    String host,
    int port,
    Duration timeout,
  )?
  _probeTcpPort;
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
       _httpClient = httpClient,
       _pinnedClientFactory = pinnedClientFactory ?? createPinnedHttpClient,
       _probeTcpPort = probeTcpPort,
       _eventLog = eventLog ?? ConnectionEventLog.instance;

  /// Retorna true se dois endereços IPv4 pertencem à mesma sub-rede /24.
  static bool isSameIpv4Subnet(String a, String b) {
    final pa = a.trim().split('.');
    final pb = b.trim().split('.');
    if (pa.length != 4 || pb.length != 4) return false;
    return pa[0] == pb[0] && pa[1] == pb[1] && pa[2] == pb[2];
  }

  /// Constrói a lista inicial de verificações no estado pendente.
  static List<ConnectionCheckResult> initialChecks({
    ConnectionTransport transport = ConnectionTransport.lan,
    int? usbControlPort,
  }) {
    if (transport == ConnectionTransport.usb) {
      final port =
          usbControlPort ??
          int.tryParse(Constants.defaultUsbControlPort) ??
          4789;
      return [
        ConnectionCheckResult(
          id: 'usb_route',
          title: tr('Rota da Ponte USB'),
          status: TroubleshootStatus.pending,
          summary: tr('Aguardando verificação…'),
        ),
        ConnectionCheckResult(
          id: 'https_control',
          title: tr('Porta de controle HTTPS ({port})', {'port': '$port'}),
          status: TroubleshootStatus.pending,
          summary: tr('Aguardando verificação…'),
        ),
        ConnectionCheckResult(
          id: 'auth',
          title: tr('Autenticação (Bearer HTTPS)'),
          status: TroubleshootStatus.pending,
          summary: tr('Aguardando verificação…'),
        ),
      ];
    }
    return [
      ConnectionCheckResult(
        id: 'wifi',
        title: tr('Rede Wi-Fi local'),
        status: TroubleshootStatus.pending,
        summary: tr('Aguardando verificação…'),
      ),
      ConnectionCheckResult(
        id: 'subnet',
        title: tr('Comparação de sub-rede'),
        status: TroubleshootStatus.pending,
        summary: tr('Aguardando verificação…'),
      ),
      ConnectionCheckResult(
        id: 'discovery',
        title: tr('Descoberta mDNS e UDP'),
        status: TroubleshootStatus.pending,
        summary: tr('Aguardando verificação…'),
      ),
      ConnectionCheckResult(
        id: 'http_ping',
        title: tr('Conexão HTTP (/api/ping)'),
        status: TroubleshootStatus.pending,
        summary: tr('Aguardando verificação…'),
      ),
      ConnectionCheckResult(
        id: 'https_control',
        title: tr('Porta de controle HTTPS (4788)'),
        status: TroubleshootStatus.pending,
        summary: tr('Aguardando verificação…'),
      ),
      ConnectionCheckResult(
        id: 'auth',
        title: tr('Autenticação (API Key)'),
        status: TroubleshootStatus.pending,
        summary: tr('Aguardando verificação…'),
      ),
    ];
  }

  /// Executa todas as verificações sequencialmente, notificando [onUpdate] a cada passo.
  Future<ConnectionTroubleshootResult> run({
    SavedPc? pc,
    String? targetIp,
    String? targetPort,
    Duration checkTimeout = defaultCheckTimeout,
    void Function(List<ConnectionCheckResult> checks)? onUpdate,
  }) async {
    // Garante limite máximo de 5s por etapa conforme guardrail.
    final boundedTimeout = checkTimeout > const Duration(seconds: 5)
        ? const Duration(seconds: 5)
        : checkTimeout;

    final effectiveIp = _cleanHost(targetIp ?? pc?.ip);
    final transport = resolveConnectionTransport(pc: pc, targetIp: effectiveIp);

    if (transport == ConnectionTransport.usb) {
      return _runUsbFlow(
        pc: pc,
        effectiveIp: effectiveIp ?? '127.0.0.1',
        boundedTimeout: boundedTimeout,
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
    final localWifiIp = await _resolveLocalWifiIp(boundedTimeout);
    wifiSw.stop();

    if (localWifiIp != null && localWifiIp.isNotEmpty) {
      checks[0] = checks[0].copyWith(
        status: TroubleshootStatus.pass,
        summary: tr('Wi-Fi conectado (IP local: {ip}).', {
          'ip': ConnectionEventLog.maskIp(localWifiIp),
        }),
        durationMs: wifiSw.elapsedMilliseconds,
      );
    } else if (kIsWeb) {
      checks[0] = checks[0].copyWith(
        status: TroubleshootStatus.warning,
        summary: tr(
          'No navegador não é possível inspecionar diretamente o IP do Wi-Fi.',
        ),
        durationMs: wifiSw.elapsedMilliseconds,
      );
    } else {
      checks[0] = checks[0].copyWith(
        status: TroubleshootStatus.fail,
        summary: tr('Nenhum endereço IPv4 local de Wi-Fi foi detectado.'),
        remediation: tr(
          'Ative o Wi-Fi do celular e conecte-se à mesma rede local do computador (evite dados móveis 4G/5G).',
        ),
        durationMs: wifiSw.elapsedMilliseconds,
      );
    }
    emit();

    // 2. Comparação de sub-rede
    checks[1] = checks[1].copyWith(
      status: TroubleshootStatus.running,
      summary: tr('Comparando sub-rede do celular e do PC…'),
    );
    emit();
    final subnetSw = Stopwatch()..start();
    checks[1] = _evaluateSubnet(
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

    if (discovered.isNotEmpty) {
      final first = discovered.first;
      checks[2] = checks[2].copyWith(
        status: TroubleshootStatus.pass,
        summary: tr('{count} PC(s) encontrado(s) na rede (ex.: {name}).', {
          'count': '${discovered.length}',
          'name': first.name,
        }),
        durationMs: discSw.elapsedMilliseconds,
      );
    } else {
      checks[2] = checks[2].copyWith(
        status: TroubleshootStatus.warning,
        summary: tr(
          'Nenhum PC respondeu à descoberta mDNS (UDP 5353) ou broadcast UDP 7573.',
        ),
        remediation: tr(
          'No Windows, clique com o botão direito no ícone do Command na bandeja e use "Liberar no firewall (rede local)" ou "Diagnóstico de rede…". Verifique também se o roteador não isola clientes Wi-Fi.',
        ),
        durationMs: discSw.elapsedMilliseconds,
      );
    }
    emit();

    // Define alvo para testes HTTP/HTTPS/Auth: IP salvo ou primeiro descoberto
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

    bool httpReachable = false;
    if (probeHost == null || probeHost.isEmpty) {
      checks[3] = checks[3].copyWith(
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
      );
    } else {
      final pingResult = await _probeHttpPing(
        probeHost,
        probePort,
        boundedTimeout,
      );
      httpReachable = pingResult.status == TroubleshootStatus.pass;
      checks[3] = pingResult;
    }
    emit();

    // 5. Porta HTTPS de controle
    final httpsTitle = _httpsControlTitle(probeControlPort);
    checks[4] = checks[4].copyWith(
      title: httpsTitle,
      status: TroubleshootStatus.running,
      summary: tr('Verificando porta HTTPS {port}…', {
        'port': '$probeControlPort',
      }),
    );
    emit();

    if (probeHost == null || probeHost.isEmpty) {
      checks[4] = checks[4].copyWith(
        status: TroubleshootStatus.warning,
        summary: tr('Sem endereço do PC para verificar a porta HTTPS 4788.'),
        durationMs: 0,
      );
    } else {
      checks[4] = await _probeHttpsControlPort(
        probeHost,
        probeControlPort,
        boundedTimeout,
        certificatePin: certificatePin,
      );
    }
    final httpsControlReachable = checks[4].status == TroubleshootStatus.pass;
    emit();

    // 6. Autenticação (Bearer HTTPS ou API Key legada)
    final authTitle = usePinnedControl
        ? tr('Autenticação (Bearer HTTPS)')
        : tr('Autenticação (API Key)');
    checks[5] = checks[5].copyWith(
      title: authTitle,
      status: TroubleshootStatus.running,
      summary: usePinnedControl
          ? tr('Validando credencial do dispositivo via HTTPS…')
          : tr('Validando chave de autenticação (API Key)…'),
    );
    emit();

    PcNetworkDiagnosticsReport? pcNetworkDiagnostics;
    if (probeHost == null || probeHost.isEmpty) {
      checks[5] = checks[5].copyWith(
        status: TroubleshootStatus.warning,
        summary: tr('Nenhum PC selecionado para testar autenticação.'),
        durationMs: 0,
      );
    } else if (usePinnedControl) {
      if (!httpsControlReachable) {
        checks[5] = checks[5].copyWith(
          status: TroubleshootStatus.warning,
          summary: checks[4].requiresRepair
              ? tr(
                  'Verificação ignorada porque o certificado HTTPS da Bridge não foi validado.',
                )
              : tr(
                  'Verificação ignorada porque a porta HTTPS de controle não respondeu.',
                ),
          remediation: checks[4].requiresRepair
              ? tr(
                  'Refaça o pareamento via QR para atualizar o certificado antes de validar o token.',
                )
              : tr(
                  'Resolva primeiro a conectividade da porta HTTPS para validar a credencial do dispositivo.',
                ),
          durationMs: 0,
        );
      } else {
        final authProbe = await _probePinnedAuth(
          probeHost,
          probeControlPort,
          certificatePin!,
          pc!.controlCredential!,
          boundedTimeout,
        );
        checks[5] = authProbe.check;
        pcNetworkDiagnostics = authProbe.diagnostics;
      }
    } else if (!httpReachable) {
      checks[5] = checks[5].copyWith(
        status: TroubleshootStatus.warning,
        summary: tr(
          'Verificação ignorada porque o servidor HTTP não respondeu.',
        ),
        remediation: tr(
          'Resolva primeiro a conectividade da porta HTTP para validar a chave de acesso.',
        ),
        durationMs: 0,
      );
    } else if (apiKey == null || apiKey.isEmpty) {
      checks[5] = checks[5].copyWith(
        status: TroubleshootStatus.warning,
        summary: tr('Nenhuma API Key salva para este PC.'),
        remediation: tr(
          'Abra "Parear dispositivo (QR)…" no ícone da bandeja do Windows e escaneie o código no app.',
        ),
        durationMs: 0,
      );
    } else {
      final authProbe = await _probeAuth(
        probeHost,
        probePort,
        apiKey,
        boundedTimeout,
      );
      checks[5] = authProbe.check;
      pcNetworkDiagnostics = authProbe.diagnostics;
    }
    emit();

    final nowUtc = DateTime.now().toUtc();
    _eventLog.recordTroubleshootResult(
      checks,
      timestampUtc: nowUtc,
      pcNetworkDiagnostics: pcNetworkDiagnostics,
    );

    final failedIds = checks
        .where((c) => c.status == TroubleshootStatus.fail)
        .map((c) => c.id)
        .toList();
    _eventLog.record(
      category: 'troubleshooter',
      level: failedIds.isEmpty
          ? ConnectionEventLevel.info
          : ConnectionEventLevel.warning,
      message: failedIds.isEmpty
          ? 'Diagnóstico concluído sem falhas críticas'
          : 'Diagnóstico concluído com falhas em: ${failedIds.join(", ")}',
      targetHost: probeHost,
    );

    return ConnectionTroubleshootResult(
      timestampUtc: nowUtc,
      checks: List.unmodifiable(checks),
      discoveredDevices: discovered,
      localWifiIp: localWifiIp,
      targetIp: probeHost,
      pcNetworkDiagnostics: pcNetworkDiagnostics,
    );
  }

  Future<ConnectionTroubleshootResult> _runUsbFlow({
    required SavedPc? pc,
    required String effectiveIp,
    required Duration boundedTimeout,
    void Function(List<ConnectionCheckResult> checks)? onUpdate,
  }) async {
    final usbPort =
        int.tryParse(
          pc?.effectiveControlPort ?? Constants.defaultUsbControlPort,
        ) ??
        4789;
    final checks = initialChecks(
      transport: ConnectionTransport.usb,
      usbControlPort: usbPort,
    );
    void emit() => onUpdate?.call(List.unmodifiable(checks));
    emit();

    _eventLog.record(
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
    final httpsTitle = _httpsControlTitle(usbPort);
    checks[1] = checks[1].copyWith(
      title: httpsTitle,
      status: TroubleshootStatus.running,
      summary: tr('Verificando porta HTTPS {port} via Ponte USB…', {
        'port': '$usbPort',
      }),
    );
    emit();

    checks[1] = await _probeHttpsControlPort(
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
      final authProbe = await _probePinnedAuth(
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

    final nowUtc = DateTime.now().toUtc();
    _eventLog.recordTroubleshootResult(
      checks,
      timestampUtc: nowUtc,
      pcNetworkDiagnostics: pcNetworkDiagnostics,
    );

    final failedIds = checks
        .where((c) => c.status == TroubleshootStatus.fail)
        .map((c) => c.id)
        .toList();
    _eventLog.record(
      category: 'troubleshooter',
      level: failedIds.isEmpty
          ? ConnectionEventLevel.info
          : ConnectionEventLevel.warning,
      message: failedIds.isEmpty
          ? 'Diagnóstico da Ponte USB concluído sem falhas críticas'
          : 'Diagnóstico da Ponte USB concluído com falhas em: ${failedIds.join(", ")}',
      targetHost: effectiveIp,
    );

    return ConnectionTroubleshootResult(
      timestampUtc: nowUtc,
      checks: List.unmodifiable(checks),
      discoveredDevices: const [],
      localWifiIp: null,
      targetIp: effectiveIp,
      pcNetworkDiagnostics: pcNetworkDiagnostics,
    );
  }

  ConnectionCheckResult _evaluateSubnet(
    ConnectionCheckResult base, {
    required String? localWifiIp,
    required String? savedPcIp,
    required int elapsedMs,
  }) {
    if (savedPcIp == null || savedPcIp.isEmpty) {
      return base.copyWith(
        status: TroubleshootStatus.warning,
        summary: tr('Nenhum IP de PC salvo para comparar a sub-rede.'),
        remediation: kIsWeb
            ? tr(
                'Escaneie o QR Code na bandeja do Windows ou digite o IP do PC em Configurações.',
              )
            : tr(
                'Abra Configurações e escaneie o QR Code exibido na bandeja do Windows para parear o PC.',
              ),
        durationMs: elapsedMs,
      );
    }

    if (ReconnectionFallbackService.isTailscaleIp(savedPcIp)) {
      return base.copyWith(
        status: TroubleshootStatus.pass,
        summary: tr(
          'O IP salvo pertence à rede Tailscale (CGNAT 100.64.x.x); comparação de sub-rede LAN não se aplica.',
        ),
        durationMs: elapsedMs,
      );
    }

    if (localWifiIp == null || localWifiIp.isEmpty) {
      return base.copyWith(
        status: TroubleshootStatus.warning,
        summary: tr(
          'Não foi possível comparar a sub-rede sem o IP Wi-Fi local.',
        ),
        remediation: tr(
          'Conecte o celular ao mesmo Wi-Fi do computador e tente novamente.',
        ),
        durationMs: elapsedMs,
      );
    }

    if (isSameIpv4Subnet(localWifiIp, savedPcIp)) {
      return base.copyWith(
        status: TroubleshootStatus.pass,
        summary: tr('Celular e PC estão na mesma sub-rede local ({subnet}).', {
          'subnet': ConnectionEventLog.maskIp(savedPcIp),
        }),
        durationMs: elapsedMs,
      );
    }

    return base.copyWith(
      status: TroubleshootStatus.fail,
      summary:
          tr('Sub-rede diferente: celular em {phone} e PC salvo em {pc}.', {
            'phone': ConnectionEventLog.maskIp(localWifiIp),
            'pc': ConnectionEventLog.maskIp(savedPcIp),
          }),
      remediation: tr(
        'Conecte o celular e o PC na mesma rede Wi-Fi (evite rede de visitantes ou VPN ativa) ou atualize o IP do PC via QR Code.',
      ),
      durationMs: elapsedMs,
    );
  }

  Future<ConnectionCheckResult> _probeHttpPing(
    String host,
    int port,
    Duration timeout,
  ) {
    final sw = Stopwatch()..start();
    final client = _httpClient ?? http.Client();
    final ownsClient = _httpClient == null;
    return _probePing(
      scheme: 'http',
      host: host,
      port: port,
      timeout: timeout,
      id: 'http_ping',
      title: tr('Conexão HTTP (/api/ping)'),
      client: client,
      ownsClient: ownsClient,
      stopwatch: sw,
      handleTlsPinMismatch: false,
      passSummary: (elapsedMs) => tr(
        'Bridge respondeu em {ms} ms na porta {port}.',
        {'ms': '$elapsedMs', 'port': '$port'},
      ),
      non2xxSummary: (statusCode) => tr(
        'Servidor HTTP respondeu com status {code}.',
        {'code': '$statusCode'},
      ),
      non2xxRemediation: tr(
        'Verifique se o Command Bridge está rodando normalmente no PC e se a porta {port} está correta.',
        {'port': '$port'},
      ),
      timeoutSummary: tr(
        'Tempo esgotado ao tentar acessar a porta HTTP {port}.',
        {'port': '$port'},
      ),
      timeoutRemediation: tr(
        'O Firewall do Windows pode estar bloqueando a porta TCP {port} ou o PC mudou de IP. Execute "Liberar no firewall (rede local)" na bandeja do Windows.',
        {'port': '$port'},
      ),
      refusedSummary: tr('Conexão recusada na porta HTTP {port}.', {
        'port': '$port',
      }),
      networkErrorSummary: tr('Falha de rede ao acessar a porta HTTP {port}.', {
        'port': '$port',
      }),
      refusedRemediation: tr(
        'Abra o Command Bridge no PC Windows e confirme que o ícone está ativo na bandeja do sistema.',
      ),
      networkErrorRemediation: tr(
        'Verifique se o PC está ligado, na mesma rede Wi-Fi e com o firewall liberado.',
      ),
      genericErrorSummary: tr(
        'Não foi possível conectar ao endpoint /api/ping.',
      ),
      genericErrorRemediation: kIsWeb
          ? tr(
              'Confirme o IP do PC em Configurações e verifique se o Command Bridge está aberto.',
            )
          : tr(
              'Verifique se o Command Bridge está aberto no PC e refaça o pareamento pelo QR Code em Configurações.',
            ),
    );
  }

  String _httpsControlTitle(int port) => port == defaultControlPort
      ? tr('Porta de controle HTTPS (4788)')
      : tr('Porta de controle HTTPS ({port})', {'port': '$port'});

  Future<ConnectionCheckResult> _probeHttpsControlPort(
    String host,
    int port,
    Duration timeout, {
    String? certificatePin,
    bool isUsb = false,
  }) async {
    final title = _httpsControlTitle(port);
    final trimmedPin = certificatePin?.trim();
    if (!kIsWeb && trimmedPin != null && trimmedPin.isNotEmpty) {
      final result = await _probePinnedHttpsPing(
        host,
        port,
        trimmedPin,
        timeout,
        title: title,
      );
      if (isUsb &&
          result.status == TroubleshootStatus.fail &&
          !result.requiresRepair) {
        return result.copyWith(
          remediation: tr(
            'Verifique o cabo USB, aceite o aviso de depuração USB no Android e confirme que a opção Ponte USB está ativa na bandeja do Windows.',
          ),
        );
      }
      return result;
    }

    final sw = Stopwatch()..start();
    final outcome = _probeTcpPort != null
        ? await _probeTcpPort(host, port, timeout)
        : await _defaultTcpProbe(host, port, timeout);
    sw.stop();

    final usbRemediation = tr(
      'Verifique o cabo USB, aceite o aviso de depuração USB no Android e confirme que a opção Ponte USB está ativa na bandeja do Windows.',
    );

    switch (outcome) {
      case TcpProbeOutcome.reachable:
        return ConnectionCheckResult(
          id: 'https_control',
          title: title,
          status: TroubleshootStatus.pass,
          summary: tr('Porta HTTPS {port} acessível ({ms} ms).', {
            'port': '$port',
            'ms': '${sw.elapsedMilliseconds}',
          }),
          durationMs: sw.elapsedMilliseconds,
        );
      case TcpProbeOutcome.refused:
        return ConnectionCheckResult(
          id: 'https_control',
          title: title,
          status: TroubleshootStatus.fail,
          summary: tr('Conexão recusada na porta HTTPS {port}.', {
            'port': '$port',
          }),
          remediation: isUsb
              ? usbRemediation
              : tr(
                  'Reinicie o Command Bridge no PC para reativar o listener HTTPS da porta {port}.',
                  {'port': '$port'},
                ),
          durationMs: sw.elapsedMilliseconds,
        );
      case TcpProbeOutcome.timeout:
        return ConnectionCheckResult(
          id: 'https_control',
          title: title,
          status: TroubleshootStatus.fail,
          summary: tr('Tempo esgotado na porta HTTPS {port}.', {
            'port': '$port',
          }),
          remediation: isUsb
              ? usbRemediation
              : tr(
                  'Use "Liberar no firewall (rede local)" na bandeja do Windows para liberar a porta TCP {port}.',
                  {'port': '$port'},
                ),
          durationMs: sw.elapsedMilliseconds,
        );
      case TcpProbeOutcome.error:
        return ConnectionCheckResult(
          id: 'https_control',
          title: title,
          status: TroubleshootStatus.warning,
          summary: tr('Não foi possível verificar a porta HTTPS {port}.', {
            'port': '$port',
          }),
          remediation: isUsb
              ? usbRemediation
              : tr(
                  'Verifique o Firewall do Windows e confirme se o Command Bridge está em execução.',
                ),
          durationMs: sw.elapsedMilliseconds,
        );
    }
  }

  Future<ConnectionCheckResult> _probePinnedHttpsPing(
    String host,
    int port,
    String certificatePin,
    Duration timeout, {
    required String title,
  }) {
    final sw = Stopwatch()..start();
    final config = PinnedTlsConfig(
      host: host,
      port: port,
      certificatePin: certificatePin.toLowerCase(),
    );
    final client = _pinnedClientFactory(config);
    return _probePing(
      scheme: 'https',
      host: host,
      port: port,
      timeout: timeout,
      id: 'https_control',
      title: title,
      client: client,
      ownsClient: true,
      stopwatch: sw,
      handleTlsPinMismatch: true,
      passSummary: (elapsedMs) => tr(
        'Porta HTTPS {port} acessível com certificado validado ({ms} ms).',
        {'port': '$port', 'ms': '$elapsedMs'},
      ),
      non2xxSummary: (statusCode) => tr(
        'Servidor HTTPS respondeu com status {code} na porta {port}.',
        {'code': '$statusCode', 'port': '$port'},
      ),
      non2xxRemediation: tr(
        'Reinicie o Command Bridge no PC para reativar o listener HTTPS da porta {port}.',
        {'port': '$port'},
      ),
      timeoutSummary: tr('Tempo esgotado na porta HTTPS {port}.', {
        'port': '$port',
      }),
      timeoutRemediation: tr(
        'Use "Liberar no firewall (rede local)" na bandeja do Windows para liberar a porta TCP {port}.',
        {'port': '$port'},
      ),
      refusedSummary: tr('Conexão recusada na porta HTTPS {port}.', {
        'port': '$port',
      }),
      networkErrorSummary: tr('Falha de rede na porta HTTPS {port}.', {
        'port': '$port',
      }),
      refusedRemediation: tr(
        'Reinicie o Command Bridge no PC para reativar o listener HTTPS da porta {port}.',
        {'port': '$port'},
      ),
      networkErrorRemediation: tr(
        'Verifique o Firewall do Windows e confirme se o Command Bridge está em execução.',
      ),
      genericErrorSummary: tr(
        'Não foi possível validar a porta HTTPS {port}.',
        {'port': '$port'},
      ),
      genericErrorRemediation: tr(
        'Verifique o Firewall do Windows e confirme se o Command Bridge está em execução.',
      ),
    );
  }

  Future<ConnectionCheckResult> _probePing({
    required String scheme,
    required String host,
    required int port,
    required Duration timeout,
    required String id,
    required String title,
    required http.Client client,
    required bool ownsClient,
    required Stopwatch stopwatch,
    required bool handleTlsPinMismatch,
    required String Function(int elapsedMs) passSummary,
    required String Function(int statusCode) non2xxSummary,
    required String non2xxRemediation,
    required String timeoutSummary,
    required String timeoutRemediation,
    required String refusedSummary,
    required String networkErrorSummary,
    required String refusedRemediation,
    required String networkErrorRemediation,
    required String genericErrorSummary,
    required String genericErrorRemediation,
  }) async {
    ConnectionCheckResult buildGenericError() {
      stopwatch.stop();
      return ConnectionCheckResult(
        id: id,
        title: title,
        status: TroubleshootStatus.fail,
        summary: genericErrorSummary,
        remediation: genericErrorRemediation,
        durationMs: stopwatch.elapsedMilliseconds,
      );
    }

    try {
      final uri = Uri.parse('$scheme://$host:$port/api/ping');
      final response = await client.get(uri).timeout(timeout);
      stopwatch.stop();
      if (response.statusCode >= 200 && response.statusCode < 300) {
        return ConnectionCheckResult(
          id: id,
          title: title,
          status: TroubleshootStatus.pass,
          summary: passSummary(stopwatch.elapsedMilliseconds),
          durationMs: stopwatch.elapsedMilliseconds,
        );
      }
      return ConnectionCheckResult(
        id: id,
        title: title,
        status: TroubleshootStatus.fail,
        summary: non2xxSummary(response.statusCode),
        remediation: non2xxRemediation,
        durationMs: stopwatch.elapsedMilliseconds,
      );
    } on TlsException {
      if (handleTlsPinMismatch) {
        stopwatch.stop();
        return _tlsPinMismatchResult(
          id: id,
          title: title,
          port: port,
          durationMs: stopwatch.elapsedMilliseconds,
        );
      }
      return buildGenericError();
    } on TimeoutException {
      stopwatch.stop();
      return ConnectionCheckResult(
        id: id,
        title: title,
        status: TroubleshootStatus.fail,
        summary: timeoutSummary,
        remediation: timeoutRemediation,
        durationMs: stopwatch.elapsedMilliseconds,
      );
    } on SocketException catch (e) {
      stopwatch.stop();
      final msg = e.message.toLowerCase();
      final isRefused = msg.contains('refused') || msg.contains('recusada');
      return ConnectionCheckResult(
        id: id,
        title: title,
        status: TroubleshootStatus.fail,
        summary: isRefused ? refusedSummary : networkErrorSummary,
        remediation: isRefused ? refusedRemediation : networkErrorRemediation,
        durationMs: stopwatch.elapsedMilliseconds,
      );
    } catch (_) {
      return buildGenericError();
    } finally {
      if (ownsClient) client.close();
    }
  }

  static PcNetworkDiagnosticsReport? _tryParseNetworkDiagnostics(String body) {
    if (body.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map<String, dynamic>) {
        return PcNetworkDiagnosticsReport.fromJson(decoded);
      }
    } catch (_) {
      // Ignora corpo não-JSON ou parcial para manter compatibilidade com mocks/versões antigas.
    }
    return null;
  }

  Future<
    ({ConnectionCheckResult check, PcNetworkDiagnosticsReport? diagnostics})
  >
  _probePinnedAuth(
    String host,
    int port,
    String certificatePin,
    String bearerToken,
    Duration timeout,
  ) {
    final sw = Stopwatch()..start();
    final config = PinnedTlsConfig(
      host: host,
      port: port,
      certificatePin: certificatePin.toLowerCase(),
    );
    final client = _pinnedClientFactory(config);
    return _probeAuthEndpoint(
      scheme: 'https',
      host: host,
      port: port,
      timeout: timeout,
      title: tr('Autenticação (Bearer HTTPS)'),
      headers: {'Authorization': 'Bearer $bearerToken'},
      client: client,
      ownsClient: true,
      stopwatch: sw,
      handleTlsPinMismatch: true,
      passSummary: tr(
        'Credencial do dispositivo aceita pela Bridge via HTTPS.',
      ),
      unauthorizedSummary: (statusCode) => tr(
        'Token do dispositivo revogado ou recusado pela Bridge (HTTP {code}).',
        {'code': '$statusCode'},
      ),
      unauthorizedRemediation: tr(
        'O pareamento foi revogado ou expirou no PC. Use "Re-parear via QR" para autorizar este dispositivo novamente.',
      ),
      timeoutSummary: tr('Tempo esgotado ao validar a credencial via HTTPS.'),
    );
  }

  Future<
    ({ConnectionCheckResult check, PcNetworkDiagnosticsReport? diagnostics})
  >
  _probeAuth(String host, int port, String apiKey, Duration timeout) {
    final sw = Stopwatch()..start();
    final client = _httpClient ?? http.Client();
    final ownsClient = _httpClient == null;
    return _probeAuthEndpoint(
      scheme: 'http',
      host: host,
      port: port,
      timeout: timeout,
      title: tr('Autenticação (API Key)'),
      headers: {'X-API-KEY': apiKey},
      client: client,
      ownsClient: ownsClient,
      stopwatch: sw,
      handleTlsPinMismatch: false,
      passSummary: tr('Chave de acesso aceita pela Bridge.'),
      unauthorizedSummary: (statusCode) => tr(
        'API Key recusada pela Bridge (HTTP {code}).',
        {'code': '$statusCode'},
      ),
      unauthorizedRemediation: tr(
        'A chave foi revogada ou alterada no PC. Refaça o pareamento usando "Parear dispositivo (QR)…" no Windows.',
      ),
      timeoutSummary: tr('Tempo esgotado ao validar a API Key.'),
    );
  }

  Future<
    ({ConnectionCheckResult check, PcNetworkDiagnosticsReport? diagnostics})
  >
  _probeAuthEndpoint({
    required String scheme,
    required String host,
    required int port,
    required Duration timeout,
    required String title,
    required Map<String, String> headers,
    required http.Client client,
    required bool ownsClient,
    required Stopwatch stopwatch,
    required bool handleTlsPinMismatch,
    required String passSummary,
    required String Function(int statusCode) unauthorizedSummary,
    required String unauthorizedRemediation,
    required String timeoutSummary,
  }) async {
    ({ConnectionCheckResult check, PcNetworkDiagnosticsReport? diagnostics})?
    classifyStatus(int statusCode, {PcNetworkDiagnosticsReport? diagnostics}) {
      if (statusCode >= 200 && statusCode < 300) {
        return (
          check: ConnectionCheckResult(
            id: 'auth',
            title: title,
            status: TroubleshootStatus.pass,
            summary: passSummary,
            durationMs: stopwatch.elapsedMilliseconds,
          ),
          diagnostics: diagnostics,
        );
      }
      if (statusCode == 401 || statusCode == 403) {
        return (
          check: ConnectionCheckResult(
            id: 'auth',
            title: title,
            status: TroubleshootStatus.fail,
            summary: unauthorizedSummary(statusCode),
            remediation: unauthorizedRemediation,
            durationMs: stopwatch.elapsedMilliseconds,
            requiresRepair: true,
          ),
          diagnostics: null,
        );
      }
      return null;
    }

    ({ConnectionCheckResult check, PcNetworkDiagnosticsReport? diagnostics})
    buildGenericError() {
      stopwatch.stop();
      return (
        check: ConnectionCheckResult(
          id: 'auth',
          title: title,
          status: TroubleshootStatus.fail,
          summary: tr('Falha ao validar a autenticação com a Bridge.'),
          remediation: tr(
            'Tente reconectar ou refaça o pareamento via QR Code.',
          ),
          durationMs: stopwatch.elapsedMilliseconds,
        ),
        diagnostics: null,
      );
    }

    try {
      final uri = Uri.parse('$scheme://$host:$port/api/v1/diagnostics/network');
      final response = await client.get(uri, headers: headers).timeout(timeout);
      stopwatch.stop();

      final primaryResult = classifyStatus(
        response.statusCode,
        diagnostics: response.statusCode >= 200 && response.statusCode < 300
            ? _tryParseNetworkDiagnostics(response.body)
            : null,
      );
      if (primaryResult != null) return primaryResult;

      // Fallback para Bridges mais antigas sem /api/v1/diagnostics/network (404)
      if (response.statusCode == 404) {
        final fallbackResp = await client
            .get(
              Uri.parse('$scheme://$host:$port/api/metrics'),
              headers: headers,
            )
            .timeout(timeout);
        final fallbackResult = classifyStatus(fallbackResp.statusCode);
        if (fallbackResult != null) return fallbackResult;
      }

      return (
        check: ConnectionCheckResult(
          id: 'auth',
          title: title,
          status: TroubleshootStatus.warning,
          summary: tr(
            'Resposta inesperada ao validar autenticação (HTTP {code}).',
            {'code': '${response.statusCode}'},
          ),
          durationMs: stopwatch.elapsedMilliseconds,
        ),
        diagnostics: null,
      );
    } on TlsException {
      if (handleTlsPinMismatch) {
        stopwatch.stop();
        return (
          check: _tlsPinMismatchResult(
            id: 'auth',
            title: title,
            port: port,
            durationMs: stopwatch.elapsedMilliseconds,
          ),
          diagnostics: null,
        );
      }
      return buildGenericError();
    } on TimeoutException {
      stopwatch.stop();
      return (
        check: ConnectionCheckResult(
          id: 'auth',
          title: title,
          status: TroubleshootStatus.fail,
          summary: timeoutSummary,
          remediation: tr(
            'Verifique a estabilidade da rede local e tente novamente.',
          ),
          durationMs: stopwatch.elapsedMilliseconds,
        ),
        diagnostics: null,
      );
    } catch (_) {
      return buildGenericError();
    } finally {
      if (ownsClient) client.close();
    }
  }

  ConnectionCheckResult _tlsPinMismatchResult({
    required String id,
    required String title,
    required int port,
    required int durationMs,
  }) => ConnectionCheckResult(
    id: id,
    title: title,
    status: TroubleshootStatus.fail,
    summary: tr(
      'Certificado TLS da Bridge não corresponde ao pin salvo (porta {port}).',
      {'port': '$port'},
    ),
    remediation: tr(
      'O certificado do PC foi regenerado ou alterado. Use "Re-parear via QR" para atualizar a confiança do dispositivo.',
    ),
    durationMs: durationMs,
    requiresRepair: true,
  );

  Future<String?> _resolveLocalWifiIp(Duration timeout) async {
    if (_getLocalWifiIp != null) {
      try {
        return await _getLocalWifiIp().timeout(timeout);
      } catch (_) {
        return null;
      }
    }
    if (kIsWeb) return null;
    try {
      final ip = await NetworkInfo().getWifiIP().timeout(timeout);
      if (ip != null && ip.isNotEmpty) return ip;
    } catch (_) {
      // Fallback para NetworkInterface abaixo.
    }
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      ).timeout(timeout);
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          if (!addr.isLoopback && addr.address.isNotEmpty) {
            return addr.address;
          }
        }
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  static Future<TcpProbeOutcome> _defaultTcpProbe(
    String host,
    int port,
    Duration timeout,
  ) async {
    if (kIsWeb) return TcpProbeOutcome.error;
    Socket? socket;
    try {
      socket = await Socket.connect(host, port, timeout: timeout);
      return TcpProbeOutcome.reachable;
    } on TimeoutException {
      return TcpProbeOutcome.timeout;
    } on SocketException catch (e) {
      final msg = e.message.toLowerCase();
      if (msg.contains('timed out') || msg.contains('timeout')) {
        return TcpProbeOutcome.timeout;
      }
      if (msg.contains('refused') || msg.contains('recusada')) {
        return TcpProbeOutcome.refused;
      }
      return TcpProbeOutcome.error;
    } catch (_) {
      return TcpProbeOutcome.error;
    } finally {
      try {
        socket?.destroy();
      } catch (_) {}
    }
  }

  static String? _cleanHost(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    var cleaned = raw.trim().replaceAll(RegExp(r'^https?://'), '');
    if (cleaned.endsWith('/')) {
      cleaned = cleaned.substring(0, cleaned.length - 1);
    }
    if (cleaned.contains(':')) {
      cleaned = cleaned.substring(0, cleaned.indexOf(':'));
    }
    return cleaned.isEmpty ? null : cleaned;
  }
}
