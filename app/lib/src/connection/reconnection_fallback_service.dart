import 'dart:async';
import 'package:command/core/command_client/pinned_tls_client.dart';
import 'package:command/src/connection/connection_event_log.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/services/mdns_discovery_service.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;

/// Serviço de resolução e ordem de fallback de conexão (D0.3).
///
/// Ordem de prioridade estrita:
/// 1. LAN mDNS descoberto recentemente com identidade/certificado validado
/// 2. LAN IP configurado no perfil
/// 3. Tailscale IP (faixa CGNAT 100.64.0.0/10 ou configurado)
/// 4. Último endereço conhecido com sucesso
///
/// Deduplica candidatos preservando a prioridade, sem repetir tentativas.
class ReconnectionFallbackService {
  final MdnsDiscoveryService _discoveryService;
  final http.Client? _customHttpClient;
  final http.Client Function(PinnedTlsConfig config)? _pinnedClientFactory;

  ReconnectionFallbackService({
    MdnsDiscoveryService? discoveryService,
    http.Client? httpClient,
    http.Client Function(PinnedTlsConfig config)? pinnedClientFactory,
  })  : _discoveryService = discoveryService ?? MdnsDiscoveryService(),
        _customHttpClient = httpClient,
        _pinnedClientFactory = pinnedClientFactory;

  /// Identifica se um determinado IP pertence à rede Tailscale (CGNAT 100.64.0.0/10).
  static bool isTailscaleIp(String ip) {
    if (ip.isEmpty) return false;
    final parts = ip.split('.');
    if (parts.length != 4) return false;
    final first = int.tryParse(parts[0]);
    final second = int.tryParse(parts[1]);
    final third = int.tryParse(parts[2]);
    final fourth = int.tryParse(parts[3]);
    if (first == 100 &&
        second != null &&
        second >= 64 &&
        second <= 127 &&
        third != null &&
        third >= 0 &&
        third <= 255 &&
        fourth != null &&
        fourth >= 0 &&
        fourth <= 255) {
      return true;
    }
    return false;
  }

  /// Gera a lista deduplicada de candidatos ordenados por prioridade para [pc].
  Future<List<String>> getCandidates(SavedPc pc, {List<DiscoveredCommandDevice>? discoveredDevices}) async {
    final candidates = <String>[];

    void addCandidate(String? ip) {
      if (ip == null || ip.trim().isEmpty) return;
      final clean = ip.trim();
      if (!candidates.contains(clean)) {
        candidates.add(clean);
      }
    }

    // 1. LAN mDNS descoberto com correspondência de certificado
    if (!kIsWeb && pc.controlCertificatePin != null) {
      final discovered = discoveredDevices ??
          await _discoveryService.discoverDevices(
            timeout: const Duration(milliseconds: 1500),
          );

      for (final dev in discovered) {
        if (dev.certPin != null &&
            pc.controlCertificatePin!.toLowerCase() ==
                dev.certPin!.toLowerCase()) {
          addCandidate(dev.ip);
          break;
        }
      }
    }

    // 2. LAN IP configurado no perfil (ou pc.ip se não for Tailscale)
    if (pc.lanIp != null && !isTailscaleIp(pc.lanIp!)) {
      addCandidate(pc.lanIp);
    } else if (!isTailscaleIp(pc.ip)) {
      addCandidate(pc.ip);
    }

    // 3. Tailscale IP configurado no perfil (ou pc.ip se for Tailscale)
    if (pc.tailscaleIp != null && isTailscaleIp(pc.tailscaleIp!)) {
      addCandidate(pc.tailscaleIp);
    } else if (isTailscaleIp(pc.ip)) {
      addCandidate(pc.ip);
    }

    // 4. Fallback final: último endereço conhecido
    addCandidate(pc.ip);

    return candidates;
  }

