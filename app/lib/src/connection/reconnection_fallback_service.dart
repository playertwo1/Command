import 'dart:async';
import 'package:command/core/command_client/pinned_tls_client.dart';
import 'package:command/src/connection/connection_event_log.dart';
import 'package:command/src/connection/constants.dart';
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
  }) : _discoveryService = discoveryService ?? MdnsDiscoveryService(),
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

  /// Identifica se um endereço é loopback (usado pela ponte USB via `adb reverse`).
  static bool isLoopbackIp(String ip) {
    final clean = ip.trim().toLowerCase();
    if (clean.isEmpty) return false;
    if (clean == 'localhost' || clean == '::1' || clean == '[::1]') {
      return true;
    }
    final parts = clean.split('.');
    if (parts.length != 4) return false;
    final first = int.tryParse(parts[0]);
    final second = int.tryParse(parts[1]);
    final third = int.tryParse(parts[2]);
    final fourth = int.tryParse(parts[3]);
    return first == 127 &&
        second != null &&
        second >= 0 &&
        second <= 255 &&
        third != null &&
        third >= 0 &&
        third <= 255 &&
        fourth != null &&
        fourth >= 0 &&
        fourth <= 255;
  }

  /// Gera a lista deduplicada de candidatos ordenados por prioridade para [pc].
  Future<List<String>> getCandidates(
    SavedPc pc, {
    List<DiscoveredCommandDevice>? discoveredDevices,
    bool includeUsb = false,
  }) async {
    final candidates = <String>[];

    void addCandidate(String? ip) {
      if (ip == null || ip.trim().isEmpty) return;
      final clean = ip.trim();
      if (!candidates.contains(clean)) {
        candidates.add(clean);
      }
    }

    // 0. Ponte USB (somente para perfis pareados com HTTPS pinado)
    if (includeUsb && !kIsWeb && pc.hasPinnedControl) {
      addCandidate(Constants.usbLoopbackHost);
    }

    // 1. LAN mDNS descoberto com correspondência de certificado
    if (!kIsWeb && pc.controlCertificatePin != null) {
      final discovered =
          discoveredDevices ??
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

    // 2. LAN IP configurado no perfil (ou pc.ip se não for Tailscale nem loopback)
    if (pc.lanIp != null &&
        !isTailscaleIp(pc.lanIp!) &&
        !isLoopbackIp(pc.lanIp!)) {
      addCandidate(pc.lanIp);
    } else if (!isTailscaleIp(pc.ip) && !isLoopbackIp(pc.ip)) {
      addCandidate(pc.ip);
    }

    // 3. Tailscale IP configurado no perfil (ou pc.ip se for Tailscale)
    if (pc.tailscaleIp != null && isTailscaleIp(pc.tailscaleIp!)) {
      addCandidate(pc.tailscaleIp);
    } else if (isTailscaleIp(pc.ip)) {
      addCandidate(pc.ip);
    }

    // 4. Fallback final: último endereço conhecido (ignora loopback se USB não permitido)
    if (!isLoopbackIp(pc.ip) ||
        (includeUsb && !kIsWeb && pc.hasPinnedControl)) {
      addCandidate(pc.ip);
    }

    return candidates;
  }

  /// Tenta conectar nos candidatos em paralelo respeitando a prioridade D0.3
  /// (`mDNS LAN > saved LAN > Tailscale > fallback`) com janela curta de
  /// preferência para candidatos de maior prioridade.
  /// Retorna o endereço vencedor, ou null se todos falharem.
  Future<String?> resolveWorkingAddress(
    SavedPc pc, {
    Duration probeTimeout = const Duration(milliseconds: 1200),
    Duration higherPriorityGraceWindow = const Duration(milliseconds: 200),
    List<DiscoveredCommandDevice>? discoveredDevices,
  }) async {
    final usePinnedHttps =
        !kIsWeb && (pc.controlCertificatePin?.isNotEmpty ?? false);
    final canProbeUsb = !kIsWeb && pc.hasPinnedControl;
    final targetPin = pc.controlCertificatePin?.trim().toLowerCase();

    final initialCandidates =
        <({String ip, int priority, String? portOverride})>[];
    final seenIps = <String>{};

    void addCandidate(String? ip, int priority, {String? portOverride}) {
      if (ip == null || ip.trim().isEmpty) return;
      final clean = ip.trim();
      if (seenIps.add(clean)) {
        initialCandidates.add((
          ip: clean,
          priority: priority,
          portOverride: portOverride,
        ));
      }
    }

    // 1. mDNS já fornecido pelo chamador (prioridade 0)
    if (usePinnedHttps && discoveredDevices != null) {
      for (final dev in discoveredDevices) {
        if (dev.certPin != null &&
            dev.certPin!.trim().toLowerCase() == targetPin) {
          addCandidate(dev.ip, 0);
          break;
        }
      }
    }

    // 2. LAN IP salvo (prioridade 1)
    if (pc.lanIp != null &&
        !isTailscaleIp(pc.lanIp!) &&
        !isLoopbackIp(pc.lanIp!)) {
      addCandidate(pc.lanIp, 1);
    } else if (!isTailscaleIp(pc.ip) && !isLoopbackIp(pc.ip)) {
      addCandidate(pc.ip, 1);
    }

    // 3. Tailscale IP salvo (prioridade 2)
    if (pc.tailscaleIp != null && isTailscaleIp(pc.tailscaleIp!)) {
      addCandidate(pc.tailscaleIp, 2);
    } else if (isTailscaleIp(pc.ip)) {
      addCandidate(pc.ip, 2);
    }

    // 4. Fallback final (prioridade 3) — nunca sonda loopback sem credencial pinada
    if (!isLoopbackIp(pc.ip)) {
      addCandidate(pc.ip, 3);
    }

    // 5. Ponte USB via adb reverse (https://127.0.0.1:4789) com prioridade 0 (ao lado de mDNS LAN),
    //    restrita a perfis com certificado pinado + credencial pareada (`pc.hasPinnedControl`).
    if (canProbeUsb) {
      addCandidate(
        Constants.usbLoopbackHost,
        0,
        portOverride: Constants.defaultUsbControlPort,
      );
    }

    final shouldRunLiveMdns = usePinnedHttps && discoveredDevices == null;
    if (initialCandidates.isEmpty && !shouldRunLiveMdns) {
      return null;
    }

    final completer = Completer<String?>();
    final mdnsCancel = Completer<void>();
    final activeEphemeralClients = <http.Client>{};
    final inFlightPriorities = <String, int>{};
    var mdnsPending = shouldRunLiveMdns;
    ({String ip, int priority})? bestWinner;
    Timer? graceTimer;

    void finish(String? winningIp) {
      graceTimer?.cancel();
      graceTimer = null;
      if (!mdnsCancel.isCompleted) {
        mdnsCancel.complete();
      }
      if (!completer.isCompleted) {
        completer.complete(winningIp);
      }
    }

    bool hasHigherPriorityPending(int winnerPriority) {
      if (inFlightPriorities.values.any((p) => p < winnerPriority)) {
        return true;
      }
      // Para LAN salvo (prioridade 1), não esperamos mDNS ao vivo se nenhum probe
      // de prioridade 0 já estiver em andamento; para Tailscale/fallback (>= 2),
      // respeitamos a janela de graça enquanto mDNS ainda procura a LAN.
      if (winnerPriority >= 2 && mdnsPending) {
        return true;
      }
      return false;
    }

    void evaluateState() {
      if (completer.isCompleted) return;
      final winner = bestWinner;
      if (winner != null) {
        if (!hasHigherPriorityPending(winner.priority)) {
          finish(winner.ip);
          return;
        }
        graceTimer ??= Timer(higherPriorityGraceWindow, () {
          finish(bestWinner?.ip);
        });
        return;
      }

      if (inFlightPriorities.isEmpty && !mdnsPending) {
        finish(null);
      }
    }

    void launchProbe(String ip, int priority, {String? portOverride}) {
      if (completer.isCompleted) return;
      inFlightPriorities[ip] = priority;
      final probedPort =
          portOverride ?? (usePinnedHttps ? pc.controlPort : pc.port);

      unawaited(() async {
        final success = usePinnedHttps
            ? await _probeAddressInternal(
                ip,
                probedPort,
                bearerToken: pc.controlCredential,
                certificatePin: pc.controlCertificatePin,
                timeout: probeTimeout,
                activeEphemeralClients: activeEphemeralClients,
              )
            : await _probeAddressInternal(
                ip,
                probedPort,
                apiKey: pc.apiKey,
                timeout: probeTimeout,
                activeEphemeralClients: activeEphemeralClients,
              );

        if (!completer.isCompleted) {
          ConnectionEventLog.instance.record(
            category: 'reconnect',
            level: success
                ? ConnectionEventLevel.info
                : ConnectionEventLevel.warning,
            message: success
                ? 'Fallback encontrou Bridge respondendo na porta $probedPort'
                : 'Fallback sem resposta na porta $probedPort',
            targetHost: ip,
          );
        }

        inFlightPriorities.remove(ip);
        if (success &&
            (bestWinner == null || priority < bestWinner!.priority)) {
          bestWinner = (ip: ip, priority: priority);
        }
        evaluateState();
      }());
    }

    for (final candidate in initialCandidates) {
      launchProbe(
        candidate.ip,
        candidate.priority,
        portOverride: candidate.portOverride,
      );
    }

    if (shouldRunLiveMdns) {
      unawaited(() async {
        try {
          final discovered = await _discoveryService.discoverDevices(
            timeout: const Duration(milliseconds: 1500),
            stopWhen: (dev) =>
                dev.certPin != null &&
                dev.certPin!.trim().toLowerCase() == targetPin,
            cancelSignal: mdnsCancel.future,
          );

          if (!completer.isCompleted) {
            for (final dev in discovered) {
              if (dev.certPin != null &&
                  dev.certPin!.trim().toLowerCase() == targetPin) {
                final cleanIp = dev.ip.trim();
                if (cleanIp.isNotEmpty && seenIps.add(cleanIp)) {
                  launchProbe(cleanIp, 0);
                }
                break;
              }
            }
          }
        } catch (_) {
          // Falhas de mDNS são tratadas sem bloquear os probes salvos.
        } finally {
          mdnsPending = false;
          evaluateState();
        }
      }());
    }

    evaluateState();

    String? resolvedIp;
    try {
      resolvedIp = await completer.future;
    } finally {
      graceTimer?.cancel();
      if (!mdnsCancel.isCompleted) {
        mdnsCancel.complete();
      }
      for (final client in activeEphemeralClients.toList()) {
        try {
          client.close();
        } catch (_) {}
      }
      activeEphemeralClients.clear();
    }

    if (resolvedIp != null &&
        resolvedIp != pc.ip &&
        pc.controlCertificatePin != null) {
      await PcStore.updateIpIfIdentityMatches(
        pcId: pc.id,
        newIp: resolvedIp,
        certPin: pc.controlCertificatePin,
      );
    }

    return resolvedIp;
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
  }) => _probeAddressInternal(
    ip,
    port,
    apiKey: apiKey,
    bearerToken: bearerToken,
    certificatePin: certificatePin,
    timeout: timeout,
  );

  Future<bool> _probeAddressInternal(
    String ip,
    String port, {
    String? apiKey,
    String? bearerToken,
    String? certificatePin,
    Duration timeout = const Duration(milliseconds: 1200),
    Set<http.Client>? activeEphemeralClients,
  }) async {
    http.Client? ephemeralClient;
    try {
      final cleanIp = ip
          .replaceAll(RegExp(r'^https?://'), '')
          .replaceAll('/', '');
      final isPinned =
          certificatePin != null && certificatePin.trim().isNotEmpty;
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

      if (ephemeralClient != null) {
        activeEphemeralClients?.add(ephemeralClient);
      }

      final streamedResponse = await client.send(request).timeout(timeout);
      return streamedResponse.statusCode >= 200 &&
          streamedResponse.statusCode < 300;
    } catch (_) {
      return false;
    } finally {
      if (ephemeralClient != null) {
        activeEphemeralClients?.remove(ephemeralClient);
        ephemeralClient.close();
      }
    }
  }
}
