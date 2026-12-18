import 'package:command/core/core.dart';
import 'package:flutter/foundation.dart';

import '../connection/pc_client_config.dart';
import '../connection/pc_connections.dart';
import '../connection/pc_store.dart';

/// Resolves primary, target, and per-PC [CommandClient] instances for [StatusPage].
class StatusPcClientResolver {
  StatusPcClientResolver({
    this.primaryClientOverride,
    this.clientForPc,
    this.secondaryPcProvider,
  });

  final CommandClient? primaryClientOverride;
  final CommandClient Function(SavedPc pc)? clientForPc;
  final SavedPc? Function()? secondaryPcProvider;

  final Map<String, CommandClient> _targetClients = {};

  /// Resolves the primary [CommandClient], preferring an explicit override.
  CommandClient? resolvePrimaryClient() {
    if (primaryClientOverride != null) return primaryClientOverride;
    try {
      return Injector.get<CommandClient>();
    } catch (e) {
      debugPrint('[StatusPcClientResolver] CommandClient unavailable in Injector: $e');
      return null;
    }
  }

  /// Resolves the active target PC from saved PCs, falling back to [currentPc].
  SavedPc? resolveTargetPc({
    required List<SavedPc> savedPcs,
    required String? targetPcId,
    required SavedPc? currentPc,
  }) {
    return savedPcs.where((pc) => pc.id == targetPcId).firstOrNull ?? currentPc;
  }

  /// Resolves the secondary PC from [PcConnections] (or override) or [savedPcs].
  SavedPc? resolveSecondaryPc({
    required List<SavedPc> savedPcs,
    required SavedPc? currentPc,
  }) {
    SavedPc? secondary;
    if (secondaryPcProvider != null) {
      secondary = secondaryPcProvider!();
    } else {
      try {
        secondary = Injector.get<PcConnections>().secondaryPc;
      } catch (e) {
        debugPrint('[StatusPcClientResolver] PcConnections unavailable in Injector: $e');
      }
    }
    return secondary ?? savedPcs.where((pc) => pc.id != currentPc?.id).firstOrNull;
  }

  /// Resolves the ordered list of PCs to query for unified activity history.
  List<SavedPc> resolveActivityPcs({
    required List<SavedPc> savedPcs,
    required SavedPc? currentPc,
  }) {
    final pcs = <SavedPc>[];
    if (currentPc != null) pcs.add(currentPc);
    final secondary = resolveSecondaryPc(
      savedPcs: savedPcs,
      currentPc: currentPc,
    );
    if (secondary != null && !pcs.any((pc) => pc.id == secondary.id)) {
      pcs.add(secondary);
    }
    if (pcs.isEmpty && resolvePrimaryClient() != null) {
      pcs.add(
        const SavedPc(id: 'current', name: 'PC atual', ip: '', port: '4787'),
      );
    }
    return pcs;
  }

  /// Resolves the [CommandClient] for the currently targeted PC.
  CommandClient? resolveTargetClient({
    required SavedPc? targetPc,
    required SavedPc? currentPc,
  }) {
    if (targetPc == null || targetPc.id == currentPc?.id) {
      return resolvePrimaryClient();
    }
    final client = _targetClients.putIfAbsent(
      targetPc.id,
      () => createCommandClientForPc(targetPc),
    );
    configureCommandClientForPc(client, targetPc);
    return client;
  }

  /// Resolves the [CommandClient] used to query or clear activity for [pc].
  CommandClient? resolveActivityClient({
    required SavedPc pc,
    required SavedPc? currentPc,
  }) {
    if (pc.id == currentPc?.id || pc.id == 'current') {
      return resolvePrimaryClient();
    }
    return _targetClients.putIfAbsent(
      pc.id,
      () => clientForPc?.call(pc) ?? createCommandClientForPc(pc),
    );
  }

  /// Resolves the base URL and credential for the live desktop stream card.
  ({
    String baseUrl,
    String? apiKey,
    String? bearerToken,
    String? certificatePin,
    CommandClient? client,
  })
  resolveLiveStreamConfig({required SavedPc? currentPc}) {
    final client = resolvePrimaryClient();
    String baseUrl = '';
    if (currentPc != null && currentPc.ip.isNotEmpty) {
      baseUrl = currentPc.baseUrl;
    } else if (client != null) {
      try {
        baseUrl = client.baseUrl;
      } catch (e) {
        debugPrint('[StatusPcClientResolver] Failed to read client baseUrl: $e');
        baseUrl = '';
      }
    }
    String? apiKey = currentPc?.apiKey;
    if (apiKey == null && client != null) {
      try {
        apiKey = client.apiKey;
      } catch (e) {
        debugPrint('[StatusPcClientResolver] Failed to read client apiKey: $e');
        apiKey = null;
      }
    }
    return (
      baseUrl: baseUrl,
      apiKey: currentPc?.hasPinnedControl == true ? null : apiKey,
      bearerToken: currentPc?.hasPinnedControl == true
          ? currentPc?.controlCredential
          : null,
      certificatePin: currentPc?.hasPinnedControl == true
          ? currentPc?.controlCertificatePin
          : null,
      client: client,
    );
  }
}
