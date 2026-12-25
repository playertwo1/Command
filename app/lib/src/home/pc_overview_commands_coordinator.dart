import 'package:command/core/core.dart';

import '../connection/pc_store.dart';
import '../power/wake_info_provisioner.dart';
import 'local_quick_command_bar.dart';
import 'pc_overview_session_coordinator.dart';

/// Coordinates power locking, Wake-on-LAN auto-provisioning, and confirmed
/// quick commands for the active target PC.
class PcOverviewCommandsCoordinator {
  PcOverviewCommandsCoordinator({
    required this.session,
    this.wakeInfoProvisioner,
  });

  final PcOverviewSessionCoordinator session;
  final Future<bool> Function(SavedPc pc)? wakeInfoProvisioner;

  final Set<String> _provisioningWakeInfoPcIds = {};
  bool _disposed = false;

  Future<void> lockTargetPc() async {
    final c = session.targetClient;
    if (c == null) {
      throw StateError(tr('Nenhum PC conectado está selecionado.'));
    }
    final result = await c.executePowerAction(action: 'lock', confirmed: true);
    if (!result.success) {
      throw StateError(result.errorMessage ?? result.status);
    }
  }

  /// Silently fetches and persists Wake-on-LAN parameters for an online [pc]
  /// when `hasWakeOnLan` is `false`, then refreshes cached [savedPcs].
  Future<bool> provisionWakeInfoIfMissing(SavedPc pc) async {
    if (_disposed ||
        pc.id == 'current' ||
        pc.hasWakeOnLan ||
        _provisioningWakeInfoPcIds.contains(pc.id)) {
      return false;
    }

    _provisioningWakeInfoPcIds.add(pc.id);
    try {
      final provisioned = wakeInfoProvisioner != null
          ? await wakeInfoProvisioner!(pc)
          : await provisionWakeInfoForPc(
              pc,
              fetchWakeInfo: (target) async {
                final c = session.activityClientFor(target);
                if (c != null) {
                  return c.getWakeInfo().timeout(wakeInfoProvisionTimeout);
                }
                return fetchPcWakeInfo(target);
              },
            );
      if (provisioned && !_disposed) {
        await session.loadPc();
      }
      return provisioned;
    } catch (_) {
      return false;
    } finally {
      _provisioningWakeInfoPcIds.remove(pc.id);
    }
  }

  Future<void> executeConfirmedQuickCommand(
    QuickCommandAction action, {
    required Future<void> Function() onJobsChanged,
    required Future<void> Function() onCaptureScreenshot,
  }) async {
    final c = session.targetClient;
    if (c == null) {
      throw StateError(tr('Nenhum PC conectado está selecionado.'));
    }
    final reqId = 'quick_${DateTime.now().microsecondsSinceEpoch}';
    if (action.actionType == 'app.launch') {
      final job = await c.launchApp(action.targetId, requestId: reqId);
      await onJobsChanged();
      if (job.status != 'succeeded') {
        throw StateError(
          job.errorMessage ??
              tr('O Bridge não confirmou a abertura do aplicativo.'),
        );
      }
    } else if (action.actionType == 'app.kill') {
      final job = await c.killApp(
        action.targetId,
        requestId: reqId,
        confirmed: true,
      );
      await onJobsChanged();
      if (job.status != 'succeeded') {
        throw StateError(
          job.errorMessage ??
              tr('O Bridge não confirmou o encerramento do aplicativo.'),
        );
      }
    } else if (action.actionType == 'screenshot.capture') {
      await onCaptureScreenshot();
    } else {
      throw StateError(tr('Ação local não autorizada.'));
    }
  }

  void dispose() {
    _disposed = true;
  }
}
