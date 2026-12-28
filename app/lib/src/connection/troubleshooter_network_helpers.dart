import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:command/core/core.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:network_info_plus/network_info_plus.dart';

import 'connection_event_log.dart';
import 'connection_troubleshooter_service.dart';
import 'constants.dart';
import 'pc_store.dart';
import 'reconnection_fallback_service.dart';

List<ConnectionCheckResult> buildInitialTroubleshootChecks({
  ConnectionTransport transport = ConnectionTransport.lan,
  int? usbControlPort,
}) {
  if (transport == ConnectionTransport.usb) {
    final port =
        usbControlPort ?? int.tryParse(Constants.defaultUsbControlPort) ?? 4789;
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

ConnectionCheckResult buildWifiCheckResult(
  ConnectionCheckResult base,
  String? localWifiIp,
  int elapsedMs,
) {
  if (localWifiIp != null && localWifiIp.isNotEmpty) {
    return base.copyWith(
      status: TroubleshootStatus.pass,
      summary: tr('Wi-Fi conectado (IP local: {ip}).', {
        'ip': ConnectionEventLog.maskIp(localWifiIp),
      }),
      durationMs: elapsedMs,
    );
  }
  if (kIsWeb) {
    return base.copyWith(
      status: TroubleshootStatus.warning,
      summary: tr(
        'No navegador não é possível inspecionar diretamente o IP do Wi-Fi.',
      ),
      durationMs: elapsedMs,
    );
  }
  return base.copyWith(
    status: TroubleshootStatus.fail,
    summary: tr('Nenhum endereço IPv4 local de Wi-Fi foi detectado.'),
    remediation: tr(
      'Ative o Wi-Fi do celular e conecte-se à mesma rede local do computador (evite dados móveis 4G/5G).',
    ),
    durationMs: elapsedMs,
  );
}

/// Retorna true se dois endereços IPv4 pertencem à mesma sub-rede /24.
bool isSameIpv4SubnetHelper(String a, String b) {
  final pa = a.trim().split('.');
  final pb = b.trim().split('.');
  if (pa.length != 4 || pb.length != 4) return false;
  return pa[0] == pb[0] && pa[1] == pb[1] && pa[2] == pb[2];
}

String? cleanTroubleshooterHost(String? raw) {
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

String httpsControlCheckTitle(
  int port, {
  int defaultControlPort = ConnectionTroubleshooterService.defaultControlPort,
}) => port == defaultControlPort
    ? tr('Porta de controle HTTPS (4788)')
    : tr('Porta de controle HTTPS ({port})', {'port': '$port'});

PcNetworkDiagnosticsReport? tryParseNetworkDiagnostics(String body) {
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

ConnectionCheckResult evaluateSubnetCheck(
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
      summary: tr('Não foi possível comparar a sub-rede sem o IP Wi-Fi local.'),
      remediation: tr(
        'Conecte o celular ao mesmo Wi-Fi do computador e tente novamente.',
      ),
      durationMs: elapsedMs,
    );
  }

  if (isSameIpv4SubnetHelper(localWifiIp, savedPcIp)) {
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
    summary: tr('Sub-rede diferente: celular em {phone} e PC salvo em {pc}.', {
      'phone': ConnectionEventLog.maskIp(localWifiIp),
      'pc': ConnectionEventLog.maskIp(savedPcIp),
    }),
    remediation: tr(
      'Conecte o celular e o PC na mesma rede Wi-Fi (evite rede de visitantes ou VPN ativa) ou atualize o IP do PC via QR Code.',
    ),
    durationMs: elapsedMs,
  );
}

Future<String?> resolveLocalWifiIp(
  Duration timeout, {
  Future<String?> Function()? override,
}) async {
  if (override != null) {
    try {
      return await override().timeout(timeout);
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

Future<TcpProbeOutcome> defaultTcpProbe(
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
