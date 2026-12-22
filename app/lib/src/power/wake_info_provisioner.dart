import 'dart:async';

import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/services/wake_on_lan_service.dart';
import 'package:flutter/foundation.dart' show kIsWeb;

const Duration wakeInfoProvisionTimeout = Duration(seconds: 3);

typedef WakeInfoFetcher = Future<NetworkWakeInfo?> Function(SavedPc pc);

/// Converts a host [NetworkWakeInfo] payload into a persistable [WakeOnLanConfig]
/// for auto-provisioning, returning `null` when the host reports WoL as unsupported,
/// uses a Tailscale/VPN adapter, or lacks a valid physical MAC address.
///
/// Leaves [WakeOnLanConfig.confirmedAt] as `null` to distinguish auto-provisioned
/// records from manual confirmations in `WakeConfigDialog`.
WakeOnLanConfig? buildAutoWakeOnLanConfig(
  NetworkWakeInfo info, {
  String? fallbackLocalIp,
}) {
  if (!info.supportsWakeOnLan || info.isTailscaleOrVpn) {
    return null;
  }

  final rawMac = info.macAddress.trim();
  if (rawMac.isEmpty || !WakeOnLanService.isValidMacAddress(rawMac)) {
    return null;
  }

  final broadcast = info.broadcastIp.trim().isNotEmpty
      ? info.broadcastIp.trim()
      : '255.255.255.255';
  final port = (info.wolPort >= 1 && info.wolPort <= 65535) ? info.wolPort : 9;
  final interfaceName = info.interfaceName.trim();
  final interfaceType = info.interfaceType.trim();
  final localIp = info.localIp.trim().isNotEmpty
      ? info.localIp.trim()
      : (fallbackLocalIp?.trim() ?? '');

  return WakeOnLanConfig(
    macAddress: WakeOnLanService.normalizeMacAddress(rawMac),
    broadcastIp: broadcast,
    wolPort: port,
    interfaceName: interfaceName.isNotEmpty ? interfaceName : null,
    interfaceType: interfaceType.isNotEmpty ? interfaceType : null,
    expectedLocalIp: localIp.isNotEmpty ? localIp : null,
  );
}

/// Fetches `GET /api/power/wake-info` directly from [pc] using its paired
/// credentials and pinned TLS configuration (when available), bounded by a
/// 3-second connect/receive timeout.
Future<NetworkWakeInfo?> fetchPcWakeInfo(SavedPc pc) async {
  Dio? dio;
  try {
    final options = BaseOptions(
      connectTimeout: wakeInfoProvisionTimeout,
      receiveTimeout: wakeInfoProvisionTimeout,
      headers: pc.hasPinnedControl
          ? {'Authorization': 'Bearer ${pc.controlCredential}'}
          : {
              if (pc.apiKey != null && pc.apiKey!.isNotEmpty)
                'X-API-Key': pc.apiKey,
            },
    );
    if (!kIsWeb && pc.hasPinnedControl) {
      final config = PinnedTlsConfig.tryFromBaseUrl(
        pc.baseUrl,
        pc.controlCertificatePin,
      );
      if (config == null) return null;
      dio = createPinnedDio(config, options: options);
    } else {
      dio = Dio(options);
    }

    final response = await dio
        .get('${pc.baseUrl}/api/power/wake-info')
        .timeout(wakeInfoProvisionTimeout);
    final data = response.data;
    if (data is! Map) return null;
    return NetworkWakeInfo.fromJson(Map<String, dynamic>.from(data));
  } catch (_) {
    return null;
  } finally {
    dio?.close(force: true);
  }
}

/// Best-effort auto-provisioning of [WakeOnLanConfig] for [pc].
///
/// - Skips immediately when [pc.hasWakeOnLan] is already `true` (and re-checks
///   [PcStore] before writing) so manual edits in `WakeConfigDialog` are never
///   overwritten.
/// - Catches all network, TLS, timeout, and parsing errors silently.
/// - Returns `true` only when a new [WakeOnLanConfig] was persisted to [PcStore].
Future<bool> provisionWakeInfoForPc(
  SavedPc pc, {
  WakeInfoFetcher? fetchWakeInfo,
}) async {
  if (pc.hasWakeOnLan) return false;

  try {
    final fetcher = fetchWakeInfo ?? fetchPcWakeInfo;
    final info = await fetcher(pc).timeout(wakeInfoProvisionTimeout);
    if (info == null) return false;

    final config = buildAutoWakeOnLanConfig(info, fallbackLocalIp: pc.ip);
    if (config == null) return false;

    final storedList = await PcStore.load();
    final existing = storedList.where((item) => item.id == pc.id).firstOrNull;
    if (existing == null || existing.hasWakeOnLan) {
      return false;
    }

    return await PcStore.setWakeOnLanConfig(pc.id, config);
  } catch (_) {
    return false;
  }
}