  /// Tenta conectar nos candidatos em ordem de prioridade.
  /// Retorna o primeiro endereço que responder com sucesso, ou null se todos falharem.
  Future<String?> resolveWorkingAddress(
    SavedPc pc, {
    Duration probeTimeout = const Duration(milliseconds: 1200),
    List<DiscoveredCommandDevice>? discoveredDevices,
  }) async {
    final candidateList = await getCandidates(pc, discoveredDevices: discoveredDevices);
    final usePinnedHttps =
        !kIsWeb && (pc.controlCertificatePin?.isNotEmpty ?? false);

    for (final ip in candidateList) {
      final probedPort = usePinnedHttps ? pc.controlPort : pc.port;
      final success = usePinnedHttps
          ? await probeAddress(
              ip,
              pc.controlPort,
              bearerToken: pc.controlCredential,
              certificatePin: pc.controlCertificatePin,
              timeout: probeTimeout,
            )
          : await probeAddress(
              ip,
              pc.port,
              apiKey: pc.apiKey,
              timeout: probeTimeout,
            );
      ConnectionEventLog.instance.record(
        category: 'reconnect',
        level: success ? ConnectionEventLevel.info : ConnectionEventLevel.warning,
        message: success
            ? 'Fallback encontrou Bridge respondendo na porta $probedPort'
            : 'Fallback sem resposta na porta $probedPort',
        targetHost: ip,
      );
      if (success) {
        // Se o IP funcional for diferente do salvo, atualiza o PcStore se a identidade bater
        if (ip != pc.ip) {
          if (pc.controlCertificatePin != null) {
            await PcStore.updateIpIfIdentityMatches(
              pcId: pc.id,
              newIp: ip,
              certPin: pc.controlCertificatePin,
            );
          }
        }
        return ip;
      }
    }

    return null;
  }

  /// Testa rapidamente se o endpoint do PC responde na porta indicada.
  /// Quando [certificatePin] é fornecido, sonda via HTTPS com certificate pinning
  /// e autenticação `Authorization: Bearer <bearerToken>`.
  Future<bool> probeAddress(
    String ip,
    String port, {
    String? apiKey,
    String? bearerToken,
    String? certificatePin,
    Duration timeout = const Duration(milliseconds: 1200),
  }) async {
    http.Client? ephemeralClient;
    try {
      final cleanIp = ip.replaceAll(RegExp(r'^https?://'), '').replaceAll('/', '');
      final isPinned = certificatePin != null && certificatePin.trim().isNotEmpty;
      final scheme = isPinned ? 'https' : 'http';
      final uri = Uri.parse('$scheme://$cleanIp:$port/api/ping');
      final request = http.Request('GET', uri);
      if (bearerToken != null && bearerToken.isNotEmpty) {
        request.headers['Authorization'] = 'Bearer $bearerToken';
      } else if (!isPinned && apiKey != null && apiKey.isNotEmpty) {
        request.headers['X-API-KEY'] = apiKey;
      }

      final http.Client client;
      if (isPinned) {
        final parsedPort = int.tryParse(port) ?? 4788;
        final config = PinnedTlsConfig(
          host: cleanIp,
          port: parsedPort,
          certificatePin: certificatePin.trim().toLowerCase(),
        );
        if (_pinnedClientFactory != null) {
          ephemeralClient = _pinnedClientFactory(config);
          client = ephemeralClient;
        } else if (_customHttpClient != null) {
          client = _customHttpClient;
        } else {
          ephemeralClient = createPinnedHttpClient(config);
          client = ephemeralClient;
        }
      } else {
        if (_customHttpClient != null) {
          client = _customHttpClient;
        } else {
          ephemeralClient = http.Client();
          client = ephemeralClient;
        }
      }

      final streamedResponse = await client.send(request).timeout(timeout);
      return streamedResponse.statusCode >= 200 && streamedResponse.statusCode < 300;
    } catch (_) {
      return false;
    } finally {
      ephemeralClient?.close();
    }
  }
}
